//! Device-local Workspace selection preferences keyed by authenticated actor.

use std::{collections::BTreeMap, fs, io, path::PathBuf};

use serde::{Deserialize, Serialize};
use uuid::Uuid;

/// Persisted Workspace preferences for one actor on this device.
#[derive(Debug, Clone, Default, Deserialize, Serialize, PartialEq, Eq)]
pub struct WorkspacePreferenceSnapshot {
    /// Last Workspace explicitly selected by the user.
    #[serde(default)]
    pub active_workspace_id: Option<String>,
    /// Last project explicitly selected per Workspace.
    #[serde(default)]
    pub selected_projects: BTreeMap<String, String>,
}

/// Device-local Workspace selection store.
///
/// The active selection is stored under the authenticated actor identity so
/// switching accounts on the same Windows installation cannot inherit another
/// actor's Workspace or project choice.
pub struct WorkspacePreferences {
    directory: PathBuf,
}

impl WorkspacePreferences {
    /// Create a preference store rooted at `directory`.
    pub fn new(directory: PathBuf) -> Self {
        Self { directory }
    }

    fn path(&self, actor_id: &str) -> Option<PathBuf> {
        let actor = parse_id(actor_id)?;
        Some(self.directory.join(format!("{actor}.workspace.json")))
    }

    /// Load the actor's preferences. Missing or malformed data is treated as
    /// no saved selection so the UI safely falls back to the personal space.
    pub fn load(&self, actor_id: &str) -> WorkspacePreferenceSnapshot {
        self.path(actor_id)
            .and_then(|path| fs::read_to_string(path).ok())
            .and_then(|text| serde_json::from_str(&text).ok())
            .unwrap_or_default()
    }

    /// Persist an explicit Workspace selection for one actor.
    pub fn save_active_workspace(&self, actor_id: &str, workspace_id: &str) -> io::Result<()> {
        let workspace_id = parse_id(workspace_id).ok_or_else(|| {
            io::Error::new(io::ErrorKind::InvalidInput, "workspace_id must be a UUID")
        })?;
        self.update(actor_id, |stored| {
            stored.active_workspace_id = Some(workspace_id.to_string());
        })
    }

    /// Persist an explicit project selection within one actor's Workspace.
    pub fn save_selected_project(
        &self,
        actor_id: &str,
        workspace_id: &str,
        project_id: &str,
    ) -> io::Result<()> {
        let workspace_id = parse_id(workspace_id).ok_or_else(|| {
            io::Error::new(io::ErrorKind::InvalidInput, "workspace_id must be a UUID")
        })?;
        let project_id = parse_id(project_id).ok_or_else(|| {
            io::Error::new(io::ErrorKind::InvalidInput, "project_id must be a UUID")
        })?;
        self.update(actor_id, |stored| {
            stored
                .selected_projects
                .insert(workspace_id.to_string(), project_id.to_string());
        })
    }

    fn update(
        &self,
        actor_id: &str,
        update: impl FnOnce(&mut WorkspacePreferenceSnapshot),
    ) -> io::Result<()> {
        let path = self.path(actor_id).ok_or_else(|| {
            io::Error::new(io::ErrorKind::InvalidInput, "actor_id must be a UUID")
        })?;
        let mut stored = fs::read_to_string(&path)
            .ok()
            .and_then(|text| serde_json::from_str(&text).ok())
            .unwrap_or_default();
        update(&mut stored);
        fs::create_dir_all(&self.directory)?;
        let temp = self.directory.join(format!("{}.tmp", Uuid::new_v4()));
        let bytes = serde_json::to_vec_pretty(&stored)
            .map_err(|error| io::Error::new(io::ErrorKind::InvalidData, error))?;
        let result = fs::write(&temp, bytes).and_then(|()| fs::rename(&temp, &path));
        if result.is_err() {
            let _ = fs::remove_file(&temp);
        }
        result
    }
}

fn parse_id(value: &str) -> Option<Uuid> {
    let parsed = Uuid::parse_str(value.trim()).ok()?;
    (!parsed.is_nil()).then_some(parsed)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn malformed_or_missing_preferences_fall_back_without_error() {
        let directory = std::env::temp_dir().join(format!("kshift-prefs-test-{}", Uuid::new_v4()));
        let preferences = WorkspacePreferences::new(directory.clone());
        let actor = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
        assert_eq!(
            preferences.load(actor),
            WorkspacePreferenceSnapshot::default()
        );
        fs::create_dir_all(&directory).unwrap();
        fs::write(directory.join(format!("{actor}.workspace.json")), "{bad").unwrap();
        assert_eq!(
            preferences.load(actor),
            WorkspacePreferenceSnapshot::default()
        );
        let _ = fs::remove_dir_all(directory);
    }

    #[test]
    fn invalid_actor_does_not_write_a_file() {
        let directory = std::env::temp_dir().join(format!("kshift-prefs-test-{}", Uuid::new_v4()));
        let preferences = WorkspacePreferences::new(directory.clone());
        assert!(preferences
            .save_active_workspace("not-a-uuid", "11111111-1111-4111-8111-111111111111")
            .is_err());
        assert!(!directory.exists());
    }
}
