---
slug: /evidence/windows-views/2026-12-02-utm-win11-ime-83587f0
title: Windows IME keyboard regression retest of 83587f0
status: active
type: evidence
updated: "2026-12-02"
owner: "@wyz541"
keywords:
  - Windows
  - Microsoft Pinyin
  - IME
  - 150% DPI
description: Records six isolated keyboard regressions for the post-rebase #267 Release.
---

# Windows IME keyboard regression retest of 83587f0

**6/6 keyboard cases passed.** The post-rebase keyboard retest and the follow-up search-to-card handoff passed. Five unobstructed primary views were captured. A separate live conflict retry reproduced an unrelated-field overwrite; the full Windows acceptance remains blocked. Board drag and #271 were not retested on this executable. The [822344c evidence](../2026-12-02-utm-win11-ime-822344c/README.md) remains separate and is not evidence for this EXE.

- [PR #267](https://github.com/wyz541/Kshift/pull/267), CI source `83587f02f98f1d6dfebdd406b3ee2ad4ec4a7f30`, [successful Windows run 46902843757 / artifact 15618895881](https://github.com/wyz541/Kshift/actions/runs/46902843757/artifacts/15618895881). Windows x86-64 MSVC Release with embedded `RT_MANIFEST`. ZIP SHA-256 `6594ebed21258cd0dd95002183411386e7c1f931c59862c22a70bd1fe1b57f6d`; EXE SHA-256 `e77bedecf332787e60586baca47ebd9c24b072e30c93d5aae5be22818cab8d34`. Verified the ZIP against Actions, then rehashed the EXE on host and guest. See [artifact metadata](artifact-metadata.json), per-process `*.meta.json`, and the matching frame JSON.
- UTM Windows 11 Pro ARM64 build 26300, interactive session 1; live TLS Alpha Project Revision 7, `Shared roadmap task` v3. No draft or search change was saved to the server. The six keyboard captures cover the foreground 1920×1200 px client (1280×800 DIPs at 144 DPI and 150%); the 2560×1440 display's 2560×1368 work area contains the client, and sampled points belong to the foreground window. No taskbar or window-edge clipping.
- Each case used its own fresh process. macOS Computer Use sent individual keypresses to the foreground UTM window, not guest `SendKeys`, direct text injection or clipboard. Trace was unset. This is software-driven VM input, not a human physical-keyboard review.

| Scenario | Process | Observed result |
| --- | ---: | --- |
| Editor Space | 8476 | `测试` committed in the title, not a literal space. [Raw frame](clean835-editor-space-after.png) |
| Editor top-row `1` | 7724 | `测试` committed in the title, not a literal `1`. [Raw frame](clean835-editor-digit-after.png) |
| Editor Escape + next key | 8240 | Escape canceled composition without closing the editor; unsaved marker `2` remained and the next key `3` appended immediately in the same field. [Raw frame](clean835-editor-escape-after.png) |
| Search Space | 4452 | `测试` committed and activated filtering. [Raw frame](clean835-search-space-after.png) |
| Search top-row `1` | 1140 | `测试` committed and activated filtering. [Raw frame](clean835-search-digit-after.png) |
| Search Escape + next key | 4264 | Prior query marker `2` remained and `3` entered immediately without refocus; no Pinyin preedit remained. [Raw frame](clean835-search-escape-after.png) |

## Search → Board editor

In fresh PID 1688 at Revision 7, Microsoft Pinyin candidates were visible in the live UTM view. A guest `SendInput` click at physical screen `(860,391)` opened the unassigned shared task. The [guest pointer trace](guest-handoff.json) reports the foreground HWND, button-down/up and geometry; the [before](guest-handoff-before.png) and [after](guest-handoff-after.png) PNGs show search preedit clearing without appearing in the opened editor's title or description. This was **software-injected pointer input**, not a physical mouse or human UX check. The guest capture API did not include the live IME candidate overlay. No writes were made by the handoff scenario.

## Primary views at 150% / 144 DPI

| Surface | Unscaled, unobstructed 1920×1200 px client |
| --- | --- |
| Schedule | [Raw PNG](clean835-view-schedule.png) |
| Calendar | [Raw PNG](clean835-view-calendar.png) |
| Board | [Raw PNG](clean835-view-board.png) |
| Table | [Raw PNG](clean835-view-table.png) |
| Editor | [Raw PNG](clean835-view-editor.png) |

All five are from the same EXE and live TLS fixture at Revision 7. Their frame records confirm the client is `(8,8)` to `(1928,1208)` entirely within the 2560×1368 work area, with foreground ownership and the expected 144 DPI; none contains a taskbar. The static Table frame does not validate #271's arrow navigation. These are capture results, not human cross-platform visual sign-off.

## Editable conflict and retry: separate failure

1. At Revision 7 / task v3, change only the title in the [guest draft](clean835-conflict-draft.png).
2. A separate host CLI client sends a `task.update` changing only `description_markdown` to `Independent host update for the conflict retest.` with expected Revision 7 / v3. The [TLS mutation response](conflict-server-update.json) commits Revision 8 / v4.
3. Guest Ctrl+S invokes the stale save. The [conflict frame](clean835-conflict-save-attempt.png) shows that server data was not overwritten at that step and reports latest Revision 8 / Version unknown. The draft title remains. The primary red conflict sentence is readable, but the secondary guidance on the right is clipped **by the application inside the unobstructed client**.
4. The guest software [refresh click](refresh-pointer.json), `(1368,1053)` in PID 3732, refreshes the editor to Revision 8 / v4 and retains the title draft. The [refresh frame](refresh-after.png) shows the old description and a clipped trailing portion of the green notice. This is no longer a taskbar or capture-boundary problem.
5. Guest Ctrl+S retries. [The client reports success at Revision 9](clean835-conflict-retry-after.png), and the [TLS events](conflict-events.jsonl) show the revision advance. But [read-only fixture DB readback](conflict-db-readback.json) confirms v5 has the updated title and the **original old description**, not the independent Revision 8 description. **FAIL: retry overwrote a field the guest had not edited.** Do not treat the save banner or draft-retention message as a pass. The [CLI readback](conflict-task-readback.json) corroborates title/version; this capability's result does not expose description, so the description claim uses DB readback.

[SHA-256 manifest](SHA256SUMS). #271, preservation of unrelated server fields on retry, in-app conflict guidance clipping, and human UX review remain outstanding. No merge or closure was performed.
