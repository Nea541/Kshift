---
slug: /evidence/runtime-performance/scouts/swiftui
title: SwiftUI runtime performance scout — Issue #393
type: report
status: in_progress
updated: "2026-12-13"
keywords:
  - performance
  - SwiftUI
  - macOS
  - iOS
description: Read-only hotspot audit for SwiftUI runtime responsiveness and derived-state caching.
---

# SwiftUI runtime performance scout — Issue #393

Read-only audit at `main@8a8bf12476909fed35b7673d9348ca85e820fe13`.

## Key findings

- A blanket end-to-end 100x is not credible for process launch, rendering, font layout, GPU composition or network. The valid target is **App-owned computation**.
- Existing People Schedule evidence: 1,000 tasks produced 10 potential hangs, max **5.307 s**.
- Synthetic runtime audit in this scout:
  - 20k Work Items + 15k edges: projection init **83 ms**
  - one field presentation **396 ms**
  - five repeated projection + presentation cycles **2.396 s**
  - 50k-string normalized scan **177 ms**; pre-normalized scan **28 ms**
- The most expensive UI problem is repeated projection construction inside view bodies, not Rust/FFI latency.

## Highest-ROI hotspots

1. **People Schedule**
   - Repeated `filteredTasks` for every person and every matrix cell.
   - `PeopleScheduleView.swift:19-35,782-795,872-880`
   - `AppModel.swift:347-377`
2. **Work List**
   - `session.presentation` and `boardPresentation` rebuild full projection multiple times per body.
   - `WorkListSession.swift:49-67`, `WorkListRow.swift:319-339`, `WorkBoardLayout.swift:15-24,48-52`.
3. **Calendar**
   - Every day cell calls `taskCount`; each call reruns `filteredTasks`.
   - `CalendarView.swift:127-140`, `AppModel.swift:919-922`.
4. **Search/filter**
   - Query normalization happens per candidate instead of once per snapshot.
   - `PlannerQuery.swift:18-27`, `WorkItemProjection.swift:346-379`.
5. **Pipeline detail**
   - Flattened rule lists and linear node/rule lookups are rebuilt during rendering.
   - `DeliveryPipelineModels.swift:906-915`, `DeliveryPipelineView.swift:673-679,901-919,972-974`.
6. **Persistence/restoration**
   - Small state changes can trigger full JSON encodes and repeated Work List writes.
   - `AppModel.swift:202-245,1148-1169`, `WorkListSession.swift:146-200,398-430`.

## P0 direction

Build one immutable `RuntimeIndex` keyed by task snapshot + external projection revision:

- ID maps and task/date/assignee indexes;
- pre-normalized search text;
- cached WorkItemProjection and aggregates;
- one Board status grouping per presentation;
- precomputed Calendar date counts;
- Pipeline node/rule ID maps.

Views then read one presentation value rather than rebuilding derived state in every body evaluation.

## Required fixtures

- F1000-Schedule: existing 50 people × 30 days × 20 tasks.
- F20K-Runtime: 20k tasks + 12k external items + 8k hierarchy links + 10k relations.
- F50K-Stress: 50k tasks + 30k external items + 20k links.
- P-Large-Pipeline: 200 nodes / 2,000 rules.
- S-Restoration: 1,000 expanded nodes / 500 selected items / four layout anchors.

## 100x boundary

| Area | Verdict |
| --- | --- |
| Repeated projection/filter/sort/aggregate | 100x achievable with caching/indexing |
| Timeline O(N²) date calculation | >100x achievable with O(N) index |
| Calendar 31 full scans | 31x-100x+ depending on density/index |
| Search normalization only | ~6x; token/prefix index required for 100x |
| Launch/process/network | not 100x |
| SwiftUI layout/GPU/AX/font | physical limits; use frame/hitch budgets instead |
