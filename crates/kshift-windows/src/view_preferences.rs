//! Per-Workspace, per-project, device-local planner view selection.

use std::{fs, io, path::PathBuf};

use uuid::Uuid;

use crate::planner::Mode;

pub struct ViewPreferences {
    directory: PathBuf,
}

impl ViewPreferences {
    pub fn new(directory: PathBuf) -> Self {
        Self { directory }
    }

    fn path(&self, project_id: &str) -> Option<PathBuf> {
        let id = Uuid::parse_str(project_id).ok()?;
        Some(self.directory.join(format!("{id}.view")))
    }

    fn scoped_path(&self, workspace_id: &str, project_id: &str) -> Option<PathBuf> {
        let workspace = Uuid::parse_str(workspace_id).ok()?;
        let project = Uuid::parse_str(project_id).ok()?;
        Some(self.directory.join(format!("{workspace}.{project}.view")))
    }

    /// Legacy per-project lookup retained for older callers.
    pub fn initial_mode(&self, project_id: &str, fixed: Option<Mode>) -> Mode {
        fixed
            .or_else(|| {
                let saved = fs::read_to_string(self.path(project_id)?).ok()?;
                Mode::from_key(saved.trim())
            })
            .unwrap_or_default()
    }

    /// Restore a view mode scoped by `workspace_id + project_id`.
    ///
    /// If no scoped preference exists yet, an existing legacy project-only
    /// preference is read once as a migration source. New writes always use
    /// the Workspace-scoped file.
    pub fn initial_mode_for_workspace(
        &self,
        workspace_id: &str,
        project_id: &str,
        fixed: Option<Mode>,
    ) -> Mode {
        fixed
            .or_else(|| {
                let scoped = self.scoped_path(workspace_id, project_id);
                let text = scoped
                    .as_ref()
                    .and_then(|path| fs::read_to_string(path).ok())
                    .or_else(|| {
                        self.path(project_id)
                            .and_then(|path| fs::read_to_string(path).ok())
                    })?;
                Mode::from_key(text.trim())
            })
            .unwrap_or_default()
    }

    /// Save one explicit view selection for a Workspace project.
    pub fn save_for_workspace(
        &self,
        workspace_id: &str,
        project_id: &str,
        mode: Mode,
    ) -> io::Result<()> {
        let Some(path) = self.scoped_path(workspace_id, project_id) else {
            return Ok(());
        };
        fs::create_dir_all(&self.directory)?;
        let temp = self.directory.join(format!("{}.tmp", Uuid::new_v4()));
        let result = fs::write(&temp, mode.key()).and_then(|()| fs::rename(&temp, path));
        if result.is_err() {
            let _ = fs::remove_file(&temp);
        }
        result
    }

    /// Legacy per-project save retained for existing callers.
    pub fn save(&self, project_id: &str, mode: Mode) -> io::Result<()> {
        let Some(path) = self.path(project_id) else {
            return Ok(());
        };
        fs::create_dir_all(&self.directory)?;
        let temp = self.directory.join(format!("{}.tmp", Uuid::new_v4()));
        let result = fs::write(&temp, mode.key()).and_then(|()| fs::rename(&temp, path));
        if result.is_err() {
            let _ = fs::remove_file(&temp);
        }
        result
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn workspace_and_project_form_the_restore_key() {
        let directory = std::env::temp_dir().join(format!("kshift-view-test-{}", Uuid::new_v4()));
        let preferences = ViewPreferences::new(directory.clone());
        let workspace_a = "11111111-1111-4111-8111-111111111111";
        let workspace_b = "22222222-2222-4222-8222-222222222222";
        let project = "33333333-3333-4333-8333-333333333333";

        preferences
            .save_for_workspace(workspace_a, project, Mode::Table)
            .unwrap();
        preferences
            .save_for_workspace(workspace_b, project, Mode::Calendar)
            .unwrap();

        assert_eq!(
            preferences.initial_mode_for_workspace(workspace_a, project, None),
            Mode::Table
        );
        assert_eq!(
            preferences.initial_mode_for_workspace(workspace_b, project, None),
            Mode::Calendar
        );
        assert_eq!(
            preferences.initial_mode_for_workspace(workspace_a, project, Some(Mode::Board)),
            Mode::Board
        );
        let _ = fs::remove_dir_all(directory);
    }
}
