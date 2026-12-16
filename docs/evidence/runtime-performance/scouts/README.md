---
slug: /evidence/runtime-performance/scouts
title: Performance scout reports
type: report
status: in_progress
updated: "2026-12-13"
keywords:
  - performance
  - scout
  - benchmark
description: Read-only performance hotspot audits for Kshift runtime capability domains.
---

# Performance scout reports

These are read-only code-path audits at `main@8a8bf12476909fed35b7673d9348ca85e820fe13`.

- `server-data.md` — Issue #391
- `client-ffi.md` — Issue #392
- `workflow-sync.md` — Issue #394
- `swiftui.md` — Issue #393

They identify benchmark boundaries and candidate optimizations. They are not performance claims. All before/after values must be produced by `scripts/runtime_benchmark.py` and stored in raw JSON.
