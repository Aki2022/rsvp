---
schema_version: 2
id: WS-20261219-rsvp-auto-update
status: active
priority: high
due: 2027-01-09
created_at: 2026-12-19
updated_at: 2026-12-19
branch: "WS-20261219-rsvp-auto-update"
pr: ""
human_boundary_confirmed_at: 2026-12-19
next_human_gate: release-publish-approval
related_specs: [SPEC-rsvp-mac-standalone-app]
related_guides: [GUIDE-rsvp-clipboard]
---

# Sparkle の自動更新と、AI が実行する公開の手順

## Goal

- 限定ベータの人に新しい版を手作業なしで届け、公開の作業を AI に任せられるようにする。仕様は [SPEC-rsvp-mac-standalone-app](../specs/SPEC-rsvp-mac-standalone-app.md) の「自動更新と公開」（2026-12-19 所有者決定：zip ＋ Sparkle ＋ 手元の Mac で 1 コマンド、公開だけ所有者の承認、先行と通常の 2 チャンネル）。
- [WS-20261213-rsvp-mac-standalone-phase1](WS-20261213-rsvp-mac-standalone-phase1.md) にあった ISSUE-14-auto-update-release をここに移した（2026-12-19 所有者の指示）。

## Success Criteria

- アプリに「アップデートを確認…」と 1 日 1 回の自動確認があり、設定で止められ、通信の内容を示している。読む機能は通信が無くても動く。
- `mise run release` が、検査の通過を条件に zip・2 種類の署名・更新内容・appcast を作り、公開の直前で止まる。
- 古い版から新しい版へ Sparkle で上がることを、手元の一覧と zip で確かめている（GitHub に出さずに）。
- 最初の版を GitHub Releases に公開し、所有者の Mac が `releases/latest/download/appcast.xml` から自動で上がる。

## Authorization Envelope

- Approved scope: SPEC-rsvp-mac-standalone-app の「自動更新と公開」を実装し、最初の版を GitHub Releases に公開して所有者の Mac が自動で上がるところまで。対象外：Developer ID 署名と公証、dmg、GitHub Actions での公開
- Autonomous actions allowed: コード・テスト・手元のビルド、Sparkle の Swift Package 追加（承認済み）、Sparkle の更新用の鍵（EdDSA）をログインキーチェーンに作る、verify と ui-smoke が通った PR の作成とマージ
- Confirm first: GitHub Releases への公開（毎回）、秘密鍵をキーチェーンの外に出すこと、CI の変更、費用が発生すること、Sparkle 以外の依存の追加
- Merge policy: CD: verify と ui-smoke（英日）が exit 0 の PR は自律でマージする
- Cost or usage ceiling: none（従量課金の作業は無い。AI を呼ぶテストは既定で 0 回）
- Out of scope: Developer ID 署名と公証、dmg、GitHub Actions での公開、Windows・iPhone

## Human Gates

- Start gate: confirmed on 2026-12-19
- Next gate: release-publish-approval（ISSUE-03 で、最初の版を GitHub Releases に出す直前に所有者の承認を得る。所有者の Mac で実際に上がったかの確認も同じゲートで行う）
  <!-- a named human checkpoint, or `none-workstream-complete` when nothing gates completion -->
- Stop conditions: 承認が要る操作に来たとき、同じ原因の失敗が 3 回続いたとき、範囲が大きく変わるとき、キーチェーンの確認画面などで所有者の操作が要るとき

## Issue Queue

| Issue | Status | Depends on | Outcome |
| --- | --- | --- | --- |
| ISSUE-01-auto-update-app | complete | none | アプリに Sparkle の自動更新・メニュー・設定・通信の説明と、更新用の鍵を入れる |
| ISSUE-02-release-command | in_progress | ISSUE-01 | `mise run release` と、手元の一覧での古い版→新しい版の更新試験 |
| ISSUE-03-first-publish | pending | ISSUE-02 | 最初の版を GitHub Releases に公開し、所有者の Mac が自動で上がる |

### ISSUE-01-auto-update-app

