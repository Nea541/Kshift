//! Only observations already collected by the existing provider adapter count.
//! Missing, truncated, inaccessible, changed or expired facts never pass.
use std::collections::BTreeMap;

use chrono::{DateTime, Utc};
use serde_json::Value;
use sqlx::FromRow;

use super::*;
use WorkflowGateVerdict::{Failed, Passed, Stale, Unknown};

#[derive(Clone, Debug, Eq, Ord, PartialEq, PartialOrd)]
struct ProviderFactKey {
    binding_id: Uuid,
    kind: String,
    external_object_id: String,
}

#[derive(FromRow)]
struct ProviderFactRow {
    reference_binding_id: Uuid,
    reference_kind: String,
    reference_external_object_id: String,
    source_version: String,
    parent_external_object_id: Option<String>,
    workflow_state: Option<String>,
    metadata: Value,
    synchronized_recently: bool,
}

#[derive(Debug, FromRow, PartialEq)]
struct ProviderFact {
    source_version: String,
    parent_external_object_id: Option<String>,
    workflow_state: Option<String>,
    metadata: Value,
    synchronized_recently: bool,
}

impl WorkflowApi {
    pub(super) async fn attestations(
        &self,
        tx: &mut Tx<'_>,
        key: Key,
        state: &WorkflowState,
    ) -> Result<Vec<Attestation>> {
        let attempt = core::frontier(state).attempt.ok_or(ApiError::Internal)?;
        let rows = sqlx::query_as::<_, (Uuid, Uuid, Vec<u8>, DateTime<Utc>)>("SELECT id,actor_id,input,recorded_at FROM kshift.workflow_attestation WHERE workflow_id=$1 AND stage=$2 AND attempt=$3 ORDER BY gate_key,platform_key")
            .bind(key.workflow).bind(attempt.stage).bind(bigint(attempt.attempt)?).fetch_all(&mut **tx).await.map_err(db)?;
        let now = Utc::now();
        let mut rows: Vec<Attestation> = rows
            .into_iter()
            .map(|(id, actor, input, recorded)| {
                Ok(Attestation {
                    id,
                    actor,
                    input: decode(input)?,
                    expired: (now - recorded).num_days() >= 7,
                    provider: Passed,
                })
            })
            .collect::<Result<_>>()?;
        let pr = if matches!(
            attempt.stage(),
            WorkflowStage::PrAcceptance | WorkflowStage::Merge
        ) {
            self.anchor(
                tx,
                key,
                state,
                &rows,
                WorkflowStage::PrAcceptance,
                "pr_template",
            )
            .await?
        } else {
            None
        };
        let merge = if attempt.stage() == WorkflowStage::Build {
            self.anchor(tx, key, state, &rows, WorkflowStage::Merge, "merge_receipt")
                .await?
        } else {
            None
        };
        let review = if attempt.stage() == WorkflowStage::Merge {
            self.anchor(
                tx,
                key,
                state,
                &rows,
                WorkflowStage::PrAcceptance,
                "code_review",
            )
            .await?
        } else {
            None
        };
        let references = rows
            .iter()
            .flat_map(|attestation| attestation.input.source_facts.iter())
            .chain(pr.iter())
            .chain(merge.iter())
            .chain(review.iter())
            .collect::<Vec<_>>();
        let facts = load_provider_facts(
            tx,
            key.project,
            self.provider_freshness_seconds,
            &references,
        )
        .await?;
        let pr_head = match attempt.stage() {
            WorkflowStage::PrAcceptance => anchor_metadata(&facts, pr.as_ref(), "head_sha")?,
            WorkflowStage::Merge => anchor_metadata(&facts, review.as_ref(), "commit_sha")?,
            _ => None,
        };
        let merge_sha = anchor_metadata(&facts, merge.as_ref(), "merge_commit_sha")?;
        for attestation in &mut rows {
            for reference in &attestation.input.source_facts {
                let verdict = match provider_fact_key(reference)? {
                    None => Unknown,
                    Some(fact_key) => match facts.get(&fact_key) {
                        Some(row)
                            if !row.synchronized_recently
                                || row.source_version != reference.source_version =>
                        {
                            Stale
                        }
                        Some(row) => predicate(
                            &attestation.input.gate_key,
                            reference,
                            row,
                            pr.as_ref(),
                            pr_head.as_deref(),
                            merge_sha.as_deref(),
                        ),
                        None => Unknown,
                    },
                };
                attestation.provider = match (attestation.provider, verdict) {
                    (Failed, _) | (_, Failed) => Failed,
                    (Stale, _) | (_, Stale) => Stale,
                    (Unknown, _) | (_, Unknown) => Unknown,
                    _ => Passed,
                };
            }
        }
        Ok(rows)
    }

