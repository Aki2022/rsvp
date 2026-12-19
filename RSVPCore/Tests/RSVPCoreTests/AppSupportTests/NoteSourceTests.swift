import Foundation
import Testing
@testable import RSVPCore

// All paths and vaults below are synthetic. Never use a real user path or account name here.

@Suite("ClipboardFileReference: which clipboard text points at a file")
struct ClipboardFileReferenceTests {
    private static let home = URL(fileURLWithPath: "/tmp/home-example", isDirectory: true)

    private static func parse(_ text: String) -> ClipboardFileReference? {
        ClipboardFileReference.parse(text, homeDirectory: home)
    }

    @Test func absolutePathWithExtensionIsAFile() {
        #expect(Self.parse("/Volumes/Notes/My Vault/record/note.md")
            == .file(URL(fileURLWithPath: "/Volumes/Notes/My Vault/record/note.md")))
        #expect(Self.parse("  /tmp/a.TXT\n") == .file(URL(fileURLWithPath: "/tmp/a.TXT")))
    }

    @Test func tildeExpandsToTheGivenHome() {
        #expect(Self.parse("~/Documents/日記.md") == .file(URL(fileURLWithPath: "/tmp/home-example/Documents/日記.md")))
    }

    @Test func quotedAndShellEscapedPathsAreUnwrapped() {
        #expect(Self.parse("\"/tmp/My Notes/a.md\"") == .file(URL(fileURLWithPath: "/tmp/My Notes/a.md")))
        #expect(Self.parse("'/tmp/a.md'") == .file(URL(fileURLWithPath: "/tmp/a.md")))
        #expect(Self.parse(#"/tmp/My\ Notes/a.md"#) == .file(URL(fileURLWithPath: "/tmp/My Notes/a.md")))
    }

    @Test func fileURLIsAFile() {
        #expect(Self.parse("file:///tmp/My%20Notes/a.md") == .file(URL(fileURLWithPath: "/tmp/My Notes/a.md")))
    }

    @Test func ordinaryTextIsNotAFile() {
        #expect(Self.parse("今日は /tmp/a.md を読んだ") == nil)
        #expect(Self.parse("/tmp/a.md\n/tmp/b.md") == nil)
        #expect(Self.parse("/api/v1") == nil, "a path without an extension stays text")
        #expect(Self.parse("relative/a.md") == nil)
        #expect(Self.parse("https://example.com/a.md") == nil)
        #expect(Self.parse("") == nil)
    }

    @Test func obsidianOpenWithVaultAndFile() {
        #expect(Self.parse("obsidian://open?vault=My%20Vault&file=record%2F2026%20note")
            == .obsidian(ObsidianLink(vault: "My Vault", file: "record/2026 note", path: nil)))
    }

    @Test func obsidianOpenWithAbsolutePath() {
        #expect(Self.parse("obsidian://open?path=%2Ftmp%2Fvault%2Fa.md")
            == .obsidian(ObsidianLink(vault: nil, file: nil, path: "/tmp/vault/a.md")))
    }

    @Test func obsidianVaultShorthand() {
        #expect(Self.parse("obsidian://vault/My%20Vault/record/a")
            == .obsidian(ObsidianLink(vault: "My Vault", file: "record/a", path: nil)))
    }

    @Test func otherObsidianActionsAreNotFiles() {
        #expect(Self.parse("obsidian://search?vault=V&query=x") == nil)
        #expect(Self.parse("obsidian://open?vault=V") == .obsidian(ObsidianLink(vault: "V", file: nil, path: nil)))
    }
}

