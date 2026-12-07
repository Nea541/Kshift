//! Exercise the real MCP binary and shared client against only a local WorkflowService.

use std::{process::Stdio, sync::Arc, sync::Mutex, time::Duration};

use contract::{v1::workflow_service_server::WorkflowService, v1::*, workflow};
use serde_json::{json, Value};
use tokio::{
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader, Lines},
    net::TcpListener,
    process::{ChildStdout, Command},
};
use tokio_stream::wrappers::TcpListenerStream;
use tonic::{
    transport::{Identity, Server, ServerTlsConfig},
    Request, Response, Status,
};

const PROJECT: &str = "11111111-1111-4111-8111-111111111111";
const WORKFLOW: &str = "22222222-2222-4222-8222-222222222222";
const EVENT: &str = "33333333-3333-4333-8333-333333333333";
const OPERATION: &str = "44444444-4444-4444-8444-444444444444";
const CLIENT: &str = "55555555-5555-4555-8555-555555555555";
const COMMAND: &str = "66666666-6666-4666-8666-666666666666";
const DENIED_PROJECT: &str = "77777777-7777-4777-8777-777777777777";
const TOKEN: &str = "workflow-fixture-token";
const TLS: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../fixtures/tls/ca.pem");

type Rpc<T> = Result<Response<T>, Status>;

#[derive(Default)]
struct Calls {
    reads: Vec<&'static str>,
    previews: Vec<PreviewWorkflowTransitionRequest>,
    writes: Vec<&'static str>,
}

#[derive(Default)]
struct Fixture(Arc<Mutex<Calls>>);

fn selector() -> WorkflowSelector {
    WorkflowSelector {
        project_id: PROJECT.into(),
        workflow_id: WORKFLOW.into(),
    }
}

fn attempt(stage: WorkflowStage, attempt: u64) -> WorkflowAttemptRef {
    WorkflowAttemptRef {
        stage: stage.into(),
        attempt,
    }
}

fn gate() -> WorkflowGateResult {
    WorkflowGateResult {
        gate_key: "provider_fact".into(),
        attempt: Some(attempt(WorkflowStage::Merge, 12)),
        verdict: WorkflowGateVerdict::Stale.into(),
        evidence: vec![WorkflowEvidenceRef {
            kind: WorkflowEvidenceKind::ProviderFact.into(),
            evidence_id: "fixture:provider-evidence".into(),
            source_version: Some("fixture-sha".into()),
        }],
        explanation: Some("provider observation is stale".into()),
        ..Default::default()
    }
}

fn check_request<T>(request: &Request<T>) {
    assert_eq!(
        request
            .metadata()
            .get("authorization")
            .unwrap()
            .to_str()
            .unwrap(),
        format!("Bearer {TOKEN}")
    );
    assert!(request.metadata().contains_key("grpc-timeout"));
}

#[tonic::async_trait]
impl WorkflowService for Fixture {
    async fn draft_workflow_transition(
        &self,
        request: Request<DraftWorkflowTransitionRequest>,
    ) -> Rpc<DraftWorkflowTransitionResponse> {
        check_request(&request);
        let command = request.into_inner();
        assert_eq!(command.selector, Some(selector()));
        let transition = command.transition.unwrap();
        assert_eq!(transition.action(), WorkflowAction::Start);
        let fixture: Value = serde_json::from_str(include_str!(
            "../../../capabilities/fixtures/workflow.transition.draft.mcp.output.json"
        ))
        .unwrap();
        Ok(Response::new(DraftWorkflowTransitionResponse {
            decision: Some(serde_json::from_value(fixture["decision"].clone()).unwrap()),
        }))
    }

    async fn preview_s3_workflow_transition(
        &self,
        _: Request<PreviewS3WorkflowTransitionRequest>,
    ) -> Result<Response<PreviewS3WorkflowTransitionResponse>, Status> {
        panic!("GUI-only S3 RPC must not be called by MCP")
    }

    async fn issue_workflow_transition_challenge(
        &self,
        _: Request<IssueWorkflowTransitionChallengeRequest>,
    ) -> Result<Response<IssueWorkflowTransitionChallengeResponse>, Status> {
        panic!("GUI-only S3 RPC must not be called by MCP")
    }

    async fn commit_s3_workflow_transition(
        &self,
        _: Request<CommitS3WorkflowTransitionRequest>,
    ) -> Result<Response<CommitS3WorkflowTransitionResponse>, Status> {
        panic!("GUI-only S3 RPC must not be called by MCP")
    }

