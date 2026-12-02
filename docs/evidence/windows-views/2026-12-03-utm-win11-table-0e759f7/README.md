---
slug: /evidence/windows-views/2026-12-03-utm-win11-table-0e759f7
title: Windows Table offscreen focus boundary retest
status: active
type: evidence
updated: "2026-12-03"
owner: "@wyz541"
keywords:
  - Windows
  - Table keyboard navigation
  - focus
  - 150% DPI
description: Records the two offscreen focused-row boundary cases on the exact 0e759f7 Release.
---

# Windows Table offscreen focus boundary retest

**Both boundary cases passed.** A wheel scroll can hide the currently focused endpoint without snapping it back; the next unmodified arrow at that endpoint reveals the same row and its gold focus ring. This is a targeted #271/#272 retest, not a repeat of the [92685c4 Table/IME matrix](../2026-12-03-utm-win11-table-92685c4/README.md).

## Provenance and environment

- [PR #272](https://github.com/wyz541/Kshift/pull/272) source and Windows checkout `0e759f76729b29a6c85a6a140566012935a62ed9`; [successful run 46928396193 / artifact 15633293052](https://github.com/wyz541/Kshift/actions/runs/46928396193/artifacts/15633293052). Windows x86-64 MSVC Release. Verified ZIP SHA-256 `c129cb5524e85d775e12234a8450538710d0364f453f06b048b003d5169bf9fb`; host EXE and [guest launch](table-long.meta.json) matched SHA-256 `3b3da24e26fa5484a4565f7b6921f354d50c927376e1c7f4a987ad83ef38d6b8`. The separate PR CI run 46930239201 is not the source of the tested EXE. [Artifact metadata](metadata.json).
- UTM Windows 11 Pro ARM64 build 26300, console session 1, PID 8352. Display 2560×1440 at 150%. Raw foreground client captures are 1920×1200 px at 144 window DPI (1280×800 DIPs), origin `(8,8)`, inside the 2560×1368 work area and without a taskbar. The wheel-event JSON applies to its two matching PNGs; the post-arrow PNGs have their own Win32 frame measurements.
- The [40-row fixture](long-fixture.json) is read-only and byte-identical to the earlier integrated run's fixture (SHA-256 `b55a2b176f63caa77b80f3293b9dc31a9b6a4f2b8283bf66849d5977db7fd911`). Keyboard input was sent from the foreground macOS UTM console. Wheel input used guest Win32 `SendInput` (software, not a human physical mouse): focus was not reassigned and no click was sent. The [down-wheel](wheel-first-down.json) and [up-wheel](wheel-last-up.json) records report eight accepted detents each at physical `(508,668)`, with the app foreground and the mouse button up throughout.

## Observed results

| Boundary | Focus before scrolling | After wheel, before arrow | After exactly one unmodified arrow |
| --- | --- | --- | --- |
| First row | Tab reached [row 01, with gold focus ring](wheel-first-down-before.png). | Wheel down to [rows 14–25](wheel-first-down-after.png): row 01 was out of view; no focus ring or automatic snap-back. | **Up:** [row 01 returned with its gold focus ring](clean0e7-boundary-first-up.png). **PASS**. |
| Last row | From row 01, 39 Down presses reached [row 40, with gold focus ring](wheel-last-up-before.png). | Wheel up to [rows 15–26](wheel-last-up-after.png): row 40 was out of view; no focus ring or automatic snap-back. | **Down:** [row 40 returned with its gold focus ring](clean0e7-boundary-last-down.png). **PASS**. |

[SHA-256 manifest](SHA256SUMS). No server write, full IME or Table regression rerun, human UX review, merge, or issue closure was performed in this run.
