---
slug: /evidence/windows-views/2026-12-03-utm-win11-conflict-24cfd18
title: Windows live conflict regression retest of 24cfd18
status: active
type: evidence
updated: "2026-12-03"
owner: "@wyz541"
keywords:
  - Windows
  - conflict retry
  - TLS
  - 150% DPI
description: Records five isolated live conflict regressions on the revised 24cfd18 Windows Release.
---

# Windows live conflict regression retest of 24cfd18

**All five requested scenarios passed on this build.** This retest is for #273, not Windows-wide acceptance. The [original overwrite](../2026-12-02-utm-win11-ime-83587f0/README.md#editable-conflict-and-retry-separate-failure) and [superseded 0192e22 candidate](../2026-12-03-utm-win11-conflict-0192e22/README.md) remain separate evidence.

## Provenance and method

- [Draft PR #274](https://github.com/wyz541/Kshift/pull/274), source head `24cfd183ebd06682515bf3f85f246a9e09c06d25`; [successful Windows run 46928506630 / artifact 15632927890](https://github.com/wyz541/Kshift/actions/runs/46928506630/artifacts/15632927890). Windows x86-64 MSVC Release, embedded manifest. The staging EXE and each guest launch matched SHA-256 `8527d5e76cc84a95cc6e863a910a3101ce15a7d7f7c5c78a051b067411863d9c`. [Artifact metadata](metadata.json).
- UTM Windows 11 Pro ARM64 build 26300, interactive console session 1, 150% / 144 DPI, foreground 1920×1200 px (1280×800 DIPs). Raw client PNGs exclude taskbar and window-edge clipping. Each capture has a frame JSON or matching click JSON. Keyboard input was sent through macOS Computer Use to the foreground UTM console; clicks were guest Win32 `SendInput` software injection, not human physical input or UX sign-off. The click JSON's `scenario` is the runner's generic action label; its filename identifies the functional case.
- Each case opened a new Windows client process on the same isolated Alpha Project fixture, real TLS `kshift-server` and PostgreSQL 18.7. A separate host CLI used `task.update` through TLS with expected project revision and task version. Readback was performed with `BEGIN READ ONLY` against the fixture database. [Server event projection](server-events.jsonl) lists command attempts and successfully committed task updates; it does not include the guest's wire patch fields.

## Results

| Trial | Observed result |
| --- | --- |
| 1. Local title only, remote description only (PID 2196) | Starting at [R12/v8](p1-before.json), the guest appended `6` to the [title draft](clean24-p1-draft.png); the host committed only [description](p1-remote-update.json) at R13/v9. The [stale save was rejected](click-p1-refresh-before.png); the [post-rejection readback](p1-stale-fence.json) matches the [remote write](p1-remote.json). [Refresh](click-p1-refresh-after.png) showed both the draft title and new description. Retry saved R14/v10 with both values, verified by [read-only DB](p1-after.json). **PASS**. |
| 2. Local description only, remote title only (PID 8316) | Starting at R14/v10, the guest appended `7` to the [description draft](clean24-p2-draft.png). The host changed only [title](p2-remote-update.json), reaching R15/v11. The [stale conflict](click-p2-refresh-before.png) made no write; [readback](p2-stale-fence.json) equals the [remote state](p2-remote.json). [Refresh](click-p2-refresh-after.png) showed the remote title with the guest description draft. Retry committed both at R16/v12, verified by [read-only DB](p2-after.json). **PASS**. |
| 3. Divergent same-field title edits (PID 9076) | Guest and host changed the title independently. After the [remote title write](p3-remote-update.json) at R17/v13, stale save was rejected. [Refresh showed a readable title field conflict and disabled Save](click-p3-refresh-after.png). A [click on disabled Save](click-p3-disabled-after.png) and Ctrl+S did not write: [after click](p3-after-click.json) and [after Ctrl+S](p3-after-ctrls.json) are byte-identical to the [remote R17/v13 state](p3-remote.json). **PASS**. |
| 4. Remove and re-add the same assignee (PID 3676) | The fixture was [seeded with Admin and Noah](p4-seed.json) at R18/v14. Guest [removed Admin](click-p4-remove-after.png), then [re-added Admin after Noah](click-p4-add-after.png). The same set left Save disabled; both Ctrl+S and a [Save click](click-p4-disabled-after.png) were tested. The [before](p4-before.json) and [after](p4-after.json) readbacks, including the assignee set and revisions, are byte-identical. No update command occurred between fixture seeding and the next trial's reset. **PASS**. |
| 5. Equivalent assignees/date plus a local title (PID 5948) | Start from [R19/v15 with no assignees](p5-before.json), due December 15. Locally add [Noah](click-p5-noah.json) then [Admin](click-p5-admin.json), set planned date to `2026-12-1`, and append `9` to the [title draft](clean24-p5-draft-corrected.png). The independent [TLS write](p5-remote-update.json) sends Admin then Noah and `2026-12-01`, reaching R20/v16. The [stale save](click-p5-refresh-before.png) was refused with [no DB change](p5-stale-fence.json). [Refresh](click-p5-refresh-after.png) normalized the date, retained the title and enabled retry without a false conflict. Retry reached R21/v17; compared with [remote R20/v16](p5-remote.json), [read-only DB](p5-after.json) showed **only title** changed among the observed business fields. Date and both assignees were preserved. Wire-level patch fields were not captured. **PASS**. |

[SHA-256 manifest](SHA256SUMS). Not run on this EXE: Board drag, #271, IME, a combined post-merge Release, and human UX sign-off. No merge or issue closure was performed.
