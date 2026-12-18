//! Stable semantic accessibility metadata for the Workspace UI.
//!
//! The pinned `gpui` 0.2.2 dependency predates GPUI's AccessKit/UIA tree, so
//! this module keeps a deterministic per-frame id/role/label/value manifest
//! for every Workspace control. The manifest is asserted unique in tests and
//! is the data source a future platform accessibility bridge can consume;
//! it is not represented as a live Windows UIA tree.

use std::cell::RefCell;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub(super) enum AccessibleRole {
    Alert,
    Button,
    Dialog,
    Group,
    Label,
    List,
    ListItem,
    Menu,
    Navigation,
    Note,
    Status,
    TextInput,
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub(super) struct AccessibleNode {
    pub(super) id: String,
    pub(super) role: AccessibleRole,
    pub(super) label: String,
    pub(super) value: String,
}

thread_local! {
    static FRAME: RefCell<Vec<AccessibleNode>> = const { RefCell::new(Vec::new()) };
}

pub(super) fn begin_frame() {
    FRAME.with(|frame| frame.borrow_mut().clear());
}

pub(super) fn declare(
    id: impl Into<String>,
    role: AccessibleRole,
    label: impl Into<String>,
    value: impl Into<String>,
) {
    let node = AccessibleNode {
        id: id.into(),
        role,
        label: label.into(),
        value: value.into(),
    };
    FRAME.with(|frame| {
        let mut frame = frame.borrow_mut();
        if !frame.iter().any(|existing| existing == &node) {
            frame.push(node);
        }
    });
}

#[cfg(test)]
pub(super) fn snapshot() -> Vec<AccessibleNode> {
    FRAME.with(|frame| frame.borrow().clone())
}

#[cfg(test)]
pub(super) fn validate(nodes: &[AccessibleNode]) -> Result<(), String> {
    let mut ids = std::collections::BTreeSet::new();
    for node in nodes {
        if node.id.trim().is_empty() {
            return Err("accessibility node has an empty id".to_owned());
        }
        if node.label.trim().is_empty() {
            return Err(format!("accessibility node {} has an empty label", node.id));
        }
        if node.value.trim().is_empty() {
            return Err(format!("accessibility node {} has an empty value", node.id));
        }
        if !ids.insert(node.id.as_str()) {
            return Err(format!("duplicate accessibility id: {}", node.id));
        }
    }
    Ok(())
}
