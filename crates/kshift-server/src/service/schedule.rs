//! R3 transports use the same project lock, task facts, result table and outbox as ordinary writes.
use std::collections::{HashMap, HashSet};

use crate::core_api::{
    PlanCommandOutcome, PlanLinkedExecuteOutcome, PlanLinkedExecuteRequest, PlanLinkedPreview,
    PlanLinkedPreviewRequest, PlanPredictionEntry, PlanPredictionsOutcome, PlanPredictionsRequest,
    PlanReportRequest, PlanRollbackRequest, PlanSnapshotOutcome, PlanTaskRescheduleRequest,
    PlanTaskStatusRequest,
};
use domain::schedule::{self, LinkedChange, Prediction, PredictionBasis, UnknownReason};
use hmac::{Hmac, Mac};
use kshift_core::{PlanCommand, PlanCommandResponse};

use super::*;

const PREVIEW_SECONDS: i64 = 300;
const KSHIFT_LEGACY_PLAN_RECOVERY: &str =
    "legacy R3 request cannot be verified; reload and reconcile before issuing a new command";

#[derive(Clone, Copy)]
struct WriteIdentity {
    client: Uuid,
    command: Uuid,
    project: Uuid,
}

impl KshiftApi {
    async fn read_transaction(&self) -> Result<Transaction<'_, Postgres>, ApiError> {
        let mut tx = self
            .inner
            .pool
            .begin()
            .await
            .map_err(|e| database_error(e, "begin plan read"))?;
        sqlx::query("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
            .execute(&mut *tx)
            .await
            .map_err(|e| database_error(e, "configure plan read"))?;
        Ok(tx)
    }

    fn acquire_write_slot(&self) -> Result<tokio::sync::OwnedSemaphorePermit, ApiError> {
        self.inner
            .write_slots
            .clone()
            .try_acquire_owned()
            .map_err(|_| ApiError::ResourceExhausted("write transaction limit reached".into()))
    }

    pub(super) async fn retain_ordinary_plan_state(
        &self,
        tx: &mut Transaction<'_, Postgres>,
        actor: &AuthenticatedUser,
        event: &ChangeEvent,
        name: &str,
    ) -> Result<(), ApiError> {
        // The caller already authorized this command in the same transaction.
        // Re-running ProjectMember authorization here would incorrectly reject
        // Workspace Owner/Admin project-member configuration commands.
        let project = sqlx::query_as::<_, ProjectRow>(
            r#"
            SELECT id, workspace_id, name, time_zone, current_revision,
                   created_at, updated_at
            FROM kshift.project
            WHERE id = $1
            "#,
        )
        .bind(event.project_id)
        .fetch_one(&mut **tx)
        .await
        .map_err(|error| database_error(error, "load project for plan retention"))?;
        let (snapshot, tasks) = load_plan(tx, project).await?;
        retain(tx, &snapshot, &tasks, actor, name, name, None).await
    }

    pub(super) async fn get_plan_depth_snapshot_inner(
        &self,
        request: Request<v1::GetPlanDepthSnapshotRequest>,
        request_id: Uuid,
    ) -> Result<v1::GetPlanDepthSnapshotResponse, ApiError> {
        let _permit = self.acquire_rpc_slot().await?;
        let actor = self.authenticate(&request).await?;
        let project_id = parse_uuid(&request.into_inner().project_id, "project_id")?;
        let context = ExecutionContext::new(actor.id, actor.is_admin, request_id).with_deadline(
            tokio::time::Instant::now() + self.inner.settings.timeouts.unary_request,
        );
        let outcome = <Self as CoreApi>::plan_snapshot(self, &context, project_id)
            .await
            .map_err(core_error_to_api)?;
        Ok(v1::GetPlanDepthSnapshotResponse {
            snapshot: Some(plan_depth_snapshot_to_proto(&outcome.snapshot)),
            actor_role: plan_actor_role_to_proto(outcome.actor_role) as i32,
        })
    }

    pub(super) async fn get_plan_depth_report_inner(
        &self,
        request: Request<v1::GetPlanDepthReportRequest>,
        request_id: Uuid,
    ) -> Result<v1::GetPlanDepthReportResponse, ApiError> {
        let _permit = self.acquire_rpc_slot().await?;
        let actor = self.authenticate(&request).await?;
        let request = request.into_inner();
        let context = ExecutionContext::new(actor.id, actor.is_admin, request_id).with_deadline(
            tokio::time::Instant::now() + self.inner.settings.timeouts.unary_request,
        );
        let report = <Self as CoreApi>::plan_report(
            self,
            &context,
            PlanReportRequest {
                project_id: parse_uuid(&request.project_id, "project_id")?,
                range: ReportRange {
                    starts_on: parse_date(&request.starts_on, "starts_on")?,
                    ends_on: parse_date(&request.ends_on, "ends_on")?,
                },
                today: parse_date(&request.today, "today")?,
            },
        )
        .await
        .map_err(core_error_to_api)?;
        Ok(v1::GetPlanDepthReportResponse {
            report: Some(plan_report_to_proto(&report)),
        })
    }

    pub(super) async fn preview_linked(
        &self,
        request: Request<v1::PreviewLinkedRescheduleRequest>,
    ) -> Result<v1::LinkedReschedulePreview, ApiError> {
        let _permit = self.acquire_rpc_slot().await?;
        let actor = self.authenticate(&request).await?;
        let request = request.into_inner();
        let request_id = Uuid::new_v4();
        let context = ExecutionContext::new(actor.id, actor.is_admin, request_id).with_deadline(
            tokio::time::Instant::now() + self.inner.settings.timeouts.unary_request,
        );
        let preview = <Self as CoreApi>::plan_preview_linked_reschedule(
            self,
            &context,
            PlanLinkedPreviewRequest {
                project_id: parse_uuid(&request.project_id, "project_id")?,
                root_task_id: parse_uuid(&request.root_task_id, "root_task_id")?,
                expected_revision: request.expected_revision,
                starts_on: parse_date(&request.starts_on, "starts_on")?,
                due_on: parse_date(&request.due_on, "due_on")?,
            },
        )
        .await
        .map_err(core_error_to_api)?;
        Ok(v1::LinkedReschedulePreview {
            project_id: preview.project_id.to_string(),
            root_task_id: preview.root_task_id.to_string(),
            source_revision: preview.source_revision,
            changes: preview.changes.iter().map(change_to_wire).collect(),
            expires_at_unix_seconds: preview.expires_at_unix_seconds,
            confirmation_token: preview.confirmation_token,
        })
    }

    pub(super) async fn execute_linked(
        &self,
        request: Request<v1::ExecuteLinkedRescheduleRequest>,
    ) -> Result<v1::ExecuteLinkedRescheduleResponse, ApiError> {
        let _permit = self.acquire_rpc_slot().await?;
        let actor = self.authenticate(&request).await?;
        let request_id = Uuid::new_v4();
        let request = request.into_inner();
        let preview = request
            .preview
            .ok_or_else(|| ApiError::InvalidArgument("confirmed preview is required".into()))?;
        let context = ExecutionContext::new(actor.id, actor.is_admin, request_id).with_deadline(
            tokio::time::Instant::now() + self.inner.settings.timeouts.write_transaction,
        );
        let outcome = <Self as CoreApi>::plan_execute_linked_reschedule(
            self,
            &context,
            PlanLinkedExecuteRequest {
                client_id: non_nil(&request.client_id, "client_id")?,
                command_id: non_nil(&request.command_id, "command_id")?,
                preview: preview_from_wire(preview)?,
                reason: request.reason,
            },
        )
        .await
        .map_err(core_error_to_api)?;
        Ok(v1::ExecuteLinkedRescheduleResponse {
            committed_revision: outcome.committed_revision,
            changes: outcome.changes.iter().map(change_to_wire).collect(),
        })
    }

