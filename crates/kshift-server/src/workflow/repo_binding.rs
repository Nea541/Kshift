//! Imported Discussion registration, deliberately separate from transitions and outbox.
use super::*;
use crate::{
    auth::hash_token,
    github::{repository, GitHubApi},
};
use hmac::{Hmac, Mac};
use sha2::{Digest, Sha256};

const SESSION_HEADER: &str = "kshift-workflow-binding-session";
const IMPACT: &str = "register_workflow_requirements_intake_only";
const PAGE: i64 = 25;
const PREVIEW_TTL_SECONDS: i64 = 120;

struct CommandIds {
    project: Uuid,
    binding: Uuid,
    object: Uuid,
    command: Uuid,
}

impl CommandIds {
    fn parse(command: &WorkflowBindingCommand) -> Result<Self> {
        if !bounded(&command.expected_source_version, 256) {
            return Err(bad("expected_source_version is required"));
        }
        Ok(Self {
            project: id(&command.project_id)?,
            binding: id(&command.binding_id)?,
            object: id(&command.object_id)?,
            command: id(&command.command_id)?,
        })
    }
}

fn session_digest<T>(request: &Request<T>) -> Result<[u8; 32]> {
    let mut values = request.metadata().get_all(SESSION_HEADER).iter();
    let token = values
        .next()
        .and_then(|x| x.to_str().ok())
        .ok_or(ApiError::Unauthenticated)?;
    if values.next().is_some()
        || token.len() != 64
        || !token
            .bytes()
            .all(|x| x.is_ascii_digit() || (b'a'..=b'f').contains(&x))
    {
        return Err(ApiError::Unauthenticated);
    }
    Ok(hash_token(token))
}

async fn operator(tx: &mut Tx<'_>, actor: Uuid, project: Uuid, digest: &[u8; 32]) -> Result<Uuid> {
    sqlx::query_scalar::<_, Option<Uuid>>("SELECT kshift.lock_workflow_binding_operator($1,$2,$3)")
        .bind(actor)
        .bind(project)
        .bind(digest.as_slice())
        .fetch_one(&mut **tx)
        .await
        .map_err(db)?
        .ok_or(ApiError::PermissionDenied)
}

fn repository_summary(binding: &repository::BindingRecord) -> WorkflowBindingRepository {
    WorkflowBindingRepository {
        binding_id: binding.id.to_string(),
        repository_uuid: binding.repository_uuid.to_string(),
        repository_name: binding.full_name.clone(),
        binding_version: binding.version,
    }
}

fn source_summary(projected: GitHubObject) -> WorkflowBindingSource {
    WorkflowBindingSource {
        object_id: projected.object_id,
        external_object_id: projected.external_object_id,
        title: projected.title.unwrap_or_default(),
        source_version: projected.source_version,
        freshness: projected.freshness,
        observed_at_unix_seconds: projected.last_synced_at.map_or(0, |t| t.seconds),
        source_url: projected.source_url,
    }
}

async fn selected_source(
    tx: &mut Tx<'_>,
    command: &CommandIds,
) -> Result<repository::ObjectRecord> {
    let locked: Option<Uuid> = sqlx::query_scalar("SELECT id FROM kshift.github_external_object WHERE id=$1 AND binding_id=$2 AND kind='discussion' AND visibility='visible' AND tombstoned_at IS NULL FOR SHARE")
        .bind(command.object).bind(command.binding).fetch_optional(&mut **tx).await.map_err(db)?;
    if locked.is_none() {
        return Err(precondition("discussion_not_available"));
    }
    repository::load_object(&mut **tx, command.project, command.object).await
}

fn validate_source(
    discussion: &WorkflowBindingSource,
    command: &WorkflowBindingCommand,
) -> Result<()> {
    if discussion.freshness() != GitHubFreshness::Fresh {
        return Err(precondition("discussion_not_fresh"));
    }
    if !bounded(&discussion.external_object_id, 256)
        || discussion.source_version != command.expected_source_version
    {
        return Err(precondition("discussion_source_version_changed"));
    }
    Ok(())
}

impl WorkflowApi {
    fn github_binding_authority(&self) -> Result<&GitHubApi> {
        self.github
            .as_ref()
            .ok_or_else(|| precondition("workflow_binding_disabled"))
    }

    async fn begin_binding(
        &self,
        actor: Uuid,
        project: Uuid,
        digest: &[u8; 32],
    ) -> Result<(Tx<'_>, Uuid)> {
        let (mut tx, role) = self
            .begin(
                Key {
                    project,
                    workflow: Uuid::nil(),
                },
                actor,
                true,
            )
            .await?;
        if role != "admin" {
            return Err(ApiError::PermissionDenied);
        }
        let session = operator(&mut tx, actor, project, digest).await?;
        Ok((tx, session))
    }