    async fn anchor(
        &self,
        tx: &mut Tx<'_>,
        key: Key,
        state: &WorkflowState,
        rows: &[Attestation],
        stage: WorkflowStage,
        gate: &str,
    ) -> Result<Option<WorkflowSourceFactRef>> {
        let Some(attempt) = state
            .active_attempts
            .iter()
            .filter_map(|a| a.attempt)
            .find(|a| a.stage() == stage)
        else {
            return Ok(None);
        };
        if Some(attempt) == core::frontier(state).attempt {
            return Ok(rows
                .iter()
                .find(|a| a.input.gate_key == gate)
                .and_then(|a| a.input.source_facts.first())
                .cloned());
        }
        let input: Option<Vec<u8>> = sqlx::query_scalar("SELECT input FROM kshift.workflow_attestation WHERE workflow_id=$1 AND stage=$2 AND attempt=$3 AND gate_key=$4 AND platform_key='' ")
            .bind(key.workflow).bind(attempt.stage).bind(bigint(attempt.attempt)?).bind(gate).fetch_optional(&mut **tx).await.map_err(db)?;
        Ok(input
            .map(decode::<RecordWorkflowEvidenceRequest>)
            .transpose()?
            .and_then(|i| i.source_facts.into_iter().next()))
    }
}

fn anchor_metadata(
    facts: &BTreeMap<ProviderFactKey, ProviderFact>,
    reference: Option<&WorkflowSourceFactRef>,
    field: &str,
) -> Result<Option<String>> {
    let Some(reference) = reference else {
        return Ok(None);
    };
    let Some(key) = provider_fact_key(reference)? else {
        return Ok(None);
    };
    Ok(facts
        .get(&key)
        .filter(|row| row.synchronized_recently && row.source_version == reference.source_version)
        .and_then(|row| string(&row.metadata, field).map(str::to_owned)))
}

fn provider_fact_key(reference: &WorkflowSourceFactRef) -> Result<Option<ProviderFactKey>> {
    let kind = match reference.kind() {
        GitHubObjectKind::Issue => "issue",
        GitHubObjectKind::PullRequest => "pull_request",
        GitHubObjectKind::Review => "review",
        GitHubObjectKind::CheckRun => "check_run",
        _ => return Ok(None),
    };
    Ok(Some(ProviderFactKey {
        binding_id: id(&reference.binding_id)?,
        kind: kind.to_owned(),
        external_object_id: reference.external_object_id.clone(),
    }))
}

