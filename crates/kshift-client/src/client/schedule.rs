use domain::schedule::{Prediction, PredictionBasis, UnknownReason};

use super::*;

/// One typed scheduling outcome for a requested task.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct TaskPrediction {
    /// Task identity.
    pub task_id: Uuid,
    /// Calculated, unknown, or not applicable.
    pub outcome: Prediction,
}

/// Prediction data pinned to a single authorized snapshot and natural date.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct PlanPredictions {
    /// Project revision used by the server.
    pub source_revision: u64,
    /// Calculation date in the project time zone.
    pub as_of_date: NaiveDate,
    /// Version of the server-side algorithm.
    pub algorithm_version: String,
    /// Results in the requested order.
    pub predictions: Vec<TaskPrediction>,
}

macro_rules! schedule_rpc {
    ($self:ident, $payload:ident, $deadline:ident, $cancel:ident, $rpc:ident) => {{
        let token = $self.required_token().await?;
        let deadline_at = Instant::now()
            .checked_add($self.config.effective_deadline($deadline))
            .ok_or(ClientError::DeadlineExceeded)?;
        retry_with_deadline(
            $self.config.retry_policy(),
            deadline_at,
            $cancel,
            |remaining| {
                let mut service = $self.service.clone();
                let request = $self.request($payload.clone(), remaining, &token);
                async move {
                    service
                        .$rpc(request?)
                        .await
                        .map(Response::into_inner)
                        .map_err(|status| {
                            if status.code() == tonic::Code::Unimplemented {
                                ClientError::FailedPrecondition(
                                    "server does not support this scheduling capability".into(),
                                )
                            } else {
                                ClientError::from(status)
                            }
                        })
                }
            },
        )
        .await
        .map_err(|error| normalize_deadline_error(error, deadline_at))
    }};
}
use tonic::Response;

impl KshiftClient {
    /// Fetch a bounded linked reschedule preview without mutating the project.
    pub async fn preview_linked_reschedule(
        &self,
        payload: &v1::PreviewLinkedRescheduleRequest,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<v1::LinkedReschedulePreview, ClientError> {
        let preview = schedule_rpc!(self, payload, deadline, cancel, preview_linked_reschedule)?
            .preview
            .ok_or_else(invalid_response)?;
        if schedule_id(&preview.project_id)? != schedule_id(&payload.project_id)?
            || schedule_id(&preview.root_task_id)? != schedule_id(&payload.root_task_id)?
            || preview.source_revision != payload.expected_revision
            || !(1..=50).contains(&preview.changes.len())
        {
            return Err(invalid_response());
        }
        Ok(preview)
    }

    /// Submit exactly the confirmed linked command. Retries reuse its identity and preview.
    pub async fn execute_linked_reschedule(
        &self,
        payload: &v1::ExecuteLinkedRescheduleRequest,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<v1::ExecuteLinkedRescheduleResponse, ClientError> {
        let response = schedule_rpc!(self, payload, deadline, cancel, execute_linked_reschedule)?;
        let preview = payload.preview.as_ref().ok_or_else(invalid_response)?;
        let mut confirmed = preview.changes.clone();
        for task in &mut confirmed {
            task.task_id = schedule_id(&task.task_id)?.to_string();
        }
        confirmed.sort_by(|left, right| left.task_id.cmp(&right.task_id));
        if Some(response.committed_revision) != preview.source_revision.checked_add(1)
            || confirmed != response.changes
        {
            return Err(invalid_response());
        }
        Ok(response)
    }

    /// Read server predictions; never derives schedule facts in the client.
    pub async fn get_plan_predictions(
        &self,
        payload: &v1::GetPlanPredictionsRequest,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<PlanPredictions, ClientError> {
        let response = schedule_rpc!(self, payload, deadline, cancel, get_plan_predictions)?;
        if response.source_revision != payload.expected_revision
            || response.predictions.len() != payload.task_ids.len()
            || response.algorithm_version.is_empty()
        {
            return Err(invalid_response());
        }
        let predictions = response
            .predictions
            .into_iter()
            .zip(&payload.task_ids)
            .map(|(value, expected)| {
                let task_id = schedule_id(&value.task_id)?;
                if task_id != schedule_id(expected)? {
                    return Err(invalid_response());
                }
                Ok(TaskPrediction {
                    task_id,
                    outcome: decode_outcome(value.outcome.ok_or_else(invalid_response)?)?,
                })
            })
            .collect::<Result<_, ClientError>>()?;
        Ok(PlanPredictions {
            source_revision: response.source_revision,
            as_of_date: schedule_date(&response.as_of_date)?,
            algorithm_version: response.algorithm_version,
            predictions,
        })
    }
}

fn decode_outcome(outcome: v1::plan_prediction::Outcome) -> Result<Prediction, ClientError> {
    use v1::{
        calculated_plan_prediction::Basis, plan_prediction::Outcome,
        unknown_plan_prediction::Reason,
    };
    Ok(match outcome {
        Outcome::NotApplicable(_) => Prediction::NotApplicable,
        Outcome::Unknown(value) => Prediction::Unknown {
            task_id: schedule_id(&value.task_id)?,
            reason: match Reason::try_from(value.reason).map_err(|_| invalid_response())? {
                Reason::InvalidPlanDates => UnknownReason::InvalidPlanDates,
                Reason::MissingCompletion => UnknownReason::MissingCompletion,
                Reason::MissingPredecessor => UnknownReason::MissingPredecessor,
                Reason::DependencyCycle => UnknownReason::DependencyCycle,
                Reason::DateOverflow => UnknownReason::DateOverflow,
                Reason::BudgetExceeded => UnknownReason::BudgetExceeded,
                Reason::Unspecified => return Err(invalid_response()),
            },
        },
        Outcome::Calculated(value) => Prediction::Calculated {
            earliest_start: schedule_date(&value.earliest_start)?,
            earliest_finish: schedule_date(&value.earliest_finish)?,
            predicted_delay_days: value.predicted_delay_days,
            basis: match value.basis.ok_or_else(invalid_response)? {
                Basis::CurrentStart(_) => PredictionBasis::CurrentStart,
                Basis::AsOfDate(_) => PredictionBasis::AsOfDate,
                Basis::Predecessor(value) => PredictionBasis::Predecessor {
                    task_id: schedule_id(&value.task_id)?,
                    finish: schedule_date(&value.finish)?,
                },
            },
        },
    })
}
fn schedule_date(value: &str) -> Result<NaiveDate, ClientError> {
    NaiveDate::parse_from_str(value, "%Y-%m-%d").map_err(|_| invalid_response())
}
fn schedule_id(value: &str) -> Result<Uuid, ClientError> {
    value.parse().map_err(|_| invalid_response())
}
fn invalid_response() -> ClientError {
    ClientError::Protocol("invalid scheduling response".into())
}
