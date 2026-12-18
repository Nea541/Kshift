//! Shared PostgreSQL authorization lookups for the Workspace outer gate.

use contract::ApiError;
use domain::{ProjectRole, WorkspaceRole};
use sqlx::{Executor, Postgres};
use uuid::Uuid;

#[derive(Clone, Debug)]
pub(crate) struct ProjectAccessRecord {
    pub project_role: Option<ProjectRole>,
}

pub(crate) async fn active_workspace_role<'e, E>(
    executor: E,
    user_id: Uuid,
    workspace_id: Uuid,
) -> Result<Option<WorkspaceRole>, ApiError>
where
    E: Executor<'e, Database = Postgres>,
{
    let role = sqlx::query_scalar::<_, String>(
        r#"
        SELECT wm.role
        FROM kshift.workspace_member wm
        JOIN kshift.app_user u ON u.id = wm.user_id
        WHERE wm.workspace_id = $1
          AND wm.user_id = $2
          AND u.is_active = true
        "#,
    )
    .bind(workspace_id)
    .bind(user_id)
    .fetch_optional(executor)
    .await
    .map_err(|error| {
        tracing::error!(error = %error, "failed to load active workspace membership");
        ApiError::Internal
    })?;
    role.map(|value| parse_workspace_role(&value)).transpose()
}

pub(crate) async fn active_workspace_role_locked<'e, E>(
    executor: E,
    user_id: Uuid,
    workspace_id: Uuid,
) -> Result<Option<WorkspaceRole>, ApiError>
where
    E: Executor<'e, Database = Postgres>,
{
    let role = sqlx::query_scalar::<_, String>(
        r#"
        SELECT wm.role
        FROM kshift.workspace_member wm
        JOIN kshift.app_user u ON u.id = wm.user_id
        WHERE wm.workspace_id = $1
          AND wm.user_id = $2
          AND u.is_active = true
        FOR SHARE OF wm
        "#,
    )
    .bind(workspace_id)
    .bind(user_id)
    .fetch_optional(executor)
    .await
    .map_err(|error| {
        tracing::error!(error = %error, "failed to lock active workspace membership");
        ApiError::Internal
    })?;
    role.map(|value| parse_workspace_role(&value)).transpose()
}

pub(crate) async fn project_access<'e, E>(
    executor: E,
    user_id: Uuid,
    project_id: Uuid,
    lock_membership: bool,
) -> Result<Option<ProjectAccessRecord>, ApiError>
where
    E: Executor<'e, Database = Postgres>,
{
    let sql = if lock_membership {
        r#"
        SELECT pm.role AS project_role
        FROM kshift.project p
        JOIN kshift.workspace_member wm
          ON wm.workspace_id = p.workspace_id
         AND wm.user_id = $2
        JOIN kshift.app_user u
          ON u.id = wm.user_id
         AND u.is_active = true
        LEFT JOIN kshift.project_member pm
          ON pm.project_id = p.id
         AND pm.user_id = $2
        WHERE p.id = $1
        FOR SHARE OF wm
        "#
    } else {
        r#"
        SELECT pm.role AS project_role
        FROM kshift.project p
        JOIN kshift.workspace_member wm
          ON wm.workspace_id = p.workspace_id
         AND wm.user_id = $2
        JOIN kshift.app_user u
          ON u.id = wm.user_id
         AND u.is_active = true
        LEFT JOIN kshift.project_member pm
          ON pm.project_id = p.id
         AND pm.user_id = $2
        WHERE p.id = $1
        "#
    };
    let row = sqlx::query_as::<_, ProjectAccessDbRow>(sql)
        .bind(project_id)
        .bind(user_id)
        .fetch_optional(executor)
        .await
        .map_err(|error| {
            tracing::error!(error = %error, "failed to load project access");
            ApiError::Internal
        })?;
    row.map(ProjectAccessDbRow::into_record).transpose()
}

pub(crate) async fn project_role_for_active_user(
    pool: &sqlx::PgPool,
    user_id: Uuid,
    project_id: Uuid,
) -> Result<ProjectRole, ApiError> {
    project_access(pool, user_id, project_id, false)
        .await?
        .and_then(|access| access.project_role)
        .ok_or(ApiError::PermissionDenied)
}

fn parse_workspace_role(value: &str) -> Result<WorkspaceRole, ApiError> {
    match value {
        "owner" => Ok(WorkspaceRole::Owner),
        "admin" => Ok(WorkspaceRole::Admin),
        "member" => Ok(WorkspaceRole::Member),
        "guest" => Ok(WorkspaceRole::Guest),
        _ => Err(ApiError::Internal),
    }
}

fn parse_project_role(value: &str) -> Result<ProjectRole, ApiError> {
    match value {
        "viewer" => Ok(ProjectRole::Viewer),
        "editor" => Ok(ProjectRole::Editor),
        "admin" => Ok(ProjectRole::Admin),
        _ => Err(ApiError::Internal),
    }
}

#[derive(sqlx::FromRow)]
struct ProjectAccessDbRow {
    project_role: Option<String>,
}

impl ProjectAccessDbRow {
    fn into_record(self) -> Result<ProjectAccessRecord, ApiError> {
        Ok(ProjectAccessRecord {
            project_role: self
                .project_role
                .as_deref()
                .map(parse_project_role)
                .transpose()?,
        })
    }
}
