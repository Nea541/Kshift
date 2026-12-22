//! Canonical Kshift capability catalog.

use std::collections::BTreeMap;
use std::sync::LazyLock;

use serde::{Deserialize, Serialize};
use serde_json::Value;

/// Embedded canonical catalog. The JSON file is the canonical manifest and
/// machine-readable snapshot; this module provides typed access.
pub const CAPABILITY_CATALOG_JSON: &str = include_str!("../../../capabilities/catalog.v1.json");

static CATALOG: LazyLock<CapabilityCatalog> = LazyLock::new(|| {
    serde_json::from_str(CAPABILITY_CATALOG_JSON)
        .expect("embedded capability catalog must be valid JSON")
});

/// Stable capability exposure state for one adapter surface.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ExposureState {
    /// The adapter exposes the capability.
    Active,
    /// The adapter exposes a derived projection of another capability.
    Derived,
    /// The adapter is intended to expose the capability in a later slice.
    Planned,
    /// The adapter must reject the capability.
    Forbidden,
    /// The adapter does not apply to the capability.
    NotApplicable,
}

/// Capability lifecycle status.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CapabilityStatus {
    /// The capability is current.
    Active,
    /// The capability remains callable but should be replaced.
    Deprecated,
    /// The capability exists but violates a required Core Runtime boundary.
    KnownGap,
}

/// Capability effect classification.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CapabilityEffect {
    /// The capability only reads business state.
    Read,
    /// The capability changes business state.
    Write,
    /// The capability removes or irreversibly changes business state.
    Destructive,
}

/// Exposure state for every supported adapter surface.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct CapabilityExposure {
    /// gRPC exposure.
    pub grpc: ExposureState,
    /// Core API exposure.
    pub core: ExposureState,
    /// Shared Rust client exposure.
    pub client: ExposureState,
    /// C ABI exposure.
    pub ffi: ExposureState,
    /// Headless CLI exposure.
    pub cli: ExposureState,
    /// MCP exposure.
    pub mcp: ExposureState,
    /// UI exposure across supported platforms.
    pub ui: ExposureState,
}

/// Implementation bindings for one capability. Values remain JSON objects so
/// the catalog can describe RPC, command, projection and local utility origins
/// without leaking adapter-specific Rust types.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct CapabilityBindings {
    /// gRPC binding metadata.
    pub grpc: Option<Value>,
    /// Command variant carried by `ExecuteCommand` or `ExecutePlanDepthCommand`.
    pub command_variant: Option<String>,
    /// Core API binding metadata.
    pub core_api: Option<Value>,
    /// Shared client binding metadata.
    pub client: Option<Value>,
    /// C ABI symbol metadata.
    pub ffi_symbol: Option<Value>,
    /// MCP tool name.
    pub mcp_tool: Option<String>,
    /// CLI dispatch identifier.
    pub cli_dispatch: Option<String>,
}

/// Known gap that prevents a capability from becoming fully active.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct KnownGap {
    /// Responsible owner.
    pub owner: String,
    /// Why the capability remains a known gap.
    pub reason: String,
    /// Date by which the gap must be reviewed.
    pub review_by: String,
}

/// One product capability and its stable contract metadata.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Capability {
    /// Stable dotted capability identifier.
    pub id: String,
    /// Catalog major in which the capability was introduced.
    pub since: u64,
    /// Human-readable capability summary.
    pub summary: String,
    /// Lifecycle status.
    pub status: CapabilityStatus,
    /// Effect classification.
    pub effect: CapabilityEffect,
    /// Minimum authentication/authorization scope.
    pub auth: String,
    /// Input JSON Schema.
    pub input_schema: Value,
    /// Output JSON Schema.
    pub output_schema: Value,
    /// Stable business error codes.
    pub errors: Vec<String>,
    /// Revision and entity-version semantics.
    pub revision: BTreeMap<String, String>,
    /// Optional idempotency metadata.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub idempotency: Option<BTreeMap<String, String>>,
    /// Optional confirmation metadata.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub confirmation: Option<BTreeMap<String, String>>,
    /// Recovery semantics keyed by error or condition.
    pub recovery: BTreeMap<String, String>,
    /// Known boundary violation, when applicable.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub known_gap: Option<KnownGap>,
    /// Adapter exposure states.
    pub exposure: CapabilityExposure,
    /// Implementation bindings.
    pub bindings: CapabilityBindings,
    /// Optional adapter-specific JSON Schema overrides.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub adapter_schemas: BTreeMap<String, Value>,
}

