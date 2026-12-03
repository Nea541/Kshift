---
slug: /evidence/windows-views/2026-12-03-utm-win11-48cfe2e
title: Windows planner parity retest on the rebased candidate
status: active
type: evidence
updated: "2026-12-03"
owner: "@wyz541"
keywords:
  - Windows
  - NLS
  - schedule
  - parity
description: Retests the exact rebased 48cfe2e Windows Release against the same live TLS fixtures.
---

# Windows planner parity retest on the rebased candidate

**PASS on the exact Windows `48cfe2e` Release for #277.** The [historical Before](../2026-12-03-utm-win11-macos-parity-ec9a47e/README.md) and the [pre-rebase After on `e2fbb97`](../2026-12-03-utm-win11-e2fbb97/README.md) remain separate observations. This run is not a claim of human UX acceptance or post-merge validation.

## Provenance

- [Draft PR #279](https://github.com/wyz541/Kshift/pull/279), runner checkout `48cfe2ed48d385974de4ef42c43b929a8e2b84a4`, [successful Windows run 46997659441 / artifact 15668373628](https://github.com/wyz541/Kshift/actions/runs/46997659441/artifacts/15668373628). The independently downloaded ZIP SHA-256 `513589a931f167aae92a7b2d615dfb94b3089285af98fe1c09f0d39be71b1685` matches [artifact metadata](artifact.json). The host-extracted PE32+ EXE, runner after the Common Controls v6 manifest check, and guest EXE all match SHA-256 `150c69575d69c1d0a2bf2e8c687a2af5f38e2d897e89fc7a99a6f3225854b9aa`; see [runner excerpt](runner-provenance.txt). No older binary is substituted.
- Windows 11 Pro ARM64 build 26300, UTM session 1, `zh-CN`, x86-64 MSVC Release. Full foreground PNGs are 1920×1200 px / 1280×800 DIPs / 150% / 144 window DPI, with the client entirely in the work area. The Windows activation watermark appears at the lower right of some frames; no overlapping window or taskbar. Input was guest software pointer, not a human or physical device.
- Same isolated TLS/PostgreSQL 18.7 R25 parity clone and R1 Havana project. The Windows app used date-only `--today` anchors; this does not exercise clock-to-civil-date conversion. The prior [macOS paired screenshots and AX](../2026-12-03-utm-win11-macos-1359734/README.md) remain labeled `1359734`; no new macOS image is attributed to this build.
- An independently launched [x64 C probe](nls.c) called `GetLocaleInfoEx` with a real `NULL`, not a PowerShell string argument. Each launch applied/verified the requested first day, sampled it in a fresh app with `KSHIFT_SCHEDULE_TRACE=1`, and restored the initial setting after the first app render. The traces identify the exact startup PID and initial render; navigation steps use client PNGs, not the one-shot trace.

## Schedule and restart

| Control | Actual result |
| --- | --- |
| Monday `0`, November 15 | [Startup and render](ordinary-mon-15.trace.txt) / [client](k196r279-ordinary-mon-15.png): **11/09–11/15**, seven columns. [Previous](k196r279-mon-prev.png) **11/02–11/08**, [next](k196r279-mon-next.png) **11/16–11/22**, [Today](k196r279-mon-today.png) returns to **11/09–11/15**; the boundary task spans Sat–Sun, then Mon. |
| Sunday `6`, November 15 | [New PID and render](ordinary-sun-15.trace.txt) / [client](k196r279-ordinary-sun-15.png): **11/15–11/21**, seven columns. [Previous](k196r279-sun-prev.png) **11/08–11/14**, [next](k196r279-sun-next.png) **11/22–11/28**, [Today](k196r279-sun-today.png) returns to **11/15–11/21**. The task clips to previous Saturday and current Sunday–Monday, with no next-week bar. |
| Monday `0` again, November 16 | [Fresh PID](ordinary-mon-16.trace.txt) / [client](k196r279-ordinary-mon-16.png): **11/16–11/22**, seven columns, completing the `0 → 6 → 0` control. Session metadata confirms restoration of the original preference. |
| Havana, March 8 and 9 | [March 8](k196r279-havana-sun-8.png) and [March 9](k196r279-havana-sun-9.png) both show **03/08–03/14** as seven columns under Sunday `6`; [their traces](havana-sun-8.trace.txt) [corroborate the ranges](havana-sun-9.trace.txt). Saturday-only occupies zero-based column **6**; cross-week occupies **0–6**. Next from [March 8](k196r279-havana8-next.png) and [March 9](k196r279-havana9-next.png) shows **03/15–03/21**, with the one cross-week task at **0–1** and no Saturday-only task. This is a Schedule week result, not a Calendar-day count. |

## Planner controls and no-write fence

- [Board](k196r279-board.png), [Calendar](k196r279-calendar.png) and [Table](k196r279-table.png): Blocked uses amber `#FF9F0A` with round indicator and label; Done remains green `#30D158`, P2 blue `#0066FF`. This does not assert color changes in the editor or Schedule bars.
- The [Title order](k196r279-title-sort.png) is Alpha done → Alpha review → Different remote title… → Monday only → Spans boundary. [Blocked filter](k196r279-blocked3.png) leaves Alpha review and Spans boundary. [Editor](k196r279-editor.png) opened Alpha review, task `27700000-0000-4000-8000-000000000101`, and was [closed without saving](k196r279-close3.png) in the filter follow-up process.
- The PostgreSQL `BEGIN READ ONLY` [before](db-before.json) and [after](db-after.json) outputs match byte-for-byte, including project revisions R25/R1, task versions, titles, descriptions, dates, status, priorities, and assignees. No task mutation was submitted; wire traffic was not captured.

[SHA-256 manifest](SHA256SUMS). The earlier contradictory startup observation is retained as historical. Physical input, independent human sign-off, other locales/DPI, full IME or conflict matrices, and a post-merge build were not tested. #278 and #196/#197 overall acceptance are separate. No merge, closure, or worktree cleanup performed.
