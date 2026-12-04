//! GitHub write contract and domain conversions.

use domain::github_write::{
    DiscussionWritebackPlan, GitHubIssueState, GitHubMutation, GitHubMutationKind, GitHubOperation,
    GitHubOperationErrorClass, GitHubOperationResult, GitHubOperationState,
};

use crate::{v1, ApiError};

/// Prepare the existing comment operation for the normal user-confirmed submit
/// path. No separate workflow endpoint, credentials or delivery queue is used.
impl From<DiscussionWritebackPlan> for v1::SubmitGitHubMutationRequest {
    fn from(plan: DiscussionWritebackPlan) -> Self {
        Self {
            client_id: plan.client_id.to_string(),
            command_id: plan.command_id.to_string(),
            project_id: plan.project_id.to_string(),
            binding_id: plan.binding_id.to_string(),
            // Only the target Discussion version is a write precondition; unrelated
            // repository activity must not invalidate a valid completion event.
            expected_projection_revision: None,
            mutation: Some(mutation_to_proto(&plan.mutation)),
        }
    }
}

pub fn parse_github_mutation(value: v1::GitHubMutation) -> Result<GitHubMutation, ApiError> {
    let mutation = value
        .mutation
        .ok_or_else(|| ApiError::InvalidArgument("GitHub mutation is required".to_owned()))?;
    let mutation = match mutation {
        v1::git_hub_mutation::Mutation::CreateIssue(value) => GitHubMutation::CreateIssue {
            title: value.title,
            body_markdown: value.body_markdown,
            labels: value.labels,
            assignee_logins: value.assignee_logins,
            milestone_number: value.milestone_number,
        },
        v1::git_hub_mutation::Mutation::CreateDiscussion(value) => {
            GitHubMutation::CreateDiscussion {
                category_id: value.category_id,
                title: value.title,
                body_markdown: value.body_markdown,
            }
        }
        v1::git_hub_mutation::Mutation::AddComment(value) => GitHubMutation::AddComment {
            target_object_id: super::parse_uuid(&value.target_object_id, "target_object_id")?,
            expected_source_version: value.expected_source_version,
            body_markdown: value.body_markdown,
        },
        v1::git_hub_mutation::Mutation::SetLabels(value) => GitHubMutation::SetLabels {
            target_object_id: super::parse_uuid(&value.target_object_id, "target_object_id")?,
            expected_source_version: value.expected_source_version,
            labels: value.labels,
        },
        v1::git_hub_mutation::Mutation::SetAssignees(value) => GitHubMutation::SetAssignees {
            target_object_id: super::parse_uuid(&value.target_object_id, "target_object_id")?,
            expected_source_version: value.expected_source_version,
            assignee_logins: value.assignee_logins,
        },
        v1::git_hub_mutation::Mutation::SetMilestone(value) => GitHubMutation::SetMilestone {
            target_object_id: super::parse_uuid(&value.target_object_id, "target_object_id")?,
            expected_source_version: value.expected_source_version,
            milestone_number: value.milestone_number,
        },
        v1::git_hub_mutation::Mutation::SetState(value) => GitHubMutation::SetState {
            target_object_id: super::parse_uuid(&value.target_object_id, "target_object_id")?,
            expected_source_version: value.expected_source_version,
            state: match v1::GitHubIssueState::try_from(value.state) {
                Ok(v1::GitHubIssueState::Open) => GitHubIssueState::Open,
                Ok(v1::GitHubIssueState::Closed) => GitHubIssueState::Closed,
                _ => {
                    return Err(ApiError::InvalidArgument(
                        "GitHub issue state is invalid".to_owned(),
                    ))
                }
            },
        },
        v1::git_hub_mutation::Mutation::CreatePullRequest(value) => {
            GitHubMutation::CreatePullRequest {
                title: value.title,
                body_markdown: value.body_markdown,
                head_ref: value.head_ref,
                base_ref: value.base_ref,
                draft: value.draft,
            }
        }
    };
    mutation.validate().map_err(ApiError::InvalidArgument)?;
    Ok(mutation)
}

