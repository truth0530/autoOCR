import AppKit
import Testing
@testable import autoOCR

@MainActor
struct SelectionWindowTests {
    private let saved = CGRect(x: 120, y: 180, width: 300, height: 90)

    private func press(_ code: UInt16, in window: SelectionWindow) throws {
        let chars = code == 53 ? "\u{1b}" : code == 76 ? "\u{3}" : "\r"
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code))
        window.sendEvent(event)
    }

    private func button(_ title: String, in window: SelectionWindow) throws -> NSButton {
        let buttons = window.contentView?.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }
        return try #require(buttons?.first { $0.title == title })
    }

    private func drag(_ start: CGPoint, _ end: CGPoint, in window: SelectionWindow) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type,
                location: type == .leftMouseDown ? start : end, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            window.sendEvent(event)
        }
    }

    @Test func unchangedRegionAcceptsBothEnterKeysExactlyOnce() throws {
        for code: UInt16 in [36, 76] {
            var results: [RegionSelectionResult?] = []
            let w = SelectionWindow(screen: NSScreen.main, existingRect: saved) { results.append($0) }
            try press(code, in: w)
            w.cancelSelection()
            #expect(results.count == 1)
            #expect(results.first??.rect.size == saved.size)
        }
    }

    @Test func adjustBeforeConfirmingWithButton() throws {
        var results: [RegionSelectionResult?] = []
        let w = SelectionWindow(screen: NSScreen.main, existingRect: nil) { results.append($0) }
        defer { w.cancelSelection() }
        let ok = try button("확인", in: w)
        #expect(!ok.isEnabled)
        try press(36, in: w)
        try drag(CGPoint(x: 30, y: 30), CGPoint(x: 31, y: 31), in: w)
        #expect(!ok.isEnabled)
        try drag(CGPoint(x: 120, y: 180), CGPoint(x: 420, y: 270), in: w)
        #expect(ok.isEnabled)
        try drag(CGPoint(x: 220, y: 220), CGPoint(x: 240, y: 230), in: w)
        try drag(CGPoint(x: 440, y: 220), CGPoint(x: 480, y: 220), in: w)
        try drag(CGPoint(x: 25, y: 30), CGPoint(x: 25, y: 30), in: w)
        #expect(results.isEmpty)
        let center = ok.convert(CGPoint(x: ok.bounds.midX, y: ok.bounds.midY), to: nil)
        #expect(w.contentView?.hitTest(center) === ok)
        ok.performClick(nil)
        #expect(results.count == 1)
        let result = try #require(results.first ?? nil)
        #expect(result.rect == CGRect(x: 140, y: (NSScreen.main?.frame.height ?? 0) - 280, width: 340, height: 90))
    }

    @Test func cancelButtonAndEscapeDiscardEdits() throws {
        for escape in [true, false] {
            var results: [RegionSelectionResult?] = []
            let w = SelectionWindow(screen: NSScreen.main, existingRect: saved) { results.append($0) }
            try drag(CGPoint(x: 100, y: 350), CGPoint(x: 250, y: 400), in: w)
            if escape { try press(53, in: w) }
            else { try button("취소", in: w).performClick(nil) }
            #expect(results.count == 1)
            #expect((results.first ?? nil) == nil)
        }
    }
}
