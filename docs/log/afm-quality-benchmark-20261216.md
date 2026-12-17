---
updated_at: 2026-12-16
kind: benchmark
---

# Apple Foundation Models 品質計測レポート（ISSUE-07）

[WS-20261213-rsvp-mac-standalone-phase1](../workstreams/WS-20261213-rsvp-mac-standalone-phase1.md) の ISSUE-07 に基づき、`scripts/run-afm-benchmark.sh`（`AFMLiveBenchmarkTests`）を用いて日本語 9 本（短 3・中 3・長 3）と英語 3 本（短 1・中 1・長 1）の計 12 本を実機モデルで計測した結果である。出力抜粋は URL・メールアドレス・ローカルパスを伏字済み。

## 計測条件

- コーパス：`RSVPApp/Tests/Fixtures/afm-benchmark-corpus.json`（全 12 本）
- 実行コマンド：`bash scripts/run-afm-benchmark.sh`
- 呼び出し実績：
  - 端末内モデル（`SystemLanguageModel`）：60 回
  - クラウドモデル（`PrivateCloudComputeLanguageModel`）：18 回試行（上限 38 / workstream 上限 50）
- 配布条件：ad-hoc 署名（`com.apple.developer.private-cloud-compute` 管理権限なし）

## 集計結果

| 機能 | 経路 | 合格 / 試行 | 通過率 | 基準 | 判定 | 平均出力文字数 | 平均秒数 | 失敗内訳 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| summary | cloudOff（端末内） | 12 / 12 | 100.0% | 80% 以上 | 合格 | 1,354 | 34.9s | なし |
| quiz | cloudOff（端末内） | 10 / 12 | 83.3% | 80% 以上 | 合格 | 1,181 | 23.4s | `insufficientQuestions`: 2 |
| summary | cloudOn | 9 / 12 | 75.0% | 80% 以上 | 未達（PCC 権限なし） | 813 | 11.2s | `error:other`: 3 |
| quiz | cloudOn | 7 / 12 | 58.3% | 80% 以上 | 未達（PCC 権限なし） | 880 | 21.3s | `insufficientQuestions`: 2, `error:other`: 3 |
| diagram | cloudOn | 0 / 12 | 0.0% | 66.7% 以上 | 未達（PCC 権限なし） | 0 | 0.2s | `error:other`: 12 |

### 失敗原因と方針決定

1. **クラウド経路 18/18 失敗の一次原因**：`PrivateCloudComputeLanguageModel` は `.availability == .available` と `contextSize`（32,768）を返すものの、推論の `CreateSessionRequest` 時に `modelmanagerd` が `Operation not permitted`（`ModelManagerServices.ModelManagerError error 1046`）を返す。Private Cloud Compute には Apple 申請制の管理権限 `com.apple.developer.private-cloud-compute`（有料 Apple Developer Program 加入・Small Business Program・プロビジョニング署名）が必要であり、費用 0 の Phase 1 配布物では実行できない。
2. **`quiz/cloudOff` 短文 2 本の失敗**：`ja-short-01`（456 字）と `ja-short-02`（392 字）は、端末内モデルが本文根拠のある別々の問題を最低出題数（3 問）まで作れず、仕様どおり `insufficientQuestions` で拒否した（合格ライン 80% は `10/12 = 83.3%` で達成）。
3. **2026-12-16 所有者判断**：Phase 1 は費用 0 を維持する。権限のない配布版では `LiveAFMBackend` が起動時・判定時に `com.apple.developer.private-cloud-compute` の有無を確認し、クラウドモデルを最初から未対応（`.missingEntitlement`）として同意ダイアログも出さず、長文の要約・クイズは端末内分割へ自動で逃がし、図解は理由を示して Claude Code / Codex を案内する。クラウド経路の実機検証は Phase 2 へ送る。

## 対象 12 文と端末内経路（`cloudOff`）の結果・抜粋

所有者による内容の妥当性の抜き取り確認用として、各文の端末内経路の結果と出力冒頭を示す。

