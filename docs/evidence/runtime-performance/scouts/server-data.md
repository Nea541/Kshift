---
slug: /evidence/runtime-performance/scouts/server-data
title: Server/Data performance scout — Issue #391
type: report
status: in_progress
updated: "2026-12-13"
keywords:
  - performance
  - server
  - postgresql
  - projections
description: Read-only hotspot audit for Server and Data runtime capabilities.
---

# Server/Data performance scout — Issue #391

Read-only audit at `main@8a8bf12476909fed35b7673d9348ca85e820fe13`.

## Highest-confidence amplification

1. **Derived reads fetch the complete project snapshot.** `project.overview`, `project.audit`, `task.get`, `task.search`, and `task.history` currently load the full snapshot and filter locally.
   - `crates/kshift-cli/src/dispatch.rs:188-269`
   - `crates/kshift-mcp/src/protocol.rs:235-270`
   - `crates/kshift-core/src/capability_projection.rs:123-171,204-236`
2. **Audit queries read large JSON that the summary does not use.** `before_data/after_data` are fetched even though the projection only needs title/name fields.
   - `crates/kshift-server/src/service.rs:2017-2039,2856-2884,2924-2954`
   - Missing join index: `migrations/0001_initial.sql:120-136`.
3. **Pipeline source loading is an N+1.** Up to 256 objects can trigger document/comments queries per object, plus a final frontier query.
   - `crates/kshift-server/src/workflow/pipeline.rs:4146-4268,4343-4461`
4. **Workflow facts are queried one by one.** A W64 fixture can reach roughly 512 sequential `fetch_optional` calls.
   - `crates/kshift-server/src/workflow/evidence.rs:20-118,172-187`
5. **Batch task writes remain per-mutation and per-relation.**
   - `crates/kshift-server/src/service.rs:1586-1731,2131-2166`

## 100x classification

| Group | Verdict |
| --- | --- |
| Direct overview/audit/task point projections | DB/CPU controllable; 100x conditionally possible |
| `task.search` | Needs normalized search/index work before 100x is credible |
| Cold full `project.snapshot` | Not credibly 100x because of SQL, decode, proto/JSON and payload floors |
| Pipeline and workflow reads with N+1 queries | 20-200x possible after set-based loading; measure |
| Single task writes and workflow commits | PostgreSQL transaction/fsync bound; do not promise 100x |
| GitHub provider completion | external-bound |
| `attachment.add` | planned/not implemented; not benchmarkable |

## P0 implementation order

1. Audit projection + `change_event(project_id, command_id)` index.
2. Server-side compact projections for overview/audit/task point reads.
3. Pipeline document/comments/object batch loading and clone removal.
4. Workflow fact batch loading.
5. Set-based task batch mutation.

## Required fixtures

- P5K: 1 project, 100 members, 5,000 tasks, 100 audit rows.
- W64: workflow revision with 64 attestations and 8 source refs each.
- P256: 256-object pipeline graph, 1,024 relations, 2 MiB source budget.
- B100: 100 tasks with roughly 7,000 relation rows.
- O1K: 1,000 GitHub operations with mixed request payloads.
