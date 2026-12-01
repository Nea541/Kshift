//! R3 transports use the same project lock, task facts, result table and outbox as ordinary writes.
use std::collections::{HashMap, HashSet};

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
        let access = load_authorized_project(tx, actor, event.project_id, false).await?;
        let (snapshot, tasks) = load_plan(tx, access.project).await?;
        retain(tx, &snapshot, &tasks, actor, name, name, None).await
    }

    pub(super) async fn get_plan_depth_snapshot_inner(
        &self,
        request: Request<v1::GetPlanDepthSnapshotRequest>,
        _: Uuid,
    ) -> Result<v1::GetPlanDepthSnapshotResponse, ApiError> {
        let _permit = self.acquire_rpc_slot().await?;
        let actor = self.authenticate(&request).await?;
        let id = parse_uuid(&request.into_inner().project_id, "project_id")?;
        let mut tx = self.read_transaction().await?;
        let access = load_authorized_project(&mut tx, &actor, id, false).await?;
        let (snapshot, _) = load_plan(&mut tx, access.project).await?;
        Ok(v1::GetPlanDepthSnapshotResponse {
            snapshot: Some(plan_depth_snapshot_to_proto(&snapshot)),
            actor_role: plan_actor_role_to_proto(plan_actor_role_from_project(access.role)) as i32,
        })
    }

    pub(super) async fn get_plan_depth_report_inner(
        &self,
        request: Request<v1::GetPlanDepthReportRequest>,
        _: Uuid,
    ) -> Result<v1::GetPlanDepthReportResponse, ApiError> {
        let _permit = self.acquire_rpc_slot().await?;
        let actor = self.authenticate(&request).await?;
        let request = request.into_inner();
        let id = parse_uuid(&request.project_id, "project_id")?;
        let range = ReportRange {
            starts_on: parse_date(&request.starts_on, "starts_on")?,
            ends_on: parse_date(&request.ends_on, "ends_on")?,
        };
        let today = parse_date(&request.today, "today")?;
        let mut tx = self.read_transaction().await?;
        let access = load_authorized_project(&mut tx, &actor, id, false).await?;
        let (snapshot, _) = load_plan(&mut tx, access.project).await?;
        let report = PlanDepthStore::new(snapshot)
            .and_then(|store| store.report(&range, today))
            .map_err(plan_error_to_api)?;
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
        let project = parse_uuid(&request.project_id, "project_id")?;
        let root = parse_uuid(&request.root_task_id, "root_task_id")?;
        let mut tx = self.read_transaction().await?;
        let access = load_authorized_project(&mut tx, &actor, project, false).await?;
        require_plan_role(access.role, false)?;
        let revision = access.project.current_revision_u64()?;
        check_expected_revision(revision, request.expected_revision)?;
        let tasks = load_project_tasks(&mut tx, project).await?;
        let changes = schedule::linked_changes(
            project,
            &tasks,
            root,
            parse_date(&request.starts_on, "starts_on")?,
            parse_date(&request.due_on, "due_on")?,
        )
        .map_err(|error| ApiError::InvalidArgument(error.into()))?;
        let mut preview = v1::LinkedReschedulePreview {
            project_id: project.to_string(),
            root_task_id: root.to_string(),
            source_revision: revision,
            changes: changes.iter().map(change_to_wire).collect(),
            expires_at_unix_seconds: Utc::now().timestamp() + PREVIEW_SECONDS,
            confirmation_token: String::new(),
        };
        preview.confirmation_token =
            hex::encode(self.preview_mac(actor.id, &preview).finalize().into_bytes());
        Ok(preview)
    }

    fn preview_mac(&self, actor: Uuid, preview: &v1::LinkedReschedulePreview) -> Hmac<Sha256> {
        let mut mac =
            Hmac::<Sha256>::new_from_slice(&self.inner.preview_key).expect("valid HMAC key");
        mac.update(actor.as_bytes());
        let mut unsigned = preview.clone();
        unsigned.confirmation_token.clear();
        mac.update(&unsigned.encode_to_vec());
        mac
    }

    pub(super) async fn execute_linked(
        &self,
        request: Request<v1::ExecuteLinkedRescheduleRequest>,
    ) -> Result<v1::ExecuteLinkedRescheduleResponse, ApiError> {
        let _permit = self.acquire_rpc_slot().await?;
        let actor = self.authenticate(&request).await?;
        let _write = self.acquire_write_slot()?;
        let request = request.into_inner();
        let mut preview = request
            .preview
            .ok_or_else(|| ApiError::InvalidArgument("confirmed preview is required".into()))?;
        let project = parse_uuid(&preview.project_id, "project_id")?;
        let root = parse_uuid(&preview.root_task_id, "root_task_id")?;
        let identity = WriteIdentity {
            client: non_nil(&request.client_id, "client_id")?,
            command: non_nil(&request.command_id, "command_id")?,
            project,
        };
        let reason = normalize_reason(&request.reason)?;
        normalize_preview(&mut preview, project, root)?;
        let digest = command_digest(b"linked_reschedule", &(preview.encode_to_vec(), reason));
        tokio::time::timeout(self.inner.settings.timeouts.write_transaction, async {
            let mut tx = self
                .inner
                .pool
                .begin()
                .await
                .map_err(|e| database_error(e, "begin linked command"))?;
            let (access, replay) =
                begin_plan_command(&mut tx, &actor, identity, &digest, false).await?;
            if let Some(replay) = replay {
                return decode_replay(replay);
            }
            let revision = access.project.current_revision_u64()?;
            check_expected_revision(revision, preview.source_revision)?;
            let signature =
                hex::decode(&preview.confirmation_token).map_err(|_| conflict(revision))?;
            if preview.expires_at_unix_seconds <= Utc::now().timestamp()
                || self
                    .preview_mac(actor.id, &preview)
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
                &actor,
                "baseline",
                "Authority before linked command",
                None,
            )
            .await?;
            let root_change = preview
                .changes
                .iter()
                .find(|change| change.task_id == preview.root_task_id)
                .ok_or_else(|| conflict(revision))?;
            let changes = schedule::linked_changes(
                project,
                &tasks,
                root,
                parse_date(&root_change.new_starts_on, "starts_on")?,
                parse_date(&root_change.new_due_on, "due_on")?,
            )
            .map_err(|_| conflict(revision))?;
            if !changes
                .iter()
                .map(change_to_wire)
                .eq(preview.changes.iter().cloned())
            {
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
                let history = PlanTaskReschedule {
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
                    reason: reason.into(),
                    actor_id: actor.id.to_string(),
                    occurred_at: now.to_rfc3339(),
                };
                snapshot.reschedules.push(history);
                mutations.push((Some(before.clone()), Some(after), None));
            }
            let response = v1::ExecuteLinkedRescheduleResponse {
                committed_revision: new_revision,
                changes: preview.changes,
            };
            let commit = PlanCommit {
                actor: &actor,
                identity,
                before_revision: revision,
                action: "linked_reschedule",
                summary: reason,
                restored_from: None,
                now,
            };
            self.commit_plan(&mut tx, commit, snapshot, mutations)
                .await?;
            store_command_result(
                &mut tx,
                identity.client,
                identity.command,
                project,
                actor.id,
                &digest,
                response.encode_to_vec(),
            )
            .await?;
            tx.commit()
                .await
                .map_err(|e| database_error(e, "commit linked reschedule"))?;
            Ok(response)
        })
        .await
        .map_err(|_| ApiError::DeadlineExceeded)?
    }

    pub(super) async fn execute_plan_depth_command_inner(
        &self,
        request: Request<v1::ExecutePlanDepthCommandRequest>,
        _: Uuid,
    ) -> Result<v1::ExecutePlanDepthCommandResponse, ApiError> {
        let _permit = self.acquire_rpc_slot().await?;
        let actor = self.authenticate(&request).await?;
        let _write = self.acquire_write_slot()?;
        let mut input = parse_execute_plan_depth_command(request.get_ref())?;
        normalize_legacy(&mut input.command)?;
        let raw_client = &request.get_ref().client_id;
        // Old R3 clients only had request_id. Keep that namespace separate from installation IDs.
        let client = if raw_client.is_empty() {
            Uuid::nil()
        } else {
            non_nil(raw_client, "client_id")?
        };
        let identity = WriteIdentity {
            client,
            command: input.request_id,
            project: input.project_id,
        };
        let digest = command_digest(b"plan_depth", &(input.expected_revision, &input.command));
        tokio::time::timeout(self.inner.settings.timeouts.write_transaction, async {
            let mut tx = self
                .inner
                .pool
                .begin()
                .await
                .map_err(|e| database_error(e, "begin R3 command"))?;
            let rollback = match &input.command {
                PlanCommand::Rollback {
                    target_revision, ..
                } => Some(*target_revision),
                _ => None,
            };
            let (access, replay) =
                begin_plan_command(&mut tx, &actor, identity, &digest, rollback.is_some()).await?;
            if let Some(replay) = replay {
                return decode_replay(replay);
            }
            let revision = access.project.current_revision_u64()?;
            check_expected_revision(revision, input.expected_revision)?;
            let role = plan_actor_role_from_project(access.role);
            let (mut before, tasks) = load_plan(&mut tx, access.project).await?;
            retain(
                &mut tx,
                &before,
                &tasks,
                &actor,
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
                            // v2 projected updated_at as completion; it is not proof.
                            for task in &mut plan.tasks {
                                task.completed_at = None;
                            }
                        }
                        plan
                    })
                    .collect(),
            )
            .map_err(plan_error_to_api)?;
            let response = plan.execute(&PlanCommandEnvelope {
                request_id: Uuid::new_v4().to_string(),
                project_id: identity.project,
                expected_revision: revision,
                actor_id: actor.id.to_string(),
                actor_role: role,
                command: input.command.clone(),
            });
            if let Some(error) = response.error {
                return Err(plan_error_to_api(error));
            }
            let metadata = response
                .snapshot
                .history
                .first()
                .cloned()
                .ok_or(ApiError::Internal)?;
            let now = durable_timestamp(Utc::now());
            let mutations = match &input.command {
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
                actor: &actor,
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
            let wire = plan_command_response_to_proto(
                &PlanCommandResponse {
                    ok: true,
                    request_id: identity.command.to_string(),
                    snapshot,
                    affected_task_ids: response.affected_task_ids,
                    error: None,
                },
                role,
            );
            store_command_result(
                &mut tx,
                identity.client,
                identity.command,
                identity.project,
                actor.id,
                &digest,
                wire.encode_to_vec(),
            )
            .await?;
            tx.commit()
                .await
                .map_err(|e| database_error(e, "commit R3 command"))?;
            Ok(wire)
        })
        .await
        .map_err(|_| ApiError::DeadlineExceeded)?
    }

    pub(super) async fn get_predictions(
        &self,
        request: Request<v1::GetPlanPredictionsRequest>,
    ) -> Result<v1::GetPlanPredictionsResponse, ApiError> {
        let _permit = self.acquire_rpc_slot().await?;
        let actor = self.authenticate(&request).await?;
        let request = request.into_inner();
        let project = parse_uuid(&request.project_id, "project_id")?;
        if request.task_ids.is_empty() || request.task_ids.len() > schedule::MAX_PREDICTION_TASKS {
            return Err(ApiError::InvalidArgument(
                "provide between 1 and 50 prediction task IDs".into(),
            ));
        }
        let ids = request
            .task_ids
            .iter()
            .map(|id| non_nil(id, "task_id"))
            .collect::<Result<Vec<_>, _>>()?;
        if ids.iter().collect::<HashSet<_>>().len() != ids.len() {
            return Err(ApiError::InvalidArgument(
                "duplicate prediction task IDs".into(),
            ));
        }
        let mut tx = self.read_transaction().await?;
        let access = load_authorized_project(&mut tx, &actor, project, false).await?;
        let revision = access.project.current_revision_u64()?;
        check_expected_revision(revision, request.expected_revision)?;
        let tasks = load_project_tasks(&mut tx, project).await?;
        let task_ids: HashSet<_> = tasks.iter().map(|task| task.id).collect();
        if ids.iter().any(|id| !task_ids.contains(id)) {
            return Err(ApiError::NotFound("task not found".into()));
        }
        let completion = load_completion(&mut tx, project).await?;
        let tz: chrono_tz::Tz = access
            .project
            .time_zone
            .parse()
            .map_err(|_| ApiError::Internal)?;
        let as_of = Utc::now().with_timezone(&tz).date_naive();
        let outcomes = schedule::predict_schedule(&tasks, &completion, tz, as_of, &ids);
        Ok(v1::GetPlanPredictionsResponse {
            source_revision: revision,
            as_of_date: as_of.to_string(),
            algorithm_version: schedule::PREDICTION_ALGORITHM.into(),
            predictions: ids
                .into_iter()
                .zip(outcomes)
                .map(|(id, outcome)| prediction_to_wire(id, outcome))
                .collect(),
        })
    }
}