    fn preview_mac(&self, session: Uuid, preview: &WorkflowBindingPreview) -> Hmac<Sha256> {
        let mut mac = Hmac::<Sha256>::new_from_slice(&self.binding_preview_key)
            .expect("fixed-length HMAC key");
        mac.update(b"kshift.workflow.binding.preview.v1\0");
        mac.update(session.as_bytes());
        let mut message = preview.clone();
        message.signature.clear();
        mac.update(&message.encode_to_vec());
        mac
    }

    pub(super) async fn binding_sources(
        &self,
        request: Request<ListWorkflowBindingSourcesRequest>,
    ) -> Result<ListWorkflowBindingSourcesResponse> {
        let actor = self.actor(&request).await?;
        let digest = session_digest(&request)?;
        let github = self.github_binding_authority()?;
        let input = request.into_inner();
        let project = id(&input.project_id)?;
        let page = input
            .page_token
            .as_deref()
            .unwrap_or("0")
            .parse::<i64>()
            .ok()
            .filter(|n| (0..=1_000_000).contains(n))
            .ok_or_else(|| bad("invalid page token"))?;
        let (mut tx, _) = self.begin_binding(actor, project, &digest).await?;
        let binding = repository::locked_imported_binding(&mut tx, project, None).await?;
        github
            .authorize_workflow_binding_source(&mut tx, actor, &binding)
            .await?;
        let objects = repository::list_objects(
            &mut *tx,
            project,
            Some(binding.id),
            &[domain::integration::GitHubObjectKind::Discussion],
            false,
            PAGE + 1,
            page,
        )
        .await?;
        operator(&mut tx, actor, project, &digest).await?;
        Ok(ListWorkflowBindingSourcesResponse {
            repository: Some(repository_summary(&binding)),
            next_page_token: (objects.len() > PAGE as usize).then(|| (page + PAGE).to_string()),
            discussions: objects
                .iter()
                .take(PAGE as usize)
                .map(|o| source_summary(github.workflow_binding_projection(&binding, o)))
                .collect(),
        })
    }

    pub(super) async fn binding_preview(
        &self,
        request: Request<PreviewWorkflowBindingRequest>,
    ) -> Result<PreviewWorkflowBindingResponse> {
        let actor = self.actor(&request).await?;
        let digest = session_digest(&request)?;
        let github = self.github_binding_authority()?;
        let command = request
            .into_inner()
            .command
            .ok_or_else(|| bad("command is required"))?;
        let ids = CommandIds::parse(&command)?;
        let (mut tx, session) = self.begin_binding(actor, ids.project, &digest).await?;
        let binding =
            repository::locked_imported_binding(&mut tx, ids.project, Some(ids.binding)).await?;
        let object = selected_source(&mut tx, &ids).await?;
        let access = github
            .authorize_workflow_binding_source(&mut tx, actor, &binding)
            .await?;
        let discussion = source_summary(github.workflow_binding_projection(&binding, &object));
        validate_source(&discussion, &command)?;
        operator(&mut tx, actor, ids.project, &digest).await?;
        let existing: bool = sqlx::query_scalar("SELECT EXISTS(SELECT FROM kshift.workflow_instance WHERE binding_id=$1 AND discussion_external_id=$2)")
            .bind(ids.binding).bind(&discussion.external_object_id).fetch_one(&mut *tx).await.map_err(db)?;
        if existing {
            return Err(ApiError::AlreadyExists(
                "discussion_already_registered".into(),
            ));
        }
        let mut preview = WorkflowBindingPreview {
            command: Some(command),
            repository: Some(repository_summary(&binding)),
            discussion: Some(discussion),
            repository_access: access.into(),
            actor_id: actor.to_string(),
            gui_session_id: session.to_string(),
            workflow_id: Uuid::new_v4().to_string(),
            expires_at_unix_seconds: Utc::now().timestamp() + PREVIEW_TTL_SECONDS,
            signature: String::new(),
            impact: IMPACT.into(),
        };
        preview.signature =
            hex::encode(self.preview_mac(session, &preview).finalize().into_bytes());
        Ok(PreviewWorkflowBindingResponse {
            preview: Some(preview),
        })
    }

