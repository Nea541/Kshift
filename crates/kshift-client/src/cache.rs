use std::collections::VecDeque;
use std::sync::{Arc, Mutex, MutexGuard};

use domain::{Change, ChangeEvent, ProjectSnapshot, Task};

use crate::ClientError;

const DEFAULT_MAX_PROJECTS: usize = 3;
const DEFAULT_MAX_CACHE_BYTES: usize = 128 * 1024 * 1024;
const DEFAULT_ATTACHMENT_BYTES: usize = 256 * 1024 * 1024;

/// Snapshot cache counters.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct CacheStats {
    /// Number of cached projects.
    pub projects: usize,
    /// Estimated retained bytes for normalized snapshots plus canonical JSON.
    pub bytes: usize,
}

/// Result of applying one incremental event.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum EventApplyResult {
    /// Event advanced the cached revision.
    Applied {
        /// New cached revision.
        revision: u64,
    },
    /// Event was already represented by the cache.
    AlreadyApplied,
    /// Event revision was not consecutive.
    Gap {
        /// Revision currently cached.
        current_revision: u64,
        /// Non-consecutive event revision.
        event_revision: u64,
    },
    /// The project is not cached.
    NotCached,
    /// The event was invalid and the cache entry was cleared.
    Invalid,
    /// Applying the event exceeded the snapshot budget.
    BudgetExceeded,
}

struct CacheEntry {
    snapshot: Arc<ProjectSnapshot>,
    json: Arc<[u8]>,
    size: usize,
    tick: u64,
}

struct CacheState {
    entries: Vec<CacheEntry>,
    bytes: usize,
    clock: u64,
    max_projects: usize,
    max_bytes: usize,
}

/// Bounded normalized snapshot cache.
pub struct SnapshotCache {
    state: Mutex<CacheState>,
}

impl SnapshotCache {
    /// Create a cache with explicit project and byte limits.
    pub fn new(max_projects: usize, max_bytes: usize) -> Self {
        Self {
            state: Mutex::new(CacheState {
                entries: Vec::new(),
                bytes: 0,
                clock: 1,
                max_projects: max_projects.max(1),
                max_bytes: max_bytes.max(1),
            }),
        }
    }

    /// Insert or replace a snapshot and return whether it fits the budget.
    pub fn put(&self, snapshot: ProjectSnapshot) -> bool {
        let Ok(json) = encode_snapshot(&snapshot) else {
            return false;
        };
        self.put_encoded(Arc::new(snapshot), json)
    }

    pub(crate) fn put_encoded(&self, snapshot: Arc<ProjectSnapshot>, json: Arc<[u8]>) -> bool {
        let size = estimated_retained_bytes(json.len());
        let project_id = snapshot.project.id;
        let mut state = self.lock();
        if size > state.max_bytes {
            return false;
        }
        state.remove(project_id);
        while state.entries.len() >= state.max_projects {
            state.evict_oldest(None);
        }
        state.bytes = state.bytes.saturating_add(size);
        let tick = state.next_tick();
        state.entries.push(CacheEntry {
            snapshot,
            json,
            size,
            tick,
        });
        while state.bytes > state.max_bytes {
            state.evict_oldest(Some(project_id));
        }
        state
            .entries
            .iter()
            .any(|entry| entry.snapshot.project.id == project_id)
    }

    /// Clone a cached snapshot and mark it most recently used.
    pub fn get(&self, project_id: uuid::Uuid) -> Option<ProjectSnapshot> {
        let mut state = self.lock();
        let tick = state.next_tick();
        let entry = state
            .entries
            .iter_mut()
            .find(|entry| entry.snapshot.project.id == project_id)?;
        entry.tick = tick;
        Some((*entry.snapshot).clone())
    }

    /// Clone the canonical JSON bytes and mark the entry most recently used.
    pub(crate) fn get_json(&self, project_id: uuid::Uuid) -> Option<Arc<[u8]>> {
        let mut state = self.lock();
        let tick = state.next_tick();
        let entry = state
            .entries
            .iter_mut()
            .find(|entry| entry.snapshot.project.id == project_id)?;
        entry.tick = tick;
        Some(Arc::clone(&entry.json))
    }

    /// Return cache counters.
    pub fn stats(&self) -> CacheStats {
        let state = self.lock();
        CacheStats {
            projects: state.entries.len(),
            bytes: state.bytes,
        }
    }

