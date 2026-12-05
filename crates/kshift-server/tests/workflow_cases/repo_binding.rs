use super::*;
use kshift_client::{AuthToken, ClientConfig, ClientError, KshiftClient};
use kshift_server::github::repository;
use sha2::{Digest, Sha256};
use std::{path::PathBuf, sync::atomic::AtomicBool};
use tonic::{
    transport::{Identity, Server, ServerTlsConfig},
    Request, Response, Status,
};

const SESSION: &str = "abcdabcdabcdabcdabcdabcdabcdabcdabcdabcdabcdabcdabcdabcdabcdabcd";
const OTHER_SESSION: &str = "1234123412341234123412341234123412341234123412341234123412341234";

struct LostAck {
    api: WorkflowApi,
    lose_next_ack: Arc<AtomicBool>,
}

#[tonic::async_trait]
impl WorkflowService for LostAck {
    async fn commit_workflow_binding(
        &self,
        request: Request<CommitWorkflowBindingRequest>,
    ) -> Result<Response<CommitWorkflowBindingResponse>, Status> {
        let committed = self.api.commit_workflow_binding(request).await?;
        if self.lose_next_ack.swap(false, Ordering::SeqCst) {
            // A genuine TLS client sees an ambiguous transport error after the
            // PostgreSQL commit; the successful receipt is not transmitted.
            return Err(Status::unavailable(
                "fixture deliberately withheld committed acknowledgment",
            ));
        }
        Ok(committed)
    }
    async fn list_workflow_binding_sources(
        &self,
        request: Request<ListWorkflowBindingSourcesRequest>,
    ) -> Result<Response<ListWorkflowBindingSourcesResponse>, Status> {
        self.api.list_workflow_binding_sources(request).await
    }
    async fn preview_workflow_binding(
        &self,
        request: Request<PreviewWorkflowBindingRequest>,
    ) -> Result<Response<PreviewWorkflowBindingResponse>, Status> {
        self.api.preview_workflow_binding(request).await
    }
    async fn get_workflow_template(
        &self,
        request: Request<GetWorkflowTemplateRequest>,
    ) -> Result<Response<GetWorkflowTemplateResponse>, Status> {
        self.api.get_workflow_template(request).await
    }
    async fn create_workflow(
        &self,
        request: Request<CreateWorkflowRequest>,
    ) -> Result<Response<CreateWorkflowResponse>, Status> {
        self.api.create_workflow(request).await
    }
    async fn get_workflow(
        &self,
        request: Request<GetWorkflowRequest>,
    ) -> Result<Response<GetWorkflowResponse>, Status> {
        self.api.get_workflow(request).await
    }
    async fn record_workflow_evidence(
        &self,
        request: Request<RecordWorkflowEvidenceRequest>,
    ) -> Result<Response<RecordWorkflowEvidenceResponse>, Status> {
        self.api.record_workflow_evidence(request).await
    }
    async fn explain_workflow_gates(
        &self,
        request: Request<ExplainWorkflowGatesRequest>,
    ) -> Result<Response<ExplainWorkflowGatesResponse>, Status> {
        self.api.explain_workflow_gates(request).await
    }
    async fn preview_workflow_transition(
        &self,
        request: Request<PreviewWorkflowTransitionRequest>,
    ) -> Result<Response<PreviewWorkflowTransitionResponse>, Status> {
        self.api.preview_workflow_transition(request).await
    }
    async fn execute_workflow_transition(
        &self,
        request: Request<ExecuteWorkflowTransitionRequest>,
    ) -> Result<Response<ExecuteWorkflowTransitionResponse>, Status> {
        self.api.execute_workflow_transition(request).await
    }
}

async fn seed_discussion(db: &TestDatabase, binding: Uuid, external_id: &str) -> Uuid {
    let object = Uuid::new_v4();
    sqlx::query("INSERT INTO kshift.github_external_object (id,binding_id,kind,external_object_id,source_version,payload_digest,source_url,last_synced_at,freshness,visibility,metadata,created_at,updated_at) VALUES ($1,$2,'discussion',$3,'v1',decode(repeat('00',32),'hex'),'https://github.com/wyz541/Kshift/discussions/2',now(),'fresh','visible','{\"number\":2}',now(),now())")
        .bind(object).bind(binding).bind(external_id).execute(&db.pool).await.unwrap();
    object
}