    pub(super) async fn binding_commit(
        &self,
        request: Request<CommitWorkflowBindingRequest>,
    ) -> Result<CommitWorkflowBindingResponse> {
        let actor = self.actor(&request).await?;
        let digest = session_digest(&request)?;
        let github = self.github_binding_authority()?;
        let input = request.into_inner();
        if !input.confirmed {
            return Err(precondition("binding_confirmation_required"));
        }
        let preview = input
            .preview
            .as_ref()
            .ok_or_else(|| bad("preview is required"))?;
        let command = preview
            .command
            .as_ref()
            .ok_or_else(|| bad("command is required"))?;
        let ids = CommandIds::parse(command)?;
        let workflow = id(&preview.workflow_id)?;
        let request_hash = Sha256::digest(input.encode_to_vec());
        let (mut tx, session) = self.begin_binding(actor, ids.project, &digest).await?;
        // Reject another operator or GUI session before looking up any receipt
        // or interpreting an expired preview as evidence of non-commit.
        if preview.actor_id != actor.to_string() || preview.gui_session_id != session.to_string() {
            return Err(ApiError::PermissionDenied);
        }
        // Independent of provider binding so two different targets sharing a
        // command identity cannot both commit, even across projects/sessions.
        sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))")
            .bind(format!("workflow-binding:{actor}:{}", ids.command))
            .execute(&mut *tx)
            .await
            .map_err(db)?;
        let previous: Option<(Uuid, Vec<u8>, Vec<u8>)> = sqlx::query_as("SELECT session_id,request_sha256,response FROM kshift.workflow_binding_receipt WHERE actor_id=$1 AND command_id=$2")
            .bind(actor).bind(ids.command).fetch_optional(&mut *tx).await.map_err(db)?;
        if previous
            .as_ref()
            .is_some_and(|(stored, _, _)| *stored != session)
        {
            return Err(ApiError::PermissionDenied);
        }
        if previous
            .as_ref()
            .is_some_and(|(_, hash, _)| hash.as_slice() != request_hash.as_slice())
        {
            return Err(ApiError::AlreadyExists("binding_command_collision".into()));
        }
        if previous.is_none() {
            if Utc::now().timestamp() >= preview.expires_at_unix_seconds {
                return Err(precondition("binding_preview_expired"));
            }
            let signature = hex::decode(&preview.signature)
                .map_err(|_| precondition("invalid_binding_preview"))?;
            self.preview_mac(session, preview)
                .verify_slice(&signature)
                .map_err(|_| precondition("invalid_binding_preview"))?;
        }
        let binding =
            repository::locked_imported_binding(&mut tx, ids.project, Some(ids.binding)).await?;
        let object = selected_source(&mut tx, &ids).await?;
        let access = github
            .authorize_workflow_binding_source(&mut tx, actor, &binding)
            .await?;
        operator(&mut tx, actor, ids.project, &digest).await?;
        if let Some((_, _, receipt)) = previous {
            return decode(receipt);
        }
        let now = Utc::now();
        if now.timestamp() >= preview.expires_at_unix_seconds {
            return Err(precondition("binding_preview_expired"));
        }
        let repository = repository_summary(&binding);
        let discussion = source_summary(github.workflow_binding_projection(&binding, &object));
        validate_source(&discussion, command)?;
        let mut comparison = discussion.clone();
        // An unchanged observation can refresh without invalidating the reviewed entity version.
        comparison.observed_at_unix_seconds = preview
            .discussion
            .as_ref()
            .map_or(0, |d| d.observed_at_unix_seconds);
        if preview.repository.as_ref() != Some(&repository)
            || preview.discussion.as_ref() != Some(&comparison)
            || preview.repository_access() != access
        {
            return Err(precondition("binding_preview_changed"));
        }
        let roster = roster(&mut tx, ids.project).await?;
        if !roster
            .get(&(WorkflowRole::Owner as i32))
            .is_some_and(|p| p.human && p.actor == actor)
        {
            return Err(ApiError::PermissionDenied);
        }
        let discussion_ref = WorkflowDiscussionRef {
            binding_id: command.binding_id.clone(),
            external_object_id: discussion.external_object_id.clone(),
        };
        let initial = core::initial_state(workflow, discussion_ref, &roster);
        let inserted = sqlx::query("INSERT INTO kshift.workflow_instance (id,project_id,binding_id,discussion_external_id,revision,snapshot) VALUES ($1,$2,$3,$4,0,$5) ON CONFLICT DO NOTHING")
            .bind(workflow).bind(ids.project).bind(ids.binding).bind(&discussion.external_object_id).bind(initial.encode_to_vec())
            .execute(&mut *tx).await.map_err(db)?.rows_affected();
        if inserted != 1 {
            return Err(ApiError::AlreadyExists(
                "discussion_already_registered".into(),
            ));
        }
        let receipt_id = Uuid::new_v4();
        let response = CommitWorkflowBindingResponse {
            receipt: Some(WorkflowBindingReceipt {
                receipt_id: receipt_id.to_string(),
                project_id: command.project_id.clone(),
                workflow_id: workflow.to_string(),
                command_id: command.command_id.clone(),
                actor_id: actor.to_string(),
                gui_session_id: session.to_string(),
                repository: Some(repository),
                discussion: Some(discussion),
                bound_at_unix_seconds: now.timestamp(),
            }),
        };
        sqlx::query("INSERT INTO kshift.workflow_binding_receipt (receipt_id,workflow_id,actor_id,session_id,command_id,request_sha256,response,bound_at) VALUES ($1,$2,$3,$4,$5,$6,$7,$8)")
            .bind(receipt_id).bind(workflow).bind(actor).bind(session).bind(ids.command).bind(request_hash.as_slice()).bind(response.encode_to_vec()).bind(now)
            .execute(&mut *tx).await.map_err(db)?;
        tx.commit().await.map_err(db)?;
        Ok(response)
    }
}
