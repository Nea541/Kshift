//! Per-project, device-local planner view selection.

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

    pub fn initial_mode(&self, project_id: &str, fixed: Option<Mode>) -> Mode {
        fixed
            .or_else(|| {
                let saved = fs::read_to_string(self.path(project_id)?).ok()?;
                Mode::from_key(saved.trim())
            })
            .unwrap_or_default()
    }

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
