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
const NEXT_OWNER: &str = "next-workflow-owner";
const NEXT_SESSION: &str = "5678567856785678567856785678567856785678567856785678567856785678";
const OTHER_SESSION: &str = "1234123412341234123412341234123412341234123412341234123412341234";

pub(super) struct LostAck {
    pub(super) api: WorkflowApi,
    pub(super) lose_next_ack: Arc<AtomicBool>,
    pub(super) drop_next_dispatch: Arc<AtomicBool>,
}

#[tonic::async_trait]
impl WorkflowService for LostAck {
    async fn draft_workflow_transition(
        &self,
        _: Request<DraftWorkflowTransitionRequest>,
    ) -> Result<Response<DraftWorkflowTransitionResponse>, Status> {
        Err(Status::unimplemented("not exercised by this fixture"))
    }

    async fn preview_s3_workflow_transition(
        &self,
        _: Request<PreviewS3WorkflowTransitionRequest>,
    ) -> Result<Response<PreviewS3WorkflowTransitionResponse>, Status> {
        Err(Status::unimplemented("not exercised by this fixture"))
    }

    async fn issue_workflow_transition_challenge(
        &self,
        _: Request<IssueWorkflowTransitionChallengeRequest>,
    ) -> Result<Response<IssueWorkflowTransitionChallengeResponse>, Status> {
        Err(Status::unimplemented("not exercised by this fixture"))
    }

    async fn commit_s3_workflow_transition(
        &self,
        request: Request<CommitS3WorkflowTransitionRequest>,
    ) -> Result<Response<CommitS3WorkflowTransitionResponse>, Status> {
        if self.drop_next_dispatch.swap(false, Ordering::SeqCst) {
            return Err(Status::unavailable(
                "fixture discarded before Core dispatch",
            ));
        }
        let response = self.api.commit_s3_workflow_transition(request).await?;
        if self.lose_next_ack.swap(false, Ordering::SeqCst) {
            assert!(
                response.get_ref().record.is_some(),
                "fault must follow committed receipt"
            );
            return Err(Status::unavailable("fixture suppressed committed response"));
        }
        Ok(response)
    }