#[tokio::test(flavor = "multi_thread", worker_threads = 3)]
async fn imported_workflow_binding_tls_postgres_and_ffi() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let project = Uuid::parse_str(&h.selector.project_id).unwrap();
    let session_id = Uuid::new_v4();
    let other_id = Uuid::new_v4();
    for (id, secret) in [(session_id, SESSION), (other_id, OTHER_SESSION)] {
        sqlx::query("INSERT INTO kshift.workflow_binding_gui_session(id, actor_id, token_sha256, expires_at) VALUES ($1,$2,$3,now()+interval '10 minutes')")
            .bind(id).bind(h.owner).bind(Sha256::digest(secret.as_bytes()).as_slice()).execute(&db.pool).await.unwrap();
    }
    let auth = TokenAuthenticator::from_entries([(OWNER.to_owned(), h.owner)]).unwrap();
    let api = WorkflowApi::new(db.pool.clone(), auth, FRESHNESS).with_github(h.app.clone());
    let fixtures = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/tls");
    let cert = std::fs::read(fixtures.join("server.pem")).unwrap();
    let key = std::fs::read(fixtures.join("server-key.pem")).unwrap();
    let ca = std::fs::read(fixtures.join("ca.pem")).unwrap();
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let endpoint = format!("https://{}", listener.local_addr().unwrap());
    let shutdown = CancellationToken::new();
    let lose_next_ack = Arc::new(AtomicBool::new(false));
    let server = tokio::spawn(
        Server::builder()
            .tls_config(ServerTlsConfig::new().identity(Identity::from_pem(cert, key)))
            .unwrap()
            .add_service(workflow_service_server::WorkflowServiceServer::new(
                LostAck {
                    api,
                    lose_next_ack: lose_next_ack.clone(),
                },
            ))
            .serve_with_incoming_shutdown(
                tokio_stream::wrappers::TcpListenerStream::new(listener),
                shutdown.clone().cancelled_owned(),
            ),
    );
    let client = KshiftClient::new(
        ClientConfig::new(
            &endpoint,
            ca.clone(),
            Some("localhost".into()),
            Duration::from_secs(5),
            contract::MAX_UNARY_RESPONSE_BYTES,
        )
        .unwrap(),
    )
    .unwrap();
    client
        .set_token(AuthToken::new(OWNER.to_owned()).unwrap())
        .await;
    let list = ListWorkflowBindingSourcesRequest {
        project_id: project.to_string(),
        page_token: None,
    };
    assert!(
        matches!(
            client
                .list_workflow_binding_sources(list.clone(), SESSION, None)
                .await,
            Err(ClientError::FailedPrecondition(_))
        ),
        "unimported repo denied"
    );

    // Complete the real Core import transaction for an existing binding. No
    // test-only import marker and no parallel importer.
    let binding = repository::load_binding(&db.pool, project, Some(h.binding))
        .await
        .unwrap();
    let repo = super::super::repository_data();
    let imported = repository::import_repository(
        &db.pool,
        &kshift_server::auth::load_user(&db.pool, h.owner)
            .await
            .unwrap(),
        binding.connection_id,
        &repository::GitHubRepositoryPageData {
            repository_id: repo.repository_id,
            full_name: repo.full_name.clone(),
            visibility: repo.visibility.clone(),
            default_branch: repo.default_branch.clone(),
            archived: repo.archived,
            source_url: repo.source_url.clone(),
            external_updated_at: repo.external_updated_at,
            metadata: serde_json::to_value(&repo).unwrap(),
        },
        project,
        "",
        "",
        Uuid::new_v4(),
        Uuid::new_v4(),
        7,
    )
    .await
    .unwrap();
    assert_eq!(imported.binding.id, h.binding);
    sqlx::query("UPDATE kshift.github_sync_state SET last_success_at=now() WHERE binding_id=$1")
        .bind(h.binding)
        .execute(&db.pool)
        .await
        .unwrap();
    let discussion = seed_discussion(&db, h.binding, "D_new").await;
    let hidden = seed_discussion(&db, h.binding, "D_hidden").await;
    sqlx::query("UPDATE kshift.github_external_object SET visibility='inaccessible' WHERE id=$1")
        .bind(hidden)
        .execute(&db.pool)
        .await
        .unwrap();

    let page = client
        .list_workflow_binding_sources(list.clone(), SESSION, None)
        .await
        .unwrap();
    assert_eq!(page.repository.unwrap().binding_id, h.binding.to_string());
    assert!(page
        .discussions
        .iter()
        .any(|o| o.object_id == discussion.to_string() && o.freshness() == GitHubFreshness::Fresh));
    assert!(!page
        .discussions
        .iter()
        .any(|o| o.object_id == hidden.to_string()));
    assert!(matches!(
        client
            .list_workflow_binding_sources(list.clone(), &"1".repeat(64), None)
            .await,
        Err(ClientError::PermissionDenied)
    ));
    let config = tonic::transport::ClientTlsConfig::new()
        .domain_name("localhost")
        .ca_certificate(tonic::transport::Certificate::from_pem(ca.clone()));
    let mut ordinary = workflow_service_client::WorkflowServiceClient::new(
        tonic::transport::Endpoint::from_shared(endpoint.clone())
            .unwrap()
            .tls_config(config)
            .unwrap()
            .connect()
            .await
            .unwrap(),
    );
    assert_eq!(
        ordinary
            .list_workflow_binding_sources(request(list.clone(), OWNER))
            .await
            .unwrap_err()
            .code(),
        Code::Unauthenticated
    );
    assert_eq!(
        ordinary
            .commit_workflow_binding(request(CommitWorkflowBindingRequest::default(), OWNER))
            .await
            .unwrap_err()
            .code(),
        Code::Unauthenticated
    );
    assert_eq!(
        ordinary
            .create_workflow(request(
                CreateWorkflowRequest {
                    selector: Some(WorkflowSelector {
                        project_id: project.to_string(),
                        workflow_id: Uuid::new_v4().to_string()
                    }),
                    discussion: Some(WorkflowDiscussionRef {
                        binding_id: h.binding.to_string(),
                        external_object_id: "D_new".into()
                    }),
                },
                OWNER
            ))
            .await
            .unwrap_err()
            .code(),
        Code::FailedPrecondition
    );
    drop(ordinary);
    let command = WorkflowBindingCommand {
        project_id: project.to_string(),
        binding_id: h.binding.to_string(),
        object_id: discussion.to_string(),
        expected_source_version: "v1".into(),
        command_id: Uuid::new_v4().to_string(),
    };
    let make_request = |command| PreviewWorkflowBindingRequest {
        command: Some(command),
    };
    for invalid in [
        WorkflowBindingCommand {
            project_id: Uuid::new_v4().to_string(),
            ..command.clone()
        },
        WorkflowBindingCommand {
            binding_id: Uuid::new_v4().to_string(),
            ..command.clone()
        },
        WorkflowBindingCommand {
            object_id: hidden.to_string(),
            ..command.clone()
        },
        WorkflowBindingCommand {
            object_id: Uuid::new_v4().to_string(),
            ..command.clone()
        },
        WorkflowBindingCommand {
            expected_source_version: "old".into(),
            ..command.clone()
        },
    ] {
        assert!(matches!(
            client
                .preview_workflow_binding(make_request(invalid), SESSION, None)
                .await,
            Err(ClientError::PermissionDenied | ClientError::FailedPrecondition(_))
        ));
    }
    let preview = client
        .preview_workflow_binding(make_request(command.clone()), SESSION, None)
        .await
        .unwrap()
        .preview
        .unwrap();
    let submit = CommitWorkflowBindingRequest {
        preview: Some(preview.clone()),
        confirmed: true,
    };
    assert!(matches!(
        client
            .commit_workflow_binding(
                CommitWorkflowBindingRequest {
                    confirmed: false,
                    ..submit.clone()
                },
                SESSION,
                None
            )
            .await,
        Err(ClientError::FailedPrecondition(_))
    ));
    assert!(matches!(
        client
            .commit_workflow_binding(submit.clone(), OTHER_SESSION, None)
            .await,
        Err(ClientError::FailedPrecondition(_))
    ));
    let mut expired = submit.clone();
    expired.preview.as_mut().unwrap().expires_at_unix_seconds = 1;
    assert!(
        matches!(client.commit_workflow_binding(expired, SESSION, None).await, Err(ClientError::FailedPrecondition(reason)) if reason == "binding_preview_expired")
    );
    sqlx::query("UPDATE kshift.workflow_binding_gui_session SET expires_at=now()-interval '1 minute' WHERE id=$1").bind(session_id).execute(&db.pool).await.unwrap();
    assert!(matches!(
        client
            .commit_workflow_binding(submit.clone(), SESSION, None)
            .await,
        Err(ClientError::PermissionDenied)
    ));
    sqlx::query("UPDATE kshift.workflow_binding_gui_session SET expires_at=now()+interval '10 minutes' WHERE id=$1").bind(session_id).execute(&db.pool).await.unwrap();
    let mut altered = submit.clone();
    altered.preview.as_mut().unwrap().impact = "different".into();
    assert!(matches!(
        client
            .commit_workflow_binding(altered.clone(), SESSION, None)
            .await,
        Err(ClientError::FailedPrecondition(_))
    ));
    for change in [
        "source_version='different'",
        "freshness='error'",
        "last_synced_at=now()-interval '1 hour'",
    ] {
        sqlx::query(&format!(
            "UPDATE kshift.github_external_object SET {change} WHERE id=$1"
        ))
        .bind(discussion)
        .execute(&db.pool)
        .await
        .unwrap();
        assert!(matches!(
            client
                .commit_workflow_binding(submit.clone(), SESSION, None)
                .await,
            Err(ClientError::FailedPrecondition(_))
        ));
        sqlx::query("UPDATE kshift.github_external_object SET source_version='v1',freshness='fresh',last_synced_at=now() WHERE id=$1").bind(discussion).execute(&db.pool).await.unwrap();
    }
    *h.source.permission.lock().unwrap() = GitHubEffectiveAccess::None;
    assert!(matches!(
        client
            .commit_workflow_binding(submit.clone(), SESSION, None)
            .await,
        Err(ClientError::PermissionDenied)
    ));
    *h.source.permission.lock().unwrap() = GitHubEffectiveAccess::Write;
    sqlx::query("UPDATE kshift.workflow_binding_gui_session SET revoked_at=now() WHERE id=$1")
        .bind(session_id)
        .execute(&db.pool)
        .await
        .unwrap();
    assert!(matches!(
        client
            .commit_workflow_binding(submit.clone(), SESSION, None)
            .await,
        Err(ClientError::PermissionDenied)
    ));
    sqlx::query("UPDATE kshift.workflow_binding_gui_session SET revoked_at=NULL WHERE id=$1")
        .bind(session_id)
        .execute(&db.pool)
        .await
        .unwrap();
    sqlx::query(
        "UPDATE kshift.project_member SET role='editor' WHERE project_id=$1 AND user_id=$2",
    )
    .bind(project)
    .bind(h.owner)
    .execute(&db.pool)
    .await
    .unwrap();
    assert!(matches!(
        client
            .commit_workflow_binding(submit.clone(), SESSION, None)
            .await,
        Err(ClientError::PermissionDenied)
    ));
    sqlx::query("UPDATE kshift.project_member SET role='admin' WHERE project_id=$1 AND user_id=$2")
        .bind(project)
        .bind(h.owner)
        .execute(&db.pool)
        .await
        .unwrap();
    let count = |table| format!("SELECT count(*) FROM kshift.{table}");
    assert_eq!(
        sqlx::query_scalar::<_, i64>(&count("workflow_binding_receipt"))
            .fetch_one(&db.pool)
            .await
            .unwrap(),
        0
    );
    assert_eq!(
        sqlx::query_scalar::<_, i64>(&count("workflow_instance"))
            .fetch_one(&db.pool)
            .await
            .unwrap(),
        1
    );
    lose_next_ack.store(true, Ordering::SeqCst);
    assert!(matches!(
        client
            .commit_workflow_binding(submit.clone(), SESSION, None)
            .await,
        Err(ClientError::Unavailable(_))
    ));
    let (a, b) = tokio::join!(
        client.commit_workflow_binding(submit.clone(), SESSION, None),
        client.commit_workflow_binding(submit.clone(), SESSION, None)
    );
    let response = a.unwrap();
    assert_eq!(response, b.unwrap());
    let receipt = response.receipt.as_ref().unwrap();
    assert_eq!(receipt.workflow_id, preview.workflow_id);
    assert_eq!(receipt.actor_id, h.owner.to_string());
    assert_eq!(receipt.discussion.as_ref().unwrap().source_version, "v1");
    assert!(receipt.bound_at_unix_seconds > 0);
    assert!(matches!(
        client.commit_workflow_binding(altered, SESSION, None).await,
        Err(ClientError::AlreadyExists(_))
    ));
    sqlx::query("UPDATE kshift.github_external_object SET source_version='v2' WHERE id=$1")
        .bind(discussion)
        .execute(&db.pool)
        .await
        .unwrap();
    assert_eq!(
        client
            .commit_workflow_binding(submit.clone(), SESSION, None)
            .await
            .unwrap(),
        response
    );
    assert_eq!(run_ffi_replay(endpoint, ca, submit).await, response);
    assert_eq!(
        sqlx::query_scalar::<_, i64>(&count("workflow_binding_receipt"))
            .fetch_one(&db.pool)
            .await
            .unwrap(),
        1
    );
    assert_eq!(
        sqlx::query_scalar::<_, i64>(&count("workflow_instance"))
            .fetch_one(&db.pool)
            .await
            .unwrap(),
        2
    );
    let next_object = seed_discussion(&db, h.binding, "D_race").await.to_string();
    let race_command = |command_id| WorkflowBindingCommand {
        object_id: next_object.clone(),
        command_id,
        ..command.clone()
    };
    let a = client
        .preview_workflow_binding(
            make_request(race_command(Uuid::new_v4().to_string())),
            SESSION,
            None,
        )
        .await
        .unwrap();
    let b = client
        .preview_workflow_binding(
            make_request(race_command(Uuid::new_v4().to_string())),
            SESSION,
            None,
        )
        .await
        .unwrap();
    let (a, b) = tokio::join!(
        client.commit_workflow_binding(
            CommitWorkflowBindingRequest {
                preview: a.preview,
                confirmed: true
            },
            SESSION,
            None
        ),
        client.commit_workflow_binding(
            CommitWorkflowBindingRequest {
                preview: b.preview,
                confirmed: true
            },
            SESSION,
            None
        )
    );
    assert!(matches!(
        (a, b),
        (Ok(_), Err(ClientError::AlreadyExists(_))) | (Err(ClientError::AlreadyExists(_)), Ok(_))
    ));
    assert_eq!(
        sqlx::query_scalar::<_, i64>(&count("workflow_binding_receipt"))
            .fetch_one(&db.pool)
            .await
            .unwrap(),
        2
    );
    for table in [
        "workflow_event",
        "workflow_writeback",
        "github_outbound_operation",
    ] {
        assert_eq!(
            sqlx::query_scalar::<_, i64>(&count(table))
                .fetch_one(&db.pool)
                .await
                .unwrap(),
            0,
            "{table}"
        );
    }
    assert_eq!(h.source.execute_count.load(Ordering::SeqCst), 0);
    drop(client);
    shutdown.cancel();
    server.await.unwrap().unwrap();
    db.cleanup().await;
}