    async fn list_workflow_binding_sources(
        &self,
        _: Request<ListWorkflowBindingSourcesRequest>,
    ) -> Rpc<ListWorkflowBindingSourcesResponse> {
        panic!("macOS-only RPC must not be called by MCP")
    }
    async fn preview_workflow_binding(
        &self,
        _: Request<PreviewWorkflowBindingRequest>,
    ) -> Rpc<PreviewWorkflowBindingResponse> {
        panic!("macOS-only RPC must not be called by MCP")
    }
    async fn commit_workflow_binding(
        &self,
        _: Request<CommitWorkflowBindingRequest>,
    ) -> Rpc<CommitWorkflowBindingResponse> {
        panic!("macOS-only RPC must not be called by MCP")
    }
    async fn get_workflow_template(
        &self,
        request: Request<GetWorkflowTemplateRequest>,
    ) -> Rpc<GetWorkflowTemplateResponse> {
        check_request(&request);
        self.0.lock().unwrap().reads.push("template");
        Ok(Response::new(GetWorkflowTemplateResponse {
            template: Some(workflow::delivery_template().clone()),
            pin: Some(workflow::delivery_template_pin().clone()),
        }))
    }

    async fn get_workflow(&self, request: Request<GetWorkflowRequest>) -> Rpc<GetWorkflowResponse> {
        check_request(&request);
        self.0.lock().unwrap().reads.push("instance");
        let input = request.into_inner();
        assert_eq!(input.selector, Some(selector()));
        let writeback_delivery = match input.writeback_event_id.as_deref() {
            Some(EVENT) => Some(WorkflowWritebackDelivery {
                event_id: EVENT.into(),
                operation_id: Some(OPERATION.into()),
                operation_state: GitHubOperationState::Unknown.into(),
                handoff_error: None,
            }),
            Some(_) => return Err(Status::not_found("workflow event not found")),
            None => None,
        };
        let state = WorkflowState {
            workflow_id: WORKFLOW.into(),
            discussion: Some(WorkflowDiscussionRef {
                binding_id: PROJECT.into(),
                external_object_id: "fixture-discussion".into(),
            }),
            revision: 17,
            active_attempts: (1..=5)
                .map(|stage| WorkflowNodeAttempt {
                    attempt: Some(WorkflowAttemptRef {
                        stage,
                        attempt: (stage as u64) * 2,
                    }),
                    status: WorkflowNodeStatus::Completed.into(),
                    intake_revision: (stage > 1).then_some(2),
                    baseline_version: (stage >= 3).then_some(3),
                    ..Default::default()
                })
                .chain([WorkflowNodeAttempt {
                    attempt: Some(attempt(WorkflowStage::Merge, 12)),
                    status: WorkflowNodeStatus::PendingVerification.into(),
                    intake_revision: Some(2),
                    baseline_version: Some(3),
                    ..Default::default()
                }])
                .collect(),
            ..Default::default()
        };
        Ok(Response::new(GetWorkflowResponse {
            repository_binding_status: WorkflowRepositoryBindingStatus::GuiBound as i32,
            state: Some(state),
            locked_stages: (i32::from(WorkflowStage::Build)..=i32::from(WorkflowStage::Archive))
                .collect(),
            inherited_platforms: Some(WorkflowInheritedPlatforms {
                intake_revision: 2,
                platform_keys: vec!["macos".into(), "windows".into()],
            }),
            writeback_delivery,
            active_sources: Vec::new(),
            recent_history: Vec::new(),
        }))
    }

    async fn explain_workflow_gates(
        &self,
        request: Request<ExplainWorkflowGatesRequest>,
    ) -> Rpc<ExplainWorkflowGatesResponse> {
        check_request(&request);
        self.0.lock().unwrap().reads.push("gates");
        let input = request.into_inner().selector.unwrap();
        if input.project_id == DENIED_PROJECT {
            return Err(Status::permission_denied("not a project member"));
        }
        assert_eq!(input, selector());
        Ok(Response::new(ExplainWorkflowGatesResponse {
            revision: 17,
            gates: vec![gate()],
            requirements: Vec::new(),
        }))
    }

