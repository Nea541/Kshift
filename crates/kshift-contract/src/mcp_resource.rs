//! Explicit MCP resource bindings.
//!
//! MCP resources are not tools and therefore cannot be inferred safely from
//! `mcp_tools()` alone. This small registry keeps the resource surface
//! attached to capability ids while the central catalog remains owned by the
//! capability migration ledger.

/// One MCP resource or resource template.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct McpResourceBinding {
    /// Stable URI or URI template.
    pub uri: &'static str,
    /// Whether `uri` is a template.
    pub is_template: bool,
    /// Canonical capability id backing the projection.
    pub capability_id: &'static str,
    /// Human-readable name.
    pub name: &'static str,
    /// Human-readable description.
    pub description: &'static str,
    /// MIME type of the resource payload.
    pub mime_type: &'static str,
}

/// Canonical MCP resource bindings.
pub const MCP_RESOURCE_BINDINGS: [McpResourceBinding; 3] = [
    McpResourceBinding {
        uri: "kshift://projects",
        is_template: false,
        capability_id: "project.list",
        name: "Visible Kshift projects",
        description: "Projects visible to the authenticated Kshift identity",
        mime_type: "application/json",
    },
    McpResourceBinding {
        uri: "kshift://project/{project_id}/snapshot",
        is_template: true,
        capability_id: "project.overview",
        name: "Project overview",
        description: "Compact project snapshot summary",
        mime_type: "application/json",
    },
    McpResourceBinding {
        uri: "kshift://project/{project_id}/mind-map",
        is_template: true,
        capability_id: "mindmap.get",
        name: "Task mind map",
        description: "Read-only task graph projection",
        mime_type: "application/json",
    },
];

/// Return all canonical MCP resource bindings.
pub fn mcp_resource_bindings() -> &'static [McpResourceBinding] {
    &MCP_RESOURCE_BINDINGS
}

/// Find the exact fixed resource binding for a URI.
pub fn fixed_mcp_resource(uri: &str) -> Option<&'static McpResourceBinding> {
    MCP_RESOURCE_BINDINGS
        .iter()
        .find(|binding| !binding.is_template && binding.uri == uri)
}

/// Find a template binding by its leading URI segment and suffix.
pub fn template_mcp_resource(prefix: &str, suffix: &str) -> Option<&'static McpResourceBinding> {
    MCP_RESOURCE_BINDINGS.iter().find(|binding| {
        binding.is_template && binding.uri.starts_with(prefix) && binding.uri.ends_with(suffix)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::capability_catalog;

    #[test]
    fn every_mcp_resource_maps_to_a_catalog_capability() {
        for binding in mcp_resource_bindings() {
            assert!(
                capability_catalog()
                    .capability(binding.capability_id)
                    .is_some(),
                "missing capability {} for {}",
                binding.capability_id,
                binding.uri
            );
        }
    }

    #[test]
    fn fixed_and_template_resources_are_separated() {
        assert!(fixed_mcp_resource("kshift://projects").is_some());
        assert!(template_mcp_resource("kshift://project/", "/snapshot").is_some());
        assert!(fixed_mcp_resource("kshift://project/p/snapshot").is_none());
    }
}
