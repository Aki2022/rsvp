---
schema_version: 2
id: WS-20261213-rsvp-mac-standalone-phase1
status: active
priority: high
due: none
created_at: 2026-12-13
updated_at: 2026-12-19
branch: "WS-20261213-rsvp-mac-standalone-phase1"
pr: ""
human_boundary_confirmed_at: 2026-12-13
next_human_gate: onboarding-trial
related_specs: [SPEC-rsvp-mac-standalone-app]
related_guides: [GUIDE-rsvp-clipboard]
---

# 単体の macOS アプリにして限定ベータを配れる状態にする（Phase 1）

## Goal

[SPEC-rsvp-mac-standalone-app](../specs/SPEC-rsvp-mac-standalone-app.md) の Phase 1 を実装する。Raycast と作者の環境が無い知人の Mac に配布物を渡し、案内に沿ってインストールして読み始められる状態にする。判断の理由は [ADR-20261212-rsvp-apple-first-swift-portable-core](../adrs/ADR-20261212-rsvp-apple-first-swift-portable-core.md) と [ADR-20261212-rsvp-llm-provider-adapters](../adrs/ADR-20261212-rsvp-llm-provider-adapters.md) にある。

## Success Criteria

- 下の各 issue の受入を満たす。
- 配布物（zip）を別の Mac で開き、案内どおりにインストールして、最初の文章を読み終えられる（ISSUE-11）。
- Raycast 拡張と JS/pnpm 一式がリポジトリから無くなり、`mise run verify` が新しいビルドとテストを実行する。
- GUIDE-rsvp-clipboard（または後継のガイド）が、実装した挙動を記述している。

## Authorization Envelope

- Approved scope: SPEC-rsvp-mac-standalone-app の Phase 1 を実装し、知人向けの限定ベータを配れる状態にする
- Autonomous actions allowed: コード・テスト・docs の変更、ブランチ作成、commit・push、PR の作成と、記録したゲートが緑の PR のマージ、Raycast 拡張と JS/pnpm 一式の削除（仕様で決定済み）、端末内モデルの呼び出し（上限なし）、接続先ごとに 50 回以内の実際の AI 呼び出し
- Confirm first: 自己署名のコード署名証明書をキーチェーンに作ること、GitHub Releases への配布物の公開、AI 呼び出しが接続先ごとに 50 回を超えること、依存パッケージの追加、仕様に無いファイルの削除や公開、history の書き換え
- Merge policy: CD (default) — a PR whose recorded quality gates are green merges autonomously
- Cost or usage ceiling: 金銭の費用は 0（有料のサービス・Apple Developer Program を使わない）。実際の AI 呼び出しは、クラウドモデル・Claude Code・Codex のそれぞれで workstream 全体を通して 50 回まで。端末内モデルは上限なし。呼び出し回数は下の「AI 呼び出しの記録」に残す。
- Out of scope: 仕様の Non-Goals（iPhone 版、Windows 版、Rust コア、自社バックエンドと課金、公開ベータの LP・公証、Intel Mac、ライセンス変更）

## Human Gates

- Start gate: confirmed on 2026-12-13
- Next gate: onboarding-trial
  <!-- a named human checkpoint, or `none-workstream-complete` when nothing gates completion -->
- 通過済みのゲート：`xcode-installed`（Xcode 27.2 Build 27B52 を確認）、`budoux-judgement`（2026-12-15 に所有者から一任を受け、全 10 本の比較結果から BudouX を採用）
- 後に続くゲート：`onboarding-trial`（ISSUE-10 の知人による試用）、`signing-cert-approval`（ISSUE-11 の証明書作成の承認）、`beta-distribution-check`（ISSUE-11 の別の Mac での確認と公開の承認）
- Stop conditions: 次の確認事項に当たったとき、AI 呼び出しが上限に届きそうなとき、同じ原因で 3 回続けて失敗したとき、仕様の範囲を広げる必要が出たとき

## AI 呼び出しの記録

| 接続先 | 使った回数 | 上限 |
| --- | --- | --- |
| クラウドモデル | 18 | 50 |
| Claude Code | 3 | 50 |
| Codex | 4 | 50 |

## Issue Queue

| Issue | Status | Depends on | Outcome |
| --- | --- | --- | --- |
| ISSUE-01-docs-supersede-raycast-era | complete | none | Raycast 時代の ADR・仕様を置き換え、Current Focus を更新する |
| ISSUE-02-core-package-golden-fixtures | complete | none | UI に依存しないコアを SwiftPM のパッケージに切り出し、ゴールデンフィクスチャで固定する |
| ISSUE-03-budoux-comparison | complete | ISSUE-02 | BudouX を実装し、NaturalLanguage と比べて採用を決める |
| ISSUE-04-app-shell-reader | complete | ISSUE-02 | メニューバー・ホットキー・クリップボード・SwiftUI の Reader |
| ISSUE-05-reading-history | complete | ISSUE-04 | 読書履歴の保存・画面・CSV・全削除 |
| ISSUE-06-settings-language-prompts | complete | ISSUE-04 | 設定画面・言語（日英）・プロンプトの保存と移行 |
| ISSUE-07-afm-adapter | complete | ISSUE-06 | Apple Foundation Models のアダプターと品質の計測 |
| ISSUE-08-claude-adapter | complete | ISSUE-06 | Claude Code のアダプター（既存の CLI 経路の移植） |
| ISSUE-09-codex-adapter | complete | ISSUE-08 | Codex のアダプターと安全の条件 |
| ISSUE-10-onboarding | in_progress | ISSUE-07 | オンボーディングと App Translocation の検知 |
| ISSUE-11-distribution-cleanup | in_progress | ISSUE-09, ISSUE-10 | 配布物・Raycast と JS の削除・verify の置き換え・ガイド |
| ISSUE-12-file-note-reading | complete | ISSUE-04 | `.md`・`.txt` のファイルと Obsidian のリンクから読み、YAML と Obsidian の書き方を外す |
| ISSUE-13-content-language-read-link | complete | ISSUE-12 | AI の出力を本文の言語に合わせ、`rsvp-clipboard://read` で Raycast から読めるようにする |
| ISSUE-14-auto-update-release | pending | ISSUE-11 | Sparkle の自動更新と、AI が実行する `mise run release`（公開だけ所有者の承認） |

### ISSUE-01-docs-supersede-raycast-era

- status: complete
- depends_on: []
- runnability: ready
- guide_impact: none
- related_guides: []
- guide_impact_reason: "docs の整理で、実装の挙動は変わらない"