    async fn commit_workflow_binding(
        &self,
        request: Request<CommitWorkflowBindingRequest>,
    ) -> Result<Response<CommitWorkflowBindingResponse>, Status> {
        if self.drop_next_dispatch.swap(false, Ordering::SeqCst) {
            return Err(Status::unavailable("fixture dropped dispatch before Core"));
        }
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
    let next_owner = Uuid::new_v4();
    db.seed_user(next_owner, "Next Owner", false).await;
    sqlx::query("INSERT INTO kshift.project_member (project_id,user_id,role,created_at,updated_at) VALUES ($1,$2,'admin',now(),now())").bind(project).bind(next_owner).execute(&db.pool).await.unwrap();
    let session_id = Uuid::new_v4();
    for (id, actor, secret) in [
        (session_id, h.owner, SESSION),
        (Uuid::new_v4(), h.owner, OTHER_SESSION),
        (Uuid::new_v4(), next_owner, NEXT_SESSION),
    ] {
        sqlx::query("INSERT INTO kshift.workflow_binding_gui_session(id, actor_id, token_sha256, expires_at) VALUES ($1,$2,$3,now()+interval '10 minutes')")
            .bind(id).bind(actor).bind(Sha256::digest(secret.as_bytes()).as_slice()).execute(&db.pool).await.unwrap();
    }
    let auth = TokenAuthenticator::from_entries([
        (OWNER.to_owned(), h.owner),
        (NEXT_OWNER.to_owned(), next_owner),
    ])
    .unwrap();
    let api = WorkflowApi::new(db.pool.clone(), auth, FRESHNESS).with_github(h.app.clone());
    let fixtures = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/tls");
    let cert = std::fs::read(fixtures.join("server.pem")).unwrap();
    let key = std::fs::read(fixtures.join("server-key.pem")).unwrap();
    let ca = std::fs::read(fixtures.join("ca.pem")).unwrap();
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let endpoint = format!("https://{}", listener.local_addr().unwrap());
    let shutdown = CancellationToken::new();
    let lose_next_ack = Arc::new(AtomicBool::new(false));
    let drop_next_dispatch = Arc::new(AtomicBool::new(false));
    let server = tokio::spawn(
        Server::builder()
            .tls_config(ServerTlsConfig::new().identity(Identity::from_pem(cert, key)))
            .unwrap()
            .add_service(workflow_service_server::WorkflowServiceServer::new(
                LostAck {
                    api,
                    lose_next_ack: lose_next_ack.clone(),
                    drop_next_dispatch: drop_next_dispatch.clone(),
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
    let connection = binding.connection_id;
    let imported = import_fixture(&db, h.owner, connection, project, 42).await;
    assert_eq!(imported, h.binding);
    let second_project = Uuid::new_v4();
    let second_binding = import_fixture(&db, h.owner, connection, second_project, 43).await;
    sqlx::query("INSERT INTO kshift.workflow_principal (project_id,role,actor_id,human) VALUES ($1,$2,$3,true)")
        .bind(second_project).bind(WorkflowRole::Owner as i32).bind(h.owner).execute(&db.pool).await.unwrap();
    sqlx::query("UPDATE kshift.github_project_binding SET freshness='fresh' WHERE id=$1")
        .bind(second_binding)
        .execute(&db.pool)
        .await
        .unwrap();
    sqlx::query("UPDATE kshift.github_sync_state SET last_success_at=now() WHERE binding_id=$1")
        .bind(second_binding)
        .execute(&db.pool)
        .await
        .unwrap();
    let foreign_discussion = seed_discussion(&db, second_binding, "D_other_project").await;
    repository::register_user_identity(
        &db.pool,
        next_owner,
        connection,
        9002,
        "next-owner",
        "envelope:access-token",
        "envelope:refresh-token",
        super::super::Utc::now() + ChronoDuration::hours(1),
        None,
        &serde_json::json!({"discussions": "read"}),
    )
    .await
    .unwrap();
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
    // Preserve the pre-#304 wire behavior, including exact replay with no GUI
    // session and no new capability receipt. Keep the source separate.
    let legacy_object = seed_discussion(&db, h.binding, "D_legacy_imported").await;
    let collision_preview = client
        .preview_workflow_binding(
            PreviewWorkflowBindingRequest {
                command: Some(WorkflowBindingCommand {
                    project_id: project.to_string(),
                    binding_id: h.binding.to_string(),
                    object_id: legacy_object.to_string(),
                    expected_source_version: "v1".into(),
                    command_id: Uuid::new_v4().to_string(),
                }),
            },
            SESSION,
            None,
        )
        .await
        .unwrap()
        .preview;
    let legacy = CreateWorkflowRequest {
        selector: Some(WorkflowSelector {
            project_id: project.to_string(),
            workflow_id: Uuid::new_v4().to_string(),
        }),
        discussion: Some(WorkflowDiscussionRef {
            binding_id: h.binding.to_string(),
            external_object_id: "D_legacy_imported".into(),
        }),
    };
    let created = ordinary
        .create_workflow(request(legacy.clone(), OWNER))
        .await
        .unwrap()
        .into_inner();
    let state = created.state.as_ref().unwrap();
    assert_eq!(
        state.workflow_id,
        legacy.selector.as_ref().unwrap().workflow_id
    );
    assert_eq!(state.discussion, legacy.discussion);
    assert_eq!(state.revision, 0);
    assert_eq!(
        ordinary
            .create_workflow(request(legacy.clone(), OWNER))
            .await
            .unwrap()
            .into_inner(),
        created
    );
    let legacy_get = GetWorkflowRequest {
        selector: legacy.selector.clone(),
        ..Default::default()
    };
    let legacy_status = ordinary
        .get_workflow(request(legacy_get.clone(), OWNER))
        .await
        .unwrap()
        .into_inner();
    assert_eq!(
        legacy_status.repository_binding_status(),
        WorkflowRepositoryBindingStatus::LegacyOnly
    );
    assert!(
        matches!(client.commit_workflow_binding(CommitWorkflowBindingRequest {
        preview:collision_preview, confirmed:true, reconcile_expired:false,
    }, SESSION, None).await, Err(ClientError::AlreadyExists(reason)) if reason == "binding_workflow_anchor_changed")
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
    let foreign = WorkflowBindingCommand {
        project_id: second_project.to_string(),
        binding_id: second_binding.to_string(),
        object_id: foreign_discussion.to_string(),
        ..command.clone()
    };
    assert!(
        client
            .preview_workflow_binding(make_request(foreign.clone()), SESSION, None)
            .await
            .is_ok(),
        "the second source really exists and is authorized"
    );
    for invalid in [
        WorkflowBindingCommand {
            project_id: second_project.to_string(),
            ..command.clone()
        },
        WorkflowBindingCommand {
            binding_id: second_binding.to_string(),
            ..command.clone()
        },
        WorkflowBindingCommand {
            object_id: foreign_discussion.to_string(),
            ..command.clone()
        },
        WorkflowBindingCommand {
            object_id: discussion.to_string(),
            ..foreign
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
        reconcile_expired: false,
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
        Err(ClientError::PermissionDenied)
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
        2
    );
    lose_next_ack.store(true, Ordering::SeqCst);
    assert!(matches!(
        client
            .commit_workflow_binding(submit.clone(), SESSION, None)
            .await,
        Err(ClientError::Unavailable(_))
    ));
    // An ACK was lost after the DB commit. Neither a second session of the
    // original actor nor the next authorized project Owner can take it over.
    assert!(matches!(
        client
            .commit_workflow_binding(submit.clone(), OTHER_SESSION, None)
            .await,
        Err(ClientError::PermissionDenied)
    ));
    swap_owner(&db, project, next_owner).await;
    assert!(matches!(
        client
            .commit_workflow_binding(submit.clone(), SESSION, None)
            .await,
        Err(ClientError::PermissionDenied)
    ));
    client
        .set_token(AuthToken::new(NEXT_OWNER.to_owned()).unwrap())
        .await;
    assert!(
        client
            .list_workflow_binding_sources(list, NEXT_SESSION, None)
            .await
            .is_ok(),
        "new Owner is independently authorized"
    );
    assert!(matches!(
        client
            .commit_workflow_binding(submit.clone(), NEXT_SESSION, None)
            .await,
        Err(ClientError::PermissionDenied)
    ));
    let (stored_actor, stored_session): (Uuid, Uuid) = sqlx::query_as(
        "SELECT actor_id,session_id FROM kshift.workflow_binding_receipt WHERE workflow_id=$1",
    )
    .bind(Uuid::parse_str(&preview.workflow_id).unwrap())
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!((stored_actor, stored_session), (h.owner, session_id));
    swap_owner(&db, project, h.owner).await;
    client
        .set_token(AuthToken::new(OWNER.to_owned()).unwrap())
        .await;
    let (a, b) = tokio::join!(
        client.commit_workflow_binding(submit.clone(), SESSION, None),
        client.commit_workflow_binding(submit.clone(), SESSION, None)
    );
    let response = a.unwrap();
    assert_eq!(response, b.unwrap());
    assert_eq!(
        client
            .commit_workflow_binding(
                CommitWorkflowBindingRequest {
                    reconcile_expired: true,
                    ..submit.clone()
                },
                SESSION,
                None
            )
            .await
            .unwrap(),
        response
    );
    let receipt = response.receipt.as_ref().unwrap();
    assert_eq!(receipt.workflow_id, preview.workflow_id);
    assert_eq!(receipt.actor_id, h.owner.to_string());
    assert_eq!(receipt.gui_session_id, session_id.to_string());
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
        3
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
                confirmed: true,
                reconcile_expired: false,
            },
            SESSION,
            None
        ),
        client.commit_workflow_binding(
            CommitWorkflowBindingRequest {
                preview: b.preview,
                confirmed: true,
                reconcile_expired: false,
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
    // Exercise the existing unique anchor after its legacy workflow has real
    // history. The old API is not a GUI binding and cannot bypass the new guard.
    let mut progress = h.command(WorkflowAction::Start);
    progress.selector = legacy.selector;
    assert!(
        client
            .execute_workflow_transition(progress, None)
            .await
            .unwrap()
            .decision
            .unwrap()
            .allowed
    );
    let before = client
        .get_workflow(
            GetWorkflowRequest {
                include_recent_history: true,
                ..legacy_get.clone()
            },
            None,
        )
        .await
        .unwrap();
    assert_eq!(before.state.as_ref().unwrap().revision, 1);
    assert_eq!(before.recent_history.len(), 1);
    assert_eq!(
        before.repository_binding_status(),
        WorkflowRepositoryBindingStatus::LegacyOnly
    );
    let on_legacy = WorkflowBindingCommand {
        object_id: legacy_object.to_string(),
        command_id: Uuid::new_v4().to_string(),
        ..command.clone()
    };
    let upgrade = client
        .preview_workflow_binding(make_request(on_legacy.clone()), SESSION, None)
        .await
        .unwrap()
        .preview
        .unwrap();
    assert_eq!(upgrade.impact, "bind_existing_workflow_preserve_state");
    assert_eq!(
        upgrade.workflow_id,
        before.state.as_ref().unwrap().workflow_id
    );
    let upgrade = CommitWorkflowBindingRequest {
        preview: Some(upgrade),
        confirmed: true,
        reconcile_expired: false,
    };
    *h.source.permission.lock().unwrap() = GitHubEffectiveAccess::None;
    assert!(matches!(
        client
            .commit_workflow_binding(upgrade.clone(), SESSION, None)
            .await,
        Err(ClientError::PermissionDenied)
    ));
    *h.source.permission.lock().unwrap() = GitHubEffectiveAccess::Write;
    let receipt = client
        .commit_workflow_binding(upgrade, SESSION, None)
        .await
        .unwrap()
        .receipt
        .unwrap();
    assert_eq!(
        receipt.workflow_id,
        before.state.as_ref().unwrap().workflow_id
    );
    let after = client
        .get_workflow(
            GetWorkflowRequest {
                include_recent_history: true,
                ..legacy_get
            },
            None,
        )
        .await
        .unwrap();
    assert_eq!(
        after.repository_binding_status(),
        WorkflowRepositoryBindingStatus::GuiBound
    );
    assert_eq!(before.state, after.state);
    assert_eq!(before.recent_history, after.recent_history);
    assert!(matches!(
        client
            .preview_workflow_binding(make_request(on_legacy), SESSION, None)
            .await,
        Err(ClientError::AlreadyExists(_))
    ));
    assert_eq!(h.source.execute_count.load(Ordering::SeqCst), 0);
    close_lost_uncommitted(
        &db,
        &client,
        &command,
        h.owner,
        h.binding,
        session_id,
        &drop_next_dispatch,
    )
    .await;
    run_sync_interleave(&db, &client, project, h.binding, true).await;
    run_sync_interleave(&db, &client, project, h.binding, false).await;
    drop(client);
    shutdown.cancel();
    server.await.unwrap().unwrap();
    db.cleanup().await;
}

async fn close_lost_uncommitted(
    db: &TestDatabase,
    client: &KshiftClient,
    original: &WorkflowBindingCommand,
    actor: Uuid,
    binding: Uuid,
    session: Uuid,
    drop_next_dispatch: &AtomicBool,
) {
    use hmac::{Hmac, Mac};
    let object = seed_discussion(db, binding, "D_uncommitted").await;
    let mut command = WorkflowBindingCommand {
        object_id: object.to_string(),
        command_id: Uuid::new_v4().to_string(),
        ..original.clone()
    };
    let submitted = client
        .preview_workflow_binding(
            PreviewWorkflowBindingRequest {
                command: Some(command.clone()),
            },
            SESSION,
            None,
        )
        .await
        .unwrap()
        .preview
        .unwrap();
    let normal = CommitWorkflowBindingRequest {
        preview: Some(submitted.clone()),
        confirmed: true,
        reconcile_expired: false,
    };
    let early = CommitWorkflowBindingRequest {
        reconcile_expired: true,
        ..normal.clone()
    };
    assert!(
        matches!(client.commit_workflow_binding(early.clone(), SESSION, None).await, Err(ClientError::FailedPrecondition(reason)) if reason == "binding_recovery_pending")
    );
    assert!(matches!(
        client
            .commit_workflow_binding(early, OTHER_SESSION, None)
            .await,
        Err(ClientError::PermissionDenied)
    ));
    let mut aged = submitted;
    aged.expires_at_unix_seconds = super::super::Utc::now().timestamp() - 1;
    let mut reconcile = CommitWorkflowBindingRequest {
        preview: Some(aged.clone()),
        confirmed: true,
        reconcile_expired: true,
    };
    assert!(
        matches!(client.commit_workflow_binding(reconcile.clone(), SESSION, None).await, Err(ClientError::FailedPrecondition(reason)) if reason == "invalid_binding_preview")
    );
    // Age the authenticated envelope without sleeping 120s. Only the isolated
    // test DB owner can sign this; caller-supplied unsigned age was rejected.
    let key: Vec<u8> = sqlx::query_scalar(
        "SELECT key_bytes FROM kshift.workflow_binding_signing_key WHERE singleton",
    )
    .fetch_one(&db.pool)
    .await
    .unwrap();
    aged.signature.clear();
    let mut mac = Hmac::<Sha256>::new_from_slice(&key).unwrap();
    mac.update(b"kshift.workflow.binding.preview.v1\0");
    mac.update(session.as_bytes());
    mac.update(&aged.encode_to_vec());
    aged.signature = hex::encode(mac.finalize().into_bytes());
    reconcile.preview = Some(aged);
    let delayed_commit = CommitWorkflowBindingRequest {
        reconcile_expired: false,
        ..reconcile.clone()
    };
    drop_next_dispatch.store(true, Ordering::SeqCst);
    assert!(matches!(
        client
            .commit_workflow_binding(delayed_commit.clone(), SESSION, None)
            .await,
        Err(ClientError::Unavailable(_))
    ));
    let (a, b, late) = tokio::join!(
        client.commit_workflow_binding(reconcile.clone(), SESSION, None),
        client.commit_workflow_binding(reconcile.clone(), SESSION, None),
        client.commit_workflow_binding(delayed_commit.clone(), SESSION, None),
    );
    let outcome = a.unwrap();
    assert_eq!(outcome, b.unwrap());
    assert!(outcome.receipt.is_none());
    let closed = outcome.closed_uncommitted.unwrap();
    assert_eq!(closed.actor_id, actor.to_string());
    assert_eq!(closed.gui_session_id, session.to_string());
    assert_eq!(closed.command_id, command.command_id);
    assert!(
        matches!(late, Err(ClientError::FailedPrecondition(reason)) if matches!(reason.as_str(), "binding_preview_expired" | "binding_command_closed_uncommitted"))
    );
    assert!(
        matches!(client.commit_workflow_binding(delayed_commit, SESSION, None).await, Err(ClientError::FailedPrecondition(reason)) if reason == "binding_command_closed_uncommitted")
    );
    let stored: (i64,i64) = sqlx::query_as("SELECT (SELECT count(*) FROM kshift.workflow_binding_noncommit WHERE command_id=$1),(SELECT count(*) FROM kshift.workflow_binding_receipt WHERE command_id=$1)")
        .bind(Uuid::parse_str(&command.command_id).unwrap()).fetch_one(&db.pool).await.unwrap();
    assert_eq!(stored, (1, 0));
    command.command_id = Uuid::new_v4().to_string();
    let next = client
        .preview_workflow_binding(
            PreviewWorkflowBindingRequest {
                command: Some(command),
            },
            SESSION,
            None,
        )
        .await
        .unwrap()
        .preview;
    assert!(client
        .commit_workflow_binding(
            CommitWorkflowBindingRequest {
                preview: next,
                confirmed: true,
                reconcile_expired: false
            },
            SESSION,
            None
        )
        .await
        .unwrap()
        .receipt
        .is_some());
}

async fn import_fixture(
    db: &TestDatabase,
    owner: Uuid,
    connection: Uuid,
    project: Uuid,
    repo_id: i64,
) -> Uuid {
    let mut repo = super::super::repository_data();
    repo.repository_id = repo_id;
    if repo_id != 42 {
        repo.full_name = "wyz541/Kshift-fixture-other".into();
        repo.source_url = "https://github.com/wyz541/Kshift-fixture-other".into();
    }
    let metadata = serde_json::to_value(&repo).unwrap();
    repository::import_repository(
        &db.pool,
        &kshift_server::auth::load_user(&db.pool, owner)
            .await
            .unwrap(),
        connection,
        &repository::GitHubRepositoryPageData {
            repository_id: repo.repository_id,
            full_name: repo.full_name,
            visibility: repo.visibility,
            default_branch: repo.default_branch,
            archived: repo.archived,
            source_url: repo.source_url,
            external_updated_at: repo.external_updated_at,
            metadata,
        },
        project,
        "Imported fixture project",
        "UTC",
        Uuid::new_v4(),
        Uuid::new_v4(),
        7,
    )
    .await
    .unwrap()
    .binding
    .id
}

async fn swap_owner(db: &TestDatabase, project: Uuid, actor: Uuid) {
    sqlx::query("UPDATE kshift.workflow_principal SET actor_id=$3 WHERE project_id=$1 AND role=$2")
        .bind(project)
        .bind(WorkflowRole::Owner as i32)
        .bind(actor)
        .execute(&db.pool)
        .await
        .unwrap();
}

async fn wait_for_lock(db: &TestDatabase, prefix: &str) {
    tokio::time::timeout(Duration::from_secs(3), async {
        loop {
            let waiting: bool = sqlx::query_scalar("SELECT EXISTS (SELECT FROM pg_stat_activity WHERE datname=current_database() AND wait_event_type='Lock' AND query LIKE $1)")
                .bind(prefix).fetch_one(&db.pool).await.unwrap();
            if waiting { return; }
            tokio::time::sleep(Duration::from_millis(15)).await;
        }
    }).await.unwrap_or_else(|_| panic!("no blocked query matching {prefix}"));
}

async fn run_sync_interleave(
    db: &TestDatabase,
    client: &KshiftClient,
    project: Uuid,
    binding: Uuid,
    sync_first: bool,
) {
    use domain::integration::{GitHubFreshness as Freshness, GitHubObjectKind as Kind};
    use kshift_server::github::model::{GitHubObjectData, GitHubObjectPage};
    let external = if sync_first {
        "D_sync_first"
    } else {
        "D_bind_first"
    };
    let object = seed_discussion(db, binding, external).await;
    let command = WorkflowBindingCommand {
        project_id: project.to_string(),
        binding_id: binding.to_string(),
        object_id: object.to_string(),
        expected_source_version: "v1".into(),
        command_id: Uuid::new_v4().to_string(),
    };
    let preview = client
        .preview_workflow_binding(
            PreviewWorkflowBindingRequest {
                command: Some(command),
            },
            SESSION,
            None,
        )
        .await
        .unwrap()
        .preview;
    let run = repository::begin_sync_run(&db.pool, binding, "incremental", 1, "poll")
        .await
        .unwrap();
    let mut blocker = db.pool.begin().await.unwrap();
    sqlx::query("SELECT id FROM kshift.github_external_object WHERE id=$1 FOR UPDATE")
        .bind(object)
        .execute(&mut *blocker)
        .await
        .unwrap();
    let page = GitHubObjectPage {
        objects: vec![GitHubObjectData {
            kind: Kind::Discussion,
            external_object_id: external.into(),
            parent_external_object_id: None,
            source_version: "v2".into(),
            title: Some("synced title".into()),
            workflow_state: None,
            author_login: None,
            source_url: "https://github.com/wyz541/Kshift/discussions/2".into(),
            external_updated_at: None,
            metadata: serde_json::json!({"number":2}),
            is_truncated: false,
        }],
        exhausted: true,
        ..Default::default()
    };
    let commit = client.commit_workflow_binding(
        CommitWorkflowBindingRequest {
            preview,
            confirmed: true,
            reconcile_expired: false,
        },
        SESSION,
        None,
    );
    let sync = repository::apply_page(
        &db.pool,
        repository::ApplyPage {
            binding_id: binding,
            run_id: run,
            stream_kind: Kind::Discussion,
            scope_key: "repo",
            query_fingerprint: "test-sync",
            scan_generation: 1,
            page: &page,
            freshness: Freshness::Fresh,
            retention_days: 7,
        },
    );
    // Pause the first real operation on the Discussion, after it already
    // holds the state lock. Verify the second operation waits on the state,
    // not on any binding or object row. Exercise both arrival orders.
    let (first_wait, second_wait) = if sync_first {
        (
            "%WITH input AS (%INSERT INTO kshift.github_external_object%",
            "SELECT binding_id FROM kshift.github_sync_state%FOR SHARE",
        )
    } else {
        (
            "SELECT id FROM kshift.github_external_object WHERE id=$1 AND binding_id=%FOR SHARE",
            "SELECT binding_id FROM kshift.github_sync_state%FOR UPDATE",
        )
    };
    let release = async {
        wait_for_lock(db, second_wait).await;
        blocker.commit().await.unwrap();
    };
    let (result, applied, ()) = tokio::join!(
        async {
            if sync_first {
                wait_for_lock(db, first_wait).await;
            }
            commit.await
        },
        async {
            if !sync_first {
                wait_for_lock(db, first_wait).await;
            }
            sync.await
        },
        release,
    );
    assert!(applied.unwrap().objects_changed > 0);
    if sync_first {
        assert!(
            matches!(result, Err(ClientError::FailedPrecondition(reason)) if reason == "discussion_source_version_changed")
        );
    } else {
        let receipt = result.unwrap().receipt.unwrap();
        assert_eq!(receipt.discussion.unwrap().source_version, "v1");
    }
    assert_eq!(
        repository::load_object(&db.pool, project, object)
            .await
            .unwrap()
            .source_version,
        "v2"
    );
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