@Suite("ObsidianVaultResolver: obsidian.json lookup and the vault boundary")
struct ObsidianVaultResolverTests {
    private static let config = Data(#"""
    {"vaults":{"a1b2c3d4e5f60718":{"path":"/Volumes/Notes/My Vault","ts":1,"open":true},
               "ffff000011112222":{"path":"/tmp/Other","ts":2}}}
    """#.utf8)

    private static func resolve(_ link: ObsidianLink, config: Data? = config) -> Result<URL, NoteLoadFailure> {
        ObsidianVaultResolver.resolve(link, vaultConfig: config)
    }

    @Test func vaultByNameAppendsMarkdownExtension() {
        #expect(Self.resolve(ObsidianLink(vault: "My Vault", file: "record/note", path: nil))
            == .success(URL(fileURLWithPath: "/Volumes/Notes/My Vault/record/note.md")))
    }

    @Test func vaultByIDAndExplicitExtension() {
        #expect(Self.resolve(ObsidianLink(vault: "ffff000011112222", file: "a.txt", path: nil))
            == .success(URL(fileURLWithPath: "/tmp/Other/a.txt")))
        #expect(Self.resolve(ObsidianLink(vault: "Other", file: "v1.2 plan", path: nil))
            == .success(URL(fileURLWithPath: "/tmp/Other/v1.2 plan.md")))
    }

    @Test func absolutePathMustBeInsideAKnownVault() {
        #expect(Self.resolve(ObsidianLink(vault: nil, file: nil, path: "/tmp/Other/x.md"))
            == .success(URL(fileURLWithPath: "/tmp/Other/x.md")))
        #expect(Self.resolve(ObsidianLink(vault: nil, file: nil, path: "/tmp/OtherSecrets/x.md")) == .failure(.outsideVault))
    }

    @Test func traversalOutOfTheVaultIsRefused() {
        #expect(Self.resolve(ObsidianLink(vault: "Other", file: "../../etc/hosts.txt", path: nil)) == .failure(.outsideVault))
    }

    @Test func failuresAreDistinguished() {
        #expect(Self.resolve(ObsidianLink(vault: "Nope", file: "a", path: nil)) == .failure(.vaultNotFound))
        #expect(Self.resolve(ObsidianLink(vault: "Other", file: nil, path: nil)) == .failure(.missingTarget))
        #expect(Self.resolve(ObsidianLink(vault: "Other", file: "a", path: nil), config: nil) == .failure(.vaultConfigUnreadable))
        #expect(Self.resolve(ObsidianLink(vault: "Other", file: "a", path: nil), config: Data("{".utf8)) == .failure(.vaultConfigUnreadable))
    }
}

@Suite("NoteTextCleaner: front matter, Markdown and Obsidian syntax")
struct NoteTextCleanerTests {
    @Test func frontMatterIsRemovedFromBothKinds() {
        let source = "---\ntitle: 読書メモ\ntags: [a, b]\n---\n本文です。\n"
        #expect(NoteTextCleaner.readableText(source, kind: .plainText) == "本文です。")
        #expect(NoteTextCleaner.readableText(source, kind: .markdown) == "本文です。")
        #expect(NoteTextCleaner.readableText("\u{FEFF}---\na: 1\n...\nBody", kind: .plainText) == "Body")
    }

    @Test func unclosedOrLateFrontMatterIsKept() {
        #expect(NoteTextCleaner.readableText("---\nnot closed\nBody", kind: .plainText) == "---\nnot closed\nBody")
        #expect(NoteTextCleaner.readableText("Intro\n---\na: 1\n---\n", kind: .plainText) == "Intro\n---\na: 1\n---")
    }

    @Test func plainTextKeepsMarkdownLookingCharacters() {
        #expect(NoteTextCleaner.readableText("# not a heading [[x]] #tag", kind: .plainText) == "# not a heading [[x]] #tag")
    }

    @Test func wikiLinksBecomeTheirVisibleText() {
        let cleaned = NoteTextCleaner.readableText("[[基礎ノート|基礎]]と[[応用]]と[[本#節]]", kind: .markdown)
        #expect(cleaned == "基礎と応用と本 節")
    }

    @Test func embedsCommentsAndFootnotesAreRemoved() {
        let source = "前![[図.png]]後 %%メモ\n複数行%% 続き<!-- 隠し -->。注[^1]\n\n[^1]: 注の本文"
        #expect(NoteTextCleaner.readableText(source, kind: .markdown) == "前後 続き。注\n\n注の本文")
    }

    @Test func tagsKeepTheWordButHeadingsAndNumbersAreNotTags() {
        let source = "## 見出し\n#読書 と #project/rsvp と #1 と a#b"
        #expect(NoteTextCleaner.readableText(source, kind: .markdown) == "見出し\n読書 と project/rsvp と #1 と a#b")
    }

    @Test func markdownStructureIsFlattened() {
        let source = """
        > [!note] 要点
        > 引用の文
        - [ ] 未完了
        - [x] 完了
        **強調**と==ハイライト==と[リンク](https://example.com)と![画像](a.png)

        ---
        | 列 | 値 |
        | --- | --- |
        | A | 1 |
        """
        let expected = "要点\n引用の文\n未完了\n完了\n強調とハイライトとリンクと\n\n列 値\nA 1"
        #expect(NoteTextCleaner.readableText(source, kind: .markdown) == expected)
    }

    @Test func manyBlankLinesCollapse() {
        #expect(NoteTextCleaner.readableText("a\n\n\n\n\nb", kind: .markdown) == "a\n\nb")
    }

    @Test func underscoresInsideWordsAndCodeAreKept() {
        let source = "根拠は 20261219_sample-note#3 と 20261219_sample-note#4、snake_case_name も残す"
        #expect(NoteTextCleaner.readableText(source, kind: .markdown) == source)
    }

    @Test func underscoreAndBacktickMarkupIsStillRemoved() {
        let source = "_斜体_ と __太字__ と `code_span` と *星* と ```swift"
        #expect(NoteTextCleaner.readableText(source, kind: .markdown) == "斜体 と 太字 と code_span と 星 と")
    }
}

@Suite("NoteFileLoader: reading a note file from disk")
struct NoteFileLoaderTests {
    private static func withDirectory(_ body: (URL) throws -> Void) throws {
        let directory = try AppSupportFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }

    @Test func readsAndCleansMarkdown() throws {
        try Self.withDirectory { directory in
            let file = directory.appendingPathComponent("note.md")
            try Data("---\ntags: x\n---\n# 題\n[[a|本文]]を読む。".utf8).write(to: file)
            #expect(NoteFileLoader().load(file) == .success("題\n本文を読む。"))
        }
    }

    @Test func failuresAreDistinguished() throws {
        try Self.withDirectory { directory in
            #expect(NoteFileLoader().load(directory.appendingPathComponent("missing.md")) == .failure(.notFound))

            let pdf = directory.appendingPathComponent("a.pdf")
            try Data("x".utf8).write(to: pdf)
            #expect(NoteFileLoader().load(pdf) == .failure(.unsupportedType))

            let folder = directory.appendingPathComponent("folder.md", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            #expect(NoteFileLoader().load(folder) == .failure(.unsupportedType))

            let big = directory.appendingPathComponent("big.txt")
            try Data(repeating: 0x61, count: 11).write(to: big)
            #expect(NoteFileLoader(maximumBytes: 10).load(big) == .failure(.tooLarge(maximumBytes: 10)))

            let binary = directory.appendingPathComponent("bin.txt")
            try Data([0xFF, 0xFE, 0x00, 0xD8]).write(to: binary)
            #expect(NoteFileLoader().load(binary) == .failure(.notUTF8))

            let onlyFrontMatter = directory.appendingPathComponent("empty.md")
            try Data("---\na: 1\n---\n![[x.png]] https://example.com".utf8).write(to: onlyFrontMatter)
            #expect(NoteFileLoader().load(onlyFrontMatter) == .failure(.nothingReadable))
        }
    }

    @Test func unreadableFileIsAPermissionFailure() throws {
        try Self.withDirectory { directory in
            let file = directory.appendingPathComponent("locked.md")
            try Data("x".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
            #expect(NoteFileLoader().load(file) == .failure(.permissionDenied))
        }
    }

    @Test func referenceLoaderResolvesObsidianLinks() throws {
        try Self.withDirectory { directory in
            let vault = directory.appendingPathComponent("Vault", isDirectory: true)
            try FileManager.default.createDirectory(at: vault.appendingPathComponent("record"), withIntermediateDirectories: true)
            try Data("ノートの本文".utf8).write(to: vault.appendingPathComponent("record/a.md"))
            let config = directory.appendingPathComponent("obsidian.json")
            let json = #"{"vaults":{"0123456789abcdef":{"path":"\#(vault.path)"}}}"#
            try Data(json.utf8).write(to: config)

            let loader = NoteReferenceLoader(obsidianConfigURL: config)
            #expect(loader.load(.obsidian(ObsidianLink(vault: "Vault", file: "record/a", path: nil))) == .success("ノートの本文"))
            #expect(loader.load(.obsidian(ObsidianLink(vault: "Vault", file: "record/none", path: nil))) == .failure(.notFound))
            #expect(loader.load(.file(vault.appendingPathComponent("record/a.md"))) == .success("ノートの本文"))
            #expect(NoteReferenceLoader(obsidianConfigURL: directory.appendingPathComponent("none.json"))
                .load(.obsidian(ObsidianLink(vault: "Vault", file: "a", path: nil))) == .failure(.vaultConfigUnreadable))
        }
    }
}