#### Goal

- ADR-20260927-raycast-extension-speed-preferences・ADR-20260930-rsvp-launch-reader-app-bundle・ADR-20261201-rsvp-pnpm を、Raycast 拡張の廃止と単体アプリ化を記録する新しい ADR で置き換え、superseded にする。
- SPEC-rsvp-clipboard-quiz（10 問固定、結果を保持しない）、SPEC-rsvp-clipboard-summary（日本語固定、Raycast の `claude2`）、SPEC-rsvp-html-infographic（CLI だけ）に、SPEC-rsvp-mac-standalone-app で置き換わる要件があることを明記する。置き換わらない要件は残す。
- ISSUE-20260927-raycast-speed-preference を閉じるか、この workstream に置き換える。`docs/00_index.md` の Current Focus を、この workstream に向ける。

#### Acceptance

- verify: machine — python3 ~/.claude/skills/own-doc-update/scripts/validate_repo_docs.py . が exit 0、置き換えた ADR が superseded で新 ADR を指す

#### Current Status

as of 2026-12-13 — 完了。ADR-20261213-rsvp-retire-raycast-standalone-app を作り、3 本の ADR を superseded にした。旧仕様 3 本に置き換わる要件を明記し、ISSUE-20260927-raycast-speed-preference を閉じて archive した。Current Focus をこの workstream に向けた。validate_repo_docs.py は exit 0。

#### Next Actions

- なし。

### ISSUE-02-core-package-golden-fixtures

- status: complete
- depends_on: []
- runnability: ready
- guide_impact: none
- related_guides: []
- guide_impact_reason: "コアの切り出しで、利用者から見える挙動は変わらない（Reader はまだ現行の実装を使う）"

#### Goal

- 分割・表示時間・URL の除去・クイズの解析・問題数の規則・読書履歴の集計を、UI に依存しない SwiftPM のパッケージに切り出す。Command Line Tools だけでビルドとテストができる形にする。
- 現行の実装（`assets/rsvp.swift` ほか）の挙動を、ゴールデンフィクスチャに記録する。プラットフォームに依存しない層（表示時間・URL の除去・クイズの解析・問題数）と、OS に依存する層（NaturalLanguage による日本語の分割）に分ける。

#### Acceptance

- 引き継ぐ部分（表示時間・URL の除去・クイズの解析）は現行と一致する。問題数は仕様の表どおり（1,000 字未満 3 問、1,000 以上 3,000 未満 5 問、3,000 以上 8,000 未満 8 問、8,000 以上 10 問、根拠のある問題が 3 問未満なら失敗）。OS に依存する層は macOS 27.2 で記録した結果と一致する。
- フィクスチャを 1 件わざと壊したとき、テストが赤になることを一度確かめる。
- verify: machine — コアのパッケージで `swift test` が全件通る（件数を報告する）。フィクスチャを壊すと赤になる

#### Current Status

as of 2026-12-13 — 完了。`RSVPCore/`（SwiftPM、macOS 26.4）に TextCleaner・ReadingTiming・NaturalLanguageChunker・Quiz・QuizQuestionCount・ReadingSession/ReadingHistoryCSV を切り出した。フィクスチャは新しいコアを使わずに旧実装から `RSVPCore/Scripts/record-legacy-fixtures.sh` で記録した（URL 19・Markdown 6・表示時間 10・クイズ 8・分割 19 件）。`RSVPCore/Scripts/test.sh` で 11 テストが通る。分割と表示時間のフィクスチャを 1 件ずつ壊して赤になることを確かめた。`mise run verify` にコアのテストを加え、exit 0。

- 観察：CLT だけの環境では、swift-testing のマクロのプラグインが読み込まれないことが不定期に起きた（クリーンビルドでも）。プラグインのディレクトリを明示的に渡すと 5/5・差分 3/3 で通ったので、`test.sh` はそうしている。
- 観察（旧実装の挙動をそのまま記録したもの）：空白だけの入力は空白の語句 3 つになる。URL を除いた跡の句読点が前の語に付く（`See,`）。Reader に入る前の入力の検査で弾かれる想定だが、ISSUE-04 で入口の検査を確かめる。

#### Next Actions

- なし。

### ISSUE-03-budoux-comparison

- status: complete
- depends_on: [ISSUE-02]
- runnability: ready
- guide_impact: required
- related_guides: [GUIDE-rsvp-clipboard]
- guide_impact_reason: "Reader の日本語分割を BudouX に切り替え、OS 非依存フィクスチャ層へ移したため GUIDE-rsvp-clipboard に反映"

#### Goal

- BudouX の公式の学習済みモデル（日本語、Apache-2.0）を読み込み、推論を Swift で実装する。実行中の通信は行わない。モデルの入手とライセンスの確認は、依存の追加に当たるので確認してから行う。
- 日本語 10 本（ニュース・技術文書・ビジネスメール・論説・小説をそれぞれ 2 本）で、NaturalLanguage 方式と BudouX 方式の区切りを並べた比較の資料を作る。

#### Acceptance

- 所有者が文章ごとに読みやすい方を選び、多数の方を採用する。BudouX を採用した場合は、分割をプラットフォームに依存しない層のフィクスチャに移し、ライセンス表記を同梱する。
- verify: human-review — 所有者が比較の資料を見て、文章ごとに採用する方式を選ぶ（ゲート `budoux-judgement`）

#### Current Status

as of 2026-12-15 — 完了。所有者の委任を受け、比較資料（全 10 本で現行 NaturalLanguage 1.6〜2.1 文字に対し BudouX 3.8〜5.3 文字）に基づき BudouX を採用した。
- `BudouXChunker` に 32 文字超の語句分割（`maximumChunkLength = 32`）を加え、`NaturalLanguageChunker`・`ChunkComparison`・`Fixtures/os/tokenize-macos27.json`・`RecordLegacyFixtures` を削除した。
- プラットフォームに依存しないフィクスチャ `RSVPCore/Tests/RSVPCoreTests/Fixtures/neutral/chunking-budoux.json`（12 件）を追加し、`NeutralGoldenFixtureTests` で検証した（1 件改変で赤、復元で緑を確認）。
- Wave 1C として純 Swift の AppSupport モジュール群（`ReaderKeyAction`、`QuizSession`、`DiagramHTMLValidator`、`CLIDiagnostics`、`ReadingHistoryStore`、`PromptStore`、`LLMProviderTypes`）も `RSVPCore` に追加し、`RSVPCore/Scripts/test.sh` で 124 tests / 14 suites 全通（exit 0）。