    pub(super) async fn execute_plan_depth_command_inner(
        &self,
        request: Request<v1::ExecutePlanDepthCommandRequest>,
        request_id: Uuid,
    ) -> Result<v1::ExecutePlanDepthCommandResponse, ApiError> {
        let _permit = self.acquire_rpc_slot().await?;
        let actor = self.authenticate(&request).await?;
        let mut input = parse_execute_plan_depth_command(request.get_ref())?;
        normalize_legacy(&mut input.command)?;
        let context = ExecutionContext::new(actor.id, actor.is_admin, request_id).with_deadline(
            tokio::time::Instant::now() + self.inner.settings.timeouts.write_transaction,
        );
        let outcome = match input.command {
            PlanCommand::SetTaskStatus {
                task_id,
                status,
                expected_version,
            } => {
                <Self as CoreApi>::plan_task_set_status(
                    self,
                    &context,
                    PlanTaskStatusRequest {
                        client_id: input.client_id.unwrap_or(Uuid::nil()),
                        request_id: input.request_id,
                        project_id: input.project_id,
                        expected_revision: input.expected_revision,
                        task_id: non_nil(&task_id, "task_id")?,
                        expected_version,
                        status,
                    },
                )
                .await
            }
            PlanCommand::RescheduleTask {
                task_id,
                expected_version,
                starts_on,
                due_on,
                reason,
            } => {
                <Self as CoreApi>::plan_task_reschedule(
                    self,
                    &context,
                    PlanTaskRescheduleRequest {
                        client_id: input.client_id.unwrap_or(Uuid::nil()),
                        request_id: input.request_id,
                        project_id: input.project_id,
                        expected_revision: input.expected_revision,
                        task_id: non_nil(&task_id, "task_id")?,
                        expected_version,
                        starts_on,
                        due_on,
                        reason,
                    },
                )
                .await
            }
            PlanCommand::Rollback {
                target_revision,
                reason,
            } => {
                <Self as CoreApi>::plan_rollback(
                    self,
                    &context,
                    PlanRollbackRequest {
                        client_id: input.client_id.unwrap_or(Uuid::nil()),
                        request_id: input.request_id,
                        project_id: input.project_id,
                        expected_revision: input.expected_revision,
                        target_revision,
                        reason,
                    },
                )
                .await
            }
            _ => return Err(ApiError::Unsupported("unsupported R3 command".into())),
        }
        .map_err(core_error_to_api)?;
        Ok(plan_command_response_to_proto(
            &PlanCommandResponse {
                ok: true,
                request_id: input.request_id.to_string(),
                snapshot: outcome.snapshot,
                affected_task_ids: outcome.affected_task_ids,
                error: None,
            },
            outcome.actor_role,
        ))
    }

    pub(super) async fn get_predictions(
        &self,
        request: Request<v1::GetPlanPredictionsRequest>,
    ) -> Result<v1::GetPlanPredictionsResponse, ApiError> {
        let _permit = self.acquire_rpc_slot().await?;
        let actor = self.authenticate(&request).await?;
        let request = request.into_inner();
        let context = ExecutionContext::new(actor.id, actor.is_admin, Uuid::new_v4())
            .with_deadline(
                tokio::time::Instant::now() + self.inner.settings.timeouts.unary_request,
            );
        let outcome = <Self as CoreApi>::plan_predictions(
            self,
            &context,
            PlanPredictionsRequest {
                project_id: parse_uuid(&request.project_id, "project_id")?,
                expected_revision: request.expected_revision,
                task_ids: request
                    .task_ids
                    .iter()
                    .map(|id| non_nil(id, "task_id"))
                    .collect::<Result<Vec<_>, _>>()?,
            },
        )
        .await
        .map_err(core_error_to_api)?;
        Ok(v1::GetPlanPredictionsResponse {
            source_revision: outcome.source_revision,
            as_of_date: outcome.as_of_date.to_string(),
            algorithm_version: outcome.algorithm_version,
            predictions: outcome
                .predictions
                .into_iter()
                .map(|entry| prediction_to_wire(entry.task_id, entry.prediction))
                .collect(),
        })
    }
}

struct StoredPlanCommandResult {
    payload: Vec<u8>,
    response_format: String,
}

impl KshiftApi {
    pub(super) async fn plan_snapshot_authoritative(
        &self,
        actor: &AuthenticatedUser,
        project_id: Uuid,
    ) -> Result<PlanSnapshotOutcome, ApiError> {
        let mut tx = self.read_transaction().await?;
        let access = load_authorized_project(&mut tx, actor, project_id, false).await?;
        let (snapshot, _) = load_plan(&mut tx, access.project).await?;
        Ok(PlanSnapshotOutcome {
            snapshot,
            actor_role: plan_actor_role_from_project(access.role),
        })
    }

    pub(super) async fn plan_report_authoritative(
        &self,
        actor: &AuthenticatedUser,
        request: PlanReportRequest,
    ) -> Result<kshift_core::WorkReport, ApiError> {
        let mut tx = self.read_transaction().await?;
        let access = load_authorized_project(&mut tx, actor, request.project_id, false).await?;
        let (snapshot, _) = load_plan(&mut tx, access.project).await?;
        PlanDepthStore::new(snapshot)
            .and_then(|store| store.report(&request.range, request.today))
            .map_err(plan_error_to_api)
    }

    pub(super) async fn plan_predictions_authoritative(
        &self,
        actor: &AuthenticatedUser,
        request: PlanPredictionsRequest,
    ) -> Result<PlanPredictionsOutcome, ApiError> {
        if request.task_ids.is_empty() || request.task_ids.len() > schedule::MAX_PREDICTION_TASKS {
            return Err(ApiError::InvalidArgument(
                "provide between 1 and 50 prediction task IDs".into(),
            ));
        }
        if request.task_ids.iter().collect::<HashSet<_>>().len() != request.task_ids.len() {
            return Err(ApiError::InvalidArgument(
                "duplicate prediction task IDs".into(),
            ));
        }
        if request.task_ids.iter().any(Uuid::is_nil) {
            return Err(ApiError::InvalidArgument("task_id must not be nil".into()));
        }
        let mut tx = self.read_transaction().await?;
        let access = load_authorized_project(&mut tx, actor, request.project_id, false).await?;
        let revision = access.project.current_revision_u64()?;
        check_expected_revision(revision, request.expected_revision)?;
        let tasks = load_project_tasks(&mut tx, request.project_id).await?;
        let task_ids: HashSet<_> = tasks.iter().map(|task| task.id).collect();
        if request.task_ids.iter().any(|id| !task_ids.contains(id)) {
            return Err(ApiError::NotFound("task not found".into()));
        }
        let completion = load_completion(&mut tx, request.project_id).await?;
        let tz: chrono_tz::Tz = access
            .project
            .time_zone
            .parse()
            .map_err(|_| ApiError::Internal)?;
        let as_of = Utc::now().with_timezone(&tz).date_naive();
        let predictions =
            schedule::predict_schedule(&tasks, &completion, tz, as_of, &request.task_ids);
        Ok(PlanPredictionsOutcome {
            source_revision: revision,
            as_of_date: as_of,
            algorithm_version: schedule::PREDICTION_ALGORITHM.into(),
            predictions: request
                .task_ids
                .into_iter()
                .zip(predictions)
                .map(|(task_id, prediction)| PlanPredictionEntry {
                    task_id,
                    prediction,
                })
                .collect(),
        })
    }

    pub(super) async fn plan_preview_linked_authoritative(
        &self,
        actor: &AuthenticatedUser,
        request: PlanLinkedPreviewRequest,
    ) -> Result<PlanLinkedPreview, ApiError> {
        let mut tx = self.read_transaction().await?;
        let access = load_authorized_project(&mut tx, actor, request.project_id, false).await?;
        require_plan_role(access.role, false)?;
        let revision = access.project.current_revision_u64()?;
        check_expected_revision(revision, request.expected_revision)?;
        let tasks = load_project_tasks(&mut tx, request.project_id).await?;
        let changes = schedule::linked_changes(
            request.project_id,
            &tasks,
            request.root_task_id,
            request.starts_on,
            request.due_on,
        )
        .map_err(|error| ApiError::InvalidArgument(error.into()))?;
        let mut preview = PlanLinkedPreview {
            project_id: request.project_id,
            root_task_id: request.root_task_id,
            source_revision: revision,
            changes,
            expires_at_unix_seconds: Utc::now().timestamp() + PREVIEW_SECONDS,
            confirmation_token: String::new(),
        };
        preview.confirmation_token = hex::encode(
            self.preview_mac_core(actor.id, &preview)
                .finalize()
                .into_bytes(),
        );
        Ok(preview)
    }

