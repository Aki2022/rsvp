---
schema_version: 2
id: ISSUE-20270101-improve-ui-smoke-space-switch
status: active
workstream: none
priority: low
due: 2027-01-31
runnability: ready
created_at: 2027-01-01
updated_at: 2027-01-01
branch: ""
pr: ""
related_specs: []
related_guides: [GUIDE-rsvp-clipboard]
guide_impact: required
guide_impact_reason: "ui-smoke の止まり方と注意書きを GUIDE-rsvp-clipboard の UI smoke test の項に反映する"
---

# ui-smoke が Space の切り替わりを原因として報告する

## Goal

ui-smoke の途中で別のデスクトップ（Space）に切り替わったとき、アプリの不具合に見える失敗ではなく、切り替わりが原因だと分かる形で止まるか、切り替わっても続けられるようにする。

## Acceptance

- verify: machine — テスト用アプリのウインドウが別の Space にある状態を作ると、ui-smoke が原因を示して終了する（または完走する）。通常の状態では mise run ui-smoke -- en と -- ja が exit 0
  <!-- `machine — <command and expected result>`, or `human-review — <who reviews what>` -->

## Current Status

as of 2027-01-01 — 未着手。2026-12-27 の公開準備で 2 回、別のアプリが前面に来て Space が切り替わり、ui-smoke が別々の確認で止まった。
- 止まったときの window dump は空で、表示は「Reader reaches the last word (waited 30s)」と「button not found」だった。切り替わりが原因だとは分からず、macOS の統合ログを調べて突き止めた。

## Next Actions

1. RSVPApp/UISmoke/ax.swift の windows が空を返したとき、前面のアプリと画面上のウインドウ（CGWindowListCopyWindowInfo）を調べ、プロセスは生きていてウインドウが別の Space にある場合を区別できるか試す。

<!-- First bullet = the very next command or step (or what unblocks a blocked issue). Required once work starts; the validator rejects an empty section.
     A step for a person names why it needs one (no permission, a screen only they can use, a policy). Without a reason, first check whether a command can do it and ask only for approval. -->

## Guide Impact

- Decision: required
- Target or reason: GUIDE-rsvp-clipboard の UI smoke test の項

## Notes

## Log

- 2027-01-01 — 起票。[WS-20261219-rsvp-auto-update](../workstreams/WS-20261219-rsvp-auto-update.md) の v0.1.2 の公開準備で見つかった。

## Completion

- [ ] Implementation completed or intentionally not needed
- [ ] Specs updated if direction or requirements changed
- [ ] Guide impact classified before implementation
- [ ] Guides updated in the same slice if implemented behavior changed
- [ ] Branch merged and cleaned up (or intentionally kept — note why; archived in its own PR: "merges with this PR")
- [ ] 00_index.md updated
- [ ] Moved to docs/issues/archive/ when complete