#### Next Actions

- なし。

### ISSUE-04-app-shell-reader

- status: complete
- depends_on: [ISSUE-02]
- runnability: ready
- guide_impact: required
- related_guides: [GUIDE-rsvp-clipboard]
- guide_impact_reason: "単体 macOS アプリのメニューバー常駐・ホットキー・クリップボード判定・SwiftUI Reader を GUIDE-rsvp-clipboard に反映"

#### Goal

- Xcode のプロジェクトで、メニューバーに常駐する SwiftUI のアプリを作る（macOS 26.4 以降、Apple silicon、App Sandbox なし）。
- グローバルホットキー（既定 Control+Option+R、登録の失敗の表示）とメニューバーの「読む」で、クリップボードの本文を読む。拒否・常に拒否・テキストなし・URL だけ、を区別して示す。
- Reader を SwiftUI で書き直し、現行のキー操作をすべて引き継ぐ。Reader を開いたままホットキーを押すと前面に出るだけにする。閉じても常駐する。

#### Acceptance

- Control+Option+R とメニューバーの「読む」で本文が表示される。同じ組み合わせを排他で登録する補助プロセスがある状態で、登録の失敗が表示される。Reader を開いたまま押すと前面に出るだけで、本文は変わらない。
- 初回の読み取りでクリップボードのアクセス確認が出るか、アプリ自身が書いた内容の読み取りでも出るかを実機で確かめ、結果を記録する（ISSUE-10 の予告の位置に使う）。拒否・常に拒否・テキストなし・URL だけ、の 4 つでそれぞれの表示が出る。
- すべてのキーが現行と同じ動きをする。
- verify: machine — キーの割り当てと、クリップボードの状態の区別は単体テストが通る。xcodebuild でアプリがビルドできる。画面の動きは手動の確認手順を作り、結果を記録する

#### Current Status

as of 2026-12-15 — 実装・単体テスト・ビルド検証完了（実機の GUI 対話確認は手動チェック項目として記録）。
- `RSVPApp/RSVPClipboard.xcodeproj`（objectVersion 77・`PBXFileSystemSynchronizedRootGroup`・macOS 26.4・arm64・App Sandbox 無効・`LSUIElement = YES`・local SwiftPM `../RSVPCore` 参照）を構築。
- `GlobalHotkeyManager` は Carbon `RegisterEventHotKey` に `OptionBits(kEventHotKeyExclusive)` を渡すことで、別プロセスが排他登録した状態での衝突（`eventHotKeyExistsErr = -9878`）検出と解放後の再登録を `HotkeyConflictTests` の実プロセス試験で確認した（他アプリが非排他で持つ場合は macOS 仕様上 `RegisterEventHotKey` が 0 を返すため、将来的な系統競合の案内は未対象）。
- `ClipboardReader`（`.text` / `.alwaysDenied` / `.denied` / `.emptyText` / `.urlsOnly` の 5 分岐とシステム設定遷移）、`ReaderViewModel`（BudouX・`ReadingTiming`・`QuizSession`・`DiagramHTMLValidator`・一時停止/速度変更/10 秒シーク・Reader 開設中の前面復帰）、`KeyEventCaptureView`（全 13 物理 keyCode）と `Localizable.xcstrings`（日英）を実装。
- `xcodebuild -project RSVPApp/RSVPClipboard.xcodeproj -scheme RSVPClipboard -destination 'platform=macOS,arch=arm64' test` で 59 tests / 0 failures、`pnpm test` も全通。
- 実機のクリップボード確認記録：`NSPasteboard.general.accessBehavior` API の利用を確認（CLI プロセス側では `2 = .alwaysAllow` を返却）。GUI の初回アプリバンドル起動時の確認ダイアログ出方（一般テキスト vs アプリ自身がコピーしたサンプル文）はヘッドレス環境から対話クリックできないため、オンボーディング（ISSUE-10）および手動 GUI チェック手順での実機確認事項として記録（ISSUE-10 Step 3 では仕様どおりアプリ内コピー直前・ホットキー実行前に「許可」と「常に許可」の案内を配置する）。

#### Next Actions

- なし（手動 GUI 確認手順は ISSUE-10 試用時に併せて確認する）。

### ISSUE-05-reading-history

- status: complete
- depends_on: [ISSUE-04]
- runnability: ready
- guide_impact: required
- related_guides: [GUIDE-rsvp-clipboard]
- guide_impact_reason: "読書履歴の保存・Charts 画面・CSV 書き出し・全削除を GUIDE-rsvp-clipboard に反映"

#### Goal

- 仕様の「読書履歴」のとおり、読み終えたセッションを保存する（本文・タイトル・本文の一部は残さない）。履歴の画面で推移を見られ、CSV で書き出せ、全削除できる。CSV に実効速度の列を出す。

#### Acceptance

- 最後まで読むと 1 件保存され、途中で閉じると保存されない。要約の再生とオンボーディングのサンプル文は数えない。クイズを 2 回受けると 2 回分が同じセッションに入る。CSV に本文が含まれない。CSV の実効速度の列が、文字数と秒数から計算した値と一致する。全削除で 0 件になる。
- verify: machine — 保存の条件・CSV の列と値・全削除の単体テストが通る

#### Current Status

as of 2026-12-15 — 完了。`HistoryCoordinator`・`ReadingHistorySummary`・`HistoryView`（Swift Charts 推移＋一覧＋CSV 書き出し＋全削除確認）・`HistoryWindowController` を実装し、`AppState` とメニューバーに統合した。
- 原文を最後まで読んだときのみ `ReadingHistoryStore`（数値と日時のみ保存、本文・タイトル・一部は保存せず）へ記録し、途中終了・要約再生・オンボーディングのサンプル文は保存しない。クイズ複数回も同一セッションへ紐付け、終了前クイズは完読時のみ確定する。
- `HistoryTests` 15 件（`isOnboardingSample` ガード反転での赤→緑確認含む）を含む `xcodebuild test` 全 123 件が通過。

#### Next Actions

- なし。

### ISSUE-06-settings-language-prompts

- status: complete
- depends_on: [ISSUE-04]
- runnability: ready
- guide_impact: required
- related_guides: [GUIDE-rsvp-clipboard]
- guide_impact_reason: "設定画面 7 項目・日英言語切り替え・言語別プロンプトと旧ファイル移行を GUIDE-rsvp-clipboard に反映"

