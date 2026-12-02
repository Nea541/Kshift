//! Authoritative Kshift domain and in-memory transport for the R2 MVP.

mod capability_projection;
mod mind_map;
mod model;
mod plan_depth;
mod store;
mod work_list;

pub use capability_projection::{
    DEFAULT_TASK_SEARCH_LIMIT, MAX_TASK_SEARCH_LIMIT, MAX_TASK_SEARCH_QUERY_CHARS,
    ProjectAuditProjection, ProjectOverviewProjection, ProjectionError, TaskHistoryProjection,
    TaskSearchProjection, TaskSummaryProjection, project_audit, project_overview,
    search_project_tasks, task_history, task_summary, validate_task_search,
};
pub use mind_map::{
    DEFAULT_MIND_MAP_NODE_LIMIT, MAX_MIND_MAP_NODE_LIMIT, MindMapEdge, MindMapEdgeKind,
    MindMapError, MindMapNode, MindMapProjection, project_task_mind_map,
    validate_mind_map_node_limit,
};
pub use model::{
    CommandEnvelope, CommandError, CommandResponse, CreateTaskCommand, MoveTaskCommand, Person,
    ProjectAuditEntry, ProjectSnapshot, ProjectSummary, SetTasksStatusCommand, TaskCommand,
    TaskHistoryEntry, TaskItem, TaskPriority, TaskStatus, TaskVersionRef, UpdateTaskCommand,
};
pub use plan_depth::{
    AttachmentLink, AttachmentMetadata, AttachmentPolicy, PLAN_SCHEMA_VERSION, PlanActorRole,
    PlanCommand, PlanCommandEnvelope, PlanCommandResponse, PlanDepthSnapshot, PlanDepthStore,
    PlanError, PlanHistoryEntry, PlanProject, PlanStatistics, PlanTask, PlanTaskDraft,
    PlanTaskReschedule, ReportRange, ReportTask, TaskDependency, WorkReport, build_report_html,
    demo_snapshot,
};
pub use store::{KshiftStore, StoreError};
pub use work_list::{
    DEFAULT_WORK_ITEM_LIMIT, GitHubWorkItem, MAX_WORK_ITEM_LIMIT, WORK_ITEM_SEARCH_CAPABILITY_ID,
    WorkItemSource, WorkListError, WorkListItemProjection, WorkListProjection, project_work_list,
};