async fn load_provider_facts(
    tx: &mut Tx<'_>,
    project: Uuid,
    provider_freshness_seconds: i64,
    references: &[&WorkflowSourceFactRef],
) -> Result<BTreeMap<ProviderFactKey, ProviderFact>> {
    let mut requested = BTreeMap::<ProviderFactKey, &'static str>::new();
    for reference in references {
        if let Some(key) = provider_fact_key(reference)? {
            let kind = match reference.kind() {
                GitHubObjectKind::Issue => "issue",
                GitHubObjectKind::PullRequest => "pull_request",
                GitHubObjectKind::Review => "review",
                GitHubObjectKind::CheckRun => "check_run",
                _ => unreachable!("provider_fact_key filters unsupported kinds"),
            };
            requested.entry(key).or_insert(kind);
        }
    }
    if requested.is_empty() {
        return Ok(BTreeMap::new());
    }

    let binding_ids = requested
        .keys()
        .map(|key| key.binding_id)
        .collect::<Vec<_>>();
    let kinds = requested.values().copied().collect::<Vec<_>>();
    let external_object_ids = requested
        .keys()
        .map(|key| key.external_object_id.clone())
        .collect::<Vec<_>>();
    // Keep the fact snapshot in the caller's transaction and lock the exact
    // object/binding/connection rows once for the bounded W64 request.
    let rows: Vec<ProviderFactRow> = sqlx::query_as(
        r#"
        WITH requested_facts AS (
            SELECT requested.binding_id, requested.kind, requested.external_object_id
            FROM unnest($2::uuid[], $3::text[], $4::text[])
                 AS requested(binding_id, kind, external_object_id)
        )
        SELECT requested.binding_id AS reference_binding_id,
               requested.kind AS reference_kind,
               requested.external_object_id AS reference_external_object_id,
               o.source_version,
               o.parent_external_object_id,
               o.workflow_state,
               o.metadata,
               (o.freshness IN ('fresh','stale')
                AND o.last_synced_at >= now() - make_interval(secs => $5::double precision)
                AND b.freshness IN ('fresh','stale')
                AND b.last_success_at >= now() - make_interval(secs => $5::double precision))
                   IS TRUE AS synchronized_recently
        FROM requested_facts requested
        JOIN kshift.github_external_object o
          ON o.binding_id=requested.binding_id
         AND o.kind=requested.kind
         AND o.external_object_id=requested.external_object_id
        JOIN kshift.github_project_binding b ON o.binding_id=b.id
        JOIN kshift.github_connection c ON b.connection_id=c.id
        WHERE c.state='active'
          AND b.id=ANY($2)
          AND b.project_id=$1
          AND b.state='enabled'
          AND o.visibility='visible'
          AND NOT o.is_truncated
        FOR SHARE OF o,b,c
        "#,
    )
    .bind(project)
    .bind(&binding_ids)
    .bind(&kinds)
    .bind(&external_object_ids)
    .bind(provider_freshness_seconds as f64)
    .fetch_all(&mut **tx)
    .await
    .map_err(db)?;

    Ok(rows
        .into_iter()
        .map(|row| {
            (
                ProviderFactKey {
                    binding_id: row.reference_binding_id,
                    kind: row.reference_kind,
                    external_object_id: row.reference_external_object_id,
                },
                ProviderFact {
                    source_version: row.source_version,
                    parent_external_object_id: row.parent_external_object_id,
                    workflow_state: row.workflow_state,
                    metadata: row.metadata,
                    synchronized_recently: row.synchronized_recently,
                },
            )
        })
        .collect())
}

fn string<'a>(metadata: &'a Value, key: &str) -> Option<&'a str> {
    metadata
        .get(key)
        .and_then(Value::as_str)
        .filter(|s| !s.trim().is_empty())
}

fn predicate(
    gate: &str,
    reference: &WorkflowSourceFactRef,
    row: &ProviderFact,
    pr: Option<&WorkflowSourceFactRef>,
    pr_head: Option<&str>,
    merge_sha: Option<&str>,
) -> WorkflowGateVerdict {
    use GitHubObjectKind::*;
    let value = row.workflow_state.as_deref();
    let identifies_pr = |external: &str| {
        pr.is_some_and(|r| r.kind() == PullRequest && r.external_object_id == external)
    };
    let correct = match (gate, reference.kind()) {
        ("issue_admission", Issue) => {
            value == Some("open") && string(&row.metadata, "body").is_some()
        }
        ("pr_template", PullRequest) => {
            value == Some("open")
                && row.metadata.get("draft").and_then(Value::as_bool) == Some(false)
                && string(&row.metadata, "body").is_some()
                && string(&row.metadata, "head_sha").is_some()
        }
        ("code_review", Review) => {
            value.is_some_and(|s| s.eq_ignore_ascii_case("approved"))
                && row
                    .parent_external_object_id
                    .as_deref()
                    .is_some_and(identifies_pr)
                && pr_head.is_some_and(|sha| string(&row.metadata, "commit_sha") == Some(sha))
        }
        ("ci_checks", CheckRun) => {
            value == Some("success")
                && pr_head.is_some_and(|sha| row.parent_external_object_id.as_deref() == Some(sha))
        }
        ("merge_receipt", PullRequest) => {
            identifies_pr(&reference.external_object_id)
                && row.metadata.get("merged").and_then(Value::as_bool) == Some(true)
                && string(&row.metadata, "base_ref") == Some("main")
                && pr_head.is_some_and(|sha| string(&row.metadata, "head_sha") == Some(sha))
                && string(&row.metadata, "merge_commit_sha").is_some()
        }
        ("build_receipts", CheckRun) => {
            value == Some("success")
                && merge_sha
                    .is_some_and(|sha| row.parent_external_object_id.as_deref() == Some(sha))
        }
        _ => return Unknown,
    };
    if correct {
        Passed
    } else {
        Failed
    }
}

#[cfg(test)]
#[path = "evidence_tests.rs"]
mod evidence_tests;