pub fn mutation_to_proto(value: &GitHubMutation) -> v1::GitHubMutation {
    let mutation = match value {
        GitHubMutation::CreateIssue {
            title,
            body_markdown,
            labels,
            assignee_logins,
            milestone_number,
        } => v1::git_hub_mutation::Mutation::CreateIssue(v1::GitHubCreateIssueMutation {
            title: title.clone(),
            body_markdown: body_markdown.clone(),
            labels: labels.clone(),
            assignee_logins: assignee_logins.clone(),
            milestone_number: *milestone_number,
        }),
        GitHubMutation::CreateDiscussion {
            category_id,
            title,
            body_markdown,
        } => v1::git_hub_mutation::Mutation::CreateDiscussion(v1::GitHubCreateDiscussionMutation {
            category_id: category_id.clone(),
            title: title.clone(),
            body_markdown: body_markdown.clone(),
        }),
        GitHubMutation::AddComment {
            target_object_id,
            body_markdown,
            expected_source_version,
        } => v1::git_hub_mutation::Mutation::AddComment(v1::GitHubAddCommentMutation {
            target_object_id: target_object_id.to_string(),
            body_markdown: body_markdown.clone(),
            expected_source_version: expected_source_version.clone(),
        }),
        GitHubMutation::SetLabels {
            target_object_id,
            expected_source_version,
            labels,
        } => v1::git_hub_mutation::Mutation::SetLabels(v1::GitHubSetLabelsMutation {
            target_object_id: target_object_id.to_string(),
            expected_source_version: expected_source_version.clone(),
            labels: labels.clone(),
        }),
        GitHubMutation::SetAssignees {
            target_object_id,
            expected_source_version,
            assignee_logins,
        } => v1::git_hub_mutation::Mutation::SetAssignees(v1::GitHubSetAssigneesMutation {
            target_object_id: target_object_id.to_string(),
            expected_source_version: expected_source_version.clone(),
            assignee_logins: assignee_logins.clone(),
        }),
        GitHubMutation::SetMilestone {
            target_object_id,
            expected_source_version,
            milestone_number,
        } => v1::git_hub_mutation::Mutation::SetMilestone(v1::GitHubSetMilestoneMutation {
            target_object_id: target_object_id.to_string(),
            expected_source_version: expected_source_version.clone(),
            milestone_number: *milestone_number,
        }),
        GitHubMutation::SetState {
            target_object_id,
            expected_source_version,
            state,
        } => v1::git_hub_mutation::Mutation::SetState(v1::GitHubSetStateMutation {
            target_object_id: target_object_id.to_string(),
            expected_source_version: expected_source_version.clone(),
            state: match state {
                GitHubIssueState::Open => v1::GitHubIssueState::Open as i32,
                GitHubIssueState::Closed => v1::GitHubIssueState::Closed as i32,
            },
        }),
        GitHubMutation::CreatePullRequest {
            title,
            body_markdown,
            head_ref,
            base_ref,
            draft,
        } => {
            v1::git_hub_mutation::Mutation::CreatePullRequest(v1::GitHubCreatePullRequestMutation {
                title: title.clone(),
                body_markdown: body_markdown.clone(),
                head_ref: head_ref.clone(),
                base_ref: base_ref.clone(),
                draft: *draft,
            })
        }
    };
    v1::GitHubMutation {
        mutation: Some(mutation),
    }
}

pub fn operation_state_to_proto(value: GitHubOperationState) -> v1::GitHubOperationState {
    match value {
        GitHubOperationState::Pending => v1::GitHubOperationState::Pending,
        GitHubOperationState::Confirmed => v1::GitHubOperationState::Confirmed,
        GitHubOperationState::Failed => v1::GitHubOperationState::Failed,
        GitHubOperationState::Unknown => v1::GitHubOperationState::Unknown,
    }
}

pub fn mutation_kind_to_proto(value: GitHubMutationKind) -> v1::GitHubMutationKind {
    match value {
        GitHubMutationKind::CreateIssue => v1::GitHubMutationKind::CreateIssue,
        GitHubMutationKind::CreateDiscussion => v1::GitHubMutationKind::CreateDiscussion,
        GitHubMutationKind::AddComment => v1::GitHubMutationKind::AddComment,
        GitHubMutationKind::SetLabels => v1::GitHubMutationKind::SetLabels,
        GitHubMutationKind::SetAssignees => v1::GitHubMutationKind::SetAssignees,
        GitHubMutationKind::SetMilestone => v1::GitHubMutationKind::SetMilestone,
        GitHubMutationKind::SetState => v1::GitHubMutationKind::SetState,
        GitHubMutationKind::CreatePullRequest => v1::GitHubMutationKind::CreatePullRequest,
    }
}