    /// Clear one project.
    pub fn clear_project(&self, project_id: uuid::Uuid) {
        self.lock().remove(project_id);
    }

    /// Clear every cached project in one Workspace partition.
    ///
    /// Legacy snapshots without a Workspace identity are cleared too because
    /// the client cannot prove they belong to a different safe partition.
    pub fn clear_workspace(&self, workspace_id: uuid::Uuid) {
        let mut state = self.lock();
        let mut removed = 0;
        for position in (0..state.entries.len()).rev() {
            let entry_workspace = state.entries[position].snapshot.project.workspace_id;
            if entry_workspace.is_none() || entry_workspace == Some(workspace_id) {
                state.remove_at(position);
                removed += 1;
            }
        }
        if removed > 0 {
            state.next_tick();
        }
    }

    /// Retain only caches that still belong to one of the listed Workspaces.
    ///
    /// Legacy snapshots without a Workspace identity are dropped when the
    /// caller supplies an authoritative list, preventing cross-Workspace reuse.
    pub fn retain_workspaces(&self, workspace_ids: &[uuid::Uuid]) {
        let mut state = self.lock();
        let mut removed = 0;
        for position in (0..state.entries.len()).rev() {
            let keep = state.entries[position]
                .snapshot
                .project
                .workspace_id
                .is_some_and(|workspace_id| workspace_ids.contains(&workspace_id));
            if !keep {
                state.remove_at(position);
                removed += 1;
            }
        }
        if removed > 0 {
            state.next_tick();
        }
    }

    /// Clear every project.
    pub fn clear_all(&self) {
        let mut state = self.lock();
        state.entries.clear();
        state.bytes = 0;
    }

    /// Apply a consecutive event to the cached project.
    pub fn apply_event(&self, event: &ChangeEvent) -> EventApplyResult {
        let mut state = self.lock();
        let Some(position) = state
            .entries
            .iter()
            .position(|entry| entry.snapshot.project.id == event.project_id)
        else {
            return EventApplyResult::NotCached;
        };
        let current_revision = state.entries[position].snapshot.project.current_revision;
        if event.revision <= current_revision {
            return EventApplyResult::AlreadyApplied;
        }
        if event.revision != current_revision.saturating_add(1) {
            state.remove_at(position);
            return EventApplyResult::Gap {
                current_revision,
                event_revision: event.revision,
            };
        }
        if event.schema_version != domain::SCHEMA_VERSION {
            state.remove_at(position);
            return EventApplyResult::Invalid;
        }

        let mut snapshot = (*state.entries[position].snapshot).clone();
        apply_change(&mut snapshot, event);
        snapshot.project.current_revision = event.revision;
        snapshot.project.updated_at = event.occurred_at;
        snapshot.generated_at = event.occurred_at;
        let Ok(json) = encode_snapshot(&snapshot) else {
            state.remove_at(position);
            return EventApplyResult::Invalid;
        };
        let size = estimated_retained_bytes(json.len());
        if size > state.max_bytes {
            state.remove_at(position);
            return EventApplyResult::BudgetExceeded;
        }

        state.bytes = state.bytes.saturating_sub(state.entries[position].size);
        state.entries[position].snapshot = Arc::new(snapshot);
        state.entries[position].json = json;
        state.entries[position].size = size;
        state.bytes = state.bytes.saturating_add(size);
        let project_id = state.entries[position].snapshot.project.id;
        state.entries[position].tick = state.next_tick();
        while state.bytes > state.max_bytes {
            state.evict_oldest(Some(project_id));
        }
        if !state
            .entries
            .iter()
            .any(|entry| entry.snapshot.project.id == project_id)
        {
            return EventApplyResult::BudgetExceeded;
        }
        EventApplyResult::Applied {
            revision: event.revision,
        }
    }

    /// Upsert a project member from `ExecuteCommand`.
    pub fn apply_member(&self, project_id: uuid::Uuid, member: domain::ProjectMember) {
        let mut state = self.lock();
        let Some(position) = state
            .entries
            .iter()
            .position(|entry| entry.snapshot.project.id == project_id)
        else {
            return;
        };
        {
            let snapshot = Arc::make_mut(&mut state.entries[position].snapshot);
            if let Some(existing) = snapshot
                .members
                .iter_mut()
                .find(|existing| existing.user_id == member.user_id)
            {
                *existing = member;
            } else {
                snapshot.members.push(member);
            }
        }
        state.refresh_entry(position);
    }