    fn preview_mac_core(&self, actor: Uuid, preview: &PlanLinkedPreview) -> Hmac<Sha256> {
        let mut mac =
            Hmac::<Sha256>::new_from_slice(&self.inner.preview_key).expect("valid HMAC key");
        mac.update(actor.as_bytes());
        let mut unsigned = preview.clone();
        unsigned.confirmation_token.clear();
        mac.update(&serde_json::to_vec(&unsigned).expect("preview serializes"));
        mac
    }

    pub(super) async fn plan_execute_linked_authoritative(
        &self,
        actor: &AuthenticatedUser,
        request: PlanLinkedExecuteRequest,
    ) -> Result<PlanLinkedExecuteOutcome, ApiError> {
        let _write = self.acquire_write_slot()?;
        let project = request.preview.project_id;
        let root = request.preview.root_task_id;
        let identity = WriteIdentity {
            client: request.client_id,
            command: request.command_id,
            project,
        };
        let reason = normalize_reason(&request.reason)?.to_owned();
        let mut preview = request.preview;
        normalize_preview_core(&mut preview)?;
        let digest = command_digest(b"linked_reschedule", &(preview.clone(), reason.clone()));
        tokio::time::timeout(self.inner.settings.timeouts.write_transaction, async {
            let mut tx = self
                .inner
                .pool
                .begin()
                .await
                .map_err(|e| database_error(e, "begin linked command"))?;
            let (access, replay) =
                begin_plan_command_core(&mut tx, actor, identity, &digest, false).await?;
            if let Some(replay) = replay {
                return decode_plan_core_replay::<PlanLinkedExecuteOutcome>(replay);
            }
            let revision = access.project.current_revision_u64()?;
            check_expected_revision(revision, preview.source_revision)?;
            let signature =
                hex::decode(&preview.confirmation_token).map_err(|_| conflict(revision))?;
            if preview.expires_at_unix_seconds <= Utc::now().timestamp()
                || self
                    .preview_mac_core(actor.id, &preview)
                    .verify_slice(&signature)
                    .is_err()
            {
                return Err(conflict(revision));
            }
            let (mut snapshot, tasks) = load_plan(&mut tx, access.project).await?;
            retain(
                &mut tx,
                &snapshot,
                &tasks,
                actor,
                "baseline",
                "Authority before linked command",
                None,
            )
            .await?;
            let root_change = preview
                .changes
                .iter()
                .find(|change| change.task_id == root)
                .ok_or_else(|| conflict(revision))?;
            let changes = schedule::linked_changes(
                project,
                &tasks,
                root,
                root_change.new_starts_on,
                root_change.new_due_on,
            )
            .map_err(|_| conflict(revision))?;
            if changes != preview.changes {
                return Err(conflict(revision));
            }
            let now = durable_timestamp(Utc::now());
            let today = local_today(&snapshot.project.time_zone, now)?;
            let new_revision = revision.checked_add(1).ok_or(ApiError::Internal)?;
            let by_id: HashMap<_, _> = tasks.iter().map(|task| (task.id, task)).collect();
            let mut mutations = Vec::with_capacity(changes.len());
            for change in &changes {
                let before = by_id[&change.task_id];
                let mut after = before.clone();
                set_task_dates(&mut after, change.new_starts_on, change.new_due_on);
                after.planned_on = before
                    .planned_on
                    .checked_add_signed(change.new_starts_on - change.previous_starts_on)
                    .ok_or(ApiError::Internal)?;
                stamp(&mut after, before.version, actor.id, now)?;
                snapshot.reschedules.push(PlanTaskReschedule {
                    id: Uuid::new_v4().to_string(),
                    task_id: after.id.to_string(),
                    revision: new_revision,
                    previous_starts_on: change.previous_starts_on,
                    previous_due_on: change.previous_due_on,
                    new_starts_on: change.new_starts_on,
                    new_due_on: change.new_due_on,
                    delay_days: (change.new_due_on - change.previous_due_on)
                        .num_days()
                        .max(0),
                    was_overdue_at_change: before.status != TaskStatus::Done
                        && change.previous_due_on < today,
                    reason: reason.clone(),
                    actor_id: actor.id.to_string(),
                    occurred_at: now.to_rfc3339(),
                });
                mutations.push((Some(before.clone()), Some(after), None));
            }
            let outcome = PlanLinkedExecuteOutcome {
                committed_revision: new_revision,
                changes,
            };
            let commit = PlanCommit {
                actor,
                identity,
                before_revision: revision,
                action: "linked_reschedule",
                summary: &reason,
                restored_from: None,
                now,
            };
            self.commit_plan(&mut tx, commit, snapshot, mutations)
                .await?;
            store_plan_core_result(
                &mut tx,
                identity.client,
                identity.command,
                project,
                actor.id,
                &digest,
                &outcome,
            )
            .await?;
            tx.commit()
                .await
                .map_err(|e| database_error(e, "commit linked reschedule"))?;
            Ok(outcome)
        })
        .await
        .map_err(|_| ApiError::DeadlineExceeded)?
    }

    pub(super) async fn plan_task_set_status_authoritative(
        &self,
        actor: &AuthenticatedUser,
        request: PlanTaskStatusRequest,
    ) -> Result<PlanCommandOutcome, ApiError> {
        self.plan_command_authoritative(
            actor,
            WriteIdentity {
                client: request.client_id,
                command: request.request_id,
                project: request.project_id,
            },
            request.expected_revision,
            PlanCommand::SetTaskStatus {
                task_id: request.task_id.to_string(),
                status: request.status,
                expected_version: request.expected_version,
            },
        )
        .await
    }

    pub(super) async fn plan_task_reschedule_authoritative(
        &self,
        actor: &AuthenticatedUser,
        request: PlanTaskRescheduleRequest,
    ) -> Result<PlanCommandOutcome, ApiError> {
        self.plan_command_authoritative(
            actor,
            WriteIdentity {
                client: request.client_id,
                command: request.request_id,
                project: request.project_id,
            },
            request.expected_revision,
            PlanCommand::RescheduleTask {
                task_id: request.task_id.to_string(),
                expected_version: request.expected_version,
                starts_on: request.starts_on,
                due_on: request.due_on,
                reason: request.reason,
            },
        )
        .await
    }

    pub(super) async fn plan_rollback_authoritative(
        &self,
        actor: &AuthenticatedUser,
        request: PlanRollbackRequest,
    ) -> Result<PlanCommandOutcome, ApiError> {
        self.plan_command_authoritative(
            actor,
            WriteIdentity {
                client: request.client_id,
                command: request.request_id,
                project: request.project_id,
            },
            request.expected_revision,
            PlanCommand::Rollback {
                target_revision: request.target_revision,
                reason: request.reason,
            },
        )
        .await
    }