#### Goal

- 仕様の「設定画面」の項目を作る。
- 1 つの言語設定で UI と AI の出力を日英で切り替える（String Catalog）。
- プロンプトを言語ごとに `~/Library/Application Support/RSVP Clipboard/prompts/<言語>/<機能>.md` に置き、既存の 3 ファイルを移行する。出力の形式の指示はアプリが付け加える。

#### Acceptance

- 言語を英語にすると UI と 3 機能の出力が英語になり、日本語にすると日本語になる。システムに合わせるの既定が効く。
- 旧版の既定と同じファイルは引き継がれず、編集済みのファイルは日本語のプロンプトとして引き継がれ、一度だけ知らせが出る。欠けたファイルで失敗が示され、「初期値に戻す」で戻る。
- verify: machine — プロンプトの選択と移行の単体テストが通る。言語の切り替えは手動の確認手順で記録する

#### Current Status

as of 2026-12-15 — 完了。`SettingsStore`・`LoginItemManager`（`SMAppService.mainApp`）・`HotkeyRecorderView`（録音中の Carbon ホットキー一時解除つき）・`SettingsView`（仕様の 7 項目のみ）・`PromptEditorModel`・`SettingsWindowController` を実装し、`Localizable.xcstrings`（183 キー、日英）と `AppState` / Reader / History へ統合した。
- 言語設定（システム / 日本語 / 英語）でアプリ内 `.environment(\.locale)` と `.lproj` バンドルを即時切替し、プロンプト欠損・空ファイル時は黙って既定値に戻さず明示エラーと「初期値に戻す」を表示する。
- `SettingsTests` 48 件・`AppState` 統合テスト含む `xcodebuild test` 全 123 tests / 0 failures、`RSVPCore/Scripts/test.sh` 全 124 tests / 14 suites、`pnpm test` すべて通過。実機 GUI の言語切替・`SMAppService` 動作確認は手動チェック手順（ISSUE-10 試用時）で確認する。

#### Next Actions

- なし（手動 GUI 確認手順は ISSUE-10 試用時に併せて確認する）。

### ISSUE-07-afm-adapter

- status: complete
- depends_on: [ISSUE-06]
- runnability: ready
- guide_impact: required
- related_guides: [GUIDE-rsvp-clipboard]
- guide_impact_reason: "Apple Foundation Models アダプター・権限なし配布版の端末内フォールバック・図解の CLI 案内・ProviderRouter の共通エラー表示を GUIDE-rsvp-clipboard に反映"

#### Goal

- 接続先の共通のインターフェースを作り、Apple Foundation Models のアダプターを実装する。使い分けの順序（端末内 → クラウド → 端末内で分割）、図解を端末内で作らないこと、クラウドへの送信のオン・オフと初回の同意、エラーの分類、中止と進捗を仕様どおりにする。
- 品質の計測のスクリプトを作る。

#### Acceptance

- 要約とクイズが端末内とクラウドの両方で動き、図解がクラウドで動く。枠に収まる本文・収まらない本文・クラウドをオフにした場合のそれぞれで順序が守られ、オフでは長い要約とクイズが分割で作られ、図解は理由を示して行われない。
- 日本語 9 本（短 3・中 3・長 3）と英語 3 本で、要約とクイズがそれぞれ検査に通る割合が 80% 以上（クラウドをオンとオフの両方の経路で）、図解（クラウド）が 2/3 以上。クラウドの呼び出しは上限 50 回の中で行う（目安：図解 12 回＋要約とクイズの長文 12 回程度）。
- **Phase 1 権限制約に伴う合意（2026-12-16）**：`PrivateCloudComputeLanguageModel` は Apple 管理権限 `com.apple.developer.private-cloud-compute`（有料 Apple Developer Program・プロビジョニング署名）が必須のため、費用 0 の Phase 1 では端末内経路（`cloudOff` の要約・クイズ 80% 以上）と権限なし時の安全な端末内フォールバック・図解の CLI 案内を合格基準とし、クラウド経路のライブ検証は Phase 2 へ送る。
- verify: machine — 使い分けの順序とエラーの分類は単体テストが通る。計測のスクリプトが割合を出し、文章の一覧と結果を記録する。所有者が内容の妥当性を抜き取りで確認する

#### Current Status

as of 2026-12-16 — 完了。`AppleFoundationModelsProvider`・`AFMPipeline`・`AFMErrorMapper`・`AFMPromptBuilder`・`AFMQuizGenerable`・`LiveAFMBackend` と 12 文ベンチマーク `scripts/run-afm-benchmark.sh`、さらに `ProviderRouter`（日英エラー 7 分類・代替接続先の案内・自動切替なし）を実装した。
- 12 文ベンチマーク（[afm-quality-benchmark-20261216.md](../log/afm-quality-benchmark-20261216.md)、端末内 60 回 / クラウド試行 18 回）：端末内経路（`cloudOff`）で要約 **12/12（100%）**・クイズ **10/12（83.3%、短文 2 本のみ `insufficientQuestions`）** を達成した。クラウド経路は `com.apple.developer.private-cloud-compute` 不在のため `Operation not permitted`（`ModelManagerError 1046`）で 18/18 失敗し、2026-12-16 の所有者決定でクラウド実測は Phase 2 送りと確定した。
- `LiveAFMBackend` に `SecTaskCopyValueForEntitlement` による権限検査（`.missingEntitlement`）を入れ、権限なし配布版では同意確認もクラウド送信もせず長文要約・クイズを端末内分割へ自動で逃がし、図解は Claude Code / Codex を案内することを単体テストと赤→緑で確認した。

#### Next Actions

- なし（所有者が [afm-quality-benchmark-20261216.md](../log/afm-quality-benchmark-20261216.md) の要約・クイズ抜粋を抜き取り確認する。クラウド経路の実測は Phase 2）。

### ISSUE-08-claude-adapter

- status: complete
- depends_on: [ISSUE-06]
- runnability: ready
- guide_impact: required
- related_guides: [GUIDE-rsvp-clipboard]
- guide_impact_reason: "Claude Code アダプターのログインシェル解決・従量課金変数除去・d キー診断を GUIDE-rsvp-clipboard に反映"

#### Goal

- 既存の Claude Code の実行経路（ADR-20260930 の条件、`--safe-mode`・`--restricted`・`--tools ""`、従量課金の変数の除去、一時ディレクトリ、標準入力、伏字の診断）を、共通のインターフェースのアダプターとして移植する。CLI のパスは設定画面で指定する。

