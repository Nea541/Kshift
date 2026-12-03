---
slug: /evidence/acceptance-197/macos/fixture
title: "#197 合并后 macOS 验收夹具"
type: evidence
status: review
updated: "2026-12-03"
owner: "@wyz541"
description: 记录本次 macOS 验收使用的等价 live UI 夹具身份。
keywords:
  - macOS
  - fixture
  - acceptance
---

# #197 合并后 macOS 验收夹具

This is the repository's canonical `crates/kshift-client/examples/live_ui_fixture.rs` equivalent fixture, not a connection to shared R25/R36.

- Alpha Project: `11111111-2222-4333-8444-555555555555`, revision 5, `Pacific/Kiritimati`.
- Beta Project: `44444444-5555-4666-8777-888888888888`, revision 3, `America/Los_Angeles`.
- User: Mia Chen, id `11111111-1111-4111-8111-111111111111`.
- Second user: Noah Li — Long-name readability control, id `22222222-2222-4222-8222-222222222222`.
- Alpha tasks: Shared roadmap task (todo/high, both assignees), Alpha review task (blocked/medium, Noah), Alpha done task (done/low, Mia).
- The UI used fixed now `2026-11-14T10:30:00Z`, user timezone `America/Los_Angeles`, and selected project date `2026-11-15`.

The browser-independent summary is in `summary.json`; the read-only SQL projection is in pure JSON `readback.json`, with the raw psql transcript in `readback.transcript.txt`.