    async fn plan_command_authoritative(
        &self,
        actor: &AuthenticatedUser,
        identity: WriteIdentity,
        expected_revision: u64,
        mut command: PlanCommand,
    ) -> Result<PlanCommandOutcome, ApiError> {
        let _write = self.acquire_write_slot()?;
        normalize_legacy(&mut command)?;
        let digest = command_digest(b"plan_depth", &(expected_revision, &command));
        tokio::time::timeout(self.inner.settings.timeouts.write_transaction, async {
            let mut tx = self
                .inner
                .pool
                .begin()
                .await
                .map_err(|e| database_error(e, "begin R3 command"))?;
            let rollback = match &command {
                PlanCommand::Rollback {
                    target_revision, ..
                } => Some(*target_revision),
                _ => None,
            };
            let (access, replay) =
                begin_plan_command_core(&mut tx, actor, identity, &digest, rollback.is_some())
                    .await?;
            if let Some(replay) = replay {
                return decode_plan_core_replay::<PlanCommandOutcome>(replay);
            }
            let revision = access.project.current_revision_u64()?;
            check_expected_revision(revision, expected_revision)?;
            let role = plan_actor_role_from_project(access.role);
            let (mut before, tasks) = load_plan(&mut tx, access.project).await?;
            retain(
                &mut tx,
                &before,
                &tasks,
                actor,
                "baseline",
                "Authority before R3 command",
                None,
            )
            .await?;
            if !before
                .people
                .iter()
                .any(|person| person.id == actor.id.to_string())
            {
                before.people.push(kshift_core::Person {
                    id: actor.id.to_string(),
                    name: actor.display_name.clone(),
                    initials: initials(&actor.display_name),
                    color_hex: "#2F7CF6".into(),
                });
            }
            let target = if let Some(target) = rollback {
                kshift_plan_store::rollback_checkpoint(
                    &mut tx,
                    identity.project,
                    to_i64(target, "target revision")?,
                )
                .await
                .map_err(|e| database_error(e, "load rollback revision"))?
            } else {
                None
            };
            let mut plan = PlanDepthStore::with_history(
                before,
                target
                    .iter()
                    .map(|(plan, _, legacy)| {
                        let mut plan = plan.0.clone();
                        if *legacy {
                            for task in &mut plan.tasks {
                                task.completed_at = None;
                            }
                        }
                        plan
                    })
                    .collect(),
            )
            .map_err(plan_error_to_api)?;
            let mut response = plan.execute(&PlanCommandEnvelope {
                request_id: identity.command.to_string(),
                project_id: identity.project,
                expected_revision: revision,
                actor_id: actor.id.to_string(),
                actor_role: role,
                command: command.clone(),
            });
            if let Some(error) = response.error {
                return Err(plan_error_to_api(error));
            }
            if let Some((target_plan, _, _)) = &target {
                response.snapshot.reschedules = target_plan.0.reschedules.clone();
                response.snapshot.attachments = target_plan.0.attachments.clone();
                response.snapshot.attachment_links = target_plan.0.attachment_links.clone();
            }
            let metadata = response
                .snapshot
                .history
                .first()
                .cloned()
                .ok_or(ApiError::Internal)?;
            let now = durable_timestamp(Utc::now());
            let mutations = match &command {
                PlanCommand::SetTaskStatus {
                    task_id, status, ..
                } => {
                    let before = find_task(&tasks, task_id)?;
                    let mut after = before.clone();
                    after.status = domain_status(*status);
                    stamp(&mut after, before.version, actor.id, now)?;
                    vec![(Some(before.clone()), Some(after), None)]
                }
                PlanCommand::RescheduleTask {
                    task_id,
                    starts_on,
                    due_on,
                    ..
                } => {
                    let before = find_task(&tasks, task_id)?;
                    let mut after = before.clone();
                    set_task_dates(&mut after, *starts_on, *due_on);
                    stamp(&mut after, before.version, actor.id, now)?;
                    vec![(Some(before.clone()), Some(after), None)]
                }
                PlanCommand::Rollback { .. } => {
                    let Some((_, Some(shared), _)) = target else {
                        return Err(ApiError::FailedPrecondition(
                            "回退目标缺少可验证的历史任务数据".into(),
                        ));
                    };
                    rollback_mutations(
                        &mut tx,
                        identity.project,
                        &tasks,
                        shared.0,
                        &response.snapshot,
                        actor.id,
                        now,
                    )
                    .await?
                }
                _ => return Err(ApiError::Unsupported("unsupported R3 command".into())),
            };
            let commit = PlanCommit {
                actor,
                identity,
                before_revision: revision,
                action: &metadata.action,
                summary: &metadata.summary,
                restored_from: rollback,
                now,
            };
            let snapshot = self
                .commit_plan(&mut tx, commit, response.snapshot, mutations)
                .await?;
            let outcome = PlanCommandOutcome {
                snapshot,
                actor_role: role,
                affected_task_ids: response.affected_task_ids,
            };
            store_plan_core_result(
                &mut tx,
                identity.client,
                identity.command,
                identity.project,
                actor.id,
                &digest,
                &outcome,
            )
            .await?;
            tx.commit()
                .await
                .map_err(|e| database_error(e, "commit R3 command"))?;
            Ok(outcome)
        })
        .await
        .map_err(|_| ApiError::DeadlineExceeded)?
    }
}

async fn begin_plan_command_core(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    key: WriteIdentity,
    digest: &[u8],
    admin: bool,
) -> Result<(ProjectAccessRow, Option<StoredPlanCommandResult>), ApiError> {
    lock_command_key(tx, key.client, key.command).await?;
    load_authorized_project(tx, actor, key.project, true).await?;
    let access = load_authorized_project(tx, actor, key.project, false).await?;
    require_plan_role(access.role, admin)?;
    let stored = sqlx::query_as::<_, (Uuid, Uuid, Vec<u8>, Vec<u8>, String)>(
        "SELECT project_id, actor_id, request_digest, response_payload, response_format
         FROM kshift.command_result WHERE client_id = $1 AND command_id = $2",
    )
    .bind(key.client)
    .bind(key.command)
    .fetch_optional(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load plan idempotency record"))?;
    if let Some((project_id, actor_id, request_digest, payload, response_format)) = stored {
        if actor_id != actor.id || project_id != key.project || request_digest != digest {
            return Err(ApiError::AlreadyExists(
                "command_id was already used with a different request".into(),
            ));
        }
        return Ok((
            access,
            Some(StoredPlanCommandResult {
                payload,
                response_format,
            }),
        ));
    }
    if kshift_plan_store::legacy_request_used(tx, key.project, key.command)
        .await
        .map_err(|e| database_error(e, "check legacy R3 request identity"))?
    {
        return Err(ApiError::FailedPrecondition(
            KSHIFT_LEGACY_PLAN_RECOVERY.into(),
        ));
    }
    Ok((access, None))
}

fn decode_plan_core_replay<T>(stored: StoredPlanCommandResult) -> Result<T, ApiError>
where
    T: serde::de::DeserializeOwned,
{
    if stored.response_format != "plan_json" {
        return Err(ApiError::FailedPrecondition(
            KSHIFT_LEGACY_PLAN_RECOVERY.into(),
        ));
    }
    serde_json::from_slice(&stored.payload).map_err(|_| ApiError::Internal)
}

async fn store_plan_core_result<T: serde::Serialize>(
    tx: &mut Transaction<'_, Postgres>,
    client: Uuid,
    command: Uuid,
    project: Uuid,
    actor: Uuid,
    digest: &[u8],
    value: &T,
) -> Result<(), ApiError> {
    let payload = serde_json::to_vec(value).map_err(|_| ApiError::Internal)?;
    sqlx::query(
        "INSERT INTO kshift.command_result (
            client_id, command_id, project_id, actor_id, request_digest,
            response_payload, response_format, created_at, expires_at
         ) VALUES ($1, $2, $3, $4, $5, $6, 'plan_json', now(),
            now() + make_interval(days => $7))",
    )
    .bind(client)
    .bind(command)
    .bind(project)
    .bind(actor)
    .bind(digest)
    .bind(payload)
    .bind(IDEMPOTENCY_RETENTION_DAYS)
    .execute(&mut **tx)
    .await
    .map_err(|error| database_error(error, "store plan idempotent result"))?;
    Ok(())
}

fn normalize_preview_core(preview: &mut PlanLinkedPreview) -> Result<(), ApiError> {
    if preview.project_id.is_nil()
        || preview.root_task_id.is_nil()
        || preview.changes.is_empty()
        || preview.changes.len() > schedule::MAX_LINKED_TASKS
        || preview.confirmation_token.len() != 64
    {
        return Err(ApiError::InvalidArgument(
            "invalid confirmed preview".into(),
        ));
    }
    preview.confirmation_token.make_ascii_lowercase();
    preview.changes.sort_by_key(|change| change.task_id);
    Ok(())
}

fn command_digest(tag: &[u8], value: &impl serde::Serialize) -> Vec<u8> {
    let mut hash = Sha256::new();
    hash.update(b"kshift-command/v1\0");
    hash.update(tag);
    hash.update([0]);
    hash.update(serde_json::to_vec(value).expect("typed command serializes"));
    hash.finalize().to_vec()
}

fn require_plan_role(role: ProjectRole, admin: bool) -> Result<(), ApiError> {
    if !role.can_write() || (admin && role != ProjectRole::Admin) {
        return Err(ApiError::PermissionDenied);
    }
    Ok(())
}

