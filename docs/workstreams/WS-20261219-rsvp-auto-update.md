---
schema_version: 2
id: WS-20261219-rsvp-auto-update
status: active
priority: high
due: 2027-01-09
created_at: 2026-12-19
updated_at: 2027-01-01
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
| ISSUE-02-release-command | complete | ISSUE-01 | `mise run release` と、手元の一覧での古い版→新しい版の更新試験 |
| ISSUE-03-first-publish | in_progress | ISSUE-02 | 最初の版を GitHub Releases に公開し、所有者の Mac が自動で上がる |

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

- status: complete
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

as of 2026-12-20 — 完了。予行（このブランチを main とした使い捨ての複製）で `scripts/release.sh` の 7 手順がすべて通り、exit 0 で公開の直前に止まった。
  - 前提の検査を通り、版は 0.1.1（ビルド 25）になった。公開済みの Release がまだ無いので、最初の一覧として作った。
  - verify と ui-smoke（英日 17/17）が通った。
  - zip・更新内容・appcast ができた。
  - できた物：一覧に 0.1.1（25）が、ダウンロード先 `…/releases/download/v0.1.1/`、EdDSA 署名、Markdown の更新内容付きで載った。Sparkle 用の zip はアプリだけで、版は 0.1.1（25）、一覧の場所は本番、署名が通り、補助プログラムまで beta の証明書だった。
  - 1 回目の予行は、Info.plist の場所の誤りで鍵の確認ができず、手順 1 で止まった（安全側）。直してから 2 回目を流した。
- `Info.plist` の版・ビルド番号・一覧の場所をビルド設定（`MARKETING_VERSION`・`CURRENT_PROJECT_VERSION`・`RSVP_UPDATE_FEED_URL`）から取るようにした（テスト 1 件、先に赤を確認）。`UpdaterPolicy.startsSparkle` は、所有者と別の bundle ID なら `RSVP_DATA_ROOT` 付きでも Sparkle を動かす（更新試験のため。テストを更新）。
- `scripts/sign-app.sh`：Sparkle の補助プログラム・フレームワーク・アプリを内側から同じ証明書で署名し、全部を確かめる。`package-beta` はこれを使い、`RSVP_VERSION`・`RSVP_BUILD` で版を指定でき、出来た版が違えば失敗する。
- `scripts/update-test.sh`（下書き）：別の bundle ID（`com.rsvpclipboard.app.updatetest`）で古い版（0.0.1・9001）と新しい版（0.0.2・9002）を作り、127.0.0.1 の一覧で Sparkle に更新させ、終了後にディスク上の版が 9002 になったかを確かめる。1 回目は画面のロック中に `generate_appcast` のキーチェーン確認画面で止まり中止した。2026-12-20、ロックを解いた状態で `mise run update-test` に相当する実行が exit 0：Sparkle が一覧から 9002 を見つけてダウンロードし、終了後にディスク上の版が 9001 → 9002 に替わり署名も通った。`UpdaterPolicy.startsSparkle` を常に false に壊すと「60 秒以内にダウンロードしない」で exit 1 になることを確かめ、元に戻した。mise タスク `update-test` を追加。
- `scripts/release.sh`（`mise run release [--version X.Y.Z] [--early]`）：7 手順。
  1. 前提：変更の無い main が origin/main と同じか。gh・証明書があるか。Sparkle の道具を `Package.resolved` から取り出し、キーチェーンの更新用の鍵が `SUPublicEDKey` と一致するか。
  2. 版：指定、または最後の `v*` タグ（無ければ `MARKETING_VERSION`）のパッチを 1 つ上げる。ビルド番号は main のコミット数で、公開済みの appcast の最大より大きいこと。前回の appcast は最新の Release から取る。
  3. verify と ui-smoke（英日）を通す。
  4. package-beta：版とビルド番号を指定し、Sparkle 用にアプリだけの zip も作る。
  5. feat と fix の PR 題名から更新内容を作る。
  6. `generate_appcast`：`--maximum-versions 0` で過去の項目を全部残し、`--early` なら early チャンネルに載せる。そのあと一覧を検査する。
  7. `dist/release-v<版>/` に置いて止まり、`gh release create … --latest` の内容を示す。

  止まると「STOPPED at step N」と出る。判断の関数は `scripts/tests/release-test.sh`（42 件、`mise run verify` に追加）で確かめ、8 通りに壊すとどれも赤になることも確かめた。

  実物での確認：
  - 過去の一覧＋新しい zip＋`.md` の更新内容＋`--channel early` で `generate_appcast` を流すと、前の項目が残った。新しい項目には early・Markdown の更新内容・署名が付いた。キーチェーンの確認画面は出なかった。
  - main でないときと、使い方を誤ったときに止まることを確かめた。