    /// Remove a task from the cached project.
    pub fn remove_task(&self, project_id: uuid::Uuid, task_id: uuid::Uuid) {
        let mut state = self.lock();
        let Some(position) = state
            .entries
            .iter()
            .position(|entry| entry.snapshot.project.id == project_id)
        else {
            return;
        };
        Arc::make_mut(&mut state.entries[position].snapshot)
            .tasks
            .retain(|task| task.id != task_id);
        state.refresh_entry(position);
    }

    /// Apply a task result from `ExecuteCommand` to the cached snapshot.
    pub fn apply_task(&self, project_id: uuid::Uuid, task: Task) {
        let mut state = self.lock();
        let Some(position) = state
            .entries
            .iter()
            .position(|entry| entry.snapshot.project.id == project_id)
        else {
            return;
        };
        {
            let snapshot = Arc::make_mut(&mut state.entries[position].snapshot);
            if let Some(existing) = snapshot.tasks.iter_mut().find(|item| item.id == task.id) {
                *existing = task;
            } else {
                snapshot.tasks.push(task);
            }
        }
        state.refresh_entry(position);
    }

    fn lock(&self) -> MutexGuard<'_, CacheState> {
        self.state
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }
}

impl Default for SnapshotCache {
    fn default() -> Self {
        Self::new(DEFAULT_MAX_PROJECTS, DEFAULT_MAX_CACHE_BYTES)
    }
}

impl CacheState {
    fn next_tick(&mut self) -> u64 {
        let tick = self.clock;
        self.clock = self.clock.saturating_add(1);
        tick
    }

    fn refresh_entry(&mut self, position: usize) {
        let Ok(json) = encode_snapshot(&self.entries[position].snapshot) else {
            self.remove_at(position);
            return;
        };
        let next_size = estimated_retained_bytes(json.len());
        self.bytes = self.bytes.saturating_sub(self.entries[position].size);
        self.entries[position].json = json;
        self.entries[position].size = next_size;
        self.bytes = self.bytes.saturating_add(next_size);
        let tick = self.next_tick();
        self.entries[position].tick = tick;
    }

    fn remove(&mut self, project_id: uuid::Uuid) {
        if let Some(position) = self
            .entries
            .iter()
            .position(|entry| entry.snapshot.project.id == project_id)
        {
            self.remove_at(position);
        }
    }

    fn remove_at(&mut self, position: usize) {
        let entry = self.entries.remove(position);
        self.bytes = self.bytes.saturating_sub(entry.size);
    }

    fn evict_oldest(&mut self, protected_project: Option<uuid::Uuid>) {
        let Some((position, _)) = self
            .entries
            .iter()
            .enumerate()
            .filter(|(_, entry)| protected_project != Some(entry.snapshot.project.id))
            .min_by_key(|(_, entry)| entry.tick)
        else {
            return;
        };
        self.remove_at(position);
    }
}

/// In-memory attachment budget and LRU boundary.
pub struct AttachmentCache {
    state: Mutex<AttachmentState>,
}

struct AttachmentState {
    entries: VecDeque<(String, Vec<u8>)>,
    bytes: usize,
    max_bytes: usize,
}

impl AttachmentCache {
    /// Create an attachment cache with a byte budget.
    pub fn new(max_bytes: usize) -> Self {
        Self {
            state: Mutex::new(AttachmentState {
                entries: VecDeque::new(),
                bytes: 0,
                max_bytes: max_bytes.max(1),
            }),
        }
    }

    /// Insert attachment bytes keyed by lowercase SHA-256 hex.
    pub fn put(&self, sha256_hex: &str, bytes: Vec<u8>) -> Result<(), ClientError> {
        validate_sha256_hex(sha256_hex)?;
        let mut state = self
            .state
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        if bytes.len() > state.max_bytes {
            return Err(ClientError::ResourceExhausted(
                "attachment exceeds the attachment cache budget".to_owned(),
            ));
        }
        state.remove(sha256_hex);
        state.bytes = state.bytes.saturating_add(bytes.len());
        state.entries.push_front((sha256_hex.to_owned(), bytes));
        while state.bytes > state.max_bytes {
            state.evict_oldest();
        }
        Ok(())
    }

