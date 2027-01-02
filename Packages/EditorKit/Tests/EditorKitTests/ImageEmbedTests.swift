import AppKit
import MarkdownKit
import Testing
@testable import EditorKit

struct ImageEmbedTests {
    private func embeds(_ text: String) -> [String] {
        MarkdownParser.parse(text).compactMap { token in
            MarkdownStyler.imageEmbed(token, in: text as NSString).map { "\($0.target)@\($0.width.map { Int($0) } ?? 0)" }
        }
    }

    @Test func readsImageEmbedsAndTheirWidths() {
        #expect(embeds("![[a.png]] ![[b.JPG|300]] ![[Note]] ![[c.png|alt]]") == ["a.png@0", "b.JPG@300", "c.png@0"])
        #expect(embeds("![x|200](Attachments/d.png) ![](https://e.com/f.gif)") == ["Attachments/d.png@200", "https://e.com/f.gif@0"])
        #expect(embeds("[[a.png]] and [link](g.png)") == [])
    }

    /// Where an image ends and the text after it starts, and how tall the cursor's line is.
    @MainActor private func gap(under embed: String, imageHeight: Int = 200) throws -> (gap: CGFloat, line: CGFloat, views: Int) {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let picture = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 300, pixelsHigh: imageHeight, bitsPerSample: 8, samplesPerPixel: 4,
                                                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try #require(picture.representation(using: .png, properties: [:])).write(to: url)
        let text = "Before\n\n\(embed)\n\nAfter\n"
        let editor = EditorTestSupport.makeEditor("")
        editor.imageURL = { _ in url }
        editor.load(text)
        let manager = try #require(editor.layoutManager)
        manager.ensureLayout(for: try #require(editor.textContainer))
        editor.syncImageViews()
        func line(_ part: String) -> NSRect {
            manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: (text as NSString).range(of: part).location), effectiveRange: nil)
        }
        let used = manager.lineFragmentUsedRect(forGlyphAt: manager.glyphIndexForCharacter(at: (text as NSString).range(of: embed).location), effectiveRange: nil)
        let image = try #require(editor.imageViews.first)
        return (line("After").minY + editor.textContainerOrigin.y - image.frame.maxY, used.height, editor.imageViews.count)
    }

    @MainActor @Test func leavesNoRoomForACaptionThatIsntThere() throws {
        let bare = try gap(under: "![](https://e.com/a.png)"), named = try gap(under: "![A bridge](https://e.com/a.png)")
        // One empty line (23), not two; a caption keeps its own.
        #expect(bare.gap < 26)
        #expect(named.gap > 40)
        #expect(bare.line > 12, "the cursor can be seen on it")
        #expect(try gap(under: "![[a.png]]").gap > 40)
        // Side by side, and smaller than a line.
        #expect(try gap(under: "![](https://e.com/a.png) ![](https://e.com/b.png)").gap < 26)
        #expect(try gap(under: "![](https://e.com/a.png)", imageHeight: 6).views == 1)
    }
}
