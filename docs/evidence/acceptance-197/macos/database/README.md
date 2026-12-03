---
slug: /evidence/acceptance-197/macos/database
title: "#197 合并后 macOS 验收数据库边界"
type: evidence
status: review
updated: "2026-12-03"
owner: "@wyz541"
description: 记录本次 macOS 验收操作前后的只读数据库一致性。
keywords:
  - macOS
  - PostgreSQL
  - no-write
---

# #197 合并后 macOS 验收数据库边界

Before and after all GUI interactions, `before.transcript.txt` and `after.transcript.txt` were queried inside `BEGIN READ ONLY`. The raw psql transcripts are retained separately. Their extracted pure JSON payloads `before.json` and `after.json` are byte-identical.

The two `pg_dump --data-only --inserts` outputs differ only in PostgreSQL 18's random `\restrict` and `\unrestrict` nonce lines; raw dumps are not committed. After removing those two bookkeeping lines, `before.normalized.sql` and `after.normalized.sql` are byte-identical; both have SHA-256 `4016a08672d74cb68df596546c517caad98d094089bc6e05505ec335219548ad`.

No task, project, member, audit, event, or version was written by this UI run.