    /// Read attachment bytes and mark the entry most recently used.
    pub fn get(&self, sha256_hex: &str) -> Option<Vec<u8>> {
        let mut state = self
            .state
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        let position = state
            .entries
            .iter()
            .position(|(key, _)| key == sha256_hex)?;
        let (key, bytes) = state.entries.remove(position)?;
        let result = bytes.clone();
        state.entries.push_front((key, bytes));
        Some(result)
    }

    /// Remove all cached attachments.
    pub fn clear(&self) {
        let mut state = self
            .state
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        state.entries.clear();
        state.bytes = 0;
    }
}

impl Default for AttachmentCache {
    fn default() -> Self {
        Self::new(DEFAULT_ATTACHMENT_BYTES)
    }
}

impl AttachmentState {
    fn remove(&mut self, key: &str) {
        if let Some(position) = self.entries.iter().position(|(stored, _)| stored == key) {
            if let Some((_, bytes)) = self.entries.remove(position) {
                self.bytes = self.bytes.saturating_sub(bytes.len());
            }
        }
    }

    fn evict_oldest(&mut self) {
        if let Some((_, bytes)) = self.entries.pop_back() {
            self.bytes = self.bytes.saturating_sub(bytes.len());
        }
    }
}

fn apply_change(snapshot: &mut ProjectSnapshot, event: &ChangeEvent) {
    for change in &event.changes {
        match change {
            Change::ProjectUpserted { project } => snapshot.project = project.clone(),
            Change::ProjectMemberUpserted { member } => {
                if let Some(existing) = snapshot
                    .members
                    .iter_mut()
                    .find(|existing| existing.user_id == member.user_id)
                {
                    *existing = member.clone();
                } else {
                    snapshot.members.push(member.clone());
                }
            }
            Change::TaskCreated { task } | Change::TaskUpdated { task } => {
                if let Some(existing) = snapshot.tasks.iter_mut().find(|item| item.id == task.id) {
                    *existing = task.clone();
                } else {
                    snapshot.tasks.push(task.clone());
                }
            }
            Change::TaskDeleted { task_id } => {
                snapshot.tasks.retain(|task| task.id != *task_id);
            }
        }
    }
}

pub(crate) fn estimated_retained_bytes(json_len: usize) -> usize {
    // The cache intentionally retains both the normalized snapshot and its
    // canonical JSON. The JSON length is the existing snapshot-size estimate,
    // so charge it once for each retained representation.
    json_len.saturating_mul(2)
}

fn encode_snapshot(snapshot: &ProjectSnapshot) -> Result<Arc<[u8]>, ClientError> {
    serde_json::to_vec(snapshot)
        .map(Arc::from)
        .map_err(|_| ClientError::Internal("failed to encode project snapshot".to_owned()))
}

