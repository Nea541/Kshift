use chrono::{DateTime, Utc};
use contract::{
    v1, workspace_command_result_from_proto, workspace_command_result_to_proto, ApiError,
};
use domain::{
    normalize_workspace_color_hex, normalize_workspace_name, Project, ProjectAccess, ProjectRole,
    Workspace, WorkspaceAccess, WorkspaceCommand, WorkspaceCommandEnvelope, WorkspaceCommandResult,
    WorkspaceKind, WorkspaceMember, WorkspaceRole, WorkspaceSnapshot, WorkspaceUser,
    DEFAULT_WORKSPACE_MEMBER_SEARCH_LIMIT, MAX_WORKSPACE_MEMBER_SEARCH_LIMIT,
    MAX_WORKSPACE_MEMBER_SEARCH_QUERY_CHARS, WORKSPACE_SNAPSHOT_SCHEMA_VERSION,
};
use prost::Message;
use sqlx::{Postgres, Transaction};
use uuid::Uuid;

use crate::access;

use super::{
    command_database_error, database_error, durable_timestamp, AuthenticatedUser, KshiftApi,
    IDEMPOTENCY_RETENTION_DAYS,
};

const PERSONAL_WORKSPACE_NAME: &str = "个人空间";
const PERSONAL_WORKSPACE_COLOR: &str = "#0A84FF";

#[derive(Clone, Debug)]
pub(super) struct WorkspaceRecord {
    pub id: Uuid,
    pub name: String,
    pub kind: WorkspaceKind,
    pub color_hex: String,
    pub version: u64,
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
}

impl WorkspaceRecord {
    fn into_domain(self) -> Workspace {
        Workspace {
            id: self.id,
            name: self.name,
            kind: self.kind,
            color_hex: self.color_hex,
            version: self.version,
            created_at: self.created_at,
            updated_at: self.updated_at,
        }
    }
}

#[derive(sqlx::FromRow)]
struct WorkspaceDbRow {
    id: Uuid,
    name: String,
    kind: String,
    color_hex: String,
    version: i64,
    created_at: DateTime<Utc>,
    updated_at: DateTime<Utc>,
}

impl WorkspaceDbRow {
    fn into_record(self) -> Result<WorkspaceRecord, ApiError> {
        Ok(WorkspaceRecord {
            id: self.id,
            name: self.name,
            kind: parse_workspace_kind(&self.kind)?,
            color_hex: self.color_hex,
            version: u64::try_from(self.version).map_err(|_| ApiError::Internal)?,
            created_at: self.created_at,
            updated_at: self.updated_at,
        })
    }
}

#[derive(sqlx::FromRow)]
struct WorkspaceAccessDbRow {
    #[sqlx(flatten)]
    workspace: WorkspaceDbRow,
    role: String,
}

#[derive(sqlx::FromRow)]
struct ProjectListDbRow {
    id: Uuid,
    workspace_id: Uuid,
    name: String,
    time_zone: String,
    current_revision: i64,
    created_at: DateTime<Utc>,
    updated_at: DateTime<Utc>,
}

impl ProjectListDbRow {
    fn into_domain(self) -> Result<Project, ApiError> {
        Ok(Project {
            id: self.id,
            name: self.name,
            time_zone: self.time_zone,
            current_revision: u64::try_from(self.current_revision)
                .map_err(|_| ApiError::Internal)?,
            created_at: self.created_at,
            updated_at: self.updated_at,
            workspace_id: Some(self.workspace_id),
        })
    }
}

#[derive(Clone, Debug)]
struct WorkspaceMembershipRecord {
    workspace: WorkspaceRecord,
    role: WorkspaceRole,
}

#[derive(sqlx::FromRow)]
struct UserRow {
    user_id: Uuid,
    display_name: String,
}

#[derive(sqlx::FromRow)]
struct CommandResultRow {
    workspace_id: Uuid,
    actor_id: Uuid,
    request_digest: Vec<u8>,
    response_payload: Vec<u8>,
}

