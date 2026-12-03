---
slug: /evidence/windows-views/2026-12-02-utm-win11-ime-524f62f/isolated-retest
title: Windows 524f62f isolated IME trials
status: active
type: evidence
updated: "2026-12-02"
owner: "@wyz541"
keywords:
  - Windows
  - Microsoft Pinyin
  - IME
  - UI-WIN-005
description: Records successful and inconclusive isolated trials on the same Windows release that previously had mixed results.
---

# Windows 524f62f isolated IME trials

These are new captures from the same original **non-diagnostic** Windows x86-64 Release EXE, not replacements for the [earlier failed/mixed captures](../README.md). They demonstrate successful editor and search paths under the conditions below, not that the earlier symptoms were impossible or that the entire acceptance matrix passed.

- Source/checkout `524f62fcbcbec06457f30c852622b2e5b5599193`, [run 46867359519 / artifact 15595704519](https://github.com/wyz541/Kshift/actions/runs/46867359519/artifacts/15595704519). EXE SHA-256 `1a06ba3fde3f62714bf08f6da2169610d28bc12f008f9fd7638beaa84086205c` checked in every separate launch and screenshot. This is not direct evidence for #267's later commits.
- UTM Windows 11 Pro ARM64 build 26300, console session 1; real TLS Alpha Project fixture at Revision 5. `KSHIFT_IME_TRACE` was unset. macOS Computer Use sent individual keys to the captured foreground UTM window. No guest `SendKeys`, clipboard, or app-text injection. Keyboard traces from the separate diagnostic build were not used as evidence here.
- Each image has a same-name Win32 geometry record: 2560×1440 physical display, 150% / 144 DPI, foreground 1920×1200 px / 1280×800-DIP client at `(8,8)` inside the 2560×1368 work area. PNGs are raw client captures; they exclude taskbar and OS chrome. Candidate visibility was checked in the live UTM view where stated; the client capture does not include the IME overlay. `*.meta.json` records each fresh process, not background subprocesses.

| Scenario | Actual observation |
| --- | --- |
| Editor Space (PID 7792) | Visible first candidate `测试`; Space [committed both Chinese characters](strict-editor-space-after.png) into the title; no literal space was shown. |
| Editor top-row `1` (PID 9040) | Independently reopened the unchanged task and composed again. `1` [committed `测试`](strict-editor-digit-after.png), not a literal digit. |
| Editor Escape/resume (PID 9192) | Added an unsaved `2` marker, composed, then sent Escape followed by `3` without refocusing. [The editor remained open with both markers and no Pinyin appended](strict-editor-escape-after.png). No draft was saved. |
| Search Space (PID 8716) | From an empty focused search, Space [committed `测试` and activated filtering](strict-search-space-after.png). No seeded task matched. |
| Search `1` (PIDs 8028 and 3452) | A fast sequence without separately confirming the candidate bar [wrote literal `1`](strict-search-digit-verified.png); whether Windows had an active candidate then is unknown. In a fresh process, after confirming `测试` was visible as candidate 1 and holding the selection key for 80 ms, [search committed `测试`](strict-search-digit-candidate-visible.png). This is a successful confirmed-candidate trial, not a reason to discard the fast-path output. |
| Search Escape/resume (PID 6864) | Reset a malformed/incomplete composition, confirmed a visible candidate in a clean search, then sent Escape followed by `3`. [Search stayed focused and showed `3`](strict-search-escape-after.png) with no composition text. This proves immediate editing from an empty prior query, not preservation of a nonempty query. |
| Search composition → Board card (PID 4324) | With a candidate list visible, a 260 ms host UTM click on the Admin lane's `Shared roadmap task` card dismissed the overlay and left the editor closed. A subsequent keyboard fallback returned to the [Board without opening the editor](strict-search-handoff-keyboard.png). Cannot judge late-result routing into a newly opened editor; pointer delivery was not independently traced. **Inconclusive.** |

The tested editor paths and specific search trials above are positive evidence. The full #266 desktop matrix is not marked passed: the click handoff was inconclusive and the same binary has earlier failures. Board drop attribution, dedicated Table arrows, remaining unobstructed view/conflict captures and human UX are separate from the IME result. #196/#197 remain blocked.
