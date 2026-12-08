//! Canonical provider-fact normalization shared by polling and webhooks.
//!
//! Both ingestion paths must produce byte-identical `GitHubObjectData` for the
//! same provider state. Keeping the mapping in one module prevents revision
//! churn and ensures pipeline evidence sees one fact schema.

use chrono::{DateTime, Utc};
use domain::integration::GitHubObjectKind;
use serde_json::{json, Value};

use super::model::GitHubObjectData;

const MAX_FACT_BODY_BYTES: usize = 512 * 1024;

#[derive(Clone, Debug, Eq, PartialEq)]
pub(crate) struct FactError(pub &'static str);

type FactResult<T> = Result<T, FactError>;

pub(crate) fn issue_fact(value: &Value) -> FactResult<GitHubObjectData> {
    let number = required_u64(value, "number")?;
    let (source_version, updated_at) = required_timestamp(value, &["updated_at"])?;
    let body = bounded_text(
        value
            .get("body")
            .and_then(Value::as_str)
            .unwrap_or_default(),
        MAX_FACT_BODY_BYTES,
    );
    Ok(GitHubObjectData {
        kind: GitHubObjectKind::Issue,
        external_object_id: number.to_string(),
        parent_external_object_id: None,
        source_version,
        title: optional_string(value, "title"),
        workflow_state: optional_string(value, "state"),
        author_login: value
            .pointer("/user/login")
            .and_then(Value::as_str)
            .map(str::to_owned),
        source_url: required_string(value, "html_url")?,
        external_updated_at: Some(updated_at),
        metadata: json!({
            "number": number,
            "body": body.0,
            "body_is_truncated": body.1,
            "labels": string_array(value.get("labels"), "name"),
            "assignees": string_array(value.get("assignees"), "login"),
            "milestone": value.pointer("/milestone/title").and_then(Value::as_str),
            "comments": value.get("comments").and_then(Value::as_u64).unwrap_or(0),
            "issue_type": value.pointer("/type/name").and_then(Value::as_str),
            "state_reason": value.get("state_reason"),
            "created_at": value.get("created_at"),
            "closed_at": value.get("closed_at"),
            "sub_issue_count": value.pointer("/sub_issues_summary/total").and_then(Value::as_u64),
            "blocked_by_count": value.pointer("/issue_dependencies_summary/blocked_by").and_then(Value::as_u64),
        }),
        is_truncated: body.1,
    })
}

pub(crate) fn discussion_fact(value: &Value) -> FactResult<GitHubObjectData> {
    let id = discussion_identity(value)?;
    let (source_version, updated_at) = required_timestamp(value, &["updatedAt", "updated_at"])?;
    let body = bounded_text(
        value
            .get("body")
            .and_then(Value::as_str)
            .unwrap_or_default(),
        MAX_FACT_BODY_BYTES,
    );
    let answer_chosen_at = value
        .get("answerChosenAt")
        .or_else(|| value.get("answer_chosen_at"));
    let is_answered = value
        .get("isAnswered")
        .and_then(Value::as_bool)
        .unwrap_or_else(|| answer_chosen_at.is_some_and(|value| !value.is_null()));
    let workflow_state = value
        .get("state")
        .and_then(Value::as_str)
        .map(str::to_owned)
        .or_else(|| {
            value
                .get("closed")
                .and_then(Value::as_bool)
                .map(|closed| if closed { "closed" } else { "open" }.to_owned())
        });
    Ok(GitHubObjectData {
        kind: GitHubObjectKind::Discussion,
        external_object_id: id,
        parent_external_object_id: None,
        source_version,
        title: optional_string(value, "title"),
        workflow_state,
        author_login: value
            .pointer("/author/login")
            .or_else(|| value.pointer("/user/login"))
            .and_then(Value::as_str)
            .map(str::to_owned),
        source_url: discussion_source_url(value)?,
        external_updated_at: Some(updated_at),
        metadata: json!({
            "number": value.get("number").and_then(Value::as_u64),
            "body": body.0,
            "body_is_truncated": body.1,
            "category": value.pointer("/category/name").and_then(Value::as_str),
            "created_at": value.get("createdAt").or_else(|| value.get("created_at")),
            "closed_at": value.get("closedAt").or_else(|| value.get("closed_at")),
            "is_answered": is_answered,
            "answer_chosen_at": answer_chosen_at,
            "answer_url": value
                .pointer("/answer/url")
                .or_else(|| value.get("answer_html_url"))
                .or_else(|| value.get("answer_url")),
        }),
        is_truncated: body.1,
    })
}

fn discussion_identity(value: &Value) -> FactResult<String> {
    for field in ["id", "node_id"] {
        if let Some(identity) = value
            .get(field)
            .and_then(Value::as_str)
            .filter(|identity| !identity.trim().is_empty())
        {
            return Ok(identity.to_owned());
        }
    }
    value
        .get("id")
        .and_then(Value::as_u64)
        .map(|identity| identity.to_string())
        .ok_or(FactError("required provider identity is missing"))
}

fn discussion_source_url(value: &Value) -> FactResult<String> {
    ["url", "html_url"]
        .iter()
        .find_map(|field| {
            value
                .get(*field)
                .and_then(Value::as_str)
                .filter(|url| !url.trim().is_empty())
        })
        .map(str::to_owned)
        .ok_or(FactError("discussion source URL is missing"))
}

pub(crate) fn pull_request_fact(value: &Value) -> FactResult<GitHubObjectData> {
    let number = required_u64(value, "number")?;
    let (source_version, updated_at) = required_timestamp(value, &["updated_at"])?;
    let body = bounded_text(
        value
            .get("body")
            .and_then(Value::as_str)
            .unwrap_or_default(),
        MAX_FACT_BODY_BYTES,
    );
    let merged_at = optional_timestamp(value, &["merged_at"]);
    Ok(GitHubObjectData {
        kind: GitHubObjectKind::PullRequest,
        external_object_id: number.to_string(),
        parent_external_object_id: None,
        source_version,
        title: optional_string(value, "title"),
        workflow_state: optional_string(value, "state"),
        author_login: value
            .pointer("/user/login")
            .and_then(Value::as_str)
            .map(str::to_owned),
        source_url: required_string(value, "html_url")?,
        external_updated_at: Some(updated_at),
        metadata: json!({
            "number": number,
            "body": body.0,
            "body_is_truncated": body.1,
            "draft": value.get("draft").and_then(Value::as_bool).unwrap_or(false),
            "merged": merged_at.is_some(),
            "merged_at": merged_at,
            "merge_commit_sha": merged_at.and_then(|_| value.get("merge_commit_sha").and_then(Value::as_str)),
            "created_at": value.get("created_at"),
            "closed_at": value.get("closed_at"),
            "head_ref": value.pointer("/head/ref").and_then(Value::as_str),
            "head_sha": value.pointer("/head/sha").and_then(Value::as_str),
            "base_ref": value.pointer("/base/ref").and_then(Value::as_str),
            "labels": string_array(value.get("labels"), "name"),
            "assignees": string_array(value.get("assignees"), "login"),
        }),
        is_truncated: body.1,
    })
}

pub(crate) fn review_fact(number: u64, value: &Value) -> FactResult<GitHubObjectData> {
    let id = required_u64(value, "id")?;
    let (source_version, submitted_at) = required_timestamp(value, &["submitted_at"])?;
    Ok(GitHubObjectData {
        kind: GitHubObjectKind::Review,
        external_object_id: id.to_string(),
        parent_external_object_id: Some(number.to_string()),
        source_version,
        title: None,
        workflow_state: optional_string(value, "state"),
        author_login: value
            .pointer("/user/login")
            .and_then(Value::as_str)
            .map(str::to_owned),
        source_url: required_string(value, "html_url")?,
        external_updated_at: Some(submitted_at),
        metadata: json!({
            "pull_request_number": number,
            "commit_sha": value.get("commit_id"),
            "submitted_at": value.get("submitted_at"),
        }),
        is_truncated: false,
    })
}

pub(crate) fn check_run_fact(git_ref: &str, value: &Value) -> FactResult<GitHubObjectData> {
    let id = required_u64(value, "id")?;
    let status = value
        .get("status")
        .and_then(Value::as_str)
        .unwrap_or("queued");
    let conclusion = value.get("conclusion").and_then(Value::as_str);
    let completed_at = timestamp(value, &["completed_at"]);
    let started_at = timestamp(value, &["started_at"]);
    let (source_version, occurred_at) = if let Some((raw, parsed)) = completed_at.as_ref() {
        (format!("2:completed:{raw}"), Some(*parsed))
    } else if let Some((raw, parsed)) = started_at.as_ref() {
        (format!("1:in_progress:{raw}"), Some(*parsed))
    } else {
        ("0:queued".to_owned(), None)
    };
    Ok(GitHubObjectData {
        kind: GitHubObjectKind::CheckRun,
        external_object_id: id.to_string(),
        parent_external_object_id: Some(git_ref.to_owned()),
        source_version,
        title: optional_string(value, "name"),
        workflow_state: Some(conclusion.unwrap_or(status).to_owned()),
        author_login: None,
        source_url: required_string(value, "html_url")?,
        external_updated_at: occurred_at,
        metadata: json!({
            "git_ref": git_ref,
            "status": value.get("status"),
            "conclusion": value.get("conclusion"),
        }),
        is_truncated: false,
    })
}

fn required_u64(value: &Value, field: &str) -> FactResult<u64> {
    value
        .get(field)
        .and_then(Value::as_u64)
        .ok_or(FactError("required provider numeric identity is missing"))
}

fn required_string(value: &Value, field: &str) -> FactResult<String> {
    value
        .get(field)
        .and_then(Value::as_str)
        .filter(|value| !value.trim().is_empty())
        .map(str::to_owned)
        .ok_or(FactError("required provider string identity is missing"))
}

fn optional_string(value: &Value, field: &str) -> Option<String> {
    value.get(field).and_then(Value::as_str).map(str::to_owned)
}

fn required_timestamp(value: &Value, fields: &[&str]) -> FactResult<(String, DateTime<Utc>)> {
    timestamp(value, fields).ok_or(FactError("required provider timestamp is missing"))
}

fn timestamp(value: &Value, fields: &[&str]) -> Option<(String, DateTime<Utc>)> {
    let raw = fields
        .iter()
        .find_map(|field| value.get(*field).and_then(Value::as_str))?;
    let parsed = DateTime::parse_from_rfc3339(raw).ok()?.with_timezone(&Utc);
    Some((raw.to_owned(), parsed))
}

fn optional_timestamp(value: &Value, fields: &[&str]) -> Option<DateTime<Utc>> {
    timestamp(value, fields).map(|(_, value)| value)
}

fn string_array(value: Option<&Value>, field: &str) -> Vec<String> {
    value
        .and_then(Value::as_array)
        .map(|values| {
            values
                .iter()
                .filter_map(|value| value.get(field).and_then(Value::as_str))
                .map(str::to_owned)
                .collect()
        })
        .unwrap_or_default()
}

fn bounded_text(value: &str, max_bytes: usize) -> (String, bool) {
    if value.len() <= max_bytes {
        return (value.to_owned(), false);
    }
    let mut end = max_bytes;
    while !value.is_char_boundary(end) {
        end -= 1;
    }
    (value[..end].to_owned(), true)
}
