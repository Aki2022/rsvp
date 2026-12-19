# RSVP Clipboard

[English](README.md)

RSVP Clipboard は、クリップボードの文章を短い語句ずつ、大きく同じ位置に表示する macOS のメニューバーアプリです。目を動かさずに読めます。文章をコピーして `Control+Option+R` を押す（またはメニューバーの「クリップボードを読む」を選ぶ）と読み始めます。要約・理解度クイズ・図解は、必要なときだけ使う AI の機能です。

## できること

- 語句ごとの表示。読みながら速さを変えたり、前後に移動したりできます。日本語は BudouX で区切ります。
- 設定：速さ、文字の大きさ、テーマ、ショートカット、ログイン時の起動、言語（日本語・英語）、AI の接続先。
- 読書履歴：速さと正答率の推移、CSV への書き出し（数値だけを保存し、本文は保存しません）。
- 練習つきの 5 ステップのはじめての案内。
- AI：既定は端末内の Apple Foundation Models。自分のサブスクの Claude Code・Codex にも切り替えられます。

キー操作、本文の送信先、制限は[ガイド](docs/guides/GUIDE-rsvp-clipboard.md)を見てください。

## 動作環境

- macOS 26.4 以降、Apple シリコン
- ビルドには Xcode が要ります（`RSVPCore` のパッケージだけなら Command Line Tools でビルドできます）

## 限定ベータのインストール

zip を展開し、**RSVP Clipboard.app** を「アプリケーション」フォルダへ移して開きます。自己署名で Apple の公証を受けていないため、最初の 1 回だけ システム設定 › プライバシーとセキュリティ ›「このまま開く」で許可します。手順とアンインストールの方法は、zip の中の `INSTALL.txt` にあります。

## 開発

```sh
mise run verify          # RSVPCore のテスト。Xcode があればアプリのビルドとテストも
mise run ui-smoke -- ja  # 別のデータで Debug 版を自動操作（アクセシビリティの許可が必要）
mise run package-beta    # 署名した配布用 zip を dist/ に作る（先に mise run create-signing-cert）
```

## 構成

- `RSVPApp/` — SwiftUI のアプリ（Xcode プロジェクト、ソース、テスト、UI スモークテスト、インストールの案内）
- `RSVPCore/` — UI に依存しない Swift パッケージ（本文の整形、表示時間、分割、クイズ、履歴、プロンプト）
- `scripts/` — verify、署名証明書、ベータの梱包、AI の計測と隔離の確認
- `docs/` — 仕様、ADR、ワークストリーム、ガイド

## ライセンス

[MIT License](LICENSE) です。同梱の BudouX のモデルは Apache-2.0 です（`RSVPCore` 内の LICENSE と NOTICE を参照）。