    async fn preview_workflow_transition(
        &self,
        request: Request<PreviewWorkflowTransitionRequest>,
    ) -> Rpc<PreviewWorkflowTransitionResponse> {
        check_request(&request);
        let input = request.into_inner();
        self.0.lock().unwrap().previews.push(input.clone());
        assert_eq!(input.selector, Some(selector()));
        let request = input.transition.unwrap();
        // Fixed replies exercise transport/projection only, not server gate evaluation.
        let mut decision = WorkflowTransitionDecision {
            current_revision: 17,
            ..Default::default()
        };
        match (request.expected_revision, request.action()) {
            (17, WorkflowAction::Rollback) => {
                decision.allowed = true;
                decision.edge = Some(WorkflowTransitionDefinition {
                    from: WorkflowNodeStatus::PendingVerification.into(),
                    action: WorkflowAction::Rollback.into(),
                    to: WorkflowNodeStatus::NotStarted.into(),
                    guards: vec![WorkflowGuard::ReasonRecorded.into()],
                    allowed_roles: vec![WorkflowRole::Owner.into()],
                    side_effects: vec![
                        WorkflowSideEffect::DiscussionWriteback.into(),
                        WorkflowSideEffect::UnfreezeBaselineIfApplicable.into(),
                    ],
                });
                decision.destination = Some(attempt(WorkflowStage::RequirementsReview, 19));
                decision.rollback = Some(WorkflowRollbackImpact {
                    target_previous_attempt: Some(attempt(WorkflowStage::RequirementsReview, 4)),
                    invalidated_downstream: (3..=6)
                        .map(|stage| WorkflowAttemptRef {
                            stage,
                            attempt: (stage as u64) * 2,
                        })
                        .collect(),
                    unfreeze_baseline: true,
                    previous_locked_baseline_version: Some(3),
                    unlock_intake_metadata: false,
                });
            }
            (17, WorkflowAction::Complete) => {
                decision.reasons = vec!["role_denied".into()];
                decision.edge = Some(WorkflowTransitionDefinition {
                    action: WorkflowAction::Complete.into(),
                    guards: vec![WorkflowGuard::HumanApproval.into()],
                    ..Default::default()
                });
                decision.gates = vec![gate()];
            }
            (16, WorkflowAction::Complete) => decision.reasons = vec!["revision_conflict".into()],
            (17, WorkflowAction::Start) => decision.reasons = vec!["illegal_transition".into()],
            _ => panic!("unexpected request fixture"),
        }
        Ok(Response::new(PreviewWorkflowTransitionResponse {
            decision: Some(decision),
        }))
    }

    async fn execute_workflow_transition(
        &self,
        _: Request<ExecuteWorkflowTransitionRequest>,
    ) -> Rpc<ExecuteWorkflowTransitionResponse> {
        self.0.lock().unwrap().writes.push("execute");
        Err(Status::permission_denied("MCP must not call execute"))
    }

    async fn create_workflow(
        &self,
        _: Request<CreateWorkflowRequest>,
    ) -> Rpc<CreateWorkflowResponse> {
        self.0.lock().unwrap().writes.push("create");
        Err(Status::permission_denied("MCP must not call create"))
    }

    async fn record_workflow_evidence(
        &self,
        _: Request<RecordWorkflowEvidenceRequest>,
    ) -> Rpc<RecordWorkflowEvidenceResponse> {
        self.0.lock().unwrap().writes.push("record");
        Err(Status::permission_denied("MCP must not call record"))
    }
}

async fn response(
    stdin: &mut tokio::process::ChildStdin,
    stdout: &mut Lines<BufReader<ChildStdout>>,
    name: &str,
    arguments: Value,
) -> Value {
    let request = json!({"jsonrpc":"2.0", "id":1, "method":"tools/call", "params":{
        "name":name, "arguments":arguments,
    }});
    stdin
        .write_all(format!("{request}\n").as_bytes())
        .await
        .unwrap();
    let line = tokio::time::timeout(Duration::from_secs(12), stdout.next_line())
        .await
        .expect("MCP response timeout")
        .unwrap()
        .expect("MCP stdout closed");
    let output: Value =
        serde_json::from_str(&line).expect("MCP stdout should contain only JSON-RPC");
    assert_eq!(output["id"], 1);
    assert_eq!(output["jsonrpc"], "2.0");
    assert!(output["result"]["isError"].is_boolean(), "{output}");
    output["result"]["structuredContent"].clone()
}

