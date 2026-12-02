---
slug: /evidence/windows-views/2026-12-02-utm-win11-ime-524f62f
title: Windows Microsoft Pinyin retest of 524f62f
status: active
type: evidence
updated: "2026-12-02"
owner: "@wyz541"
keywords:
  - Windows
  - Microsoft Pinyin
  - IME
  - 150% DPI
  - UI-WIN-005
description: Records the failed editor IME retest and partial search and table results for #196 and #266.
---

# Windows Microsoft Pinyin retest of 524f62f

**Result: not accepted.** The Windows CI Release executable launched and connected to the real TLS test service. In the task editor, the two candidate selection keys did not commit Chinese text and Escape still closed the editor. Searches and table keyboard navigation had mixed results. These captures do not establish complete `UI-WIN-005` acceptance.

The separate [isolated-process retest](isolated-retest/README.md) captures successes on the same EXE as well as an inconclusive handoff. This page remains the historical first trial; do not substitute one run for the other.

## Provenance and method

- [PR #267](https://github.com/wyz541/Kshift/pull/267), source and Windows CI checkout `524f62fcbcbec06457f30c852622b2e5b5599193`; [run 46867359519, artifact 15595704519](https://github.com/wyz541/Kshift/actions/runs/46867359519/artifacts/15595704519). Windows x86-64 MSVC Release, embedded Common Controls v6 manifest. ZIP SHA-256 `4139adf64f97e78751f9404c14b9e6113554210843c57a269b3ea83d238b4708`. EXE SHA-256 `1a06ba3fde3f62714bf08f6da2169610d28bc12f008f9fd7638beaa84086205c`, verified independently on host and guest. No Debug EXE was used in this run. [Artifact metadata](artifact-metadata.json) · [guest provenance](guest-provenance.json).
- UTM/QEMU Windows 11 Pro ARM64 build 26300, interactive console session 1; 2560×1440 physical display, 2560×1368 work area, 150% scale, window DPI 144. Each screenshot has a same-name JSON record measuring the foreground client at `(8,8)`, 1920×1200 px (1280×800 DIPs), within the work area; sampled points belonged to the client. Result PNGs are unscaled native client captures, without taskbar or window-edge cropping. Files named `*-candidates.png` instead show the entire taskbar-free work area. They were taken during the candidate trials, but visual reinspection showed the capture API **did not include the IME candidate overlay**. Candidate visibility/text was observed separately in the live UTM view; the archived work-area PNGs document field and window state, not candidate rendering or the exact keypress.
- Alpha Project `live_ui_fixture`, November 15, 2026, real TLS `kshift-server` / PostgreSQL 18.7. The [redacted server log projection](server-snapshot.jsonl) shows project Revision 5 read on launch. Editor title trials used `Shared roadmap task`, task `cfc8bcba-49a2-476b-8216-43e542f4f5c1`, version 1; draft IME experiments were not saved.
- Input path: macOS Computer Use directed separate keypresses (not text entry) to the foreground UTM window. Windows displayed the Pinyin candidate UI and the application rendered the results in its interactive session. No guest PowerShell `SendKeys`, clipboard, app-text injection or mock IME callback was used. This is a VM keyboard test driven by host software, not a human physical-keyboard test or a guest scan-code/IMM packet trace. The Windows Pinyin provider was exercised; Sogou was not tested.

## Results

| Scenario | Observed | Result |
| --- | --- | --- |
| Editor · Space | Composed `ceshi`; candidate 1 was `测试` in the live UTM view ([guest frame during composition](editor-space-candidates.png)). A [literal space appeared at the end of the title](editor-space-after.png); no Chinese text was committed. | **FAIL** |
| Editor · digit `1` | Removed the space and started a separate composition; candidate 1 was `测试` in UTM ([guest frame during composition](editor-digit-candidates.png)). [The title ended in literal `1`](editor-digit-after.png) instead of `测试`. | **FAIL** |
| Editor · Escape and resume | Used an unsaved `Shared roadmap task2` draft and recomposed with a candidate list visible in UTM ([guest draft frame](editor-escape-candidates.png)). [One Escape closed the editor](editor-escape-closed.png). Keeping the draft visible and immediately typing in the same editor were not possible. | **FAIL** |
| Search · Space | Candidate 1 was `测试` in UTM with search focused ([guest search frame](search-space-candidates.png)); after Space, [no Chinese text was visible and all items remained](search-space-after.png). | **FAIL** |
| Search · digit `1` | Started over after removing the space; top-row `1` [committed `测试`](search-digit-after.png). Filtering activated; none of the seeded tasks matched. | **PASS for this trial** |
| Search · Escape and resume | Cleared search, recomposed with a visible candidate list, then sent Escape followed immediately by `2`: [search remained focused and showed `2` without any committed Chinese text](search-escape-resumed.png). The prior query was empty; preservation of a nonempty prior query was not checked. | **PASS for this trial** |
| Search → Board card | During visible composition, attempted to open a Board card with UTM pointer clicks. Candidate popup dismissed, but card editor did not open during the handoff probe. Cannot tell whether a late result would leak into an opened editor. | **INCONCLUSIVE** |
| Board drag | Attempted to drag the shared card from the Admin lane to Noah Li. No visible drop, lane update, or revision change; no server command was observed for the fixture during the trial. End-to-end guest pointer delivery was not independently confirmed. Unassigned, conflict refresh/retry, and assignee-only server behavior were not run. | **INCONCLUSIVE** |
| Table keyboard | Reached Table by keyboard. [Before](table-row-before.png) and [after](table-row-after-arrows.png) a combined Down, Down, Up sequence look identical; that sequence alone could return focus to its original row. A separate **single Down** from a [visibly focused first row](table-one-down-before.png) left focus on that row ([byte-identical after frame](table-one-down-after.png)). In the first trial, Tab + Enter [opened `Alpha done task`](table-enter-opens-editor.png). The shared row also shows a truncated second assignee label in its column, independent of capture edges. | **Tab + Enter observed; dedicated arrow movement not demonstrated** |
| Full layout checklist / human UX sign-off | Unobstructed Board, Table and editor states are captured in this run. Schedule, Calendar, a new editable conflict sequence, same-fixture cross-platform comparison and a human reviewer’s sign-off were not completed. | **PARTIAL / NOT RUN for remaining views and sign-off** |

Use the original images, per-frame JSON and [checksums](SHA256SUMS) to review this retest. The historical [UTM archive](../2026-12-02-utm-win11-150/README.md) is a separate artifact and remains unsuitable for the unobstructed screenshot gate. The failure here keeps #266, #196 and #197 unresolved; this is not a qualifying After result or a Windows Stable decision.