- status: complete
- depends_on: []
- runnability: ready
  <!-- `ready`, or `gated on <the human decision / missing input>` — executors treat a missing value as gated and stop -->
- guide_impact: required
- related_guides: [GUIDE-rsvp-clipboard]
- guide_impact_reason: "自動更新の動き・メニュー・設定・通信の内容を GUIDE-rsvp-clipboard に書く"

#### Goal

- Sparkle を Swift Package で足し、メニューに「アップデートを確認…」、設定に自動確認の切り替えを置く。1 日 1 回確認し、通信の内容（版の番号などだけ）を設定とガイドに示す。
- Sparkle の更新用の鍵（EdDSA）をログインキーチェーンに作り、公開鍵を `Info.plist` に入れる。一覧の場所は `https://github.com/Aki2022/rsvp/releases/latest/download/appcast.xml`。先行と通常の 2 チャンネルに対応する。

#### Acceptance

- アプリのテストで、メニューと設定の切り替え、通信の無いときに読む機能が影響を受けないこと、`Info.plist` の一覧の場所と公開鍵を確かめる。`package-beta` の検査で、配布物に Sparkle が入り署名が通ることを確かめる。
- verify: machine — mise run verify が exit 0 で新しいテストを含み、mise run ui-smoke -- en と -- ja が全項目 PASS
  <!-- `machine — <command and expected result>`, or `human-review — <who reviews what>` -->

#### Current Status

as of 2026-12-20 — 完了。`mise run ui-smoke -- en` と `-- ja` が 17/17 PASS（exit 0）。PR でマージする。
- Sparkle 2.11.0 を Swift Package で追加（`Package.resolved` を commit）。更新用の鍵はログインキーチェーンのアカウント `rsvp-clipboard` に作成し、公開鍵を `Info.plist` の `SUPublicEDKey` に入れた。
- `AppUpdating`（`SparkleUpdater`・`InactiveUpdater`）、メニュー「アップデートを確認…」、設定の「このアプリについて」に自動確認・先行版・通信の説明・確認ボタン。Sparkle は本物のアプリでだけ動かし、テストと `RSVP_DATA_ROOT` のビルドでは `InactiveUpdater`（所有者の更新設定と通信に触れない）。テスト 6 件。テスト用ビルドでも Sparkle が動く形に壊すと赤になることを確かめた。
- `package-beta`：Xcode は Sparkle の中の補助プログラム（`Downloader.xpc`・`Installer.xpc`・`Autoupdate`・`Updater.app`）を ad hoc 署名のままにする。全部を同じ証明書で署名し直し、そうでなければ失敗する検査を足した（足した検査が今のビルドで赤になることを確かめてから直した）。
- `mise run verify`：exit 0（コア 156 件、アプリ 319 件・2 件 skip）。

#### Next Actions

- なし（ISSUE-02 の途中の変更も同じ PR に入る）。

### ISSUE-02-release-command

- status: in_progress
- depends_on: [ISSUE-01]
- runnability: ready
- guide_impact: required
- related_guides: [GUIDE-rsvp-clipboard]
- guide_impact_reason: "`mise run release` の手順・止まる条件・承認の位置を GUIDE-rsvp-clipboard に書く"

#### Goal

- `mise run release` を作る。版とビルド番号を上げ、verify と ui-smoke（英日）の通過を条件に、zip・証明書の署名・Sparkle の署名・前回からの PR による更新内容・appcast を作り、公開の直前で止まる。どの手順で止まったかを示す。
- 古い版を入れた状態から、手元に置いた一覧と zip で新しい版に上がることを確かめる試験を作る（GitHub に出さない）。

#### Acceptance

- スクリプトの各手順の失敗で止まることをテストし、手元の一覧で古い版から新しい版に上がることを確かめる。
- verify: machine — mise run verify が exit 0 で、手元の更新試験が「古い版のビルド番号 → 新しい版のビルド番号」に上がったことを示して exit 0

#### Current Status

