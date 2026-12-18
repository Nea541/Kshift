#![cfg(unix)]

mod common;

use std::{
    fs::{self, File, OpenOptions},
    net::{TcpListener, TcpStream},
    os::unix::fs::{MetadataExt, OpenOptionsExt, PermissionsExt},
    path::{Path, PathBuf},
    process::{Child, Command, ExitStatus, Stdio},
    time::Duration,
};

use contract::{v1, KshiftServiceClient};
use kshift_server::auth::hash_token;
use rustix::process::{geteuid, kill_process, Pid, Signal};
use serde_json::json;
use tempfile::TempDir;
use tokio::time::{sleep, timeout};
use tonic::{
    transport::{Certificate, Channel, ClientTlsConfig, Endpoint},
    Code, Request, Streaming,
};
use uuid::Uuid;

use common::{add_member, create_project, TestDatabase};

type Client = KshiftServiceClient<Channel>;
type Watch = Streaming<v1::WatchProjectChangesResponse>;

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn token_lifecycle_over_tls_with_process_restart() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let fixture = Fixture::new();
    let admin = Uuid::new_v4();
    let alice = Uuid::new_v4();
    let disabled = Uuid::new_v4();
    db.seed_user(admin, "Admin", true).await;
    db.seed_user(alice, "Alice", false).await;
    db.seed_user(disabled, "Disabled", false).await;
    sqlx::query("UPDATE kshift.app_user SET is_active = false WHERE id = $1")
        .bind(disabled)
        .execute(&db.pool)
        .await
        .expect("disable fixture user");

    let admin_token = token();
    let old = token();
    let new = token();
    let disabled_token = token();
    let wrong = token();
    let entries = |alice_token| {
        [
            (admin, admin_token.as_str()),
            (alice, alice_token),
            (disabled, disabled_token.as_str()),
        ]
    };
    fixture.replace_auth(&entries(&old));

    let mut first = fixture.start(&db, 1);
    let mut client = fixture.connect().await;
    let allowed = Uuid::new_v4();
    let denied = Uuid::new_v4();
    for project in [allowed, denied] {
        client
            .execute_command(request(
                create_project(project, Uuid::new_v4(), "TLS fixture"),
                &admin_token,
            ))
            .await
            .expect("admin should create project");
    }
    client
        .execute_command(request(
            add_member(allowed, Uuid::new_v4(), alice, v1::ProjectRole::Viewer, 1),
            &admin_token,
        ))
        .await
        .expect("admin should grant Alice one project");
    snapshot(&mut client, allowed, &old)
        .await
        .expect("valid token should read its own project");
    rejected(
        snapshot(&mut client, denied, &old).await,
        Code::PermissionDenied,
    );
    rejected(
        watch(&mut client, denied, &old).await,
        Code::PermissionDenied,
    );
    for credential in [&disabled_token, &wrong] {
        reject_token(&mut client, allowed, credential).await;
    }
    // A raw HTTP/2 client without TLS must not be able to use the same endpoint.
    let plaintext = Endpoint::from_shared(format!("http://{}", fixture.address))
        .unwrap()
        .connect_lazy();
    let plaintext_result = KshiftServiceClient::new(plaintext)
        .list_projects(request(
            v1::ListProjectsRequest { workspace_id: None },
            &admin_token,
        ))
        .await;
    assert!(
        plaintext_result.is_err(),
        "the TLS endpoint must reject plaintext"
    );

    let old_watch = active_watch(&mut client, allowed, &old).await;
    first.stop(old_watch).await;
    fixture.replace_auth(&entries(&new));
    let mut second = fixture.start(&db, 2);
    let mut client = fixture.connect().await;
    reject_token(&mut client, allowed, &old).await;
    snapshot(&mut client, allowed, &new)
        .await
        .expect("rotated token should read its own project");
    snapshot(&mut client, denied, &admin_token)
        .await
        .expect("unaffected user should still work");
    let new_watch = active_watch(&mut client, allowed, &new).await;

    second.stop(new_watch).await;
    fixture.replace_auth(&[(admin, &admin_token)]);
    let mut third = fixture.start(&db, 3);
    let mut client = fixture.connect().await;
    for credential in [&old, &new, &disabled_token] {
        reject_token(&mut client, allowed, credential).await;
    }
    let admin_watch = active_watch(&mut client, allowed, &admin_token).await;
    third.stop(admin_watch).await;

    // Revoking the last token is also safe: no application credential may pass.
    fixture.replace_auth(&[]);
    let mut fourth = fixture.start(&db, 4);
    reject_token(&mut fixture.connect().await, allowed, &admin_token).await;
    fourth.terminate().await;

    for (run, mode) in [(5, 0o644), (6, 0o400)] {
        fs::set_permissions(fixture.auth(), fs::Permissions::from_mode(mode)).unwrap();
        fixture
            .assert_startup_rejected(
                &db,
                run,
                "regular file owned by the service user with mode 0600",
            )
            .await;
    }
    fs::set_permissions(fixture.auth(), fs::Permissions::from_mode(0o600)).unwrap();
    fs::set_permissions(fixture.directory.path(), fs::Permissions::from_mode(0o770)).unwrap();
    fixture
        .assert_startup_rejected(&db, 7, "auth file parent directories")
        .await;
    fs::set_permissions(fixture.directory.path(), fs::Permissions::from_mode(0o700)).unwrap();

    // Corrupt input deliberately contains a secret, which serde's error could otherwise echo.
    fs::write(
        fixture.auth(),
        json!({"tokens": [{"sha256": hex::encode(hash_token(&new)), "user_id": &old}]}).to_string(),
    )
    .unwrap();
    fixture
        .assert_startup_rejected(&db, 8, "failed to parse auth file")
        .await;

    // Reject an overlapping rotation rather than silently keeping both tokens valid.
    fixture.replace_auth(&[(alice, &old), (alice, &new)]);
    fixture
        .assert_startup_rejected(&db, 9, "multiple tokens for one user")
        .await;
    // Even a link to a mode-0600 file is not an acceptable configured path.
    let target = fixture.directory.path().join("linked-auth.json");
    fs::rename(fixture.auth(), &target).unwrap();
    std::os::unix::fs::symlink(target, fixture.auth()).unwrap();
    fixture
        .assert_startup_rejected(&db, 10, "failed to open auth file")
        .await;

    for run in 1..=10 {
        let logs = fs::read_to_string(fixture.log(run)).expect("read captured server log");
        for credential in [&admin_token, &old, &new, &disabled_token, &wrong] {
            assert!(
                !logs.contains(credential),
                "server log contains a raw credential"
            );
            assert!(
                !logs.contains(&hex::encode(hash_token(credential))),
                "server log contains a credential hash"
            );
        }
    }
    db.cleanup().await;
}