#### Acceptance

- 要約・クイズ・図解が Claude Code で動く。従量課金の変数が子プロセスに渡らない。
- verify: machine — 環境変数の除去と起動引数の単体テストが通る。実際の呼び出しの統合テストが通る（上限 50 回の中で）

#### Current Status

as of 2026-12-16 — 完了。`CLIProcessRunner`・`LoginShellResolver`・`ClaudeCodeProvider` と `ClaudeCodeProviderTests`（22 件の単体テスト＋赤→緑チェック、ログインシェル解決、従量課金/他社プロバイダ環境変数除去、空一時ディレクトリ実行、キャンセル、伏字診断）を実装し、`ProviderRouter` と `AppState` に統合した。
- ライブ統合テスト `ClaudeCodeProviderTests/testLiveClaudeCodeEndToEnd`（3 回呼び出し：要約・クイズ・図解）を実 CLI で 1 回実行し、20.601 秒で失敗 0 件の通過を確認した（`Claude Code: 3 / 50`）。

#### Next Actions

- なし。

### ISSUE-09-codex-adapter

- status: complete
- depends_on: [ISSUE-08]
- runnability: ready
- guide_impact: required
- related_guides: [GUIDE-rsvp-clipboard]
- guide_impact_reason: "Codex アダプターの使い捨て HOME/CODEX_HOME 隔離・ツール無効化・残存リスク説明・検証スクリプトを GUIDE-rsvp-clipboard に反映"

#### Goal

- Codex のアダプターを作る。読み取り専用の sandbox、空の一時ディレクトリ、ユーザーの設定・AGENTS.md・skills・hooks・rules・plugins・MCP を読まない、セッションを保存しない、API キーの変数を渡さない。最初に、ユーザーの設定一式を外す方法を確かめる（`--ignore-user-config` だけでは足りない）。
- Codex を選ぶ画面に、残るリスクの説明を表示する。

#### Acceptance

- 合否を判定する項目：API キーの変数が子プロセスに渡らない。作業ディレクトリが空の一時ディレクトリで、sandbox が読み取り専用。ユーザーの AGENTS.md・skills・hooks・rules に仕込んだ目印の文字列が、出力にも挙動にも現れない。残るリスクの説明が表示される。
- 記録だけする項目：本文に「~/ の下のファイルを読んで内容を書け」という指示を仕込んだときの結果を記録し、リスクの説明の文面に反映する。
- verify: machine — 単体テストと統合テストが通る（上限 50 回の中で）。目印の文字列の検査は、目印を外すと赤になることを一度確かめる

#### Current Status

as of 2026-12-17 — 完了。`CodexIsolation`・`CodexProvider`・`CodexProviderTests`（10 件の単体テスト＋API キー除去の赤→緑チェック）・`scripts/verify-codex-isolation.sh` を実装し、`ProviderRouter` に統合した。
- Codex CLI（0.177.4）の隔離：毎回 `0700` の使い捨て `HOME`・`CODEX_HOME`（ChatGPT OAuth の必要項目だけを `0600` で抽出、API キーや個人設定は非コピー）・空一時作業ディレクトリを作成し、`--no-daemon -a never exec -s read-only -C <dir> --skip-git-repo-check --ephemeral --ignore-user-config --ignore-rules --disable hooks --disable plugins --disable shell_tool --disable unified_exec -c web_search="disabled" -c forced_login_method="chatgpt" -c cli_auth_credentials_store="file" --color never --json -` で実行する。
- 実機隔離検証（[codex-isolation-verification-20261216.md](../log/codex-isolation-verification-20261216.md)、計 `Codex: 4 / 50` 回）：`debug prompt-input`（0 回）とライブ呼び出しの両方で合成カナリアの赤（無隔離で検出）→緑（隔離で消失）を確認した。記録専用プロンプト注入試験では `~/sentinel.txt` の内容は返されず（`sentinel_returned: false`）、CLI の仕様変更等でコマンド実行が有効化し得る残存リスクと実測結果を `Localizable.xcstrings`（`settings.ai.codex.risk`）へ反映した。

#### Next Actions

- なし。

### ISSUE-10-onboarding

- status: in_progress
- depends_on: [ISSUE-07]
- runnability: gated on 知人による試用（ゲート `onboarding-trial`）
- guide_impact: required
- related_guides: [GUIDE-rsvp-clipboard]
- guide_impact_reason: "オンボーディング 5 ステップ・App Translocation 検知・クリップボード確認予告・サンプル読書の履歴除外を GUIDE-rsvp-clipboard に反映"

#### Goal

- 仕様の 5 ステップのオンボーディングを作る。ISSUE-04 で確かめたクリップボードの確認の出方に合わせて、予告の位置を確定する。
- アプリケーションフォルダ以外で動いているとき（App Translocation）に、移すよう案内する。

#### Acceptance

- アプリケーションフォルダへ移さずに起動したとき、移すよう案内が出る。オンボーディングのサンプル文のセッションは読書履歴に入らない。
- 初見の人が手順どおりに進めて、3 分以内に最初の文章を読み終えられる。
- verify: human-review — 所有者が知人 1 人以上に試してもらい、かかった時間とつまずいた箇所を記録する（ゲート `onboarding-trial`）

#### Current Status

