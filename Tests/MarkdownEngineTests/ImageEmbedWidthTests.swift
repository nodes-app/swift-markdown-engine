//
//  ImageEmbedWidthTests.swift
//  MarkdownEngineTests
//
//  Created by Luca Chen on 03.12.26.
//
//  An image embed's size stays in the text: `![[Photo|uuid|300]]` displays as
//  `![[Photo|300]]`, only the id hidden. With the size hidden too, a typed `|300`
//  was erased by the name sync when the caret left, or stored behind the id
//  (`Photo|300|uuid`), where the id was no longer found.
//

import AppKit
import SwiftUI
import Testing
@testable import MarkdownEngine

@Suite("Image embed width in the text")
struct ImageEmbedWidthTests {

    @Test func theSizeShowsAndTheIDHides() throws {
        let state = WikiLinkService.makeDisplayState(from: "a ![[Photo|uuid1|300]] b")
        #expect(state.display == "a ![[Photo|300]] b")
        let link = try #require(state.metadata.values.first)
        #expect(link.id == "uuid1")
    }

    @Test func aSizeStoredBeforeTheIDStillFindsTheTarget() throws {
        var asked: [String] = []
        let state = WikiLinkService.makeDisplayState(from: "![[Photo|300|uuid1]]") { id in
            asked.append(id)
            return id == "uuid1" ? "Peak" : nil
        }
        #expect(asked == ["uuid1"])
        #expect(state.display == "![[Peak|300]]")
        #expect(state.metadata.values.first?.id == "uuid1")
    }

    @Test func anEmbedWithoutIDKeepsItsSize() {
        let state = WikiLinkService.makeDisplayState(from: "![[Photo|300]]")
        #expect(state.display == "![[Photo|300]]")
        #expect(state.metadata.values.first?.id == nil)
        let back = WikiLinkService.makeStorageState(from: state.display, existingMetadata: state.metadata, textStorage: nil)
        #expect(back.storage == "![[Photo|300]]")
    }

    @Test func storageWritesTheIDRightAfterTheName() {
        let display = "x ![[Photo|250]] y"
        let storage = NSTextStorage(string: display)
        let name = (display as NSString).range(of: "Photo|250")
        storage.addAttribute(.wikiLinkID, value: "uuid1", range: name)
        let state = WikiLinkService.makeStorageState(from: display, existingMetadata: [:], textStorage: storage)
        #expect(state.storage == "x ![[Photo|uuid1|250]] y")
    }

    @Test func roundTripKeepsEverything() {
        for text in ["![[Photo|uuid1|300]]", "![[Photo|uuid1]]", "[[Note|abc]] and ![[Photo|uuid1|300]]"] {
            let display = WikiLinkService.makeDisplayState(from: text)
            let back = WikiLinkService.makeStorageState(from: display.display, existingMetadata: display.metadata, textStorage: nil)
            #expect(back.storage == text)
        }
    }

    @Test func settingTheWidth() {
        #expect(WikiLinkService.imageEmbedContent("Photo", settingWidth: 300) == "Photo|300")
        #expect(WikiLinkService.imageEmbedContent("Photo|300", settingWidth: 420) == "Photo|420")
        #expect(WikiLinkService.imageEmbedContent("Photo|300", settingWidth: nil) == "Photo")
        #expect(WikiLinkService.imageEmbedContent("Photo", settingWidth: nil) == "Photo")
    }
}

@MainActor
@Suite("Image embed width in a live editor")
struct ImageEmbedWidthEditorTests {

    private struct Resolver: WikiLinkResolver {
        func resolve(displayName: String, range: NSRange) -> WikiLinkResolution? { nil }
        func name(forID id: String) -> String? { id == "uuid1" ? "Photo" : nil }
    }

    private struct Images: EmbeddedImageProvider {
        func image(for reference: EmbeddedImageRequest) -> NSImage? {
            NSImage(size: NSSize(width: 1200, height: 800), flipped: false) { _ in true }
        }
        func fingerprint() -> AnyHashable { "ImageEmbedWidthEditorTests" }
    }