fn non_nil(value: &str, field: &str) -> Result<Uuid, ApiError> {
    let id = parse_uuid(value, field)?;
    if id.is_nil() {
        return Err(ApiError::InvalidArgument(format!(
            "{field} must not be nil"
        )));
    }
    Ok(id)
}

fn normalize_reason(reason: &str) -> Result<&str, ApiError> {
    let reason = reason.trim();
    if !(1..=500).contains(&reason.chars().count()) {
        return Err(ApiError::InvalidArgument(
            "reschedule reason must be 1–500 characters".into(),
        ));
    }
    Ok(reason)
}

fn normalize_legacy(command: &mut PlanCommand) -> Result<(), ApiError> {
    match command {
        PlanCommand::SetTaskStatus { task_id, .. } => {
            *task_id = non_nil(task_id, "task_id")?.to_string()
        }
        PlanCommand::RescheduleTask {
            task_id, reason, ..
        } => {
            *task_id = non_nil(task_id, "task_id")?.to_string();
            *reason = normalize_reason(reason)?.to_owned();
        }
        PlanCommand::Rollback { reason, .. } => *reason = reason.trim().to_owned(),
        _ => return Err(ApiError::Unsupported("unsupported R3 command".into())),
    }
    Ok(())
}

fn conflict(revision: u64) -> ApiError {
    ApiError::Conflict {
        current_revision: Some(revision),
        entity_id: None,
        current_entity_version: None,
    }
}

fn normalize_preview(
    preview: &mut v1::LinkedReschedulePreview,
    project: Uuid,
    root: Uuid,
) -> Result<(), ApiError> {
    if preview.changes.is_empty()
        || preview.changes.len() > schedule::MAX_LINKED_TASKS
        || preview.confirmation_token.len() != 64
    {
        return Err(ApiError::InvalidArgument(
            "invalid confirmed preview".into(),
        ));
    }
    preview.project_id = project.to_string();
    preview.root_task_id = root.to_string();
    preview.confirmation_token.make_ascii_lowercase();
    for change in &mut preview.changes {
        change.task_id = non_nil(&change.task_id, "task_id")?.to_string();
        for date in [
            &mut change.previous_starts_on,
            &mut change.previous_due_on,
            &mut change.new_starts_on,
            &mut change.new_due_on,
        ] {
            *date = parse_date(date, "preview date")?.to_string();
        }
    }
    preview.changes.sort_by(|a, b| a.task_id.cmp(&b.task_id));
    Ok(())
}

fn preview_from_wire(
    mut preview: v1::LinkedReschedulePreview,
) -> Result<PlanLinkedPreview, ApiError> {
    let project_id = parse_uuid(&preview.project_id, "project_id")?;
    let root_task_id = parse_uuid(&preview.root_task_id, "root_task_id")?;
    normalize_preview(&mut preview, project_id, root_task_id)?;
    Ok(PlanLinkedPreview {
        project_id,
        root_task_id,
        source_revision: preview.source_revision,
        changes: preview
            .changes
            .iter()
            .map(|change| {
                Ok(LinkedChange {
                    task_id: parse_uuid(&change.task_id, "task_id")?,
                    expected_version: change.expected_version,
                    previous_starts_on: parse_date(
                        &change.previous_starts_on,
                        "previous_starts_on",
                    )?,
                    previous_due_on: parse_date(&change.previous_due_on, "previous_due_on")?,
                    new_starts_on: parse_date(&change.new_starts_on, "new_starts_on")?,
                    new_due_on: parse_date(&change.new_due_on, "new_due_on")?,
                })
            })
            .collect::<Result<Vec<_>, ApiError>>()?,
        expires_at_unix_seconds: preview.expires_at_unix_seconds,
        confirmation_token: preview.confirmation_token,
    })
}

fn change_to_wire(change: &LinkedChange) -> v1::LinkedDateChange {
    v1::LinkedDateChange {
        task_id: change.task_id.to_string(),
        expected_version: change.expected_version,
        previous_starts_on: change.previous_starts_on.to_string(),
        previous_due_on: change.previous_due_on.to_string(),
        new_starts_on: change.new_starts_on.to_string(),
        new_due_on: change.new_due_on.to_string(),
    }
}

fn prediction_to_wire(id: Uuid, prediction: Prediction) -> v1::PlanPrediction {
    use v1::{
        calculated_plan_prediction::Basis, plan_prediction::Outcome,
        unknown_plan_prediction::Reason,
    };
    let outcome = match prediction {
        Prediction::NotApplicable => Outcome::NotApplicable(v1::PlanPredictionNotApplicable {}),
        Prediction::Unknown { reason, task_id } => Outcome::Unknown(v1::UnknownPlanPrediction {
            task_id: task_id.to_string(),
            reason: match reason {
                UnknownReason::InvalidPlanDates => Reason::InvalidPlanDates,
                UnknownReason::MissingCompletion => Reason::MissingCompletion,
                UnknownReason::MissingPredecessor => Reason::MissingPredecessor,
                UnknownReason::DependencyCycle => Reason::DependencyCycle,
                UnknownReason::DateOverflow => Reason::DateOverflow,
                UnknownReason::BudgetExceeded => Reason::BudgetExceeded,
            } as i32,
        }),
        Prediction::Calculated {
            earliest_start,
            earliest_finish,
            predicted_delay_days,
            basis,
        } => Outcome::Calculated(v1::CalculatedPlanPrediction {
            earliest_start: earliest_start.to_string(),
            earliest_finish: earliest_finish.to_string(),
            predicted_delay_days,
            basis: Some(match basis {
                PredictionBasis::CurrentStart => Basis::CurrentStart(earliest_start.to_string()),
                PredictionBasis::AsOfDate => Basis::AsOfDate(earliest_start.to_string()),
                PredictionBasis::Predecessor { task_id, finish } => {
                    Basis::Predecessor(v1::PredictionPredecessor {
                        task_id: task_id.to_string(),
                        finish: finish.to_string(),
                    })
                }
            }),
        }),
    };
    v1::PlanPrediction {
        task_id: id.to_string(),
        outcome: Some(outcome),
    }
}

fn local_today(zone: &str, now: DateTime<Utc>) -> Result<NaiveDate, ApiError> {
    let zone: chrono_tz::Tz = zone.parse().map_err(|_| ApiError::Internal)?;
    Ok(now.with_timezone(&zone).date_naive())
}

async fn load_completion(
    tx: &mut Transaction<'_, Postgres>,
    project: Uuid,
) -> Result<HashMap<Uuid, DateTime<Utc>>, ApiError> {
    Ok(sqlx::query_as::<_, (Uuid, DateTime<Utc>)>("SELECT id, completed_at FROM kshift.task WHERE project_id = $1 AND deleted_at IS NULL AND status = 'done' AND completed_at IS NOT NULL")
        .bind(project).fetch_all(&mut **tx).await.map_err(|e| database_error(e, "load authoritative completion"))?.into_iter().collect())
}

async fn project_plan(
    tx: &mut Transaction<'_, Postgres>,
    project: ProjectRow,
) -> Result<(PlanDepthSnapshot, Vec<Task>), ApiError> {
    let id = project.id;
    let project = ProjectSnapshot {
        project: project.try_into_domain()?,
        members: load_project_members(tx, id).await?,
        tasks: load_project_tasks(tx, id).await?,
        audit: load_project_audit(tx, id).await?,
        generated_at: Utc::now(),
    };
    let mut plan = plan_snapshot_from_project(&project)?;
    let completion = load_completion(tx, id).await?;
    for (task, shared) in plan.tasks.iter_mut().zip(&project.tasks) {
        task.completed_at = completion.get(&shared.id).map(DateTime::to_rfc3339);
    }
    apply_normalized_metadata(tx, &mut plan).await?;
    plan.history = load_plan_history(tx, id).await?;
    Ok((plan, project.tasks))
}