- `update-test` は、成功したら作業フォルダを消すようにした。

#### Next Actions

- なし（ISSUE-03 へ）。

### ISSUE-03-first-publish

- status: in_progress
- depends_on: [ISSUE-02]
- runnability: gated on 所有者の Mac での 0.1.2 への自動更新の実行と確認（ゲート `release-publish-approval`）
- lane: owner
- recommendation: 所有者が Mac の画面で先行版をオンにして 0.1.2 へ更新する。公開ファイルと更新一覧は照合済みで、残りは実機の操作だけのため
- if_unanswered: 更新は行わず、v0.1.1 のまま使い続けられる。自動更新は未確認と記録したままにする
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

as of 2027-01-01 — 2 つ目の版 v0.1.2（ビルド 28、commit cea74d6、early チャンネル）を公開済み。所有者の Mac はビルド 27 のままで、GitHub からの自動更新はまだ確かめていない。
- v0.1.1（ビルド 27、commit 17cc1e5）と v0.1.2 は、公開後に 4 ファイル（更新用 zip・`appcast.xml`・配布用 zip・`.sha256`）を取得し、手元のビルドと同一であることを確かめた。両版とも、両 zip のアプリのビルド番号と署名の検証が通る。
- `releases/latest/download/appcast.xml` はログインなしで取得でき、ビルド 28（early）と 27 を載せている。Latest は v0.1.2 なので、リリースのページから新しく入れる人は 0.1.2 を受け取る。
- 更新前の所有者の Mac：ビルド 27、署名は正常、アプリは起動していない。先行版を受け取る設定（`rsvp.update.receivesEarly`）は未設定。ログイン時の起動とペーストの許可の状態は取得できていない。
- 未確認: GitHub からの実際の自動更新、更新直後の再起動でクリップボードを読まないこと、更新後の「常に許可」とログイン時の起動、別の Mac での初回起動。

#### Next Actions

- [ ] 所有者が Mac の画面で、更新前の「ログイン時に起動」と「ほかのアプリからのペースト」の設定を控え、設定 › このアプリについて ›「先行版を受け取る」をオンにして「アップデートを確認…」から 0.1.2 に上げる。
- [ ] エージェントが、`/Applications` のアプリがビルド 28 で署名の検証を通ることを確かめる。所有者に、更新直後に読書画面が開かなかったか、ペーストの許可を聞き直されなかったか、控えた 2 つの設定が同じかを聞く。
- [ ] 結果を GUIDE-rsvp-clipboard の Update の項に反映し、ISSUE-03 と Phase 1 のゲート `beta-distribution-check` の該当部分を閉じる。

## Log

- 2027-01-01: v0.1.2 を所有者が公開した（承認は毎回得る決まりのとおり）。エージェントの `gh release create` は権限設定で拒否された。SSH のターミナルでは `gh` がキーチェーンのトークンを読めず 401 になり、`security unlock-keychain` の後に成功した。
- 2026-12-27: `mise run release -- --version 0.1.2 --early` が 3 回目で 7 手順すべて通った。1・2 回目は ui-smoke の途中で別のアプリが前面に来てデスクトップ（Space）が切り替わり、テスト用アプリのウインドウが Accessibility から見えなくなって止まった。対策は [ISSUE-20270101-improve-ui-smoke-space-switch](../issues/ISSUE-20270101-improve-ui-smoke-space-switch.md)。

## Split Issues

Issue files in docs/issues/ that declare `workstream: <this id>`. Generated from their front matter
(create_issue.py, docs_hygiene.py --fix); do not edit between the markers.

<!-- own-doc-update:generated split-issues begin -->
<!-- own-doc-update:generated split-issues end -->

## Decisions

- 2026-12-20: 当面の予算は0円。有料登録、課金されるAPI、追加契約を伴う検証は行わない。0.1.1（24）は両ZIPとも署名整合性を確認したが Gatekeeper は拒否。自己署名版の検証は手元で続ける。公開リポジトリの Releases は第三者も取得できるため、ISSUE-03 の公開承認は保留。一般配布前に外部AIへの送信説明、依存関係の安全性、初回起動と更新の実機検証を確認する。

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