fn command_digest(tag: &[u8], value: &impl serde::Serialize) -> Vec<u8> {
    let mut hash = Sha256::new();
    hash.update(b"kshift-command/v1\0");
    hash.update(tag);
    hash.update([0]);
    hash.update(serde_json::to_vec(value).expect("typed command serializes"));
    hash.finalize().to_vec()
}

async fn begin_plan_command(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    key: WriteIdentity,
    digest: &[u8],
    admin: bool,
) -> Result<(ProjectAccessRow, Option<Vec<u8>>), ApiError> {
    lock_command_key(tx, key.client, key.command).await?;
    load_authorized_project(tx, actor, key.project, true).await?;
    // Re-read membership after the project lock: a concurrent member change may
    // have committed while the first SELECT was waiting on that lock.
    let access = load_authorized_project(tx, actor, key.project, false).await?;
    require_plan_role(access.role, admin)?;
    let stored = load_existing_result(tx, key.client, key.command).await?;
    if let Some(stored) = stored {
        if stored.actor_id != actor.id
            || stored.project_id != key.project
            || stored.request_digest != digest
        {
            return Err(ApiError::AlreadyExists(
                "command_id was already used with a different request".into(),
            ));
        }
        return Ok((access, Some(stored.response_payload)));
    }
    // The v2 record proves the request identity was spent but cannot attest
    // its original normalized content. Never return it or run it as new.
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

fn require_plan_role(role: ProjectRole, admin: bool) -> Result<(), ApiError> {
    if !role.can_write() || (admin && role != ProjectRole::Admin) {
        return Err(ApiError::PermissionDenied);
    }
    Ok(())
}

fn decode_replay<M: Message + Default>(payload: Vec<u8>) -> Result<M, ApiError> {
    M::decode(payload.as_slice()).map_err(|_| ApiError::Internal)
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
    Ok((plan, project.tasks))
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
    let archived = kshift_plan_store::latest_checkpoint(tx, project.id)
        .await
        .map_err(|e| database_error(e, "load retained plan metadata"))?;
    let (mut plan, tasks) = project_plan(tx, project).await?;
    if let Some(archived) = archived {
        overlay_plan_metadata(&mut plan, archived);
    } else {
        plan.history.reverse();
    }
    Ok((plan, tasks))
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
        if mutations.is_empty() || restored_from.is_some() {
            insert_plan_audit(tx, &commit, "project", identity.project, None, None).await?;
        }
        let access = load_authorized_project(tx, actor, identity.project, false).await?;
        let (mut plan, tasks) = project_plan(tx, access.project).await?;
        // The core's provisional history is replaced with the actual committed projection.
        metadata.history.retain(|entry| entry.revision != revision);
        metadata.project.revision = revision;
        overlay_plan_metadata(&mut plan, metadata);
        plan.history.insert(
            0,
            PlanHistoryEntry {
                id: Uuid::new_v4().to_string(),
                revision,
                actor_id: actor.id.to_string(),
                action: action.into(),
                summary: summary.into(),
                occurred_at: now.to_rfc3339(),
                restored_from_revision: restored_from,
                content_sha256: plan.content_sha256(),
            },
        );
        plan.history.truncate(100);
        retain(tx, &plan, &tasks, actor, action, summary, restored_from).await?;
        Ok(plan)
    }
}

async fn persist_plan_task(
    tx: &mut Transaction<'_, Postgres>,
    task: &Task,
    completion: Option<Option<DateTime<Utc>>>,
) -> Result<(), ApiError> {
    let result = sqlx::query("UPDATE kshift.task SET title = $3, description_markdown = $4, completed_at = CASE WHEN $15 THEN $16 WHEN $5 <> 'done' THEN NULL WHEN status <> 'done' THEN $14 ELSE completed_at END, status = $5, priority = $6, planned_on = $7, starts_on = $8, due_on = $9, tags = $10, parent_task_id = $11, version = $12, updated_by = $13, updated_at = $14, deleted_at = NULL, deleted_by = NULL WHERE id = $1 AND project_id = $2")
        .bind(task.id).bind(task.project_id).bind(&task.title).bind(&task.description_markdown).bind(status_to_db(task.status)).bind(priority_to_db(task.priority))
        .bind(task.planned_on).bind(task.starts_on).bind(task.due_on).bind(&task.tags).bind(task.parent_task_id).bind(to_i64(task.version, "task version")?)
        .bind(task.updated_by).bind(task.updated_at).bind(completion.is_some()).bind(completion.flatten())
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
