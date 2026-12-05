use super::*;
use ring::{
    rand::SystemRandom,
    signature::{EcdsaKeyPair, KeyPair, ECDSA_P256_SHA256_ASN1_SIGNING},
};
use std::sync::atomic::AtomicBool;

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn s3_is_opt_in_signed_serial_and_fail_closed() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let mut h = Harness::new(&db).await;
    let start = h.command(WorkflowAction::Start);
    let draft = DraftWorkflowTransitionRequest {
        selector: start.selector.clone(),
        transition: start.transition.clone(),
    };
    let project = Uuid::parse_str(&h.selector.project_id).unwrap();
    let workflow = Uuid::parse_str(&h.selector.workflow_id).unwrap();
    let cred = Uuid::new_v4();
    let random = SystemRandom::new();
    // Test-only software key provisioned directly by the database fixture. This does
    // not stand in for the production Secure Enclave or human confirmation.
    let pkcs8 = EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_ASN1_SIGNING, &random).unwrap();
    let pair =
        EcdsaKeyPair::from_pkcs8(&ECDSA_P256_SHA256_ASN1_SIGNING, pkcs8.as_ref(), &random).unwrap();
    let preview = PreviewS3WorkflowTransitionRequest {
        selector: start.selector.clone(),
        transition: start.transition.clone(),
        session: Some(WorkflowS3Session {
            credential_id: cred.to_string(),
            session_id: Uuid::new_v4().to_string(),
        }),
    };
    assert_eq!(
        h.api
            .draft_workflow_transition(request(draft.clone(), OWNER))
            .await
            .unwrap_err()
            .code(),
        Code::FailedPrecondition
    );
    h.api = h.api.clone().with_s3_tls();
    assert_eq!(
        h.api
            .draft_workflow_transition(request(draft.clone(), OWNER))
            .await
            .unwrap_err()
            .message(),
        "s3_inactive"
    );
    sqlx::query("INSERT INTO kshift.workflow_s3_policy(project_id,active,acceptance_ref) VALUES ($1,true,'automation only')").bind(project).execute(&db.pool).await.unwrap();
    assert_eq!(
        h.api
            .preview_s3_workflow_transition(request(preview.clone(), OWNER))
            .await
            .unwrap_err()
            .code(),
        Code::PermissionDenied
    );
    sqlx::query("INSERT INTO kshift.workflow_s3_credential(id,project_id,actor_id,public_key,enrollment_ref) VALUES ($1,$2,$3,$4,'software fixture')").bind(cred).bind(project).bind(h.owner).bind(pair.public_key().as_ref()).execute(&db.pool).await.unwrap();
    let denied = h.execute(start.clone(), OWNER).await;
    assert_eq!(
        denied.decision.unwrap().reasons,
        ["s3_confirmation_required"]
    );
    // An independent read-scoped identity can draft, but not approve or submit.
    sqlx::query("UPDATE kshift.project_member SET role='viewer' WHERE project_id=$1 AND user_id=(SELECT actor_id FROM kshift.workflow_principal WHERE project_id=$1 AND role=$2)")
        .bind(project).bind(WorkflowRole::System as i32).execute(&db.pool).await.unwrap();
    assert!(
        h.api
            .draft_workflow_transition(request(draft.clone(), AUTOMATION))
            .await
            .unwrap()
            .into_inner()
            .decision
            .unwrap()
            .allowed
    );
    assert_eq!(
        h.api
            .preview_s3_workflow_transition(request(preview.clone(), AUTOMATION))
            .await
            .unwrap_err()
            .code(),
        Code::PermissionDenied
    );
    for action in [
        WorkflowAction::Complete,
        WorkflowAction::Submit,
        WorkflowAction::Rollback,
    ] {
        let mut illegal = draft.clone();
        illegal.transition.as_mut().unwrap().action = action.into();
        assert!(
            !h.api
                .draft_workflow_transition(request(illegal, OWNER))
                .await
                .unwrap()
                .into_inner()
                .decision
                .unwrap()
                .allowed
        );
    }
    let mut stale = draft.clone();
    stale.transition.as_mut().unwrap().expected_revision = 1;
    assert!(h
        .api
        .draft_workflow_transition(request(stale, OWNER))
        .await
        .unwrap()
        .into_inner()
        .decision
        .unwrap()
        .reasons
        .contains(&"revision_conflict".into()));
    assert!(
        h.api
            .draft_workflow_transition(request(draft.clone(), OWNER))
            .await
            .unwrap()
            .into_inner()
            .decision
            .unwrap()
            .allowed
    );
    let counts = || async {
        sqlx::query_as::<_,(i64,i64,i64)>("SELECT (SELECT count(*) FROM kshift.workflow_event WHERE workflow_id=$1),(SELECT count(*) FROM kshift.workflow_writeback w JOIN kshift.workflow_event e ON e.event_id=w.event_id WHERE e.workflow_id=$1),(SELECT count(*) FROM kshift.workflow_s3_challenge WHERE workflow_id=$1 AND event_id IS NOT NULL)").bind(workflow).fetch_one(&db.pool).await.unwrap()
    };
    assert_eq!(counts().await, (0, 0, 0));
    let api = &h.api;
    let review = |p: PreviewS3WorkflowTransitionRequest| async move {
        let viewed = api
            .preview_s3_workflow_transition(request(p.clone(), OWNER))
            .await
            .unwrap()
            .into_inner();
        assert!(viewed.impact.unwrap().decision.unwrap().allowed);
        IssueWorkflowTransitionChallengeRequest {
            preview: Some(p),
            impact_sha256: viewed.impact_sha256,
            confirmation_ticket: viewed.confirmation_ticket,
            signature_der: viewed.signing_message,
        }
    };
    let approve = |mut q: IssueWorkflowTransitionChallengeRequest| {
        q.signature_der = pair
            .sign(&random, &q.signature_der)
            .unwrap()
            .as_ref()
            .to_vec();
        q
    };
    let issue = |q| api.issue_workflow_transition_challenge(request(q, OWNER));
    let pending_count = || async {
        sqlx::query_scalar::<_,i64>("SELECT count(*) FROM kshift.workflow_s3_challenge WHERE credential_id=$1 AND event_id IS NULL")
            .bind(cred).fetch_one(&db.pool).await.unwrap()
    };
    let issue_valid = |q: IssueWorkflowTransitionChallengeRequest| async move {
        let ch = issue(q.clone()).await.unwrap().into_inner();
        CommitS3WorkflowTransitionRequest {
            preview: q.preview,
            challenge_id: ch.challenge_id,
            signature_der: q.signature_der,
            recover_only: false,
            confirmation_ticket: q.confirmation_ticket,
            impact_sha256: q.impact_sha256,
        }
    };
    let q = review(preview.clone()).await;
    assert_eq!(pending_count().await, 0);
    let untrusted = futures_util::future::join_all((0..16).map(|_| {
        let mut q = q.clone();
        q.signature_der.clear();
        issue(q)
    }))
    .await;
    for attempt in untrusted {
        assert_eq!(attempt.unwrap_err().code(), Code::PermissionDenied);
    }
    assert_eq!(pending_count().await, 0);
    let signed = approve(q);
    let mut cross_session = signed.clone();
    cross_session
        .preview
        .as_mut()
        .unwrap()
        .session
        .as_mut()
        .unwrap()
        .session_id = Uuid::new_v4().to_string();
    assert_eq!(
        issue(cross_session).await.unwrap_err().code(),
        Code::PermissionDenied
    );
    let mut forged = signed.clone();
    forged.confirmation_ticket[63] ^= 1;
    assert_eq!(
        issue(forged).await.unwrap_err().code(),
        Code::PermissionDenied
    );
    let (one, two) = tokio::join!(issue_valid(signed.clone()), issue_valid(signed));
    assert_eq!(one, two);
    assert_eq!(pending_count().await, 1);
    let submit = one;
    let send = |x, token| h.api.commit_s3_workflow_transition(request(x, token));
    assert_eq!(
        send(submit.clone(), UNASSIGNED).await.unwrap_err().code(),
        Code::PermissionDenied
    );
    let mut changed = submit.clone();
    changed
        .preview
        .as_mut()
        .unwrap()
        .session
        .as_mut()
        .unwrap()
        .session_id = Uuid::new_v4().to_string();
    assert_eq!(
        send(changed, OWNER).await.unwrap_err().code(),
        Code::PermissionDenied
    );
    let mut changed = submit.clone();
    changed
        .preview
        .as_mut()
        .unwrap()
        .transition
        .as_mut()
        .unwrap()
        .reason = Some("tampered".into());
    assert_eq!(
        send(changed, OWNER).await.unwrap_err().code(),
        Code::PermissionDenied
    );
    let mut changed = submit.clone();
    changed.signature_der.fill(0);
    assert_eq!(
        send(changed, OWNER).await.unwrap_err().code(),
        Code::PermissionDenied
    );
    let mut recovery = submit.clone();
    recovery.recover_only = true;
    assert_eq!(
        send(recovery, OWNER).await.unwrap_err().code(),
        Code::NotFound
    );
    sqlx::query("UPDATE kshift.github_external_object SET source_version='source-v2' WHERE id=$1")
        .bind(h.discussion_id)
        .execute(&db.pool)
        .await
        .unwrap();
    assert_eq!(
        send(submit.clone(), OWNER).await.unwrap_err().message(),
        "s3_impact_changed"
    );
    let submit = issue_valid(approve(review(preview.clone()).await)).await;
    sqlx::query(
        "UPDATE kshift.workflow_s3_challenge SET expires_at=now()-interval '1 second' WHERE id=$1",
    )
    .bind(Uuid::parse_str(&submit.challenge_id).unwrap())
    .execute(&db.pool)
    .await
    .unwrap();
    assert_eq!(
        send(submit, OWNER).await.unwrap_err().message(),
        "s3_confirmation_expired_or_inactive"
    );
    let submit = issue_valid(approve(review(preview.clone()).await)).await;
    let epoch: i64 = sqlx::query_scalar(
        "UPDATE kshift.workflow_s3_policy SET active=false WHERE project_id=$1 RETURNING epoch",
    )
    .bind(project)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(epoch, 2);
    assert_eq!(
        send(submit.clone(), OWNER).await.unwrap_err().message(),
        "s3_confirmation_expired_or_inactive"
    );
    let old_submit = submit;
    assert_eq!(
        h.execute(start.clone(), OWNER)
            .await
            .decision
            .unwrap()
            .reasons,
        ["s3_confirmation_required"]
    );
    let epoch: i64 = sqlx::query_scalar(
        "UPDATE kshift.workflow_s3_policy SET active=true,epoch=1 WHERE project_id=$1 RETURNING epoch",
    )
    .bind(project)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(epoch, 3);
    assert_eq!(counts().await, (0, 0, 0));
    let fixtures = std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/tls");
    let cert = std::fs::read(fixtures.join("server.pem")).unwrap();
    let tls_key = std::fs::read(fixtures.join("server-key.pem")).unwrap();
    let ca = std::fs::read(fixtures.join("ca.pem")).unwrap();
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let endpoint = format!("https://{}", listener.local_addr().unwrap());
    let stop = CancellationToken::new();
    let lost = Arc::new(AtomicBool::new(false));
    let undelivered = Arc::new(AtomicBool::new(false));
    let server = tokio::spawn(
        tonic::transport::Server::builder()
            .tls_config(
                tonic::transport::ServerTlsConfig::new()
                    .identity(tonic::transport::Identity::from_pem(cert, tls_key)),
            )
            .unwrap()
            .add_service(workflow_service_server::WorkflowServiceServer::new(
                super::repo_binding::LostAck {
                    api: h.api.clone(),
                    lose_next_ack: lost.clone(),
                    drop_next_dispatch: undelivered.clone(),
                },
            ))
            .serve_with_incoming_shutdown(
                tokio_stream::wrappers::TcpListenerStream::new(listener),
                stop.clone().cancelled_owned(),
            ),
    );
    let tcp = kshift_client::KshiftClient::new(
        kshift_client::ClientConfig::new(
            &endpoint,
            ca.clone(),
            Some("localhost".into()),
            Duration::from_secs(5),
            contract::MAX_UNARY_RESPONSE_BYTES,
        )
        .unwrap(),
    )
    .unwrap();
    tcp.set_token(kshift_client::AuthToken::new(OWNER.to_owned()).unwrap())
        .await;
    let stale = tcp
        .commit_s3_workflow_transition(old_submit, None)
        .await
        .unwrap_err();
    assert!(
        matches!(stale,kshift_client::ClientError::FailedPrecondition(ref message) if message == "s3_confirmation_expired_or_inactive")
    );
    let submit = issue_valid(approve(review(preview.clone()).await)).await;
    let mut parallel_preview = preview.clone();
    parallel_preview.transition.as_mut().unwrap().command_id = Uuid::new_v4().to_string();
    let stale_submit = issue_valid(approve(review(parallel_preview).await)).await;
    assert_eq!(pending_count().await, 2); // prior epoch/expired rows were removed
    let mut absent_preview = preview.clone();
    absent_preview.transition.as_mut().unwrap().command_id = Uuid::new_v4().to_string();
    let absent = issue_valid(approve(review(absent_preview).await)).await;
    undelivered.store(true, Ordering::SeqCst);
    assert!(matches!(
        tcp.commit_s3_workflow_transition(absent.clone(), None)
            .await,
        Err(kshift_client::ClientError::Unavailable(_))
    ));
    let mut reconcile = absent.clone();
    reconcile.recover_only = true;
    let pending = tcp
        .commit_s3_workflow_transition(reconcile.clone(), None)
        .await
        .unwrap_err();
    assert!(
        matches!(pending, kshift_client::ClientError::FailedPrecondition(ref message)
        if message == "s3_receipt_not_found"),
        "{pending:?}"
    );
    assert_eq!(counts().await, (0, 0, 0));
    sqlx::query(
        "UPDATE kshift.workflow_s3_challenge SET expires_at=now()-interval '1 second' WHERE id=$1",
    )
    .bind(Uuid::parse_str(&absent.challenge_id).unwrap())
    .execute(&db.pool)
    .await
    .unwrap();
    assert_eq!(
        tcp.commit_s3_workflow_transition(reconcile, None)
            .await
            .unwrap()
            .decision
            .unwrap()
            .reasons,
        ["s3_not_committed_expired"]
    );
    assert_eq!(counts().await, (0, 0, 0));
    lost.store(true, Ordering::SeqCst);
    assert!(matches!(
        tcp.commit_s3_workflow_transition(submit.clone(), None)
            .await,
        Err(kshift_client::ClientError::Unavailable(_))
    ));
    assert_eq!(counts().await, (1, 1, 1));
    let mut exact = submit.clone();
    exact.recover_only = true;
    let recovered = tcp
        .commit_s3_workflow_transition(exact, None)
        .await
        .unwrap();
    let (a, b) = tokio::join!(
        tcp.commit_s3_workflow_transition(submit.clone(), None),
        tcp.commit_s3_workflow_transition(submit.clone(), None)
    );
    let committed = a.unwrap();
    assert_eq!(committed, b.unwrap());
    assert_eq!(committed, recovered);
    let stale = send(stale_submit, OWNER).await.unwrap().into_inner();
    assert!(stale.record.is_none());
    assert!(stale
        .decision
        .unwrap()
        .reasons
        .contains(&"revision_conflict".into()));
    assert_eq!(counts().await, (1, 1, 1));
    assert_eq!(
        h.api
            .execute_workflow_transition(request(start, OWNER))
            .await
            .unwrap_err()
            .code(),
        Code::PermissionDenied
    );
    let mut recovery = submit.clone();
    recovery.recover_only = true;
    assert_eq!(
        send(recovery.clone(), OWNER)
            .await
            .unwrap()
            .into_inner()
            .record,
        committed.record
    );
    let ffi_request = serde_json::to_vec(&recovery).unwrap();
    let ffi = tokio::task::spawn_blocking(move || {
        use kshift_ffi::{KshiftBuffer, KshiftSlice};
        use std::{ffi::c_void, ptr};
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
        assert_eq!(
            unsafe {
                kshift_ffi::kshift_client_commit_s3_workflow_transition(
                    handle,
                    slice(&ffi_request),
                    5000,
                    ptr::null_mut(),
                    &mut output,
                )
            } as i32,
            0
        );
        let result: CommitS3WorkflowTransitionResponse =
            serde_json::from_slice(unsafe { std::slice::from_raw_parts(output.data, output.len) })
                .unwrap();
        assert_eq!(
            unsafe { kshift_ffi::kshift_buffer_free(&mut output) } as i32,
            0
        );
        assert_eq!(kshift_ffi::kshift_client_destroy(handle) as i32, 0);
        result
    })
    .await
    .unwrap();
    assert_eq!(ffi, committed);
    let event_id = committed.record.as_ref().unwrap().event_id.clone();
    assert!(dispatch_once(&db.pool, &h.app, FRESHNESS).await.unwrap());
    h.source.execute_outcomes.lock().unwrap().push_back(unknown(
        GitHubOperationErrorClass::Ambiguous,
        "run only once",
    ));
    assert!(h.worker.run_once().await.unwrap());
    assert_eq!(
        h.get(Some(event_id))
            .await
            .writeback_delivery
            .unwrap()
            .operation_state(),
        GitHubOperationState::Unknown
    );
    assert_eq!(
        tcp.commit_s3_workflow_transition(recovery.clone(), None)
            .await
            .unwrap()
            .record,
        committed.record
    );
    assert!(!h.worker.run_once().await.unwrap());
    assert_eq!(h.source.execute_count.load(Ordering::SeqCst), 1);
    assert_eq!(counts().await, (1, 1, 1));
    stop.cancel();
    server.await.unwrap().unwrap();
    sqlx::query(
        "UPDATE kshift.workflow_s3_credential SET revoked_at=clock_timestamp() WHERE id=$1",
    )
    .bind(cred)
    .execute(&db.pool)
    .await
    .unwrap();
    assert_eq!(pending_count().await, 0); // revocation prunes outstanding, preserves receipt
    assert_eq!(counts().await, (1, 1, 1));
    assert_eq!(
        send(recovery, OWNER).await.unwrap_err().code(),
        Code::PermissionDenied
    );
    assert_eq!(
        sqlx::query("DELETE FROM kshift.workflow_s3_policy WHERE project_id=$1")
            .bind(project)
            .execute(&db.pool)
            .await
            .unwrap_err()
            .as_database_error()
            .unwrap()
            .message(),
        "S3 policy is sticky; suspend instead of deleting"
    );
    db.cleanup().await;
}