/// Canonical capability catalog document.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct CapabilityCatalog {
    /// Catalog schema version.
    pub schema_version: u64,
    /// Catalog semantic major.
    pub catalog_version: u64,
    /// Catalog update date in ISO 8601 format.
    pub updated: String,
    /// Sorted capability descriptors.
    pub capabilities: Vec<Capability>,
}

impl Capability {
    /// Return an adapter-specific input schema when one is declared.
    pub fn input_schema_for(&self, surface: &str) -> &Value {
        self.adapter_schemas
            .get(surface)
            .and_then(|schemas| schemas.get("input_schema"))
            .unwrap_or(&self.input_schema)
    }

    /// Return an adapter-specific output schema when one is declared.
    pub fn output_schema_for(&self, surface: &str) -> &Value {
        self.adapter_schemas
            .get(surface)
            .and_then(|schemas| schemas.get("output_schema"))
            .unwrap_or(&self.output_schema)
    }
}

impl CapabilityCatalog {
    /// Find one capability by its stable id.
    pub fn capability(&self, id: &str) -> Option<&Capability> {
        self.capabilities
            .iter()
            .find(|capability| capability.id == id)
    }

    /// Iterate active capabilities.
    pub fn active(&self) -> impl Iterator<Item = &Capability> {
        self.capabilities
            .iter()
            .filter(|capability| capability.status == CapabilityStatus::Active)
    }

    /// Iterate capabilities active for MCP and return their tool names.
    pub fn mcp_tools(&self) -> impl Iterator<Item = (&Capability, &str)> {
        self.capabilities.iter().filter_map(|capability| {
            let tool = capability.bindings.mcp_tool.as_deref()?;
            (capability.status == CapabilityStatus::Active
                && capability.exposure.mcp == ExposureState::Active)
                .then_some((capability, tool))
        })
    }
}

/// Return the embedded canonical catalog.
pub fn capability_catalog() -> &'static CapabilityCatalog {
    &CATALOG
}

/// Return the exact canonical catalog bytes embedded in the binary.
pub fn capability_catalog_json() -> &'static str {
    CAPABILITY_CATALOG_JSON
}