as of 2026-12-20 — 手元の更新試験は完了。`scripts/release.sh` が残り。
- `Info.plist` の版・ビルド番号・一覧の場所をビルド設定（`MARKETING_VERSION`・`CURRENT_PROJECT_VERSION`・`RSVP_UPDATE_FEED_URL`）から取るようにした（テスト 1 件、先に赤を確認）。`UpdaterPolicy.startsSparkle` は、所有者と別の bundle ID なら `RSVP_DATA_ROOT` 付きでも Sparkle を動かす（更新試験のため。テストを更新）。
- `scripts/sign-app.sh`：Sparkle の補助プログラム・フレームワーク・アプリを内側から同じ証明書で署名し、全部を確かめる。`package-beta` はこれを使い、`RSVP_VERSION`・`RSVP_BUILD` で版を指定でき、出来た版が違えば失敗する。
- `scripts/update-test.sh`（下書き）：別の bundle ID（`com.rsvpclipboard.app.updatetest`）で古い版（0.0.1・9001）と新しい版（0.0.2・9002）を作り、127.0.0.1 の一覧で Sparkle に更新させ、終了後にディスク上の版が 9002 になったかを確かめる。1 回目は画面のロック中に `generate_appcast` のキーチェーン確認画面で止まり中止した。2026-12-20、ロックを解いた状態で `mise run update-test` に相当する実行が exit 0：Sparkle が一覧から 9002 を見つけてダウンロードし、終了後にディスク上の版が 9001 → 9002 に替わり署名も通った。`UpdaterPolicy.startsSparkle` を常に false に壊すと「60 秒以内にダウンロードしない」で exit 1 になることを確かめ、元に戻した。mise タスク `update-test` を追加。
- `scripts/release.sh` は未作成。

#### Next Actions

- `scripts/release.sh` と mise タスク `release` を作る（前提の検査・版とビルド番号・verify と ui-smoke・package-beta・更新内容・前回の appcast の取得・`generate_appcast`・公開の直前で止まって `gh release create` の内容を示す）。

### ISSUE-03-first-publish

- status: pending
- depends_on: [ISSUE-02]
- runnability: gated on 所有者による GitHub Releases への公開の承認（ゲート `release-publish-approval`）
- guide_impact: required
- related_guides: [GUIDE-rsvp-clipboard]
- guide_impact_reason: "実際の公開で分かった手順の補足と、所有者の Mac での更新の確認結果を GUIDE-rsvp-clipboard に反映する"

#### Goal

- `mise run release` で最初の版を作り、所有者の承認の後に GitHub Releases へ公開する。所有者の Mac のアプリが、一覧から新しい版に上がることを確かめる。
- 上がった後もクリップボードの「常に許可」とログイン時の起動が残るかを、Phase 1 のゲート `beta-distribution-check` と一緒に確かめる。

#### Acceptance

- GitHub Releases に zip と appcast があり、`releases/latest/download/appcast.xml` が新しい版を指す。所有者の Mac のアプリの版が上がっている。
- verify: human-review — 所有者が、公開の承認と、自分の Mac でアプリが新しい版に上がったことを確かめる

#### Current Status

as of 2026-12-19 — 未着手。

#### Next Actions

- ISSUE-02 の完了後に `mise run release` を実行し、公開の直前で所有者に承認を求める。

## Split Issues

Issue files in docs/issues/ that declare `workstream: <this id>`. Generated from their front matter
(create_issue.py, docs_hygiene.py --fix); do not edit between the markers.

<!-- own-doc-update:generated split-issues begin -->
<!-- own-doc-update:generated split-issues end -->

## Decisions

Record only decisions that are difficult to reverse or surprising without context.

- 2026-12-19: 公開は GitHub Actions ではなく手元の Mac で行う。証明書の秘密鍵と Sparkle の秘密鍵をキーチェーンから出さないため（仕様の「自動更新と公開」）。Developer ID 署名と公証に移るときに見直す。

## Completion

- [ ] Every issue meets its acceptance criteria
- [ ] Every issue records guide impact as required or none
- [ ] Required guides describe current implemented behavior
- [ ] Specs reflect any changed direction or requirements
- [ ] Next human gate reached or the workstream intentionally stopped
- [ ] 00_index.md updated
- [ ] Workstream archived when complete