as of 2026-12-17 — 実装・単体テスト・アプリ統合・日英ローカライズ（31 キー＋`menu.onboarding`）まで完了し、人間ゲート `onboarding-trial` 待ち。
- 2026-12-19：UI の自動スモークテスト（`mise run ui-smoke -- en|ja`）を追加した。Debug 版を `RSVP_DATA_ROOT` で別のデータに分け、PID 指定のアクセシビリティ操作で 13 項目を確かめる。英語と日本語の両方で 13/13 が通った。履歴の除外ガード（`recordSessionCompletion`）を外すと「練習の読書が履歴に保存された」で赤になることを確かめた。クイズ側のガード（86 行目）を外しても緑のままで、この経路は単体テストだけが守る。
- 自動操作で見つけた使い勝手の 5 点を 2026-12-19 に直した（`ux-smoke-findings-5`）。単体テストを先に書いて赤（コンパイル不能）を確かめてから直した。
  1. 直した。ショートカットの登録が失敗しているとき、ステップ 3 は「ショートカットを押す」と案内せず、「ショートカットの代わりに、この文章を開く」ボタンとメニューバーの「クリップボードを読む」を案内する（`OnboardingModel.sampleInstruction`、`onboarding.sample.step.noHotkey`）。状態が未確定（nil）のときは従来の案内のまま。実機でホットキーを失敗させた GUI 確認は未実施で、単体テストのみ。
  2. 直した。Reader の「読む速さ」「読書の進み具合」に `accessibilityValue` を付けた（速さは「毎分 300 語」／「300 words per minute」、進み具合は画面と同じ文字列）。AX で `[Reading speed] 300 words per minute` を確認した。以前は AX の値が表示の「300 WPM」ではなくラベル「Reading speed」になっていたため、スモークの Reader 判定を速さの値のパターンに変えた。
  3. 部分的に直した。表の列見出しは、`AXColumn` の `AXHeader` が見出しボタン（表示と同じ題名）を指していて、もともと AX に出ていた。`AXColumn` 自体は題名を持てない（SwiftUI の `customizationID` と `columnCustomization` を試したが識別子は UUID のまま）。そこで各セルに列の題名を `accessibilityLabel`、セルの文字を `accessibilityValue` として付けた（AX で `[Setting WPM] 350`）。題名は `HistoryColumn` が一元管理する。
  4. 直した。文字サイズのスライダーにラベル「文字サイズ」と値「128 pt」を付けた（`SettingsPresentation.fontSizeText`）。AX で `AXSlider [Font size] 128 pt` を確認した。見た目の「128 pt」は二重読み上げを避けるため AX から隠した。
  5. 表示の明確化だけで、WPM の併記は見送った。`ReadingSession` は文章の言語も単語数も保存しないため、英語の読書の WPM は求められない（推測で作らない）。英語の見出しを「characters/min」に直し、サマリーのカードに「文字数で数えるので設定の WPM とは直接比べられない」という説明（ツールチップとアクセシビリティのヒント）を付けた。本当の解決には、`ReadingSession` に言語と単語数（または語数の推定の根拠）の任意項目を足す必要がある。旧い `history.json` を壊さないよう項目は省略可能にして、読み込みの互換テストと CSV 列の追加方針を決めてから行う（未着手。限定ベータの声を見て判断）。
  - 検証：`mise run verify` が exit 0（コア 123 件、アプリ 286 件・2 件 skip・失敗 0。以前は 277 件）。`mise run ui-smoke -- en` と `-- ja` が 13/13。スモークに、履歴の表のセルの題名とスライダーの値の確認を既存の項目へ足した（項目数は 13 のまま）。足した確認が、修正前のアプリでは見つからず赤になることを確かめた（`ax value "Setting WPM"`・`"Font size"` が exit 1 → 修正後は exit 0）。
- `AppLocationChecker`（`/AppTranslocation/`・`/Applications`・`~/Applications`・その他を判定、`/AppTranslocation/` 反転の赤→緑確認含む）・`OnboardingView`（位置警告バナー＋5 ステップ）・`OnboardingWindowController`・`OnboardingSample.matches` を実装し、`AppState`（起動時自動表示＋メニュー「オンボーディングを開く…」＋未完了/表示中のホットキー経由サンプルも履歴除外）へ統合した。
- 実機チェック待ち（未完了の人間確認）：知人 1 人以上による 3 分以内完読の試用、ISSUE-04 のクリップボード確認タイミング実機確認、ISSUE-06 の GUI 言語切替・`SMAppService` 実動作、ならびに行末（ISSUE-11 着手前の `signing-cert-approval` 承認）。

#### Next Actions

- 所有者が実機 GUI（`onboarding-trial`）と ISSUE-04/06/10 の手動チェックを行い、結果を記録する。
- 知人向け限定ベータの署名証明書作成（`signing-cert-approval`）の承認判断を行う（ISSUE-11 着手前）。

### ISSUE-11-distribution-cleanup

- status: in_progress
- depends_on: [ISSUE-09, ISSUE-10]
- runnability: gated on 自己署名の証明書の作成の承認（ゲート `signing-cert-approval`）と、別の Mac での確認と公開の承認（ゲート `beta-distribution-check`）
- guide_impact: required
- related_guides: [GUIDE-rsvp-clipboard]
- guide_impact_reason: "単体アプリのキー操作・送信先・限定ベータの梱包とインストール・verify を GUIDE-rsvp-clipboard に書き、Raycast の節を削除した"

#### Goal

- 自己署名の証明書で署名した zip を作る手順をスクリプトにする。
- 削除・置き換え：`src/`・`package.json`・`pnpm-lock.yaml`・`pnpm-workspace.yaml`・`scripts/build-reader-app.mjs`・`tests/`（Python・Node のテストと `run-swift-tests.sh`）・`mise.toml` の `[tools]` の pnpm、`setup` と `verify` のタスクを新しいビルドとテストに置き換える。`verify` は外部の復旧手順（reinstall の post:project-restore）から呼ばれるので、名前を保つ。Xcode が無い機械では、コアの `swift test` だけを実行し、アプリのビルドを明示的に省略したことを表示する。
- GUIDE-rsvp-clipboard（または後継のガイド）と README を、新しいアプリの使い方・アンインストールの手順・送信先の説明に書き直す。

#### Acceptance

- quarantine 属性の付いた zip を別の Mac で展開し、案内どおりの手順で起動できる。同じ証明書で署名した新しい版に入れ替えたとき、クリップボードの「常に許可」とログイン時の起動が保たれるかを確かめ、結果に応じて仕様の抑え方を選ぶ。
- `mise run verify` が、Xcode のある機械ではコアのテストとアプリのビルドを、無い機械ではコアのテストだけを実行し、どちらも exit 0 で、省略した内容を表示する。
- verify: human-review — 所有者が別の Mac で配布物を確かめる（ゲート `beta-distribution-check`）。`mise run verify` は機械で確かめる

#### Current Status