fn validate_sha256_hex(value: &str) -> Result<(), ClientError> {
    if value.len() == 64 && value.bytes().all(|byte| byte.is_ascii_hexdigit()) {
        Ok(())
    } else {
        Err(ClientError::InvalidArgument(
            "attachment key must be a 64-character SHA-256 hex string".to_owned(),
        ))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::{NaiveDate, TimeZone, Utc};
    use domain::{
        Change, ChangeEvent, Project, ProjectMember, ProjectRole, TaskPriority, TaskStatus,
    };
    use uuid::Uuid;

    fn snapshot(project_id: Uuid) -> ProjectSnapshot {
        let now = Utc::now();
        ProjectSnapshot {
            project: Project {
                id: project_id,
                name: "Project".to_owned(),
                time_zone: "Asia/Shanghai".to_owned(),
                current_revision: 1,
                workspace_id: None,
                created_at: now,
                updated_at: now,
            },
            members: Vec::new(),
            tasks: Vec::new(),
            audit: Vec::new(),
            generated_at: now,
        }
    }

    fn workspace_snapshot(project_id: Uuid, workspace_id: Uuid) -> ProjectSnapshot {
        let mut snapshot = snapshot(project_id);
        snapshot.project.workspace_id = Some(workspace_id);
        snapshot
    }

    fn task(project_id: Uuid) -> Task {
        let now = Utc::now();
        Task {
            id: Uuid::new_v4(),
            project_id,
            title: "Task".to_owned(),
            description_markdown: String::new(),
            status: TaskStatus::Todo,
            priority: TaskPriority::Medium,
            assignee_ids: Vec::new(),
            planned_on: NaiveDate::from_ymd_opt(2026, 11, 13).unwrap(),
            starts_on: None,
            due_on: Some(NaiveDate::from_ymd_opt(2026, 11, 20).unwrap()),
            tags: Vec::new(),
            parent_task_id: None,
            dependency_task_ids: Vec::new(),
            version: 1,
            created_by: Uuid::new_v4(),
            updated_by: Uuid::new_v4(),
            created_at: now,
            updated_at: now,
            time_block: None,
            reminder_minutes_before: None,
            repeat_rule: None,
            travel_minutes_before: None,
        }
    }

    fn event(project_id: Uuid, revision: u64) -> ChangeEvent {
        ChangeEvent {
            project_id,
            revision,
            schema_version: domain::SCHEMA_VERSION,
            command_id: Uuid::new_v4(),
            occurred_at: Utc::now(),
            changes: vec![Change::TaskCreated {
                task: task(project_id),
            }],
        }
    }

    #[test]
    fn applies_consecutive_event_and_rejects_gap() {
        let cache = SnapshotCache::new(3, 1024 * 1024);
        let project_id = Uuid::new_v4();
        assert!(cache.put(snapshot(project_id)));
        assert_eq!(
            cache.apply_event(&event(project_id, 2)),
            EventApplyResult::Applied { revision: 2 }
        );
        assert!(matches!(
            cache.apply_event(&event(project_id, 4)),
            EventApplyResult::Gap { .. }
        ));
        assert!(cache.get(project_id).is_none());
    }

    #[test]
    fn workspace_cache_clears_only_matching_and_legacy_partitions() {
        let cache = SnapshotCache::new(4, 1024 * 1024);
        let first_workspace = Uuid::new_v4();
        let second_workspace = Uuid::new_v4();
        let first = Uuid::new_v4();
        let legacy = Uuid::new_v4();
        let second = Uuid::new_v4();
        assert!(cache.put(workspace_snapshot(first, first_workspace)));
        assert!(cache.put(snapshot(legacy)));
        assert!(cache.put(workspace_snapshot(second, second_workspace)));

        cache.clear_workspace(first_workspace);
        assert!(cache.get(first).is_none());
        assert!(cache.get(legacy).is_none());
        assert!(cache.get(second).is_some());
        assert_eq!(cache.stats().projects, 1);
    }

    #[test]
    fn workspace_cache_retains_only_accessible_workspaces() {
        let cache = SnapshotCache::new(4, 1024 * 1024);
        let accessible_workspace = Uuid::new_v4();
        let inaccessible_workspace = Uuid::new_v4();
        let accessible = Uuid::new_v4();
        let inaccessible = Uuid::new_v4();
        let legacy = Uuid::new_v4();
        assert!(cache.put(workspace_snapshot(accessible, accessible_workspace)));
        assert!(cache.put(workspace_snapshot(inaccessible, inaccessible_workspace)));
        assert!(cache.put(snapshot(legacy)));

        cache.retain_workspaces(&[accessible_workspace]);
        assert!(cache.get(accessible).is_some());
        assert!(cache.get(inaccessible).is_none());
        assert!(cache.get(legacy).is_none());
    }

    #[test]
    fn evicts_least_recent_project() {
        let cache = SnapshotCache::new(2, 1024 * 1024);
        let first = Uuid::new_v4();
        let second = Uuid::new_v4();
        let third = Uuid::new_v4();
        assert!(cache.put(snapshot(first)));
        assert!(cache.put(snapshot(second)));
        assert!(cache.get(first).is_some());
        assert!(cache.put(snapshot(third)));
        assert!(cache.get(first).is_some());
        assert!(cache.get(third).is_some());
        assert!(cache.get(second).is_none());
    }

    #[test]
    fn budget_counts_normalized_snapshot_and_canonical_json() {
        let project_id = Uuid::new_v4();
        let snapshot = snapshot(project_id);
        let json_bytes = serde_json::to_vec(&snapshot).unwrap().len();
        let retained_bytes = json_bytes.saturating_mul(2);

        let too_small = SnapshotCache::new(1, retained_bytes - 1);
        assert!(!too_small.put(snapshot.clone()));
        assert_eq!(too_small.stats().bytes, 0);

        let exact = SnapshotCache::new(1, retained_bytes);
        assert!(exact.put(snapshot));
        assert_eq!(exact.stats().bytes, retained_bytes);
    }

    #[test]
    fn cached_json_matches_snapshot_and_tracks_mutations() {
        let cache = SnapshotCache::new(3, 32 * 1024 * 1024);
        let project_id = Uuid::new_v4();
        assert!(cache.put(snapshot(project_id)));

        let initial = cache.get_json(project_id).expect("cached JSON");
        assert_eq!(
            initial.as_ref(),
            serde_json::to_vec(&cache.get(project_id).unwrap()).unwrap()
        );

        assert_eq!(
            cache.apply_event(&event(project_id, 2)),
            EventApplyResult::Applied { revision: 2 }
        );
        let updated = cache.get_json(project_id).expect("updated cached JSON");
        assert_eq!(
            updated.as_ref(),
            serde_json::to_vec(&cache.get(project_id).unwrap()).unwrap()
        );
        assert_ne!(initial.as_ref(), updated.as_ref());

        cache.clear_project(project_id);
        assert!(cache.get_json(project_id).is_none());
    }

    fn measure_ns(mut operation: impl FnMut(), iterations: usize) -> f64 {
        let started = std::time::Instant::now();
        for _ in 0..iterations {
            operation();
        }
        started.elapsed().as_secs_f64() * 1_000_000_000.0 / iterations as f64
    }

    fn percentile(samples: &[f64], percentile: f64) -> f64 {
        let mut ordered = samples.to_vec();
        ordered.sort_by(f64::total_cmp);
        let index = ((ordered.len() as f64 * percentile).ceil() as usize)
            .saturating_sub(1)
            .min(ordered.len() - 1);
        ordered[index]
    }

    fn benchmark_statistics(samples: &[f64]) -> serde_json::Value {
        serde_json::json!({
            "samples": samples.len(),
            "p50_ns_per_call": percentile(samples, 0.50),
            "p95_ns_per_call": percentile(samples, 0.95),
            "min_ns_per_call": samples.iter().copied().fold(f64::INFINITY, f64::min),
            "max_ns_per_call": samples.iter().copied().fold(f64::NEG_INFINITY, f64::max),
            "mean_ns_per_call": samples.iter().sum::<f64>() / samples.len() as f64,
            "throughput_per_second": 1_000_000_000.0 / percentile(samples, 0.50),
        })
    }

    #[test]
    #[ignore = "cached snapshot JSON benchmark; run explicitly in release mode"]
    fn cached_snapshot_json_benchmark() {
        let task_count = std::env::var("KSHIFT_SNAPSHOT_BENCH_TASKS")
            .ok()
            .and_then(|value| value.parse::<usize>().ok())
            .unwrap_or(2_048);
        let iterations = std::env::var("KSHIFT_SNAPSHOT_BENCH_ITERS")
            .ok()
            .and_then(|value| value.parse::<usize>().ok())
            .unwrap_or(4);
        let project_id = Uuid::from_u128(0x11111111_2222_4333_8444_555555555555);
        let fixed_at = Utc
            .with_ymd_and_hms(2026, 12, 13, 0, 0, 0)
            .single()
            .expect("fixed benchmark timestamp");
        let mut fixture = snapshot(project_id);
        fixture.project.created_at = fixed_at;
        fixture.project.updated_at = fixed_at;
        fixture.generated_at = fixed_at;
        fixture.members.reserve(128);
        fixture.tasks.reserve(task_count);
        for index in 0..task_count {
            let mut item = task(project_id);
            item.id = Uuid::from_u128(0x20000000_0000_4000_8000_000000000000_u128 + index as u128);
            item.title = format!("Snapshot benchmark task {index}");
            item.description_markdown = "Kshift cached snapshot benchmark payload. ".repeat(64);
            item.created_by = Uuid::from_u128(0x30000000_0000_4000_8000_000000000000);
            item.updated_by = item.created_by;
            item.created_at = fixed_at;
            item.updated_at = fixed_at;
            fixture.tasks.push(item);
        }
        for index in 0..128 {
            fixture.members.push(domain::ProjectMember {
                user_id: Uuid::from_u128(
                    0x30000000_0000_4000_8000_000000000000_u128 + index as u128,
                ),
                display_name: format!("Benchmark member {index}"),
                role: domain::ProjectRole::Editor,
            });
        }
        let cache = SnapshotCache::new(1, 128 * 1024 * 1024);
        assert!(cache.put(fixture));

        let expected = cache.get_json(project_id).expect("cached benchmark JSON");
        let legacy_once = serde_json::to_vec(&cache.get(project_id).unwrap()).unwrap();
        assert_eq!(expected.as_ref(), legacy_once);
        let ffi_once = expected.to_vec();
        assert_eq!(expected.as_ref(), ffi_once);

        for _ in 0..5 {
            let legacy = serde_json::to_vec(&cache.get(project_id).unwrap()).unwrap();
            let reused = cache.get_json(project_id).unwrap();
            let ffi = reused.to_vec();
            std::hint::black_box(legacy);
            std::hint::black_box(reused);
            std::hint::black_box(ffi);
        }

        let mut legacy_samples = Vec::with_capacity(30);
        let mut reuse_samples = Vec::with_capacity(30);
        let mut ffi_samples = Vec::with_capacity(30);
        for sample in 0..30 {
            let mut run_legacy = || {
                legacy_samples.push(measure_ns(
                    || {
                        let snapshot = cache.get(project_id).unwrap();
                        let bytes = serde_json::to_vec(&snapshot).unwrap();
                        std::hint::black_box(bytes);
                    },
                    iterations,
                ));
            };
            let mut run_reuse = || {
                reuse_samples.push(measure_ns(
                    || {
                        let bytes = cache.get_json(project_id).unwrap();
                        std::hint::black_box(bytes);
                    },
                    iterations,
                ));
            };
            let mut run_ffi = || {
                ffi_samples.push(measure_ns(
                    || {
                        let bytes = cache.get_json(project_id).unwrap();
                        let owned = bytes.to_vec();
                        std::hint::black_box(owned);
                    },
                    iterations,
                ));
            };
            if sample % 2 == 0 {
                run_legacy();
                run_reuse();
                run_ffi();
            } else {
                run_ffi();
                run_reuse();
                run_legacy();
            }
        }

        let legacy = benchmark_statistics(&legacy_samples);
        let reuse = benchmark_statistics(&reuse_samples);
        let ffi = benchmark_statistics(&ffi_samples);
        let p50_reuse_speedup = legacy["p50_ns_per_call"].as_f64().unwrap()
            / reuse["p50_ns_per_call"].as_f64().unwrap();
        let p95_reuse_speedup = legacy["p95_ns_per_call"].as_f64().unwrap()
            / reuse["p95_ns_per_call"].as_f64().unwrap();
        let p50_ffi_speedup =
            legacy["p50_ns_per_call"].as_f64().unwrap() / ffi["p50_ns_per_call"].as_f64().unwrap();
        let p95_ffi_speedup =
            legacy["p95_ns_per_call"].as_f64().unwrap() / ffi["p95_ns_per_call"].as_f64().unwrap();
        println!(
            "{}",
            serde_json::json!({
                "fixture_tasks": task_count,
                "fixture_json_bytes": expected.len(),
                "iterations_per_sample": iterations,
                "legacy_snapshot_clone_json": legacy,
                "cached_json_reuse": reuse,
                "ffi_bytes_materialization": ffi,
                "cached_json_reuse_speedup_p50": p50_reuse_speedup,
                "cached_json_reuse_speedup_p95": p95_reuse_speedup,
                "ffi_bytes_materialization_speedup_p50": p50_ffi_speedup,
                "ffi_bytes_materialization_speedup_p95": p95_ffi_speedup,
                "output_equal": true,
                "cache_projects": cache.stats().projects,
                "cache_json_bytes": cache.stats().bytes,
            })
        );
    }

    #[test]
    fn upserts_member_on_event() {
        let cache = SnapshotCache::new(3, 1024 * 1024);
        let project_id = Uuid::new_v4();
        assert!(cache.put(snapshot(project_id)));
        let member = ProjectMember {
            user_id: Uuid::new_v4(),
            display_name: "Member".to_owned(),
            role: ProjectRole::Editor,
        };
        let event = ChangeEvent {
            project_id,
            revision: 2,
            schema_version: domain::SCHEMA_VERSION,
            command_id: Uuid::new_v4(),
            occurred_at: Utc::now(),
            changes: vec![Change::ProjectMemberUpserted { member }],
        };
        assert!(matches!(
            cache.apply_event(&event),
            EventApplyResult::Applied { .. }
        ));
        assert_eq!(cache.get(project_id).unwrap().members.len(), 1);
    }
}