/// Create the caller's personal workspace idempotently in the current
/// transaction. This is intentionally callable from read commands so a newly
/// created active user never lacks the default workspace.
pub async fn ensure_personal_workspace(
    tx: &mut Transaction<'_, Postgres>,
    user_id: Uuid,
    now: DateTime<Utc>,
) -> Result<Uuid, ApiError> {
    let active = sqlx::query_scalar::<_, bool>(
        "SELECT EXISTS(SELECT 1 FROM kshift.app_user WHERE id = $1 AND is_active = true)",
    )
    .bind(user_id)
    .fetch_one(&mut **tx)
    .await
    .map_err(|error| database_error(error, "check active user for personal workspace"))?;
    if !active {
        return Err(ApiError::Unauthenticated);
    }

    if let Some(id) = sqlx::query_scalar::<_, Uuid>(
        "SELECT id FROM kshift.workspace WHERE personal_owner_id = $1",
    )
    .bind(user_id)
    .fetch_optional(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load personal workspace"))?
    {
        ensure_personal_owner_member(tx, id, user_id, now).await?;
        return Ok(id);
    }

    let candidate = Uuid::new_v4();
    let inserted = sqlx::query_scalar::<_, Uuid>(
        r#"
        INSERT INTO kshift.workspace (
            id, name, kind, color_hex, version, personal_owner_id, created_by,
            created_at, updated_at
        )
        VALUES ($1, $2, 'personal', $3, 1, $4, $4, $5, $5)
        ON CONFLICT (personal_owner_id) DO NOTHING
        RETURNING id
        "#,
    )
    .bind(candidate)
    .bind(PERSONAL_WORKSPACE_NAME)
    .bind(PERSONAL_WORKSPACE_COLOR)
    .bind(user_id)
    .bind(now)
    .fetch_optional(&mut **tx)
    .await
    .map_err(|error| command_database_error(error, "create personal workspace"))?;

    let id = if let Some(id) = inserted {
        id
    } else {
        sqlx::query_scalar::<_, Uuid>(
            "SELECT id FROM kshift.workspace WHERE personal_owner_id = $1",
        )
        .bind(user_id)
        .fetch_one(&mut **tx)
        .await
        .map_err(|error| database_error(error, "resolve concurrent personal workspace"))?
    };
    ensure_personal_owner_member(tx, id, user_id, now).await?;
    Ok(id)
}

async fn ensure_personal_owner_member(
    tx: &mut Transaction<'_, Postgres>,
    workspace_id: Uuid,
    user_id: Uuid,
    now: DateTime<Utc>,
) -> Result<(), ApiError> {
    sqlx::query(
        r#"
        INSERT INTO kshift.workspace_member (
            workspace_id, user_id, role, created_at, updated_at
        )
        VALUES ($1, $2, 'owner', $3, $3)
        ON CONFLICT (workspace_id, user_id) DO NOTHING
        "#,
    )
    .bind(workspace_id)
    .bind(user_id)
    .bind(now)
    .execute(&mut **tx)
    .await
    .map_err(|error| command_database_error(error, "ensure personal workspace owner"))?;
    Ok(())
}

impl KshiftApi {
    pub(super) async fn list_workspaces_internal(
        &self,
        actor: &AuthenticatedUser,
    ) -> Result<(Vec<Workspace>, Vec<WorkspaceAccess>), ApiError> {
        let now = durable_timestamp(Utc::now());
        let mut tx = self
            .inner
            .pool
            .begin()
            .await
            .map_err(|error| database_error(error, "begin workspace list transaction"))?;
        ensure_personal_workspace(&mut tx, actor.id, now).await?;
        let rows = sqlx::query_as::<_, WorkspaceAccessDbRow>(
            r#"
            SELECT
                w.id, w.name, w.kind, w.color_hex, w.version,
                w.created_at, w.updated_at, wm.role
            FROM kshift.workspace w
            JOIN kshift.workspace_member wm ON wm.workspace_id = w.id
            JOIN kshift.app_user u ON u.id = wm.user_id AND u.is_active = true
            WHERE wm.user_id = $1
            ORDER BY
                CASE WHEN w.kind = 'personal' THEN 0 ELSE 1 END,
                w.name ASC,
                w.id ASC
            "#,
        )
        .bind(actor.id)
        .fetch_all(&mut *tx)
        .await
        .map_err(|error| database_error(error, "list workspaces"))?;
        tx.commit()
            .await
            .map_err(|error| database_error(error, "commit workspace list transaction"))?;

        let mut workspaces = Vec::with_capacity(rows.len());
        let mut access = Vec::with_capacity(rows.len());
        for row in rows {
            let role = parse_workspace_role(&row.role)?;
            let workspace = row.workspace.into_record()?;
            let workspace_id = workspace.id;
            workspaces.push(workspace.into_domain());
            access.push(WorkspaceAccess { workspace_id, role });
        }
        Ok((workspaces, access))
    }

    pub(super) async fn list_legacy_projects_internal(
        &self,
        actor: &AuthenticatedUser,
    ) -> Result<(Vec<Project>, Vec<ProjectAccess>), ApiError> {
        #[derive(sqlx::FromRow)]
        struct LegacyProjectRow {
            #[sqlx(flatten)]
            project: ProjectListDbRow,
            role: String,
        }

        let rows = sqlx::query_as::<_, LegacyProjectRow>(
            r#"
            SELECT
                p.id, p.workspace_id, p.name, p.time_zone, p.current_revision,
                p.created_at, p.updated_at, pm.role
            FROM kshift.project p
            JOIN kshift.workspace_member wm
              ON wm.workspace_id = p.workspace_id
             AND wm.user_id = $1
            JOIN kshift.app_user u
              ON u.id = wm.user_id
             AND u.is_active = true
            JOIN kshift.project_member pm
              ON pm.project_id = p.id
             AND pm.user_id = $1
            ORDER BY p.name ASC, p.id ASC
            "#,
        )
        .bind(actor.id)
        .fetch_all(&self.inner.pool)
        .await
        .map_err(|error| database_error(error, "list legacy visible projects"))?;

        let mut projects = Vec::with_capacity(rows.len());
        let mut access = Vec::with_capacity(rows.len());
        for row in rows {
            let project_id = row.project.id;
            projects.push(row.project.into_domain()?);
            access.push(ProjectAccess {
                project_id,
                role: Some(parse_project_role(&row.role)?),
            });
        }
        Ok((projects, access))
    }

    pub(super) async fn list_workspace_projects_internal(
        &self,
        actor: &AuthenticatedUser,
        workspace_id: Uuid,
    ) -> Result<(Vec<Project>, Vec<ProjectAccess>), ApiError> {
        let mut tx =
            self.inner.pool.begin().await.map_err(|error| {
                database_error(error, "begin workspace project list transaction")
            })?;
        sqlx::query("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
            .execute(&mut *tx)
            .await
            .map_err(|error| {
                database_error(error, "configure workspace project list transaction")
            })?;
        let role = access::active_workspace_role(&mut *tx, actor.id, workspace_id)
            .await?
            .ok_or(ApiError::PermissionDenied)?;

        let rows = if role.can_read_all_project_metadata() {
            sqlx::query_as::<_, ProjectListDbRow>(
                r#"
                SELECT id, workspace_id, name, time_zone, current_revision,
                       created_at, updated_at
                FROM kshift.project
                WHERE workspace_id = $1
                ORDER BY name ASC, id ASC
                "#,
            )
            .bind(workspace_id)
            .fetch_all(&mut *tx)
            .await
            .map_err(|error| database_error(error, "list workspace projects for manager"))?
        } else {
            sqlx::query_as::<_, ProjectListDbRow>(
                r#"
                SELECT p.id, p.workspace_id, p.name, p.time_zone, p.current_revision,
                       p.created_at, p.updated_at
                FROM kshift.project p
                JOIN kshift.project_member pm
                  ON pm.project_id = p.id
                 AND pm.user_id = $2
                WHERE p.workspace_id = $1
                ORDER BY p.name ASC, p.id ASC
                "#,
            )
            .bind(workspace_id)
            .bind(actor.id)
            .fetch_all(&mut *tx)
            .await
            .map_err(|error| database_error(error, "list workspace projects for member"))?
        };

        let project_ids = rows.iter().map(|row| row.id).collect::<Vec<_>>();
        let project_roles = sqlx::query_as::<_, (Uuid, String)>(
            r#"
            SELECT project_id, role
            FROM kshift.project_member
            WHERE user_id = $1 AND project_id = ANY($2)
            "#,
        )
        .bind(actor.id)
        .bind(&project_ids)
        .fetch_all(&mut *tx)
        .await
        .map_err(|error| database_error(error, "load workspace project roles"))?;
        tx.commit()
            .await
            .map_err(|error| database_error(error, "commit workspace project list transaction"))?;

        let roles = project_roles
            .into_iter()
            .map(|(project_id, role)| Ok((project_id, parse_project_role(&role)?)))
            .collect::<Result<std::collections::HashMap<_, _>, ApiError>>()?;
        let mut projects = Vec::with_capacity(rows.len());
        let mut access_rows = Vec::with_capacity(rows.len());
        for row in rows {
            let project_id = row.id;
            let project = row.into_domain()?;
            let project_role = roles.get(&project_id).copied();
            if !role.can_read_all_project_metadata() && project_role.is_none() {
                return Err(ApiError::PermissionDenied);
            }
            projects.push(project);
            access_rows.push(ProjectAccess {
                project_id,
                role: project_role,
            });
        }
        Ok((projects, access_rows))
    }

    pub(super) async fn workspace_snapshot_internal(
        &self,
        actor: &AuthenticatedUser,
        workspace_id: Uuid,
    ) -> Result<WorkspaceSnapshot, ApiError> {
        let mut tx = self
            .inner
            .pool
            .begin()
            .await
            .map_err(|error| database_error(error, "begin workspace snapshot transaction"))?;
        sqlx::query("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
            .execute(&mut *tx)
            .await
            .map_err(|error| database_error(error, "configure workspace snapshot transaction"))?;

        let row = sqlx::query_as::<_, WorkspaceAccessDbRow>(
            r#"
            SELECT
                w.id, w.name, w.kind, w.color_hex, w.version,
                w.created_at, w.updated_at, wm.role
            FROM kshift.workspace w
            JOIN kshift.workspace_member wm ON wm.workspace_id = w.id
            JOIN kshift.app_user u ON u.id = wm.user_id AND u.is_active = true
            WHERE w.id = $1 AND wm.user_id = $2
            "#,
        )
        .bind(workspace_id)
        .bind(actor.id)
        .fetch_optional(&mut *tx)
        .await
        .map_err(|error| database_error(error, "load workspace snapshot access"))?
        .ok_or(ApiError::PermissionDenied)?;
        let actor_role = parse_workspace_role(&row.role)?;
        let workspace = row.workspace.into_record()?.into_domain();

        let (users, members) = if actor_role.can_read_all_project_metadata() {
            let users = sqlx::query_as::<_, UserRow>(
                r#"
                SELECT u.id AS user_id, u.display_name
                FROM kshift.workspace_member wm
                JOIN kshift.app_user u ON u.id = wm.user_id
                WHERE wm.workspace_id = $1
                ORDER BY u.display_name ASC, u.id ASC
                "#,
            )
            .bind(workspace_id)
            .fetch_all(&mut *tx)
            .await
            .map_err(|error| database_error(error, "load workspace snapshot users"))?;
            let members = sqlx::query_as::<_, (Uuid, String)>(
                r#"
                SELECT wm.user_id, wm.role
                FROM kshift.workspace_member wm
                JOIN kshift.app_user u ON u.id = wm.user_id
                WHERE wm.workspace_id = $1
                ORDER BY u.display_name ASC, u.id ASC
                "#,
            )
            .bind(workspace_id)
            .fetch_all(&mut *tx)
            .await
            .map_err(|error| database_error(error, "load workspace snapshot member roles"))?
            .into_iter()
            .map(|(user_id, role)| {
                Ok(WorkspaceMember {
                    user_id,
                    role: parse_workspace_role(&role)?,
                })
            })
            .collect::<Result<Vec<_>, ApiError>>()?;
            let users = users
                .into_iter()
                .map(|row| WorkspaceUser {
                    id: row.user_id,
                    display_name: row.display_name,
                })
                .collect::<Vec<_>>();
            (users, members)
        } else {
            (Vec::new(), Vec::new())
        };
        tx.commit()
            .await
            .map_err(|error| database_error(error, "commit workspace snapshot transaction"))?;

        Ok(WorkspaceSnapshot {
            schema_version: WORKSPACE_SNAPSHOT_SCHEMA_VERSION,
            workspace,
            actor_role,
            users,
            members,
            generated_at: Utc::now(),
        })
    }

    pub(super) async fn search_workspace_member_candidates_internal(
        &self,
        actor: &AuthenticatedUser,
        workspace_id: Uuid,
        query: &str,
        limit: u32,
    ) -> Result<Vec<WorkspaceUser>, ApiError> {
        if query.chars().count() > MAX_WORKSPACE_MEMBER_SEARCH_QUERY_CHARS {
            return Err(ApiError::InvalidArgument(format!(
                "query must contain at most {MAX_WORKSPACE_MEMBER_SEARCH_QUERY_CHARS} characters"
            )));
        }
        let limit = if limit == 0 {
            DEFAULT_WORKSPACE_MEMBER_SEARCH_LIMIT
        } else if limit > MAX_WORKSPACE_MEMBER_SEARCH_LIMIT {
            return Err(ApiError::InvalidArgument(format!(
                "limit must be between 1 and {MAX_WORKSPACE_MEMBER_SEARCH_LIMIT}"
            )));
        } else {
            limit
        };

        let mut tx = self
            .inner
            .pool
            .begin()
            .await
            .map_err(|error| database_error(error, "begin member candidate transaction"))?;
        sqlx::query("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
            .execute(&mut *tx)
            .await
            .map_err(|error| database_error(error, "configure member candidate transaction"))?;
        let (kind, role) = sqlx::query_as::<_, (String, String)>(
            r#"
            SELECT w.kind, wm.role
            FROM kshift.workspace w
            JOIN kshift.workspace_member wm ON wm.workspace_id = w.id
            JOIN kshift.app_user u ON u.id = wm.user_id AND u.is_active = true
            WHERE w.id = $1 AND wm.user_id = $2
            "#,
        )
        .bind(workspace_id)
        .bind(actor.id)
        .fetch_optional(&mut *tx)
        .await
        .map_err(|error| database_error(error, "authorize workspace member search"))?
        .ok_or(ApiError::PermissionDenied)?;
        let kind = parse_workspace_kind(&kind)?;
        let role = parse_workspace_role(&role)?;
        if !role.can_manage_members() {
            return Err(ApiError::PermissionDenied);
        }
        if kind == WorkspaceKind::Personal {
            return Err(ApiError::FailedPrecondition(
                "personal workspace does not support member candidates".to_owned(),
            ));
        }

        let rows = sqlx::query_as::<_, UserRow>(
            r#"
            SELECT u.id AS user_id, u.display_name
            FROM kshift.app_user u
            WHERE u.is_active = true
              AND NOT EXISTS (
                  SELECT 1
                  FROM kshift.workspace_member wm
                  WHERE wm.workspace_id = $1 AND wm.user_id = u.id
              )
              AND (
                  $2 = ''
                  OR strpos(
                      lower(normalize(u.display_name, NFC)),
                      lower(normalize($2, NFC))
                  ) > 0
                  OR strpos(
                      lower(u.id::text),
                      lower(normalize($2, NFC))
                  ) > 0
              )
            ORDER BY u.display_name ASC, u.id ASC
            LIMIT $3
            "#,
        )
        .bind(workspace_id)
        .bind(query)
        .bind(i64::from(limit))
        .fetch_all(&mut *tx)
        .await
        .map_err(|error| database_error(error, "search workspace member candidates"))?;
        tx.commit()
            .await
            .map_err(|error| database_error(error, "commit member candidate transaction"))?;

        Ok(rows
            .into_iter()
            .map(|row| WorkspaceUser {
                id: row.user_id,
                display_name: row.display_name,
            })
            .collect())
    }

    pub(super) async fn execute_workspace_command_internal(
        &self,
        actor: &AuthenticatedUser,
        request: &WorkspaceCommandEnvelope,
        request_digest: &[u8],
    ) -> Result<WorkspaceCommandResult, ApiError> {
        let mut tx = self
            .inner
            .pool
            .begin()
            .await
            .map_err(|error| database_error(error, "begin workspace command transaction"))?;
        lock_workspace_command_key(&mut tx, request.client_id, request.command_id).await?;

        if let Some(existing) =
            load_existing_workspace_result(&mut tx, request.client_id, request.command_id).await?
        {
            validate_workspace_replay(actor, request, request_digest, &existing)?;
            authorize_workspace_replay(&mut tx, actor, request).await?;
            let response =
                v1::ExecuteWorkspaceCommandResponse::decode(existing.response_payload.as_slice())
                    .map_err(|error| {
                    tracing::error!(error = %error, "stored workspace command response is invalid");
                    ApiError::Internal
                })?;
            let result = response
                .result
                .ok_or(ApiError::Internal)
                .and_then(workspace_command_result_from_proto)?;
            tx.rollback()
                .await
                .map_err(|error| database_error(error, "finish workspace replay"))?;
            return Ok(result);
        }

        let command_name = request.command.name();
        let now = durable_timestamp(Utc::now());
        let result = match &request.command {
            WorkspaceCommand::CreateWorkspace { name, color_hex } => {
                create_workspace(&mut tx, actor, request, name, color_hex, now).await?
            }
            WorkspaceCommand::UpdateWorkspace { name, color_hex } => {
                let current = load_workspace_access(&mut tx, actor.id, request.workspace_id, true)
                    .await?
                    .ok_or(ApiError::PermissionDenied)?;
                if !current.role.can_manage_workspace() {
                    return Err(ApiError::PermissionDenied);
                }
                check_expected_workspace_version(
                    request.workspace_id,
                    current.workspace.version,
                    request.expected_workspace_version,
                )?;
                let next_name = name
                    .as_deref()
                    .map(normalize_workspace_name)
                    .transpose()?
                    .unwrap_or_else(|| current.workspace.name.clone());
                let next_color = color_hex
                    .as_deref()
                    .map(normalize_workspace_color_hex)
                    .transpose()?
                    .unwrap_or_else(|| current.workspace.color_hex.clone());
                update_workspace(
                    &mut tx,
                    actor,
                    request,
                    &current.workspace,
                    &next_name,
                    &next_color,
                    now,
                )
                .await?
            }
            WorkspaceCommand::UpsertWorkspaceMember { user_id, role } => {
                upsert_workspace_member(&mut tx, actor, request, *user_id, *role, now).await?
            }
            WorkspaceCommand::RemoveWorkspaceMember { user_id } => {
                remove_workspace_member(&mut tx, actor, request, *user_id, now).await?
            }
        };

        let response = v1::ExecuteWorkspaceCommandResponse {
            result: Some(workspace_command_result_to_proto(&result)),
        };
        let payload = response.encode_to_vec();
        store_workspace_command_result(
            &mut tx,
            request.client_id,
            request.command_id,
            request.workspace_id,
            actor.id,
            request_digest,
            payload,
            now,
        )
        .await?;
        tx.commit()
            .await
            .map_err(|error| database_error(error, "commit workspace command transaction"))?;
        tracing::info!(
            workspace_id = %request.workspace_id,
            actor_id = %actor.id,
            command_id = %request.command_id,
            command = command_name,
            workspace_version = result.workspace_version,
            "workspace command committed"
        );
        Ok(result)
    }
}

async fn create_workspace(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    request: &WorkspaceCommandEnvelope,
    name: &str,
    color_hex: &str,
    now: DateTime<Utc>,
) -> Result<WorkspaceCommandResult, ApiError> {
    let exists = sqlx::query_scalar::<_, bool>(
        "SELECT EXISTS(SELECT 1 FROM kshift.workspace WHERE id = $1)",
    )
    .bind(request.workspace_id)
    .fetch_one(&mut **tx)
    .await
    .map_err(|error| database_error(error, "check requested workspace id"))?;
    if exists {
        return Err(ApiError::AlreadyExists(
            "workspace_id already exists".to_owned(),
        ));
    }

    sqlx::query(
        r#"
        INSERT INTO kshift.workspace (
            id, name, kind, color_hex, version, personal_owner_id, created_by,
            created_at, updated_at
        )
        VALUES ($1, $2, 'team', $3, 1, NULL, $4, $5, $5)
        "#,
    )
    .bind(request.workspace_id)
    .bind(name)
    .bind(color_hex)
    .bind(actor.id)
    .bind(now)
    .execute(&mut **tx)
    .await
    .map_err(|error| command_database_error(error, "create workspace"))?;

    sqlx::query(
        r#"
        INSERT INTO kshift.workspace_member (
            workspace_id, user_id, role, created_at, updated_at
        )
        VALUES ($1, $2, 'owner', $3, $3)
        "#,
    )
    .bind(request.workspace_id)
    .bind(actor.id)
    .bind(now)
    .execute(&mut **tx)
    .await
    .map_err(|error| command_database_error(error, "create workspace owner"))?;

    let workspace = Workspace {
        id: request.workspace_id,
        name: name.to_owned(),
        kind: WorkspaceKind::Team,
        color_hex: color_hex.to_owned(),
        version: 1,
        created_at: now,
        updated_at: now,
    };
    insert_workspace_audit(
        tx,
        request.workspace_id,
        actor.id,
        request.client_id,
        request.command_id,
        "workspace_created",
        None,
        None,
        None,
        Some(serde_json::json!({
            "name": name,
            "kind": "team",
            "color_hex": color_hex,
            "version": 1,
        })),
        now,
    )
    .await?;
    Ok(WorkspaceCommandResult {
        command_id: request.command_id,
        workspace_version: 1,
        workspace,
        member: None,
        removed_user_id: None,
    })
}

#[allow(clippy::too_many_arguments)]
async fn update_workspace(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    request: &WorkspaceCommandEnvelope,
    current: &WorkspaceRecord,
    name: &str,
    color_hex: &str,
    now: DateTime<Utc>,
) -> Result<WorkspaceCommandResult, ApiError> {
    let next_version = current.version.checked_add(1).ok_or(ApiError::Internal)?;
    sqlx::query(
        r#"
        UPDATE kshift.workspace
        SET name = $2, color_hex = $3, version = $4, updated_at = $5
        WHERE id = $1
        "#,
    )
    .bind(current.id)
    .bind(name)
    .bind(color_hex)
    .bind(super::to_i64(next_version, "workspace version")?)
    .bind(now)
    .execute(&mut **tx)
    .await
    .map_err(|error| command_database_error(error, "update workspace"))?;

    insert_workspace_audit(
        tx,
        current.id,
        actor.id,
        request.client_id,
        request.command_id,
        "workspace_updated",
        None,
        None,
        Some(serde_json::json!({
            "name": current.name,
            "color_hex": current.color_hex,
            "version": current.version,
        })),
        Some(serde_json::json!({
            "name": name,
            "color_hex": color_hex,
            "version": next_version,
        })),
        now,
    )
    .await?;
    Ok(WorkspaceCommandResult {
        command_id: request.command_id,
        workspace_version: next_version,
        workspace: Workspace {
            id: current.id,
            name: name.to_owned(),
            kind: current.kind,
            color_hex: color_hex.to_owned(),
            version: next_version,
            created_at: current.created_at,
            updated_at: now,
        },
        member: None,
        removed_user_id: None,
    })
}

async fn upsert_workspace_member(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    request: &WorkspaceCommandEnvelope,
    user_id: Uuid,
    role: WorkspaceRole,
    now: DateTime<Utc>,
) -> Result<WorkspaceCommandResult, ApiError> {
    let current = load_workspace_access(tx, actor.id, request.workspace_id, true)
        .await?
        .ok_or(ApiError::PermissionDenied)?;
    if current.workspace.kind == WorkspaceKind::Personal {
        return Err(ApiError::FailedPrecondition(
            "personal workspace does not support member writes".to_owned(),
        ));
    }
    if !current.role.can_manage_members() {
        return Err(ApiError::PermissionDenied);
    }
    check_expected_workspace_version(
        request.workspace_id,
        current.workspace.version,
        request.expected_workspace_version,
    )?;

    let active = sqlx::query_scalar::<_, bool>(
        "SELECT EXISTS(SELECT 1 FROM kshift.app_user WHERE id = $1 AND is_active = true)",
    )
    .bind(user_id)
    .fetch_one(&mut **tx)
    .await
    .map_err(|error| database_error(error, "check target workspace user"))?;
    if !active {
        return Err(ApiError::FailedPrecondition(
            "target user is inactive or does not exist".to_owned(),
        ));
    }

    let previous_role = sqlx::query_scalar::<_, String>(
        "SELECT role FROM kshift.workspace_member WHERE workspace_id = $1 AND user_id = $2 FOR UPDATE",
    )
    .bind(request.workspace_id)
    .bind(user_id)
    .fetch_optional(&mut **tx)
    .await
    .map_err(|error| database_error(error, "lock target workspace member"))?
    .map(|value| parse_workspace_role(&value))
    .transpose()?;

    if current.role == WorkspaceRole::Admin
        && (matches!(
            previous_role,
            Some(WorkspaceRole::Owner | WorkspaceRole::Admin)
        ) || matches!(role, WorkspaceRole::Owner | WorkspaceRole::Admin))
    {
        return Err(ApiError::PermissionDenied);
    }
    if previous_role == Some(WorkspaceRole::Owner) && role != WorkspaceRole::Owner {
        let owners = owner_count(tx, request.workspace_id).await?;
        if owners <= 1 {
            return Err(ApiError::FailedPrecondition(
                "last workspace owner cannot be downgraded".to_owned(),
            ));
        }
    }
    if role == WorkspaceRole::Guest {
        let has_project_admin = sqlx::query_scalar::<_, bool>(
            r#"
            SELECT EXISTS(
                SELECT 1
                FROM kshift.project_member pm
                JOIN kshift.project p ON p.id = pm.project_id
                WHERE p.workspace_id = $1
                  AND pm.user_id = $2
                  AND pm.role = 'admin'
            )
            "#,
        )
        .bind(request.workspace_id)
        .bind(user_id)
        .fetch_one(&mut **tx)
        .await
        .map_err(|error| database_error(error, "check guest project admin state"))?;
        if has_project_admin {
            return Err(ApiError::FailedPrecondition(
                "guest cannot retain project admin".to_owned(),
            ));
        }
    }

    sqlx::query(
        r#"
        INSERT INTO kshift.workspace_member (
            workspace_id, user_id, role, created_at, updated_at
        )
        VALUES ($1, $2, $3, $4, $4)
        ON CONFLICT (workspace_id, user_id) DO UPDATE SET
            role = EXCLUDED.role,
            updated_at = EXCLUDED.updated_at
        "#,
    )
    .bind(request.workspace_id)
    .bind(user_id)
    .bind(workspace_role_to_db(role))
    .bind(now)
    .execute(&mut **tx)
    .await
    .map_err(|error| command_database_error(error, "upsert workspace member"))?;

    let next_version = current
        .workspace
        .version
        .checked_add(1)
        .ok_or(ApiError::Internal)?;
    sqlx::query("UPDATE kshift.workspace SET version = $2, updated_at = $3 WHERE id = $1")
        .bind(request.workspace_id)
        .bind(super::to_i64(next_version, "workspace version")?)
        .bind(now)
        .execute(&mut **tx)
        .await
        .map_err(|error| command_database_error(error, "increment workspace version"))?;

    insert_workspace_audit(
        tx,
        request.workspace_id,
        actor.id,
        request.client_id,
        request.command_id,
        "workspace_member_upserted",
        Some(user_id),
        Some(workspace_role_to_db(role)),
        previous_role.map(|role| serde_json::json!({ "role": workspace_role_to_db(role) })),
        Some(serde_json::json!({ "role": workspace_role_to_db(role) })),
        now,
    )
    .await?;
    invalidate_workspace_github_permissions(tx, request.workspace_id, user_id).await?;
    invalidate_workspace_pipeline_cache(tx, request.workspace_id, now).await?;

    Ok(WorkspaceCommandResult {
        command_id: request.command_id,
        workspace_version: next_version,
        workspace: Workspace {
            id: current.workspace.id,
            name: current.workspace.name,
            kind: current.workspace.kind,
            color_hex: current.workspace.color_hex,
            version: next_version,
            created_at: current.workspace.created_at,
            updated_at: now,
        },
        member: Some(WorkspaceMember { user_id, role }),
        removed_user_id: None,
    })
}

async fn remove_workspace_member(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    request: &WorkspaceCommandEnvelope,
    user_id: Uuid,
    now: DateTime<Utc>,
) -> Result<WorkspaceCommandResult, ApiError> {
    let current = load_workspace_access(tx, actor.id, request.workspace_id, true)
        .await?
        .ok_or(ApiError::PermissionDenied)?;
    if current.workspace.kind == WorkspaceKind::Personal {
        return Err(ApiError::FailedPrecondition(
            "personal workspace owner cannot be removed".to_owned(),
        ));
    }
    if !current.role.can_manage_members() {
        return Err(ApiError::PermissionDenied);
    }
    check_expected_workspace_version(
        request.workspace_id,
        current.workspace.version,
        request.expected_workspace_version,
    )?;

    let target_role = sqlx::query_scalar::<_, String>(
        "SELECT role FROM kshift.workspace_member WHERE workspace_id = $1 AND user_id = $2 FOR UPDATE",
    )
    .bind(request.workspace_id)
    .bind(user_id)
    .fetch_optional(&mut **tx)
    .await
    .map_err(|error| database_error(error, "lock removed workspace member"))?
    .ok_or_else(|| {
        ApiError::FailedPrecondition("target user is not a workspace member".to_owned())
    })?;
    let target_role = parse_workspace_role(&target_role)?;
    if current.role == WorkspaceRole::Admin
        && !matches!(target_role, WorkspaceRole::Member | WorkspaceRole::Guest)
    {
        return Err(ApiError::PermissionDenied);
    }
    if target_role == WorkspaceRole::Owner && owner_count(tx, request.workspace_id).await? <= 1 {
        return Err(ApiError::FailedPrecondition(
            "last workspace owner cannot be removed".to_owned(),
        ));
    }

    let has_active_assignment = sqlx::query_scalar::<_, bool>(
        r#"
        SELECT EXISTS(
            SELECT 1
            FROM kshift.task_assignee ta
            JOIN kshift.task t ON t.id = ta.task_id
            JOIN kshift.project p ON p.id = t.project_id
            WHERE p.workspace_id = $1
              AND ta.user_id = $2
              AND t.deleted_at IS NULL
              AND t.status <> 'done'
        )
        "#,
    )
    .bind(request.workspace_id)
    .bind(user_id)
    .fetch_one(&mut **tx)
    .await
    .map_err(|error| database_error(error, "check active workspace assignments"))?;
    if has_active_assignment {
        return Err(ApiError::FailedPrecondition(
            "workspace member has active task assignments".to_owned(),
        ));
    }

    let project_member_count = sqlx::query_scalar::<_, i64>(
        r#"
        SELECT COUNT(*)
        FROM kshift.project_member pm
        JOIN kshift.project p ON p.id = pm.project_id
        WHERE p.workspace_id = $1 AND pm.user_id = $2
        "#,
    )
    .bind(request.workspace_id)
    .bind(user_id)
    .fetch_one(&mut **tx)
    .await
    .map_err(|error| database_error(error, "count removed workspace project memberships"))?;

    sqlx::query(
        r#"
        DELETE FROM kshift.project_member pm
        USING kshift.project p
        WHERE pm.project_id = p.id
          AND p.workspace_id = $1
          AND pm.user_id = $2
        "#,
    )
    .bind(request.workspace_id)
    .bind(user_id)
    .execute(&mut **tx)
    .await
    .map_err(|error| command_database_error(error, "remove workspace project memberships"))?;

    sqlx::query("DELETE FROM kshift.workspace_member WHERE workspace_id = $1 AND user_id = $2")
        .bind(request.workspace_id)
        .bind(user_id)
        .execute(&mut **tx)
        .await
        .map_err(|error| command_database_error(error, "remove workspace member"))?;

    let next_version = current
        .workspace
        .version
        .checked_add(1)
        .ok_or(ApiError::Internal)?;
    sqlx::query("UPDATE kshift.workspace SET version = $2, updated_at = $3 WHERE id = $1")
        .bind(request.workspace_id)
        .bind(super::to_i64(next_version, "workspace version")?)
        .bind(now)
        .execute(&mut **tx)
        .await
        .map_err(|error| command_database_error(error, "increment workspace version"))?;

    insert_workspace_audit(
        tx,
        request.workspace_id,
        actor.id,
        request.client_id,
        request.command_id,
        "workspace_member_removed",
        Some(user_id),
        Some(workspace_role_to_db(target_role)),
        Some(serde_json::json!({
            "role": workspace_role_to_db(target_role),
            "project_member_count": project_member_count,
        })),
        None,
        now,
    )
    .await?;
    invalidate_workspace_github_permissions(tx, request.workspace_id, user_id).await?;
    invalidate_workspace_pipeline_cache(tx, request.workspace_id, now).await?;

    Ok(WorkspaceCommandResult {
        command_id: request.command_id,
        workspace_version: next_version,
        workspace: Workspace {
            id: current.workspace.id,
            name: current.workspace.name,
            kind: current.workspace.kind,
            color_hex: current.workspace.color_hex,
            version: next_version,
            created_at: current.workspace.created_at,
            updated_at: now,
        },
        member: None,
        removed_user_id: Some(user_id),
    })
}

async fn load_workspace_access(
    tx: &mut Transaction<'_, Postgres>,
    user_id: Uuid,
    workspace_id: Uuid,
    for_update: bool,
) -> Result<Option<WorkspaceMembershipRecord>, ApiError> {
    let sql = if for_update {
        r#"
        SELECT
            w.id, w.name, w.kind, w.color_hex, w.version,
            w.created_at, w.updated_at, wm.role
        FROM kshift.workspace w
        JOIN kshift.workspace_member wm ON wm.workspace_id = w.id
        JOIN kshift.app_user u ON u.id = wm.user_id AND u.is_active = true
        WHERE w.id = $1 AND wm.user_id = $2
        FOR UPDATE OF w, wm
        "#
    } else {
        r#"
        SELECT
            w.id, w.name, w.kind, w.color_hex, w.version,
            w.created_at, w.updated_at, wm.role
        FROM kshift.workspace w
        JOIN kshift.workspace_member wm ON wm.workspace_id = w.id
        JOIN kshift.app_user u ON u.id = wm.user_id AND u.is_active = true
        WHERE w.id = $1 AND wm.user_id = $2
        "#
    };
    let row = sqlx::query_as::<_, WorkspaceAccessDbRow>(sql)
        .bind(workspace_id)
        .bind(user_id)
        .fetch_optional(&mut **tx)
        .await
        .map_err(|error| database_error(error, "load workspace access"))?;
    match row {
        Some(row) => Ok(Some(WorkspaceMembershipRecord {
            workspace: row.workspace.into_record()?,
            role: parse_workspace_role(&row.role)?,
        })),
        None => Ok(None),
    }
}

async fn authorize_workspace_replay(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    request: &WorkspaceCommandEnvelope,
) -> Result<(), ApiError> {
    let access = load_workspace_access(tx, actor.id, request.workspace_id, false)
        .await?
        .ok_or(ApiError::PermissionDenied)?;
    match &request.command {
        WorkspaceCommand::CreateWorkspace { .. } => Ok(()),
        WorkspaceCommand::UpdateWorkspace { .. } => {
            if access.role.can_manage_workspace() {
                Ok(())
            } else {
                Err(ApiError::PermissionDenied)
            }
        }
        WorkspaceCommand::UpsertWorkspaceMember { .. }
        | WorkspaceCommand::RemoveWorkspaceMember { .. } => {
            if access.role.can_manage_members() {
                Ok(())
            } else {
                Err(ApiError::PermissionDenied)
            }
        }
    }
}

async fn owner_count(
    tx: &mut Transaction<'_, Postgres>,
    workspace_id: Uuid,
) -> Result<i64, ApiError> {
    sqlx::query_scalar::<_, i64>(
        "SELECT COUNT(*) FROM kshift.workspace_member WHERE workspace_id = $1 AND role = 'owner'",
    )
    .bind(workspace_id)
    .fetch_one(&mut **tx)
    .await
    .map_err(|error| database_error(error, "count workspace owners"))
}

fn check_expected_workspace_version(
    workspace_id: Uuid,
    current: u64,
    expected: Option<u64>,
) -> Result<(), ApiError> {
    match expected {
        Some(expected) if expected == current => Ok(()),
        Some(_) => Err(ApiError::WorkspaceConflict {
            workspace_id,
            current_workspace_version: current,
        }),
        None => Err(ApiError::InvalidArgument(
            "expected_workspace_version is required".to_owned(),
        )),
    }
}

async fn lock_workspace_command_key(
    tx: &mut Transaction<'_, Postgres>,
    client: Uuid,
    command: Uuid,
) -> Result<(), ApiError> {
    sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))")
        .bind(format!("workspace:{client}:{command}"))
        .execute(&mut **tx)
        .await
        .map_err(|error| database_error(error, "lock workspace idempotency key"))?;
    Ok(())
}

async fn load_existing_workspace_result(
    tx: &mut Transaction<'_, Postgres>,
    client: Uuid,
    command: Uuid,
) -> Result<Option<CommandResultRow>, ApiError> {
    sqlx::query_as::<_, CommandResultRow>(
        r#"
        SELECT workspace_id, actor_id, request_digest, response_payload
        FROM kshift.workspace_command_result
        WHERE client_id = $1 AND command_id = $2
        "#,
    )
    .bind(client)
    .bind(command)
    .fetch_optional(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load workspace idempotency record"))
}

fn validate_workspace_replay(
    actor: &AuthenticatedUser,
    request: &WorkspaceCommandEnvelope,
    digest: &[u8],
    existing: &CommandResultRow,
) -> Result<(), ApiError> {
    if existing.actor_id != actor.id
        || existing.workspace_id != request.workspace_id
        || existing.request_digest.as_slice() != digest
    {
        return Err(ApiError::AlreadyExists(
            "command_id was already used with a different request".to_owned(),
        ));
    }
    Ok(())
}

#[allow(clippy::too_many_arguments)]
async fn store_workspace_command_result(
    tx: &mut Transaction<'_, Postgres>,
    client: Uuid,
    command: Uuid,
    workspace: Uuid,
    actor: Uuid,
    digest: &[u8],
    payload: Vec<u8>,
    now: DateTime<Utc>,
) -> Result<(), ApiError> {
    sqlx::query(
        r#"
        INSERT INTO kshift.workspace_command_result (
            client_id, command_id, workspace_id, actor_id, request_digest,
            response_payload, created_at, expires_at
        )
        VALUES ($1, $2, $3, $4, $5, $6, $7, $7 + make_interval(days => $8))
        "#,
    )
    .bind(client)
    .bind(command)
    .bind(workspace)
    .bind(actor)
    .bind(digest)
    .bind(payload)
    .bind(now)
    .bind(IDEMPOTENCY_RETENTION_DAYS)
    .execute(&mut **tx)
    .await
    .map_err(|error| command_database_error(error, "store workspace command result"))?;
    Ok(())
}

#[allow(clippy::too_many_arguments)]
async fn insert_workspace_audit(
    tx: &mut Transaction<'_, Postgres>,
    workspace_id: Uuid,
    actor_id: Uuid,
    client_id: Uuid,
    command_id: Uuid,
    command_name: &str,
    target_user_id: Option<Uuid>,
    target_role: Option<&str>,
    before_data: Option<serde_json::Value>,
    after_data: Option<serde_json::Value>,
    occurred_at: DateTime<Utc>,
) -> Result<(), ApiError> {
    sqlx::query(
        r#"
        INSERT INTO kshift.workspace_audit_log (
            id, workspace_id, actor_id, client_id, command_id, command_name,
            target_user_id, target_role, before_data, after_data, occurred_at
        )
        VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
        "#,
    )
    .bind(Uuid::new_v4())
    .bind(workspace_id)
    .bind(actor_id)
    .bind(client_id)
    .bind(command_id)
    .bind(command_name)
    .bind(target_user_id)
    .bind(target_role)
    .bind(before_data)
    .bind(after_data)
    .bind(occurred_at)
    .execute(&mut **tx)
    .await
    .map_err(|error| database_error(error, "insert workspace audit"))?;
    Ok(())
}

pub(super) async fn invalidate_workspace_pipeline_cache(
    tx: &mut Transaction<'_, Postgres>,
    workspace_id: Uuid,
    now: DateTime<Utc>,
) -> Result<(), ApiError> {
    sqlx::query(
        r#"
        INSERT INTO kshift.pipeline_cache_revision (project_id, revision, updated_at)
        SELECT id, 1, $2
        FROM kshift.project
        WHERE workspace_id = $1
        ON CONFLICT (project_id) DO UPDATE SET
            revision = kshift.pipeline_cache_revision.revision + 1,
            updated_at = EXCLUDED.updated_at
        "#,
    )
    .bind(workspace_id)
    .bind(now)
    .execute(&mut **tx)
    .await
    .map_err(|error| database_error(error, "invalidate workspace pipeline cache"))?;
    Ok(())
}

pub(super) async fn invalidate_workspace_github_permissions(
    tx: &mut Transaction<'_, Postgres>,
    workspace_id: Uuid,
    user_id: Uuid,
) -> Result<(), ApiError> {
    sqlx::query(
        r#"
        DELETE FROM kshift.github_repository_access gra
        WHERE gra.user_identity_id IN (
            SELECT id FROM kshift.github_user_identity WHERE user_id = $2
        )
          AND gra.repository_uuid IN (
            SELECT binding.repository_uuid
            FROM kshift.github_project_binding binding
            JOIN kshift.project project ON project.id = binding.project_id
            WHERE project.workspace_id = $1
        )
        "#,
    )
    .bind(workspace_id)
    .bind(user_id)
    .execute(&mut **tx)
    .await
    .map_err(|error| database_error(error, "invalidate workspace GitHub permissions"))?;
    Ok(())
}

fn parse_workspace_kind(value: &str) -> Result<WorkspaceKind, ApiError> {
    match value {
        "personal" => Ok(WorkspaceKind::Personal),
        "team" => Ok(WorkspaceKind::Team),
        _ => Err(ApiError::Internal),
    }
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

fn workspace_role_to_db(role: WorkspaceRole) -> &'static str {
    match role {
        WorkspaceRole::Owner => "owner",
        WorkspaceRole::Admin => "admin",
        WorkspaceRole::Member => "member",
        WorkspaceRole::Guest => "guest",
    }
}