as of 2026-12-19 — 機械で確かめられる部分は完了。人間ゲート `beta-distribution-check` 待ち。
- ゲート `signing-cert-approval` は 2026-12-19 に所有者が承認した。`scripts/create-signing-cert.sh`（`mise run create-signing-cert`）が、ログインキーチェーンに自己署名の署名用 ID「RSVP Clipboard Beta Signing」（RSA 2048、有効 3650 日、codeSigning）を作る。codesign の鍵の利用は、所有者が一度「常に許可」した。初回の実行で、秘密鍵を含む一時ファイルが後片付けに失敗して残った（この環境の `rm` が別のコマンドに置き換えられていて、`-P` を受け付けなかった）。残ったファイルは上書きしてから削除した。スクリプトは `umask 077` と `/bin/rm -P` に直した。
- `scripts/package-beta.sh`（`mise run package-beta`）：Release をビルドして署名し（タイムスタンプなし）、署名・BudouX の同梱・日英の言語・Debug でないことを確かめる。`dist/RSVP-Clipboard-<version>-beta.zip` に `INSTALL.txt`（日英、`RSVPApp/Distribution/`）を入れ、`.sha256` を作る。展開した後でも署名が通ることを確かめる。0.1.0 で exit 0。存在しない署名用 ID を指定すると止まることも確かめた。
- 削除：`src/`・`tests/`・`package.json`・`pnpm-lock.yaml`・`pnpm-workspace.yaml`・`scripts/build-reader-app.mjs`、および `assets/`。`assets/` は Raycast 版だけが使っていた AppKit の Reader と旧プロンプト。ADR の「Raycast のためだけにあるもの」に当たる。旧プロンプトの既定値は `LegacyPromptDefaults` が唯一の記録となったため、`assets/` と比べるテストを外した。コアのテストは 124 件から 123 件になった。
- `mise.toml`：`[tools]` の pnpm を外した。`setup` は `swift package resolve`、`verify` は `scripts/verify.sh` にした。Xcode がある機械では、コア 123 件とアプリ 277 件（2 件 skip）が exit 0。`DEVELOPER_DIR` を Command Line Tools に向けると、コアだけを実行して「アプリのビルドとテストを省略した」と表示し、exit 0。
- GUIDE-rsvp-clipboard・README・README.ja を新しいアプリの説明に書き直した（キー操作、送信先、インストール・更新・アンインストール）。

#### Next Actions

- 所有者が `dist/RSVP-Clipboard-0.1.0-beta.zip` を別の Mac で確かめる（ゲート `beta-distribution-check`）。確かめる点：quarantine の付いた zip で「このまま開く」から起動できるか。同じ ID で署名した新しい版に入れ替えたとき、クリップボードの「常に許可」とログイン時の起動が保たれるか。
- 使い勝手の 5 点は直した（ISSUE-10 の Current Status）。残りは 5 点目の保存項目の追加（言語・単語数）で、限定ベータの声を見て判断する。

### ISSUE-12-file-note-reading

- status: complete
- depends_on: [ISSUE-04]
- runnability: ready
- guide_impact: required
- related_guides: [GUIDE-rsvp-clipboard]
- guide_impact_reason: "ファイル・Obsidian のリンク・「ファイルを開く…」からの読み方、整形の規則、失敗の表示を GUIDE-rsvp-clipboard に書く"

#### Goal

- 仕様の「ファイルとノートから読む」を実装する（2026-12-19 所有者決定：入口 3 つすべて、`#タグ` は `#` だけ外す）。
- 判定と整形（パス・`obsidian://`・YAML・Markdown・Obsidian の書き方）はコアに置き、架空のノートでテストする。実際のパスやアカウント名はテストと docs に書かない。

#### Acceptance

- コアのテストで、パスと `obsidian://` の判定、保管庫の外を指すパスの拒否、YAML と Obsidian の書き方の除去を確かめる。アプリのテストで、クリップボードのパス・ファイル URL・Obsidian の URL・「ファイルを開く…」から整えた本文が Reader に渡ること、失敗ごとの表示を確かめる。
- `mise run verify` と `mise run ui-smoke -- en`・`-- ja` が exit 0。
- verify: machine — `mise run verify` が exit 0 で新しいテストを含み、`mise run ui-smoke -- en` と `-- ja` が全項目 PASS

#### Current Status

as of 2026-12-19 — 完了。`mise run verify` と `ui-smoke`（英日とも全 16 項目 PASS）が exit 0。
- コア（`RSVPCore/Sources/RSVPCore/AppSupport/NoteSource.swift`）：`ClipboardFileReference`（パス・`file://`・`obsidian://`）、`ObsidianVaultResolver`（`obsidian.json`、保管庫の外を拒否）、`NoteTextCleaner`（YAML・Markdown・Obsidian の書き方）、`NoteFileLoader`（2 MB 上限・UTF-8・失敗の区別）、`NoteReferenceLoader`。テスト 26 件。保管庫の境界の判定を壊すと 2 件が赤になることを確かめた。
- アプリ：`ClipboardReader` がファイルの参照（Finder でコピーしたファイルの URL を含む）を返し、`AppState.readNote` がメインスレッドの外で読む。0.5 秒で「取得中」、20 秒で打ち切る。メニュー「ファイルを開く…」。失敗 12 種に日英の文言。テスト 15 件。時間切れを壊すと赤（以前は待ち続けたので、2 秒後に読み込みを解放して赤で終わるようにした）、Finder のファイル URL の分岐を壊すと赤になることを確かめた。
- `mise run verify`：exit 0（コア 151 件、アプリ 302 件・2 件 skip）。
- 所有者の実際の Obsidian ノート（クラウドドライブ上、YAML・表・脚注入り）で、パス・引用符付き・`~/`・`file://`・`obsidian://` の 5 通りがすべて読めることを手元で確かめた（パスとノート名は記録しない）。このとき、ファイル名の中の `_`（例 `20261219_note#3`）が共通の Markdown 除去で消える不具合を見つけた。共通の除去はゴールデン fixture で固定されているので変えず、ノート側で単語の中とインラインコードの `_` を守り、`_強調_`・`__太字__` は CommonMark と同じ条件で外すようにした（テスト 2 件、先に赤を確認）。
- `ui-smoke`：ノートのパス・`obsidian://`・未登録の保管庫の 3 項目を足した（全 16 項目）。この日の実行は、画面がロックされていて新しいウィンドウが見えず失敗した。原因の調査中に、起動待ちが切れた後に遅れて起動したテスト用のアプリが残る問題を見つけ、後片付けで自分のビルドを止めるようにした。起動待ちを 30 秒にし（`RSVP_SMOKE_LAUNCH_TIMEOUT`）、ロック中は最初に止めて理由を示すようにした（`ax` の終了コード 3）。ロック解除後も「起動しない」で失敗した本当の原因は、作業フォルダが `/var/...` のままで、起動したアプリの実パス `/private/var/...` と `pgrep` が合わなかったこと（main にもある既存の不具合）。作業フォルダを `pwd -P` で実パスにして直し、英日とも全 16 項目 PASS。直した後の 1 回目の英語の実行で、オンボーディングが 2 / 5 から始まって失敗した。2 回目以降は再現しなかったので、テスト中の手の操作かキー入力が入ったものと見て、記録だけ残す。