async fn run_ffi_replay(
    endpoint: String,
    ca: Vec<u8>,
    submit: CommitWorkflowBindingRequest,
) -> CommitWorkflowBindingResponse {
    use kshift_ffi::{KshiftBuffer, KshiftSlice};
    use std::{ffi::c_void, ptr};
    tokio::task::spawn_blocking(move || {
        #[repr(C)]
        struct CConfig {
            endpoint: KshiftSlice,
            ca: KshiftSlice,
            domain: KshiftSlice,
            deadline: u64,
            max: usize,
        }
        fn slice(bytes: &[u8]) -> KshiftSlice {
            KshiftSlice {
                data: bytes.as_ptr(),
                len: bytes.len(),
            }
        }
        let config = CConfig {
            endpoint: slice(endpoint.as_bytes()),
            ca: slice(&ca),
            domain: slice(b"localhost"),
            deadline: 5000,
            max: contract::MAX_UNARY_RESPONSE_BYTES,
        };
        let mut handle: *mut c_void = ptr::null_mut();
        assert_eq!(
            kshift_ffi::kshift_client_create(ptr::from_ref(&config).cast(), &mut handle) as i32,
            0
        );
        assert_eq!(
            kshift_ffi::kshift_client_update_token(handle, slice(OWNER.as_bytes())) as i32,
            0
        );
        let mut output = KshiftBuffer::EMPTY;
        let json = serde_json::to_vec(&submit).unwrap();
        assert_eq!(
            unsafe {
                kshift_ffi::kshift_client_commit_workflow_binding(
                    handle,
                    slice(&json),
                    slice(SESSION.as_bytes()),
                    5000,
                    ptr::null_mut(),
                    &mut output,
                )
            } as i32,
            0
        );
        let parsed =
            serde_json::from_slice(unsafe { std::slice::from_raw_parts(output.data, output.len) })
                .unwrap();
        assert_eq!(
            unsafe { kshift_ffi::kshift_buffer_free(&mut output) } as i32,
            0
        );
        assert_eq!(kshift_ffi::kshift_client_destroy(handle) as i32, 0);
        parsed
    })
    .await
    .unwrap()
}
