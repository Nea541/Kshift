---
slug: /evidence/runtime-performance/issue-391-audit-query
title: Issue #391 audit query before/after
type: report
status: review
updated: "2026-12-13"
owner: "@wyz541"
keywords:
  - performance
  - PostgreSQL
  - audit
description: Records the first Server/Data optimization for Issue #391, covering the bounded snapshot audit query and its indexes.
---

# Issue #391 audit query before/after

> 结论：在固定 PostgreSQL 18.6 数据集中，audit 索引将 SQL 查询执行从 11.922 ms 降到 0.631 ms；继续移除宽 JSON 投影后，本机 pgbench 单客户端延迟从 10.978 ms 降到 0.479 ms。该结果是 SQL 切片，不包含 Core/gRPC/客户端开销，也不宣称达到 100×。

## Environment

| Field | Value |
| --- | --- |
| Date | 2026-12-13 |
| Host | Apple M1 Max, macOS 27.0.1 |
| PostgreSQL | 18.6, local Unix socket |
| Base commit | `8a8bf12476909fed35b7673d9348ca85e820fe13` |
| Candidate | Working-tree implementation committed after this baseline capture |
| Benchmark | `scripts/benchmark-audit-snapshot-query.sh` |
| Warm-up | 2 seconds per query |
| Measured duration | 3 seconds per query, one client |

## Fixture

- One project with 5,000 audit rows.
- Each audit row has `before_data` and `after_data` containing an 8 KiB Markdown body.
- All audit rows use legacy `project_revision = NULL`, forcing revision recovery through `change_event`.
- 50,000 `change_event` rows make the missing `(project_id, command_id)` lookup observable.
- The measured query is the production bounded audit shape: latest 100 rows, returned in ascending order by the existing caller.

## Results

| Variant | Query plan execution | pgbench latency | Relative latency |
| --- | ---: | ---: | ---: |
| Pre-0016, old wide query | 11.922 ms | 10.978 ms | 1.00× |
| Post-0016 index, old wide query | 0.631 ms | 2.882 ms | 3.81× faster |
| Post-0016 index + slim projection | 0.689 ms | 0.479 ms | **22.92× faster** |

The slim projection removes complete `before_data` and `after_data` values from the PostgreSQL result. It returns only one legacy-compatible label derived with the same `after.title/name/display_name` then `before.title/name/display_name` fallback as the prior Rust implementation.

## Query plan evidence

Before the indexes:

```text
Hash Right Join
  -> Seq Scan on change_event
       Filter: project_id = ...
  -> Seq Scan on audit_log
       Filter: project_id = ...
Sort
  Sort Key: occurred_at DESC, id DESC
Execution Time: 11.922 ms
Buffers: shared hit=1139
```

After the indexes:

```text
Limit
  -> Nested Loop Left Join
       -> Index Scan using audit_project_time_idx on audit_log
       -> Index Scan using change_event_project_command_idx on change_event
            Index Cond: project_id = ... AND command_id = ...
Execution Time: 0.689 ms
```

## Limitations

- This is a SQL-level benchmark. It excludes Tonic/gRPC, auth, client decoding and UI rendering.
- The result is below 100×; no 100× claim is made.
- The fixture is synthetic and optimized to exercise the known N+1-free but wide-row audit path.
- A current-SHA Core/gRPC benchmark remains required by #389/#391 acceptance.
