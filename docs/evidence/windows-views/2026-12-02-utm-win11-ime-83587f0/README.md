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

**6/6 keyboard cases passed.** This post-rebase retest covers only #266's editor and search keyboard paths. It did not re-run the pointer handoff, Board drag, #271, or final Windows UX acceptance. The [822344c evidence](../2026-12-02-utm-win11-ime-822344c/README.md) remains separate and is not evidence for this EXE.

- [PR #267](https://github.com/wyz541/Kshift/pull/267), CI source `83587f02f98f1d6dfebdd406b3ee2ad4ec4a7f30`, [successful Windows run 46902843757 / artifact 15618895881](https://github.com/wyz541/Kshift/actions/runs/46902843757/artifacts/15618895881). Windows x86-64 MSVC Release with embedded `RT_MANIFEST`. ZIP SHA-256 `6594ebed21258cd0dd95002183411386e7c1f931c59862c22a70bd1fe1b57f6d`; EXE SHA-256 `e77bedecf332787e60586baca47ebd9c24b072e30c93d5aae5be22818cab8d34`. Verified the ZIP against Actions, then rehashed the EXE on host and guest. See [artifact metadata](artifact-metadata.json), per-process `*.meta.json`, and the matching frame JSON.
- UTM Windows 11 Pro ARM64 build 26300, interactive session 1; live TLS Alpha Project Revision 7, `Shared roadmap task` v3. No draft or search change was saved to the server. Every raw PNG covers the foreground 1920×1200 px client (1280×800 DIPs at 144 DPI and 150%); the 2560×1440 display's 2560×1368 work area contains the client, and sampled points belong to the foreground window. No taskbar or window-edge clipping.
- Each case used its own fresh process. macOS Computer Use sent individual keypresses to the foreground UTM window, not guest `SendKeys`, direct text injection or clipboard. Trace was unset. This is software-driven VM input, not a human physical-keyboard review.

| Scenario | Process | Observed result |
| --- | ---: | --- |
| Editor Space | 8476 | `测试` committed in the title, not a literal space. [Raw frame](clean835-editor-space-after.png) |
| Editor top-row `1` | 7724 | `测试` committed in the title, not a literal `1`. [Raw frame](clean835-editor-digit-after.png) |
| Editor Escape + next key | 8240 | Escape canceled composition without closing the editor; unsaved marker `2` remained and the next key `3` appended immediately in the same field. [Raw frame](clean835-editor-escape-after.png) |
| Search Space | 4452 | `测试` committed and activated filtering. [Raw frame](clean835-search-space-after.png) |
| Search top-row `1` | 1140 | `测试` committed and activated filtering. [Raw frame](clean835-search-digit-after.png) |
| Search Escape + next key | 4264 | Prior query marker `2` remained and `3` entered immediately without refocus; no Pinyin preedit remained. [Raw frame](clean835-search-escape-after.png) |

[SHA-256 manifest](SHA256SUMS). #271 and remaining layout/UX evidence still block complete Windows acceptance. No merge or closure was performed.
