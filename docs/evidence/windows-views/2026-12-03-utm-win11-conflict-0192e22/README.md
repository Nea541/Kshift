---
slug: /evidence/windows-views/2026-12-03-utm-win11-conflict-0192e22
title: Historical Windows conflict repair retest on 0192e22
status: active
type: evidence
updated: "2026-12-03"
owner: "@wyz541"
keywords:
  - Windows
  - conflict retry
  - TLS
  - 150% DPI
description: Records two live conflict trials for the superseded 0192e22 Release without qualifying later builds.
---

# Historical Windows conflict repair retest on 0192e22

**Two live scenarios passed on this exact, superseded build.** This is not final #273 acceptance. The independent review found false conflicts for equivalent date representations and reordered assignee sets; these scenarios were not exercised in this run. A later head needs its own evidence.

- [PR #274](https://github.com/wyz541/Kshift/pull/274), `0192e22df8d29948a4febd9211e103af7406477f`; [Windows run 46921264546 / native Release artifact 15630717399](https://github.com/wyz541/Kshift/actions/runs/46921264546/artifacts/15630717399). Windows x86-64 MSVC `RT_MANIFEST` present; EXE SHA-256 `dd0fbf701622f80e2db761cca81c059b33592ffb297e259ee405ada78f933eea` matched on host and guest. [Artifact metadata](metadata.json).
- UTM/QEMU Windows 11 Pro ARM64 build 26300, session 1, isolated TLS `kshift-server`, PostgreSQL 18.7. Foreground client 1920×1200 px / 1280×800 DIPs at 144 DPI, 150% scale, no taskbar. Captures have per-frame measurements or corresponding pointer JSON. Keyboard events were sent from macOS to foreground UTM; mouse controls used guest Win32 `SendInput` (software, not physical input). Server verification uses read-only queries on the isolated fixture.

## Different fields (PID 7308)

1. At [R9/v5](baseline.json) edit only the [guest title draft](clean019-conflict-draft.png) to `Shared roadmap task24`.
2. A separate host CLI uses the TLS service to write only `description_markdown`; the [mutation result](independent-description.json) and [readback](remote-before-stale.json) show R10/v6 and `Independent remote description preserved by field merge.`
3. Guest Ctrl+S [shows the stale-version conflict](clean019-conflict-stale-save.png). [Readback](after-stale-save.json) confirms R10/v6 and no draft write.
4. [Verified software click](refresh-pointer.json) refreshes. [Raw PNG](refresh-after.png) shows R10/v6, the unsaved title ending `24`, and the remote description. The refresh notice is readable inside the app.
5. Retry Ctrl+S [succeeds](clean019-retry-success.png). [PostgreSQL `BEGIN READ ONLY` readback](retry-readback.json) confirms R11/v7 has the new local title and retains the independent remote description. **PASS** for the different-field regression.

## Same field (fresh PID 6216)

1. On R11/v7, [edit the title](clean019-same-field-draft.png) locally; independently [write a different title](independent-title.json) through the TLS CLI, reaching R12/v8.
2. Guest Ctrl+S [shows stale state](clean019-same-field-stale.png). [Refresh click](same-refresh-pointer.json) [shows a title field conflict and disables save](same-refresh-after.png) without deleting the draft.
3. [Ctrl+S](clean019-same-field-ctrl-s.png) and [an injected click on the disabled save control](same-blocked-click-after.png) did not advance revision/version or overwrite the remote result. The [pre-attempt](remote-same-field.json), [after Ctrl+S](same-after-ctrl-s.json) and [after pointer click](same-after-click.json) readbacks are byte-identical (R12/v8, remote title and independent description). [Click path](same-blocked-click-pointer.json). **PASS** for the divergent title case.

Compare the [original overwrite on 83587f0](../2026-12-02-utm-win11-ime-83587f0/README.md#editable-conflict-and-retry-separate-failure). [SHA-256 manifest](SHA256SUMS). No merge, issue closure, remediation of other fields, or human UX sign-off was performed.