async fn apply_normalized_metadata(
    tx: &mut Transaction<'_, Postgres>,
    plan: &mut PlanDepthSnapshot,
) -> Result<(), ApiError> {
    let project_id = project_identifier(&plan.project.id)?;
    let positions = sqlx::query_as::<_, TaskPlanMetadataRow>(
        "SELECT id, plan_position, estimate_minutes
         FROM kshift.task
         WHERE project_id = $1 AND deleted_at IS NULL",
    )
    .bind(project_id)
    .fetch_all(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load normalized task plan metadata"))?
    .into_iter()
    .map(|row| {
        (
            row.id.to_string(),
            (row.plan_position, row.estimate_minutes.max(0) as u32),
        )
    })
    .collect::<HashMap<_, _>>();
    for task in &mut plan.tasks {
        if let Some((position, estimate)) = positions.get(&task.id) {
            task.position = *position;
            task.estimate_minutes = *estimate;
        }
    }

    let rollback_floor = sqlx::query_scalar::<_, Option<i64>>(
        "SELECT MAX(project_revision)
         FROM kshift.audit_log
         WHERE project_id = $1 AND command_name = 'rollback'",
    )
    .bind(project_id)
    .fetch_one(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load plan rollback floor"))?;
    plan.reschedules = sqlx::query_as::<_, PlanRescheduleRow>(
        "SELECT id, task_id, revision, previous_starts_on, previous_due_on,
                new_starts_on, new_due_on, delay_days, was_overdue_at_change,
                reason, actor_id, occurred_at
         FROM kshift.plan_task_reschedule
         WHERE project_id = $1
           AND ($2::bigint IS NULL OR revision > $2)
         ORDER BY revision ASC, task_id ASC",
    )
    .bind(project_id)
    .bind(rollback_floor)
    .fetch_all(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load normalized reschedule facts"))?
    .into_iter()
    .map(PlanRescheduleRow::into_domain)
    .collect();

    plan.attachments = sqlx::query_as::<_, PlanAttachmentRow>(
        "SELECT sha256, media_type, byte_size, filename
         FROM kshift.plan_attachment
         WHERE project_id = $1
         ORDER BY sha256",
    )
    .bind(project_id)
    .fetch_all(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load normalized attachment metadata"))?
    .into_iter()
    .map(PlanAttachmentRow::into_domain)
    .collect();

    plan.attachment_links = sqlx::query_as::<_, PlanAttachmentLinkRow>(
        "SELECT l.sha256, l.task_id
         FROM kshift.plan_attachment_link l
         JOIN kshift.task t ON t.id = l.task_id AND t.deleted_at IS NULL
         WHERE l.project_id = $1
         ORDER BY l.task_id, l.sha256",
    )
    .bind(project_id)
    .fetch_all(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load normalized attachment links"))?
    .into_iter()
    .map(PlanAttachmentLinkRow::into_domain)
    .collect();
    Ok(())
}

fn overlay_plan_metadata(plan: &mut PlanDepthSnapshot, archived: PlanDepthSnapshot) {
    let meta: HashMap<_, _> = archived
        .tasks
        .into_iter()
        .map(|task| (task.id, (task.position, task.estimate_minutes)))
        .collect();
    let active: HashSet<_> = plan.tasks.iter().map(|task| task.id.as_str()).collect();
    plan.reschedules = archived
        .reschedules
        .into_iter()
        .filter(|event| active.contains(event.task_id.as_str()))
        .collect();
    plan.attachments = archived.attachments;
    plan.attachment_links = archived
        .attachment_links
        .into_iter()
        .filter(|link| active.contains(link.task_id.as_str()))
        .collect();
    for task in &mut plan.tasks {
        if let Some((position, estimate)) = meta.get(&task.id) {
            task.position = *position;
            task.estimate_minutes = *estimate;
        }
    }
    // Use domain history preferentially (it includes rollback source/checksum), then
    // ordinary audit entries for revisions not yet checkpointed by R3.
    let newest = archived.project.revision;
    plan.history.retain(|entry| entry.revision > newest);
    plan.history.reverse();
    plan.history.extend(archived.history);
    plan.history.truncate(100);
}

async fn load_plan(
    tx: &mut Transaction<'_, Postgres>,
    project: ProjectRow,
) -> Result<(PlanDepthSnapshot, Vec<Task>), ApiError> {
    project_plan(tx, project).await
}

async fn load_plan_history(
    tx: &mut Transaction<'_, Postgres>,
    project_id: Uuid,
) -> Result<Vec<PlanHistoryEntry>, ApiError> {
    let rows = sqlx::query_as::<_, PlanHistoryRow>(
        r#"
        SELECT DISTINCT ON (COALESCE(a.project_revision, e.revision))
               a.id,
               COALESCE(a.project_revision, e.revision) AS revision,
               a.actor_id,
               a.command_name AS action,
               COALESCE(a.after_data->>'summary', a.after_data->>'_command_summary') AS summary,
               COALESCE(
                   (a.after_data->>'_restored_from_revision')::bigint,
                   (a.after_data->>'restored_from_revision')::bigint
               ) AS restored_from_revision,
               a.occurred_at
        FROM kshift.audit_log a
        LEFT JOIN kshift.change_event e
          ON a.project_revision IS NULL AND e.project_id = a.project_id AND e.command_id = a.command_id
        WHERE a.project_id = $1
        ORDER BY COALESCE(a.project_revision, e.revision) DESC,
                 CASE a.entity_type WHEN 'project' THEN 0 ELSE 1 END,
                 a.occurred_at DESC, a.id DESC
        LIMIT $2
        "#,
    )
    .bind(project_id)
    .bind(MAX_AUDIT_ENTRIES)
    .fetch_all(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load plan history from audit"))?;
    Ok(rows
        .into_iter()
        .map(|row| {
            let revision = row.revision.max(1) as u64;
            let summary = row
                .summary
                .filter(|value| !value.trim().is_empty())
                .unwrap_or_else(|| row.action.replace('_', " "));
            PlanHistoryEntry {
                content_sha256: hex::encode(Sha256::digest(
                    format!("{}:{}:{}", row.id, row.action, summary).as_bytes(),
                )),
                id: row.id.to_string(),
                revision,
                actor_id: row.actor_id.to_string(),
                action: row.action,
                summary,
                occurred_at: row.occurred_at.to_rfc3339(),
                restored_from_revision: row.restored_from_revision.map(|value| value as u64),
            }
        })
        .collect())
}

#[derive(sqlx::FromRow)]
struct PlanHistoryRow {
    id: Uuid,
    revision: i64,
    actor_id: Uuid,
    action: String,
    summary: Option<String>,
    restored_from_revision: Option<i64>,
    occurred_at: DateTime<Utc>,
}

async fn retain(
    tx: &mut Transaction<'_, Postgres>,
    snapshot: &PlanDepthSnapshot,
    tasks: &[Task],
    actor: &AuthenticatedUser,
    action: &str,
    summary: &str,
    restored_from: Option<u64>,
) -> Result<(), ApiError> {
    kshift_plan_store::retain_checkpoint(
        tx,
        snapshot,
        tasks,
        actor.id,
        action,
        summary,
        restored_from,
    )
    .await
    .map_err(|e| database_error(e, "retain plan checkpoint"))
}

fn find_task<'a>(tasks: &'a [Task], task_id: &str) -> Result<&'a Task, ApiError> {
    let id = parse_uuid(task_id, "task_id")?;
    tasks
        .iter()
        .find(|task| task.id == id)
        .ok_or(ApiError::NotFound("task not found".into()))
}

fn set_task_dates(task: &mut Task, starts_on: NaiveDate, due_on: NaiveDate) {
    task.planned_on = task.planned_on.clamp(starts_on, due_on);
    task.starts_on = Some(starts_on);
    task.due_on = Some(due_on);
}

fn stamp(task: &mut Task, version: u64, actor: Uuid, now: DateTime<Utc>) -> Result<(), ApiError> {
    task.version = version.checked_add(1).ok_or(ApiError::Internal)?;
    task.updated_by = actor;
    task.updated_at = now;
    Ok(())
}

fn domain_status(status: kshift_core::TaskStatus) -> TaskStatus {
    match status {
        kshift_core::TaskStatus::Todo => TaskStatus::Todo,
        kshift_core::TaskStatus::InProgress => TaskStatus::InProgress,
        kshift_core::TaskStatus::Blocked => TaskStatus::Blocked,
        kshift_core::TaskStatus::Done => TaskStatus::Done,
    }
}

// Some(None) restores an explicitly unknown historical completion; None uses transition rules.
type Mutation = (Option<Task>, Option<Task>, Option<Option<DateTime<Utc>>>);

async fn rollback_mutations(
    tx: &mut Transaction<'_, Postgres>,
    project: Uuid,
    current: &[Task],
    target: Vec<Task>,
    plan: &PlanDepthSnapshot,
    actor: Uuid,
    now: DateTime<Utc>,
) -> Result<Vec<Mutation>, ApiError> {
    let target_ids: HashSet<_> = target.iter().map(|task| task.id).collect();
    let by_id: HashMap<_, _> = current.iter().map(|task| (task.id, task)).collect();
    let timestamps: HashMap<_, _> = plan
        .tasks
        .iter()
        .map(|task| (task.id.as_str(), task.completed_at.as_deref()))
        .collect();
    let mut mutations: Vec<Mutation> = current
        .iter()
        .filter(|task| !target_ids.contains(&task.id))
        .map(|task| (Some(task.clone()), None, None))
        .collect();
    for mut after in target {
        let before = by_id.get(&after.id).copied();
        if after.project_id != project {
            return Err(ApiError::Internal);
        }
        let id = after.id.to_string();
        let completion = timestamps
            .get(id.as_str())
            .copied()
            .flatten()
            .map(DateTime::parse_from_rfc3339)
            .transpose()
            .map_err(|_| ApiError::Internal)?
            .map(|value| value.with_timezone(&Utc));
        if before.is_some_and(|before| {
            let mut equivalent = after.clone();
            equivalent.version = before.version;
            equivalent.updated_at = before.updated_at;
            equivalent.updated_by = before.updated_by;
            equivalent == *before
        }) {
            let existing_completion = sqlx::query_scalar::<_, Option<DateTime<Utc>>>(
                "SELECT completed_at FROM kshift.task WHERE id = $1 AND project_id = $2",
            )
            .bind(after.id)
            .bind(project)
            .fetch_one(&mut **tx)
            .await
            .map_err(|e| database_error(e, "load rollback completion"))?;
            if existing_completion == completion {
                continue;
            }
        }
        let version = if let Some(before) = before {
            before.version
        } else {
            let version = sqlx::query_scalar::<_, i64>(
                "SELECT version FROM kshift.task WHERE id = $1 AND project_id = $2",
            )
            .bind(after.id)
            .bind(project)
            .fetch_one(&mut **tx)
            .await
            .map_err(|e| database_error(e, "load rollback version"))?;
            u64::try_from(version).map_err(|_| ApiError::Internal)?
        };
        stamp(&mut after, version, actor, now)?;
        mutations.push((before.cloned(), Some(after), Some(completion)));
    }
    Ok(mutations)
}

struct PlanCommit<'a> {
    actor: &'a AuthenticatedUser,
    identity: WriteIdentity,
    before_revision: u64,
    action: &'a str,
    summary: &'a str,
    restored_from: Option<u64>,
    now: DateTime<Utc>,
}

impl KshiftApi {
    async fn commit_plan(
        &self,
        tx: &mut Transaction<'_, Postgres>,
        commit: PlanCommit<'_>,
        mut metadata: PlanDepthSnapshot,
        mutations: Vec<Mutation>,
    ) -> Result<PlanDepthSnapshot, ApiError> {
        let PlanCommit {
            actor,
            identity,
            before_revision,
            action,
            summary,
            restored_from,
            now,
        } = commit;
        let mut changes = Vec::with_capacity(mutations.len());
        let mut generated = Vec::new();
        for (before, after, completion) in &mutations {
            if let Some(after) = after {
                persist_plan_task(tx, after, *completion).await?;
                changes.push(if before.is_some() {
                    Change::TaskUpdated {
                        task: after.clone(),
                    }
                } else {
                    Change::TaskCreated {
                        task: after.clone(),
                    }
                });
                if restored_from.is_none()
                    && before
                        .as_ref()
                        .is_some_and(|task| task.status != TaskStatus::Done)
                    && after.status == TaskStatus::Done
                {
                    if let Some(next) = super::create_next_recurring_occurrence(
                        tx,
                        actor,
                        identity.project,
                        after,
                        now,
                    )
                    .await?
                    {
                        changes.push(Change::TaskCreated { task: next.clone() });
                        generated.push(next);
                    }
                }
            } else if let Some(before) = before {
                let version = before.version.checked_add(1).ok_or(ApiError::Internal)?;
                sqlx::query("UPDATE kshift.task SET deleted_at = $3, deleted_by = $4, updated_at = $3, updated_by = $4, version = $5 WHERE id = $1 AND project_id = $2")
                    .bind(before.id).bind(identity.project).bind(now).bind(actor.id).bind(to_i64(version, "task version")?).execute(&mut **tx).await.map_err(|e| command_database_error(e, "delete rollback task"))?;
                changes.push(Change::TaskDeleted { task_id: before.id });
            }
        }
        if restored_from.is_some() {
            for (_, after, _) in &mutations {
                if let Some(after) = after {
                    replace_task_relations(
                        tx,
                        after.id,
                        &after.assignee_ids,
                        &after.dependency_task_ids,
                    )
                    .await?;
                }
            }
        }
        let revision = bump_revision(tx, identity.project, before_revision, now).await?;
        let event = ChangeEvent {
            project_id: identity.project,
            revision,
            schema_version: SCHEMA_VERSION,
            command_id: identity.command,
            occurred_at: now,
            changes,
        };
        insert_event(tx, &event, self.inner.settings.retention_days).await?;
        for (before, after, _) in &mutations {
            let id = after
                .as_ref()
                .or(before.as_ref())
                .ok_or(ApiError::Internal)?
                .id;
            insert_plan_audit(tx, &commit, "task", id, before.as_ref(), after.as_ref()).await?;
        }
        for task in &generated {
            insert_plan_audit(tx, &commit, "task", task.id, None, Some(task)).await?;
        }
        if mutations.is_empty() || restored_from.is_some() {
            insert_plan_audit(tx, &commit, "project", identity.project, None, None).await?;
        }
        let access = load_authorized_project(tx, actor, identity.project, false).await?;
        let (mut plan, tasks) = project_plan(tx, access.project).await?;
        // The core's provisional history is replaced with the actual committed projection.
        metadata.history.retain(|entry| entry.revision != revision);
        metadata.project.revision = revision;
        overlay_plan_metadata(&mut plan, metadata);
        plan.history = load_plan_history(tx, identity.project).await?;
        persist_normalized_metadata(tx, &plan).await?;
        retain(tx, &plan, &tasks, actor, action, summary, restored_from).await?;
        Ok(plan)
    }
}

async fn persist_normalized_metadata(
    tx: &mut Transaction<'_, Postgres>,
    plan: &PlanDepthSnapshot,
) -> Result<(), ApiError> {
    let project_id = project_identifier(&plan.project.id)?;
    for task in &plan.tasks {
        let task_id = parse_uuid(&task.id, "task.id")?;
        let position = task.position;
        let estimate = i32::try_from(task.estimate_minutes).map_err(|_| ApiError::Internal)?;
        let result = sqlx::query(
            "UPDATE kshift.task
             SET plan_position = $3, estimate_minutes = $4
             WHERE id = $1 AND project_id = $2 AND deleted_at IS NULL",
        )
        .bind(task_id)
        .bind(project_id)
        .bind(position)
        .bind(estimate)
        .execute(&mut **tx)
        .await
        .map_err(|error| database_error(error, "persist normalized task plan metadata"))?;
        if result.rows_affected() != 1 {
            return Err(ApiError::Internal);
        }
    }

    for event in &plan.reschedules {
        let occurred_at = DateTime::parse_from_rfc3339(&event.occurred_at)
            .map_err(|_| ApiError::Internal)?
            .with_timezone(&Utc);
        sqlx::query(
            "INSERT INTO kshift.plan_task_reschedule (
                id, project_id, task_id, revision, previous_starts_on,
                previous_due_on, new_starts_on, new_due_on, delay_days,
                was_overdue_at_change, reason, actor_id, occurred_at
             ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13)
             ON CONFLICT DO NOTHING",
        )
        .bind(parse_uuid(&event.id, "reschedule.id")?)
        .bind(project_id)
        .bind(parse_uuid(&event.task_id, "reschedule.task_id")?)
        .bind(to_i64(event.revision, "reschedule revision")?)
        .bind(event.previous_starts_on)
        .bind(event.previous_due_on)
        .bind(event.new_starts_on)
        .bind(event.new_due_on)
        .bind(event.delay_days)
        .bind(event.was_overdue_at_change)
        .bind(&event.reason)
        .bind(parse_uuid(&event.actor_id, "reschedule.actor_id")?)
        .bind(occurred_at)
        .execute(&mut **tx)
        .await
        .map_err(|error| database_error(error, "persist normalized reschedule fact"))?;
    }

    let attachment_sha: HashMap<_, _> = plan
        .attachments
        .iter()
        .map(|attachment| (attachment.id.as_str(), attachment.sha256.as_str()))
        .collect();
    for link in &plan.attachment_links {
        let Some(sha256) = attachment_sha.get(link.attachment_id.as_str()) else {
            continue;
        };
        sqlx::query(
            "INSERT INTO kshift.plan_attachment_link (project_id, sha256, task_id)
             SELECT $1, $2, $3
             WHERE EXISTS (
                 SELECT 1 FROM kshift.plan_attachment
                 WHERE project_id = $1 AND sha256 = $2
             )
             ON CONFLICT DO NOTHING",
        )
        .bind(project_id)
        .bind(*sha256)
        .bind(parse_uuid(&link.task_id, "attachment_link.task_id")?)
        .execute(&mut **tx)
        .await
        .map_err(|error| database_error(error, "persist normalized attachment link"))?;
    }
    Ok(())
}

fn project_identifier(value: &str) -> Result<Uuid, ApiError> {
    parse_uuid(value, "project.id")
}

#[derive(sqlx::FromRow)]
struct TaskPlanMetadataRow {
    id: Uuid,
    plan_position: i64,
    estimate_minutes: i32,
}

#[derive(sqlx::FromRow)]
struct PlanRescheduleRow {
    id: Uuid,
    task_id: Uuid,
    revision: i64,
    previous_starts_on: NaiveDate,
    previous_due_on: NaiveDate,
    new_starts_on: NaiveDate,
    new_due_on: NaiveDate,
    delay_days: i64,
    was_overdue_at_change: bool,
    reason: String,
    actor_id: Uuid,
    occurred_at: DateTime<Utc>,
}

impl PlanRescheduleRow {
    fn into_domain(self) -> PlanTaskReschedule {
        PlanTaskReschedule {
            id: self.id.to_string(),
            task_id: self.task_id.to_string(),
            revision: self.revision as u64,
            previous_starts_on: self.previous_starts_on,
            previous_due_on: self.previous_due_on,
            new_starts_on: self.new_starts_on,
            new_due_on: self.new_due_on,
            delay_days: self.delay_days,
            was_overdue_at_change: self.was_overdue_at_change,
            reason: self.reason,
            actor_id: self.actor_id.to_string(),
            occurred_at: self.occurred_at.to_rfc3339(),
        }
    }
}

#[derive(sqlx::FromRow)]
struct PlanAttachmentRow {
    sha256: String,
    media_type: String,
    byte_size: i64,
    filename: String,
}

impl PlanAttachmentRow {
    fn into_domain(self) -> kshift_core::AttachmentMetadata {
        kshift_core::AttachmentMetadata {
            id: attachment_id(&self.sha256),
            sha256: self.sha256,
            media_type: self.media_type,
            byte_size: self.byte_size as u64,
            filename: self.filename,
        }
    }
}

#[derive(sqlx::FromRow)]
struct PlanAttachmentLinkRow {
    sha256: String,
    task_id: Uuid,
}

impl PlanAttachmentLinkRow {
    fn into_domain(self) -> kshift_core::AttachmentLink {
        kshift_core::AttachmentLink {
            attachment_id: attachment_id(&self.sha256),
            task_id: self.task_id.to_string(),
        }
    }
}

fn attachment_id(sha256: &str) -> String {
    let mut value = String::with_capacity(32);
    value.push_str(&sha256[..8]);
    value.push('-');
    value.push_str(&sha256[8..12]);
    value.push('-');
    value.push_str(&sha256[12..16]);
    value.push('-');
    value.push_str(&sha256[16..20]);
    value.push('-');
    value.push_str(&sha256[20..32]);
    value
}

async fn persist_plan_task(
    tx: &mut Transaction<'_, Postgres>,
    task: &Task,
    completion: Option<Option<DateTime<Utc>>>,
) -> Result<(), ApiError> {
    let (time_block_start, time_block_duration) = match task.time_block {
        None => (None, None),
        Some(block) => (
            Some(i16::try_from(block.start_minute).map_err(|_| ApiError::Internal)?),
            Some(i16::try_from(block.duration_minutes).map_err(|_| ApiError::Internal)?),
        ),
    };
    let reminder_minutes_before = task
        .reminder_minutes_before
        .map(i16::try_from)
        .transpose()
        .map_err(|_| ApiError::Internal)?;
    let travel_minutes_before = task
        .travel_minutes_before
        .map(i16::try_from)
        .transpose()
        .map_err(|_| ApiError::Internal)?;
    let result = sqlx::query("UPDATE kshift.task SET title = $3, description_markdown = $4, completed_at = CASE WHEN $15 THEN $16 WHEN $5 <> 'done' THEN NULL WHEN status <> 'done' THEN $14 ELSE completed_at END, status = $5, priority = $6, planned_on = $7, starts_on = $8, due_on = $9, tags = $10, parent_task_id = $11, version = $12, updated_by = $13, updated_at = $14, deleted_at = NULL, deleted_by = NULL, time_block_start_minute = $17, time_block_duration_minutes = $18, reminder_minutes_before = $19, repeat_rule = $20, travel_minutes_before = $21 WHERE id = $1 AND project_id = $2")
        .bind(task.id).bind(task.project_id).bind(&task.title).bind(&task.description_markdown).bind(status_to_db(task.status)).bind(priority_to_db(task.priority))
        .bind(task.planned_on).bind(task.starts_on).bind(task.due_on).bind(&task.tags).bind(task.parent_task_id).bind(to_i64(task.version, "task version")?)
        .bind(task.updated_by).bind(task.updated_at).bind(completion.is_some()).bind(completion.flatten())
        .bind(time_block_start).bind(time_block_duration).bind(reminder_minutes_before)
        .bind(task.repeat_rule.map(|rule| rule.as_str().to_owned()))
        .bind(travel_minutes_before)
        .execute(&mut **tx).await.map_err(|e| command_database_error(e, "write authoritative plan task"))?;
    if result.rows_affected() != 1 {
        return Err(ApiError::Internal);
    }
    Ok(())
}

async fn insert_plan_audit(
    tx: &mut Transaction<'_, Postgres>,
    commit: &PlanCommit<'_>,
    entity_type: &str,
    id: Uuid,
    before: Option<&Task>,
    after: Option<&Task>,
) -> Result<(), ApiError> {
    let audit_data = if let Some(after) = after {
        serde_json::to_value(after).map_err(|_| ApiError::Internal)?
    } else {
        serde_json::json!({ "summary": commit.summary, "restored_from_revision": commit.restored_from })
    };
    let before = before
        .map(serde_json::to_value)
        .transpose()
        .map_err(|_| ApiError::Internal)?;
    sqlx::query("INSERT INTO kshift.audit_log (id, project_id, actor_id, client_id, command_id, command_name, entity_type, entity_id, before_data, after_data, occurred_at, project_revision) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12)")
        .bind(Uuid::new_v4()).bind(commit.identity.project).bind(commit.actor.id).bind(commit.identity.client).bind(commit.identity.command).bind(commit.action).bind(entity_type).bind(id).bind(before).bind(audit_data).bind(commit.now).bind(to_i64(commit.before_revision + 1, "audit revision")?)
        .execute(&mut **tx).await.map_err(|e| database_error(e, "insert plan audit"))?;
    Ok(())
}
