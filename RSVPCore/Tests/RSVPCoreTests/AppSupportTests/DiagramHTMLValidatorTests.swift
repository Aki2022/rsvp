import Foundation
import Testing
@testable import RSVPCore

@Suite("DiagramHTMLValidator: structure, forbidden content, size, CSP")
struct DiagramHTMLValidatorTests {
    private static func document(body: String = "<p>要点</p>", head: String = "<head><title>図解</title></head>") -> String {
        """
        <!DOCTYPE html>
        <html lang="ja">
        \(head)
        <body>\(body)</body>
        </html>
        """
    }

    @Test func injectsContentSecurityPolicyRightAfterHead() throws {
        let output = try DiagramHTMLValidator.prepare(Self.document())

        let policy = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; img-src data:; style-src 'unsafe-inline'; font-src data:; script-src 'none'; connect-src 'none'; media-src 'none'; object-src 'none'; frame-src 'none'; base-uri 'none'; form-action 'none'\"><meta charset=\"utf-8\">"
        #expect(output.contains(policy))
        #expect(output.contains("<head><meta http-equiv=\"Content-Security-Policy\""))
        #expect(output.contains("<title>図解</title>"))
    }

    @Test func stripsMarkdownCodeFence() throws {
        let fenced = "```html\n" + Self.document() + "\n```"

        let output = try DiagramHTMLValidator.prepare(fenced)

        #expect(output.hasPrefix("<!DOCTYPE html>"))
        #expect(!output.contains("```"))
        #expect(output.contains("Content-Security-Policy"))
    }

    @Test func blankOutputIsEmpty() {
        #expect(throws: DiagramHTMLError.empty) {
            try DiagramHTMLValidator.prepare("  \n  ")
        }
    }

    @Test(arguments: [
        "<!DOCTYPE html><html><body>x</body></html>",
        "<!DOCTYPE html><html><head></head></html>",
        "<html><head></head><body></body></html>",
        "<!DOCTYPE html><html><head></head><body>x</body>",
    ])
    func missingDocumentPartsAreInvalid(source: String) {
        #expect(throws: DiagramHTMLError.invalidDocument) {
            try DiagramHTMLValidator.prepare(source)
        }
    }

    @Test(arguments: [
        "<script>alert(1)</script>",
        "<SCRIPT src=x></SCRIPT>",
        "<iframe src=\"about:blank\"></iframe>",
        "<object data=\"x\"></object>",
        "<embed src=\"x\">",
        "<form action=\"x\"></form>",
        "<a>link</a>",
        "<a title=\"t\">link</a>",
        "<link href=\"style.css\">",
        "<img src=\"x\" onerror=\"javascript:alert(1)\">",
        "<meta http-equiv=\"refresh\" content=\"0;url=https://example.com\">",
        "<META HTTP-EQUIV='Refresh' content='0'>",
    ])
    func rejectsActiveOrNavigableContent(fragment: String) {
        let source = Self.document(body: fragment)

        #expect(throws: DiagramHTMLError.activeContent) {
            try DiagramHTMLValidator.prepare(source)
        }
    }

    @Test func allowsElementsThatOnlyLookLikeForbiddenOnes() throws {
        let source = Self.document(body: "<abbr>略語</abbr><article>記事</article><span>ok</span>")

        let output = try DiagramHTMLValidator.prepare(source)

        #expect(output.contains("<abbr>略語</abbr>"))
    }

    @Test func documentAtLimitBeforeInjectionIsTooLargeAfterInjection() throws {
        let overhead = Self.document(body: "").utf8.count
        let filler = String(repeating: "x", count: DiagramHTMLValidator.maximumByteCount - overhead)
        let source = Self.document(body: filler)
        #expect(source.utf8.count == DiagramHTMLValidator.maximumByteCount)

        #expect(throws: DiagramHTMLError.tooLarge) {
            try DiagramHTMLValidator.prepare(source)
        }
    }

    @Test func documentOverLimitIsTooLargeBeforeValidation() {
        let source = String(repeating: "x", count: DiagramHTMLValidator.maximumByteCount + 1)

        #expect(throws: DiagramHTMLError.tooLarge) {
            try DiagramHTMLValidator.prepare(source)
        }
    }

    @Test func documentWellUnderLimitIsAccepted() throws {
        let overhead = Self.document(body: "").utf8.count
        let filler = String(repeating: "x", count: DiagramHTMLValidator.maximumByteCount - overhead - 10_000)

        let output = try DiagramHTMLValidator.prepare(Self.document(body: filler))

        #expect(output.utf8.count <= DiagramHTMLValidator.maximumByteCount)
    }

    @Test func maximumByteCountIsOneAndAHalfMegabyte() {
        #expect(DiagramHTMLValidator.maximumByteCount == 1_500_000)
    }
}