fn rollback_args() -> Value {
    json!({"selector": selector(), "transition": {
        "client_id": CLIENT,"command_id": COMMAND,"expected_revision":17,
        "source": {"stage":6,"attempt":12},"action":7,"rollback_target":2,
        "reason":"fixture rollback rationale"
    }})
}

#[tokio::test]
async fn stdio_workflow_reads_and_preview_use_typed_tls_without_any_writes() {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap();
    let fixture = Fixture::default();
    let calls = fixture.0.clone();
    let identity = Identity::from_pem(
        include_bytes!("../../../fixtures/tls/server.pem"),
        include_bytes!("../../../fixtures/tls/server-key.pem"),
    );
    let (shutdown_tx, shutdown_rx) = tokio::sync::oneshot::channel();
    let server = tokio::spawn(async move {
        Server::builder()
            .tls_config(ServerTlsConfig::new().identity(identity))
            .unwrap()
            .add_service(workflow_service_server::WorkflowServiceServer::new(fixture))
            .serve_with_incoming_shutdown(TcpListenerStream::new(listener), async {
                let _ = shutdown_rx.await;
            })
            .await
            .expect("fixture server")
    });
    let mut child = Command::new(env!("CARGO_BIN_EXE_kshift-mcp"))
        .env("KSHIFT_ENDPOINT", format!("https://{address}"))
        .env("KSHIFT_CA_PATH", TLS)
        .env("KSHIFT_TLS_DOMAIN", "localhost")
        .env("KSHIFT_TOKEN", TOKEN)
        .env("KSHIFT_MCP_DEADLINE_SECS", "5")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .kill_on_drop(true)
        .spawn()
        .unwrap();
    let mut stdin = child.stdin.take().unwrap();
    let mut stdout = BufReader::new(child.stdout.take().unwrap()).lines();

    let template = response(&mut stdin, &mut stdout, "get_workflow_template", json!({})).await;
    assert_eq!(template["pin"], json!(workflow::delivery_template_pin()));
    assert_eq!(template["template"], json!(workflow::delivery_template()));

    let get = response(
        &mut stdin,
        &mut stdout,
        "get_workflow",
        json!({"selector":selector(), "writeback_event_id":EVENT}),
    )
    .await;
    assert_eq!(
        get,
        serde_json::from_str::<Value>(include_str!(
            "../../../capabilities/fixtures/workflow.instance.get.mcp.output.json"
        ))
        .unwrap()
    );
    let not_found = response(
        &mut stdin,
        &mut stdout,
        "get_workflow",
        json!({"selector":selector(), "writeback_event_id":COMMAND}),
    )
    .await;
    assert_eq!(not_found["error"]["code"], "not_found");
    let no_event = response(
        &mut stdin,
        &mut stdout,
        "get_workflow",
        json!({"selector":selector()}),
    )
    .await;
    assert!(no_event["writeback_delivery"].is_null());

    let gates = response(
        &mut stdin,
        &mut stdout,
        "explain_workflow_gates",
        json!({"selector":selector()}),
    )
    .await;
    assert_eq!(gates["revision"], 17);
    assert_eq!(gates["gates"], json!([gate()]));
    let denied = response(
        &mut stdin,
        &mut stdout,
        "explain_workflow_gates",
        json!({"selector":{"workflow_id":WORKFLOW,"project_id":DENIED_PROJECT}}),
    )
    .await;
    assert_eq!(denied["error"]["code"], "permission_denied");

    let draft: Value = serde_json::from_str(include_str!(
        "../../../capabilities/fixtures/workflow.transition.draft.mcp.input.json"
    ))
    .unwrap();
    assert_eq!(
        response(
            &mut stdin,
            &mut stdout,
            "draft_workflow_transition",
            draft.clone()
        )
        .await,
        serde_json::from_str::<Value>(include_str!(
            "../../../capabilities/fixtures/workflow.transition.draft.mcp.output.json"
        ))
        .unwrap()
    );
    let mut invalid = draft;
    invalid["confirmed"] = json!(true);
    assert_eq!(
        response(
            &mut stdin,
            &mut stdout,
            "draft_workflow_transition",
            invalid
        )
        .await["error"]["code"],
        "invalid_argument"
    );
    let valid = rollback_args();
    let preview = response(
        &mut stdin,
        &mut stdout,
        "preview_workflow_transition",
        valid.clone(),
    )
    .await;
    assert_eq!(
        preview,
        serde_json::from_str::<Value>(include_str!(
            "../../../capabilities/fixtures/workflow.transition.preview.mcp.output.json"
        ))
        .unwrap()
    );
    let repeated = response(
        &mut stdin,
        &mut stdout,
        "preview_workflow_transition",
        valid.clone(),
    )
    .await;
    assert_eq!(repeated, preview);

    let mut candidate = valid.clone();
    candidate["transition"]["action"] = json!(3);
    candidate["transition"]
        .as_object_mut()
        .unwrap()
        .remove("rollback_target");
    let denied = response(
        &mut stdin,
        &mut stdout,
        "preview_workflow_transition",
        candidate.clone(),
    )
    .await;
    assert_eq!(denied["decision"]["allowed"], false);
    assert_eq!(denied["decision"]["reasons"], json!(["role_denied"]));
    assert_eq!(denied["decision"]["gates"], json!([gate()]));
    assert_eq!(denied["confirmation"]["human_approval_guard"], true);
    candidate["transition"]["expected_revision"] = json!(16);
    let stale = response(
        &mut stdin,
        &mut stdout,
        "preview_workflow_transition",
        candidate.clone(),
    )
    .await;
    assert_eq!(stale["decision"]["current_revision"], 17);
    assert_eq!(stale["decision"]["reasons"], json!(["revision_conflict"]));
    assert!(stale["confirmation"]["human_approval_guard"].is_null());
    candidate["transition"]["expected_revision"] = json!(17);
    candidate["transition"]["action"] = json!(1);
    let illegal = response(
        &mut stdin,
        &mut stdout,
        "preview_workflow_transition",
        candidate.clone(),
    )
    .await;
    assert_eq!(
        illegal["decision"]["reasons"],
        json!(["illegal_transition"])
    );

    let mut invalid = valid.clone();
    invalid["transition"]
        .as_object_mut()
        .unwrap()
        .remove("expected_revision");
    let mut supplied_approval = valid.clone();
    supplied_approval["transition"]["confirmed"] = json!(true);
    supplied_approval["transition"]["actor"] = json!("spoofed-actor");
    let mut array_input = valid.clone();
    array_input["transition"]["source"] = json!([6, 12]);
    for input in [invalid, supplied_approval.clone(), array_input] {
        let invalid = response(
            &mut stdin,
            &mut stdout,
            "preview_workflow_transition",
            input,
        )
        .await;
        assert_eq!(invalid["error"]["code"], "invalid_argument");
    }

    // Even an allowed, high-risk rollback with caller-supplied confirmation
    // cannot execute. Direct tool name guessing cannot access the write RPCs.
    for (tool, input) in [
        ("execute_workflow_transition", valid.clone()),
        ("prepare_automated_workflow_transition", valid.clone()),
        ("execute_automated_workflow_transition", valid.clone()),
        ("recover_automated_workflow_transition", valid.clone()),
        ("execute_workflow_transition", supplied_approval),
        ("create_workflow", json!({"selector":selector()})),
        ("record_workflow_evidence", json!({"selector":selector()})),
    ] {
        let blocked = response(&mut stdin, &mut stdout, tool, input).await;
        assert_eq!(blocked["error"]["code"], "read_only");
        assert_eq!(blocked["error"]["retryable"], false);
    }
    for tool in [
        "set_workflow_status",
        "write_discussion",
        "merge",
        "release",
        "reconcile_writeback",
    ] {
        let blocked = response(&mut stdin, &mut stdout, tool, json!({})).await;
        assert_eq!(blocked["error"]["code"], "invalid_argument");
    }

    drop(stdin);
    assert!(tokio::time::timeout(Duration::from_secs(5), child.wait())
        .await
        .unwrap()
        .unwrap()
        .success());
    shutdown_tx.send(()).unwrap();
    tokio::time::timeout(Duration::from_secs(5), server)
        .await
        .unwrap()
        .unwrap();
    let calls = calls.lock().unwrap();
    assert_eq!(
        calls.reads,
        ["template", "instance", "instance", "instance", "gates", "gates"]
    );
    assert_eq!(calls.previews.len(), 5);
    let expected: PreviewWorkflowTransitionRequest = serde_json::from_value(valid).unwrap();
    assert_eq!(calls.previews[..2], [expected.clone(), expected]);
    assert!(calls.writes.is_empty());
}
