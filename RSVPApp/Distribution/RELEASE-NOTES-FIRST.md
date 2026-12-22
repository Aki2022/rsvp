## RSVP Clipboard 初回公開ベータ版

Apple シリコン搭載の Mac と macOS 26.4 以降が必要です。個人の私的・非営利利用に限ります。業務利用・組織利用・転売・再配布は禁止です（`LICENSE`、配布版の `RSVP-LICENSE.txt`）。

- BudouX で文章を語句に分け、同じ位置に順番に表示します（RSVP）。Mac の音声で表示に合わせて読み上げることもできます（既定オフ）。
- 初期設定後は、Finder や Raycast からアプリを開くと、起動済みでも既定でクリップボードを端末内で読みます。設定 → 起動でオフにできます。開くだけで AI に本文を送ることはありません。
- `.md` ファイルや `obsidian://` リンクからノートを読み込めます。`rsvp-clipboard://read` でクリップボードの文章を開けます。
- 読書履歴には数値だけを保存します。任意の利用統計（既定オフ）は直近90日分を端末内で集計し、外部に送信しません。
- AI は既定で端末内の Apple Foundation Models を使います。Claude Code または Codex CLI を選ぶと、AI 機能の使用時に本文が外部に送られます。
- Sparkle による自動更新に対応しています。

この版は自己署名で、Apple の公証を受けていません。zip の SHA-256 を GitHub Releases の値と照合し、一致しない場合は開かないでください。初回起動が制限された場合は、`INSTALL.txt` を確認し、システム設定 › プライバシーとセキュリティ ›「このまま開く」を選びます。

[不具合報告・連絡先](https://github.com/Aki2022/rsvp/issues)には、クリップボードの本文を含めず、バージョンと症状をお知らせください。

## RSVP Clipboard — First public beta

Requires an Apple silicon Mac running macOS 26.4 or later. For private, noncommercial use by individuals only. Business and organizational use, resale and redistribution are prohibited. See `LICENSE` or the bundled `RSVP-LICENSE.txt`.

- Read one phrase at a time in the same spot (RSVP), with phrase boundaries from BudouX. Optional synchronized speech uses your Mac’s voice and is off by default.
- After setup, opening or reopening the app from Finder or Raycast reads the clipboard locally by default. Turn this off in Settings → Launch. Opening the app never sends text to AI.
- Load notes from `.md` files or `obsidian://` links. Open clipboard text with `rsvp-clipboard://read`.
- Reading history stores numbers only. Optional usage statistics cover the last 90 days, stay on your Mac and are off by default.
- AI uses Apple Foundation Models on your Mac by default. If you select Claude Code or Codex CLI, using AI features sends text off your Mac.
- Sparkle provides automatic updates.

This build is self-signed and Apple has not notarized it. Compare the zip’s SHA-256 with the value on GitHub Releases. Stop if they differ. If macOS blocks the first launch, follow `INSTALL.txt` and select System Settings › Privacy & Security › Open Anyway.

[Issues and contact](https://github.com/Aki2022/rsvp/issues) — Include the app version and what went wrong. Omit clipboard text.