| ID | 言語・長さ | 題名（元文字数） | 要約（回数・秒・結果） | 要約冒頭抜粋 | クイズ（回数・秒・結果） | クイズ第 1 問抜粋 |
| --- | --- | --- | --- | --- | --- | --- |
| `ja-short-01` | ja / short | 家庭用蓄電池のしくみと選び方（456） | 1 回・10.4s・pass（439 字） | 家庭用蓄電池は昼間に太陽光パネルで生成した電力を蓄え、夜に利用するための装置であり、多くの機種で電気料金が安い深夜帯に充電し、料金が高くなる夕方に放電するように | 1 回・7.8s・fail（`insufficientQuestions`） | — |
| `ja-short-02` | ja / short | 潮の満ち引きが起きる理由（392） | 1 回・7.2s・pass（320 字） | 海の水が一日に二回満ちたり引いたりするのは、月の引力と地球の自転による影響のためであり、太陽の引力も影響を与えます。月に面した側の海水は月の引力で盛り上がり、地 | 1 回・8.0s・fail（`insufficientQuestions`） | — |
| `ja-short-03` | ja / short | 定例会議を十五分にしたチーム（420） | 1 回・6.9s・pass（325 字） | 開発チームは、毎週の定例会議を一時間から十五分に短縮し、事前に進捗を共有ドキュメントに記載し、会議では書かれていないことのみを話し、議論が必要な話題は別の日に希 | 1 回・11.9s・pass（615 字） | 新しい会議方式で、会議に使う時間は週にいくらか減ったか。 |
| `ja-medium-01` | ja / medium | 端末内モデルとクラウドモデルの使い分け（1,819） | 1 回・24.6s・pass（1,187 字） | 文章が端末内で処理される「端末内モデル」と、通信で遠隔で処理される「クラウドモデル」があり、適切に使い分けることが使い心地と安心感を左右します。端末内モデルの利 | 1 回・20.2s・pass（982 字） | 「コンテキストウィンドウ」とは何か。 |
| `ja-medium-02` | ja / medium | 和紙の歴史と作り方（1,590） | 1 回・27.1s・pass（1,216 字） | 和紙は楮、三椏、雁皮といった植物の繊維を水中で絡ませて作られ、洋紙とは異なり長い繊維を傷めずに使うため、薄くても破れにくく、数百年経っても色あせにくい性質がある | 1 回・23.4s・pass（1,090 字） | 和紙は、楮、三椏、雁皮といった植物の繊維をどのようにして作るか教えてください。 |
| `ja-medium-03` | ja / medium | 地方の商店街を立て直した小さな実験（1,649） | 1 回・27.6s・pass（1,426 字） | 二十年前の百二十の店から、現在では営業中の店が六十ほどに減り、郊外の大型店やインターネット通販に客が奪われ、店主の高齢化が進んでいる。この悪循環により、シャッタ | 1 回・20.2s・pass（959 字） | 再生のための新しい方針で、組合が建物の所有者と相談する理由は何ですか。 |
| `ja-long-01` | ja / long | ソフトウェアの不具合はなぜ生まれ、どう減らせるか（5,221） | 4 回・63.0s・pass（1,053 字） | ソフトウェアの不具合は、開発の各段階で発生する傾向があり、特に開発開始段階での依頼と理解の不一致が後工程での発見割合を高めます。解決策として、具体的な使い方の確 | 3 回・47.9s・pass（1,731 字） | 開発の流れで、不具合が見つかる段階として「要求の曖昧さ」が挙げられるのはどの段階か。 |
| `ja-long-02` | ja / long | 氷床コアが語る過去の気候（5,089） | 4 回・94.6s・pass（2,121 字） | 南極やグリーンランドの氷の中には、数十万年前の空気を含む小さな泡が閉じ込められており、これによって気温の変動と大気の成分、特に二酸化炭素とメタンの濃度を推定でき | 3 回・41.9s・pass（1,489 字） | 氷の中の泡を分析することで、どのような成分の濃度を知ることができるか。 |
| `ja-long-03` | ja / long | 在宅勤務を定着させた設計会社の工夫（5,135） | 4 回・119.4s・pass（2,929 字） | 在宅勤務への移行に伴い、この中堅の設計会社では、約二百四十人の従業員が建築や設備の図面を作成する業務で、複数の対策を実施しました。まず、図面を扱う専用の高性能な | 3 回・45.0s・pass（1,683 字） | 在宅勤務が始まった当初、会社が直面した主な問題は何でしたか。 |
| `en-short-01` | en / short | Beekeeping on city rooftops（494） | 1 回・3.3s・pass（500 字） | Urban beekeeping has expanded rapidly recently, with one rooftop hive capable of | 1 回・7.7s・pass（882 字） | How often does a beekeeper inspect a hive? |
| `en-medium-01` | en / medium | How lighthouses guided ships（1,967） | 1 回・9.3s・pass（1,322 字） | Lighthouses served as the primary safety technology on the coast, with tall towe | 1 回・10.4s・pass（939 字） | What was the Fresnel lens made of? |
| `en-long-01` | en / long | How the shipping container reshaped world trade（5,670） | 1 回・25.9s・pass（3,415 字） | Throughout history, transporting goods by sea was slow, costly, and unreliable, | 1 回・36.0s・pass（3,813 字） | What was the primary reason goods were made and consumed close to home in earlie |