pub fn operation_error_to_proto(value: GitHubOperationErrorClass) -> v1::GitHubOperationErrorClass {
    match value {
        GitHubOperationErrorClass::PermissionDenied => {
            v1::GitHubOperationErrorClass::PermissionDenied
        }
        GitHubOperationErrorClass::AuthorizationRequired => {
            v1::GitHubOperationErrorClass::AuthorizationRequired
        }
        GitHubOperationErrorClass::RateLimited => v1::GitHubOperationErrorClass::RateLimited,
        GitHubOperationErrorClass::Transient => v1::GitHubOperationErrorClass::Transient,
        GitHubOperationErrorClass::Validation => v1::GitHubOperationErrorClass::Validation,
        GitHubOperationErrorClass::Conflict => v1::GitHubOperationErrorClass::Conflict,
        GitHubOperationErrorClass::Ambiguous => v1::GitHubOperationErrorClass::Ambiguous,
        GitHubOperationErrorClass::InvalidResponse => {
            v1::GitHubOperationErrorClass::InvalidResponse
        }
        GitHubOperationErrorClass::Unknown => v1::GitHubOperationErrorClass::Unknown,
        GitHubOperationErrorClass::Abandoned => v1::GitHubOperationErrorClass::Abandoned,
    }
}

pub fn operation_to_proto(value: &GitHubOperation) -> v1::GitHubOperation {
    v1::GitHubOperation {
        operation_id: value.id.to_string(),
        command_id: value.command_id.to_string(),
        project_id: value.project_id.to_string(),
        binding_id: value.binding_id.to_string(),
        kind: mutation_kind_to_proto(value.kind) as i32,
        state: operation_state_to_proto(value.state) as i32,
        target_object_id: value.target_object_id.map(|id| id.to_string()),
        expected_projection_revision: value.expected_projection_revision,
        expected_source_version: value.expected_source_version.clone(),
        request_summary_json: value.request_summary.to_string(),
        attempt_count: value.attempt_count,
        retryable: value.retryable,
        requires_reconciliation: value.requires_reconciliation(),
        error_class: value
            .error_class
            .map(operation_error_to_proto)
            .map(|value| value as i32),
        error_message: value.error_message.clone(),
        result: value.result.as_ref().map(operation_result_to_proto),
        created_at: Some(super::datetime_to_timestamp(value.created_at)),
        updated_at: Some(super::datetime_to_timestamp(value.updated_at)),
        completed_at: value.completed_at.map(super::datetime_to_timestamp),
        github_actor_id: value.github_actor_id,
        github_actor_login: value.github_actor_login.clone(),
    }
}

fn operation_result_to_proto(value: &GitHubOperationResult) -> v1::GitHubOperationResult {
    v1::GitHubOperationResult {
        external_object_id: value.external_object_id.clone(),
        external_number: value.external_number,
        source_url: value.source_url.clone(),
        source_version: value.source_version.clone(),
        summary_json: value.summary.to_string(),
        response_sha256: hex::encode(value.response_sha256),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::Utc;

    #[test]
    fn issue_mutation_round_trips_across_the_typed_contract() {
        let mutation = GitHubMutation::CreateIssue {
            title: "Typed write".to_owned(),
            body_markdown: "Body".to_owned(),
            labels: vec!["type:task".to_owned()],
            assignee_logins: vec!["octocat".to_owned()],
            milestone_number: Some(3),
        };
        let proto = mutation_to_proto(&mutation);
        assert_eq!(parse_github_mutation(proto).unwrap(), mutation);
    }

    #[test]
    fn unknown_operation_preserves_actor_and_reconciliation_semantics() {
        let now = Utc::now();
        let operation = GitHubOperation {
            id: uuid::Uuid::new_v4(),
            client_id: uuid::Uuid::new_v4(),
            command_id: uuid::Uuid::new_v4(),
            project_id: uuid::Uuid::new_v4(),
            binding_id: uuid::Uuid::new_v4(),
            actor_id: uuid::Uuid::new_v4(),
            github_actor_id: Some(9001),
            github_actor_login: Some("octocat".to_owned()),
            kind: GitHubMutationKind::CreateIssue,
            state: GitHubOperationState::Unknown,
            target_object_id: None,
            expected_projection_revision: Some(7),
            expected_source_version: None,
            request_summary: serde_json::json!({"kind": "create_issue"}),
            attempt_count: 1,
            retryable: false,
            reconcile_requested: false,
            error_class: Some(GitHubOperationErrorClass::Ambiguous),
            error_message: Some("provider timeout".to_owned()),
            result: None,
            created_at: now,
            updated_at: now,
            completed_at: None,
        };
        let proto = operation_to_proto(&operation);
        assert_eq!(proto.state, v1::GitHubOperationState::Unknown as i32);
        assert!(proto.requires_reconciliation);
        assert_eq!(proto.github_actor_id, Some(9001));
        assert_eq!(proto.github_actor_login.as_deref(), Some("octocat"));
    }
}