struct Fixture {
    directory: TempDir,
    address: std::net::SocketAddr,
}

impl Fixture {
    fn new() -> Self {
        // The loader rejects symlinked or world-writable ancestors, including /tmp.
        let root = Path::new(env!("CARGO_MANIFEST_DIR"))
            .canonicalize()
            .unwrap();
        let directory = tempfile::tempdir_in(root).expect("create private fixture directory");
        openssl(
            directory.path(),
            &[
                "req",
                "-x509",
                "-newkey",
                "rsa:2048",
                "-nodes",
                "-days",
                "1",
                "-subj",
                "/CN=Kshift fixture CA",
                "-addext",
                "basicConstraints=critical,CA:TRUE",
                "-keyout",
                "ca.key",
                "-out",
                "ca.pem",
            ],
        );
        openssl(
            directory.path(),
            &[
                "req",
                "-newkey",
                "rsa:2048",
                "-nodes",
                "-subj",
                "/CN=localhost",
                "-keyout",
                "server.key",
                "-out",
                "server.csr",
            ],
        );
        fs::write(directory.path().join("server.ext"), "subjectAltName=DNS:localhost\nbasicConstraints=critical,CA:FALSE\nextendedKeyUsage=serverAuth\n").unwrap();
        openssl(
            directory.path(),
            &[
                "x509",
                "-req",
                "-in",
                "server.csr",
                "-CA",
                "ca.pem",
                "-CAkey",
                "ca.key",
                "-CAcreateserial",
                "-days",
                "1",
                "-extfile",
                "server.ext",
                "-out",
                "server.pem",
            ],
        );
        let address = TcpListener::bind("127.0.0.1:0")
            .unwrap()
            .local_addr()
            .unwrap();
        Self { directory, address }
    }

    fn auth(&self) -> PathBuf {
        self.directory.path().join("auth.json")
    }

    fn log(&self, run: u8) -> PathBuf {
        self.directory.path().join(format!("server-{run}.log"))
    }