    private func editor(handle: ImageResizeHandleStyle? = nil) -> (NativeTextViewCoordinator, NativeTextView) {
        _ = NSApplication.shared   // the selection path reads NSApp.currentEvent
        let coordinator = NativeTextViewCoordinator(
            text: .constant(""), fontName: "SF Pro Text", fontSize: 14,
            isWikiLinkActive: .constant(false), onLinkClick: nil, onInlineSelectionChange: nil
        )
        var config = MarkdownEditorConfiguration.default
        config.services = MarkdownEditorServices(wikiLinks: Resolver(), images: Images())
        config.imageEmbed.resizeHandle = handle
        coordinator.configuration = config
        let textView = NativeTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        textView.isEditable = true
        textView.configuration = config
        textView.delegate = coordinator
        coordinator.textView = textView
        return (coordinator, textView)
    }

    /// The reported case: `|300` typed into an embed, then the caret leaves it.
    @Test func aTypedSizeIsNotErasedOnLeave() throws {
        let (coordinator, textView) = editor()
        coordinator.rebuildTextStorageAndStyle(textView, from: "Intro\n\n![[Photo|uuid1]]\n\nEnd\n")
        #expect(textView.string.contains("![[Photo]]"))

        let nameEnd = NSMaxRange((textView.string as NSString).range(of: "![[Photo"))
        textView.setSelectedRange(NSRange(location: nameEnd, length: 0))
        textView.insertText("|300", replacementRange: textView.selectedRange())
        textView.setSelectedRange(NSRange(location: 0, length: 0))   // the caret leaves

        #expect(textView.string.contains("![[Photo|300]]"))
        #expect(coordinator.lastComputedStorage.contains("![[Photo|uuid1|300]]"))
    }

    /// What the handle's drag writes: the size in the text, the id kept.
    @Test func settingTheWidthWritesTheText() throws {
        let (coordinator, textView) = editor()
        textView.allowsUndo = true
        coordinator.rebuildTextStorageAndStyle(textView, from: "Intro\n\n![[Photo|uuid1|300]]\n")
        let start = (textView.string as NSString).range(of: "![[").location

        textView.setImageEmbedWidth(420, embedStart: start)
        #expect(textView.string.contains("![[Photo|420]]"))
        #expect(coordinator.lastComputedStorage.contains("![[Photo|uuid1|420]]"))

        textView.setImageEmbedWidth(nil, embedStart: start)
        #expect(textView.string.contains("![[Photo]]"))
        #expect(coordinator.lastComputedStorage.contains("![[Photo|uuid1]]"))
    }

    /// The handle is the embedder's to ask for, and only an open image wears it.
    @Test func theHandleIsOptInAndOnlyOnTheOpenImage() throws {
        let style = ImageResizeHandleStyle(color: .systemRed)
        for handle in [nil, style] {
            let (coordinator, textView) = editor(handle: handle)
            coordinator.rebuildTextStorageAndStyle(textView, from: "Intro\n\n![[Photo|uuid1|300]]\n\nEnd\n")
            let embed = (textView.string as NSString).range(of: "![[")
            func wearsHandle() -> Bool {
                textView.textStorage?.attribute(.imageResizeHandle, at: embed.location, effectiveRange: nil) != nil
            }
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            #expect(!wearsHandle())
            textView.setSelectedRange(NSRange(location: embed.location + 4, length: 0))   // in the name
            #expect(wearsHandle() == (handle != nil))
        }
    }

    /// The text view clips at the column, so the widest image leaves room for the
    /// grip: otherwise it was pushed off the corner of a full-width image.
    @Test func aFullWidthImageLeavesRoomForItsGrip() throws {
        let style = ImageResizeHandleStyle(color: .systemRed)
        var widths: [CGFloat] = []
        for handle in [nil, style] {
            let (coordinator, textView) = editor(handle: handle)
            coordinator.rebuildTextStorageAndStyle(textView, from: "Intro\n\n![[Photo|uuid1]]\n\nEnd\n")
            let storage = try #require(textView.textStorage)
            var width: CGFloat?
            storage.enumerateAttribute(.latexBounds, in: NSRange(location: 0, length: storage.length)) { value, _, stop in
                if let rect = (value as? NSValue)?.rectValue { width = rect.width; stop.pointee = true }
            }
            widths.append(try #require(width))
        }
        #expect(widths[1] == widths[0] - (style.diameter / 2 + style.lineWidth))
    }
}