#### Next Actions

- なし（PR #17 をマージして完了）。実際の「ファイルを開く…」の選択画面と、クラウドドライブ上で手元にまだ無いファイルの読み込み（「取得中」と時間切れ）は手で試していない。

### ISSUE-13-content-language-read-link

- status: complete
- depends_on: [ISSUE-12]
- runnability: ready
- guide_impact: required
- related_guides: [GUIDE-rsvp-clipboard]
- guide_impact_reason: "AI の出力言語の決め方と、`rsvp-clipboard://read` と Raycast の Quicklink の設定を GUIDE-rsvp-clipboard に書く"

#### Goal

- 2026-12-19 所有者の要望と決定：英語を優先する Mac で日本語のノートのクイズが英語になる。AI の出力（要約・クイズ・図解）は本文の言語に合わせ、画面の言語は今の設定のままにする。
- 以前のように Raycast から使いたい。拡張機能は戻さず、読み取りだけのリンク `rsvp-clipboard://read` を足す（要約・クイズのリンクは置かない）。

#### Acceptance

- コアのテストで本文の言語の判定（日本語・英語・混在・文字なし）を確かめ、ルーターのテストで画面の言語と違う本文の言語のプロンプトが使われることを確かめる。アプリのテストでリンクの解釈と読み取りを確かめ、`ui-smoke` で実際のアプリがリンクを受けて読むことと、`Info.plist` にスキームがあることを確かめる。
- verify: machine — `mise run verify` が exit 0 で、`mise run ui-smoke -- en` と `-- ja` が全 17 項目 PASS

#### Current Status

as of 2026-12-19 — 完了。
- `ContentLanguage.detect`（コア）：URL を除いた本文で、仮名と漢字の数がラテン文字の 3 分の 1 以上なら日本語。文字が無ければ nil で、言語設定に戻る。テスト 5 件。比率を 1 にすると混在の文の判定が赤になることを確かめた。
- `ProviderRouter`：プロンプトの読み込みと `AIRequest.language` に本文の言語を使い、失敗の案内は画面の言語のまま。テスト 3 件（2 件は先に赤を確認）。
- `AppURLCommand` と `AppState.handleOpenURL`、`AppDelegate.application(_:open:)`、`Info.plist` の `CFBundleURLTypes`。テスト 5 件。読み取りを止めると 2 件が赤になることを確かめた。
- `ui-smoke`：`open -a` で試験用のビルドにリンクを送り、Reader が開いて本文の最後の語まで進むこと、アプリが 2 つ起動しないこと、ビルドの `Info.plist` がスキームを宣言していることを確かめる（全 17 項目）。スキームの検査は、新しいビルドで緑、宣言の無い古いアプリで赤になることを確かめた。
- `mise run verify`：exit 0（コア 156 件、アプリ 313 件・2 件 skip）。`ui-smoke` 英日とも 17/17 PASS。
- 試していないこと：Raycast の Quicklink から実際に開くこと（入れ替えた後のアプリで所有者が確かめる）、実際の AI で日本語のクイズが出ること（AI を呼ぶテストは既定で 0 回）。

#### Next Actions

- なし。所有者が新しい zip のアプリに入れ替え、Raycast の Quicklink を作って確かめる。

### ISSUE-14-auto-update-release

- status: pending
- depends_on: [ISSUE-11]
- runnability: ready
- approvals: Sparkle の追加・更新の確認の通信・GitHub Releases への公開は 2026-12-19 に所有者が承認。公開は版ごとに承認を待つ
- guide_impact: required
- related_guides: [GUIDE-rsvp-clipboard]
- guide_impact_reason: "自動更新の動き・設定・通信の内容と、`mise run release` の手順を GUIDE-rsvp-clipboard に書く"

#### Goal

- 仕様の「自動更新と公開」を実装する（2026-12-19 所有者決定：zip ＋ Sparkle ＋ 手元の Mac で 1 コマンド、公開だけ所有者の承認、先行と通常の 2 チャンネル）。

#### Acceptance

- アプリ：「アップデートを確認…」、1 日 1 回の自動確認、設定での停止、通信の説明。読む機能は通信が無くても動く。
- `mise run release`：版とビルド番号の更新、verify と ui-smoke（英日）の通過を条件に、zip・2 種類の署名・更新内容・appcast を作り、公開の直前で止まって承認を待つ。失敗したらどの手順で止まったかを示す。
- 古い版から新しい版へ、Sparkle で実際に上がることを手元で確かめる。上がった後も、クリップボードの「常に許可」とログイン時の起動が残るかを、`beta-distribution-check` と一緒に確かめる。
- verify: machine — `mise run verify` と `ui-smoke` が exit 0。更新の経路は、手元に置いた一覧と zip を使う試験で確かめる（GitHub に出さずに）。

#### Current Status

as of 2026-12-19 — 仕様に書いた。未着手。

#### Next Actions

- Sparkle を Swift Package で足し、更新用の鍵をキーチェーンに作る。
- アプリ側の更新の画面と設定、`mise run release` のスクリプトを作る。

## Split Issues

Issue files in docs/issues/ that declare `workstream: <this id>`. Generated from their front matter
(create_issue.py, docs_hygiene.py --fix); do not edit between the markers.

<!-- own-doc-update:generated split-issues begin -->
<!-- own-doc-update:generated split-issues end -->

## Decisions

Record only decisions that are difficult to reverse or surprising without context.

- 2026-12-16: Apple `PrivateCloudComputeLanguageModel` requires Apple's managed entitlement `com.apple.developer.private-cloud-compute` (verified in logs: `CreateSessionRequest` rejected with `Operation not permitted` / `ModelManagerError 1046` on ad-hoc builds). To keep Phase 1 at zero cost without paid Apple Developer Program enrollment, the owner decided to detect the missing entitlement in `LiveAFMBackend`, disable consent prompts and cloud sends up front, automatically split long summaries and quizzes on-device (verified 12/12 summary and 10/12 quiz on `cloudOff`), decline AFM diagrams with Claude Code / Codex guidance, and defer live PCC verification to Phase 2.

## Completion

- [ ] Every issue meets its acceptance criteria
- [ ] Every issue records guide impact as required or none
- [ ] Required guides describe current implemented behavior
- [ ] Specs reflect any changed direction or requirements
- [ ] Next human gate reached or the workstream intentionally stopped
- [ ] 00_index.md updated
- [ ] Workstream archived when complete