/// Serialize the catalog in compact form with stable field ordering.
pub fn compact_capability_catalog_json() -> String {
    serde_json::to_string(capability_catalog())
        .expect("capability catalog serialization must not fail")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn catalog_is_sorted_and_unique() {
        let catalog = capability_catalog();
        let ids = catalog
            .capabilities
            .iter()
            .map(|capability| capability.id.as_str())
            .collect::<Vec<_>>();
        let mut sorted = ids.clone();
        sorted.sort_unstable();
        assert_eq!(ids, sorted);
        sorted.dedup();
        assert_eq!(ids.len(), sorted.len());
    }

    #[test]
    fn representative_capabilities_are_present() {
        let catalog = capability_catalog();
        for id in [
            "project.list",
            "project.overview",
            "task.search",
            "task.get",
            "mindmap.get",
            "task.create",
            "task.delete",
            "task.batch_update",
            "task.update",
            "plan.snapshot",
        ] {
            assert!(catalog.capability(id).is_some(), "missing {id}");
        }
    }

    #[test]
    fn mcp_tools_are_read_only() {
        let tools = capability_catalog()
            .mcp_tools()
            .map(|(capability, tool)| {
                assert_eq!(capability.effect, CapabilityEffect::Read);
                tool
            })
            .collect::<Vec<_>>();
        assert_eq!(
            tools,
            vec![
                "get_mind_map",
                "list_projects",
                "get_project_overview",
                "get_task",
                "search_tasks",
                "explain_workflow_gates",
                "get_workflow",
                "get_delivery_pipeline",
                "get_workflow_template",
                "draft_workflow_transition",
                "preview_workflow_transition",
                "list_workspaces",
                "list_workspace_projects",
            ]
        );
        for id in [
            "task.update",
            "workflow.transition.execute",
            "workflow.instance.create",
            "workflow.evidence.record",
        ] {
            let write = capability_catalog().capability(id).unwrap();
            assert_eq!(write.exposure.mcp, ExposureState::Forbidden);
            assert!(write.bindings.mcp_tool.is_none());
        }
    }

    #[test]
    fn task_update_cli_write_contract_is_active_and_confirmed() {
        let update = capability_catalog().capability("task.update").unwrap();
        assert_eq!(update.effect, CapabilityEffect::Write);
        assert_eq!(update.exposure.cli, ExposureState::Active);
        assert_eq!(update.bindings.cli_dispatch.as_deref(), Some("task.update"));
        assert_eq!(
            update
                .confirmation
                .as_ref()
                .and_then(|value| value.get("cli"))
                .map(String::as_str),
            Some("required")
        );
        assert!(update.input_schema["required"]
            .as_array()
            .unwrap()
            .iter()
            .any(|value| value == "expected_project_revision"));
        assert_eq!(
            update.revision.get("project").map(String::as_str),
            Some("required_input_and_output")
        );
        assert_eq!(
            update
                .revision
                .get("ffi_project_revision")
                .map(String::as_str),
            Some("optional_input_and_output")
        );
        assert!(update
            .errors
            .iter()
            .any(|value| value == "resource_exhausted"));
    }

    #[test]
    fn task_update_patch_nullability_and_enums_match_domain_semantics() {
        let update = capability_catalog().capability("task.update").unwrap();
        let patch = &update.input_schema["properties"]["patch"]["properties"];
        let nullable = patch
            .as_object()
            .unwrap()
            .iter()
            .filter(|(_, schema)| {
                schema["type"]
                    .as_array()
                    .is_some_and(|types| types.iter().any(|value| value == "null"))
            })
            .map(|(field, _)| field.as_str())
            .collect::<Vec<_>>();
        assert_eq!(
            nullable,
            vec![
                "due_on",
                "parent_task_id",
                "reminder_minutes_before",
                "repeat_rule",
                "starts_on",
                "time_block",
                "travel_minutes_before",
            ]
        );
        assert_eq!(
            patch["status"]["enum"],
            serde_json::json!(["todo", "in_progress", "blocked", "done"])
        );
        assert_eq!(
            patch["priority"]["enum"],
            serde_json::json!(["none", "low", "medium", "high", "urgent"])
        );
        assert_eq!(
            patch["repeat_rule"]["pattern"],
            serde_json::json!(
                "^(daily|weekly|monthly|yearly|every:([1-9]|[1-9][0-9]):(day|week|month|year))$"
            )
        );
        assert_eq!(patch["travel_minutes_before"]["minimum"], 5);
        assert_eq!(patch["travel_minutes_before"]["maximum"], 1440);
        for field in ["planned_on", "starts_on", "due_on"] {
            assert_eq!(patch[field]["format"], "date");
        }
    }

    #[test]
    fn task_update_patch_field_sets_match_canonical_and_ffi_schemas() {
        let update = capability_catalog().capability("task.update").unwrap();
        let canonical = update.input_schema["properties"]["patch"]["properties"]
            .as_object()
            .expect("canonical patch object");
        let ffi = update.adapter_schemas["ffi"]["input_schema"]["properties"]["command"]
            ["properties"]["value"]["properties"]
            .as_object()
            .expect("FFI patch object");
        let mut ffi_patch_fields = ffi.keys().cloned().collect::<Vec<_>>();
        ffi_patch_fields.retain(|field| field != "task_id" && field != "expected_entity_version");
        let mut canonical_fields = canonical.keys().cloned().collect::<Vec<_>>();
        canonical_fields.sort();
        ffi_patch_fields.sort();
        assert_eq!(canonical_fields, ffi_patch_fields);
        for field in canonical_fields {
            assert_eq!(
                canonical[&field], ffi[&field],
                "field schema drift: {field}"
            );
        }
    }

    #[test]
    fn plan_capabilities_use_the_shell_neutral_core_authority() {
        let catalog = capability_catalog();
        for id in [
            "plan.snapshot",
            "plan.report",
            "plan.predictions",
            "plan.task.set_status",
            "plan.task.reschedule",
            "plan.task.linked_reschedule_preview",
            "plan.task.linked_reschedule",
            "plan.rollback",
        ] {
            let capability = catalog.capability(id).expect("plan capability exists");
            assert_eq!(capability.status, CapabilityStatus::Active);
            assert!(capability.known_gap.is_none());
            assert_eq!(capability.exposure.core, ExposureState::Active);
            assert!(capability.bindings.core_api.is_some());
        }
    }

    #[test]
    fn plan_report_canonical_fixture_matches_work_report() {
        let report: kshift_core::WorkReport = serde_json::from_str(include_str!(
            "../../../capabilities/fixtures/plan.report.canonical.output.json"
        ))
        .expect("canonical report fixture should deserialize");
        assert_eq!(report.source_revision, 5);
        let schema = &capability_catalog()
            .capability("plan.report")
            .expect("plan report capability")
            .output_schema;
        assert!(schema["required"]
            .as_array()
            .unwrap()
            .iter()
            .all(|v| v != "html"));
    }

    #[test]
    fn compact_json_round_trips() {
        let compact = compact_capability_catalog_json();
        let decoded: CapabilityCatalog = serde_json::from_str(&compact).unwrap();
        assert_eq!(&decoded, capability_catalog());
    }
}