    fn replace_auth(&self, entries: &[(Uuid, &str)]) {
        let stage = self.directory.path().join("auth.next");
        let file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&stage)
            .unwrap();
        let tokens: Vec<_> = entries
            .iter()
            .map(|(id, token)| json!({"user_id": id, "sha256": hex::encode(hash_token(token))}))
            .collect();
        serde_json::to_writer(file, &json!({"tokens": tokens})).unwrap();
        fs::rename(stage, self.auth()).expect("atomically activate auth file");
        let metadata = fs::metadata(self.auth()).unwrap();
        assert_eq!(metadata.uid(), geteuid().as_raw());
        assert_eq!(metadata.mode() & 0o7777, 0o600);
    }

    fn start(&self, db: &TestDatabase, run: u8) -> ServerProcess {
        let log = File::create(self.log(run)).unwrap();
        let child = Command::new(env!("CARGO_BIN_EXE_kshift-server"))
            .arg("serve")
            .env("KSHIFT_DATABASE_URL", &db.url)
            .env("KSHIFT_AUTH_FILE", self.auth())
            .env(
                "KSHIFT_TLS_CERT_PATH",
                self.directory.path().join("server.pem"),
            )
            .env(
                "KSHIFT_TLS_KEY_PATH",
                self.directory.path().join("server.key"),
            )
            .env("KSHIFT_ALLOW_INSECURE", "false")
            .env("KSHIFT_BIND_ADDR", self.address.to_string())
            .env("KSHIFT_EVENT_HEARTBEAT_SECONDS", "1")
            .env("RUST_LOG", "trace")
            .stdin(Stdio::null())
            .stdout(log.try_clone().unwrap())
            .stderr(log)
            .spawn()
            .expect("start fixture server");
        ServerProcess(child)
    }

    async fn connect(&self) -> Client {
        let endpoint = Endpoint::from_shared(format!("https://{}", self.address))
            .unwrap()
            .connect_timeout(Duration::from_secs(1))
            .tls_config(
                ClientTlsConfig::new()
                    .domain_name("localhost")
                    .ca_certificate(Certificate::from_pem(
                        fs::read(self.directory.path().join("ca.pem")).unwrap(),
                    )),
            )
            .unwrap();
        timeout(Duration::from_secs(10), async {
            loop {
                if let Ok(channel) = endpoint.connect().await {
                    return KshiftServiceClient::new(channel);
                }
                sleep(Duration::from_millis(50)).await;
            }
        })
        .await
        .expect("TLS endpoint should become reachable")
    }

    async fn assert_startup_rejected(&self, db: &TestDatabase, run: u8, reason: &str) {
        let mut server = self.start(db, run);
        assert!(
            !server.wait().await.success(),
            "unsafe configuration must fail closed"
        );
        assert!(
            fs::read_to_string(self.log(run)).unwrap().contains(reason),
            "startup failure must identify the unsafe configuration"
        );
        assert!(
            TcpStream::connect_timeout(&self.address, Duration::from_secs(1)).is_err(),
            "rejected server must not leave a listener"
        );
    }
}

struct ServerProcess(Child);

impl ServerProcess {
    fn signal(&self) {
        let pid = Pid::from_child(&self.0);
        kill_process(pid, Signal::TERM).expect("signal fixture server");
    }

    async fn wait(&mut self) -> ExitStatus {
        timeout(Duration::from_secs(8), async {
            loop {
                if let Some(status) = self.0.try_wait().expect("observe fixture server") {
                    return status;
                }
                sleep(Duration::from_millis(20)).await;
            }
        })
        .await
        .expect("fixture server should exit promptly")
    }

    async fn stop(&mut self, mut stream: Watch) {
        self.signal();
        timeout(Duration::from_secs(5), async {
            while let Some(_in_flight) = stream
                .message()
                .await
                .expect("shutdown should end watch cleanly")
            {}
        })
        .await
        .expect("watch must end before its own RPC deadline");
        assert!(
            self.wait().await.success(),
            "fixture server should stop cleanly"
        );
    }

    async fn terminate(&mut self) {
        self.signal();
        assert!(self.wait().await.success());
    }
}

impl Drop for ServerProcess {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

fn openssl(directory: &Path, args: &[&str]) {
    let status = Command::new("openssl")
        .current_dir(directory)
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .expect("run openssl");
    assert!(status.success(), "generate TLS fixture");
}

fn token() -> String {
    let result = Command::new("openssl")
        .args(["rand", "-hex", "32"])
        .output()
        .expect("run openssl");
    assert!(
        result.status.success(),
        "generate random fixture credential"
    );
    String::from_utf8(result.stdout)
        .unwrap()
        .trim_end()
        .to_owned()
}

fn request<T>(message: T, token: &str) -> Request<T> {
    let mut request = common::request(message, token);
    request.set_timeout(Duration::from_secs(20));
    request
}

async fn snapshot(client: &mut Client, project: Uuid, token: &str) -> Result<(), Code> {
    client
        .get_project_snapshot(request(
            v1::GetProjectSnapshotRequest {
                project_id: project.to_string(),
            },
            token,
        ))
        .await
        .map(|_| ())
        .map_err(|status| status.code())
}

async fn watch(client: &mut Client, project: Uuid, token: &str) -> Result<Watch, Code> {
    client
        .watch_project_changes(request(
            v1::WatchProjectChangesRequest {
                project_id: project.to_string(),
                since_revision: 0,
            },
            token,
        ))
        .await
        .map(|response| response.into_inner())
        .map_err(|status| status.code())
}

async fn active_watch(client: &mut Client, project: Uuid, token: &str) -> Watch {
    let mut stream = watch(client, project, token)
        .await
        .expect("credential should open a watch");
    let message = timeout(Duration::from_secs(5), stream.message())
        .await
        .expect("event delivery timed out")
        .expect("open watch should deliver data")
        .expect("expected an event on open watch");
    assert!(matches!(
        message.payload,
        Some(v1::watch_project_changes_response::Payload::Event(_))
    ));
    stream
}

fn rejected<T>(result: Result<T, Code>, code: Code) {
    assert_eq!(result.err(), Some(code));
}

async fn reject_token(client: &mut Client, project: Uuid, token: &str) {
    rejected(
        snapshot(client, project, token).await,
        Code::Unauthenticated,
    );
    rejected(watch(client, project, token).await, Code::Unauthenticated);
}
