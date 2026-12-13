import Testing
import AppKit
@testable import autoOCR

@MainActor
struct ControlPanelTests {
    @Test func statusAnchorAndFallbackUseSameFootprint() {
        let visible = CGRect(x: 0, y: 40, width: 1440, height: 820)
        let anchor = CGRect(x: 710, y: 860, width: 20, height: 32)
        let menu = ControlPanelController.frame(in: visible, anchor: anchor)
        let fallback = ControlPanelController.frame(in: visible, anchor: nil)
        #expect(menu.size == fallback.size)
        #expect(menu.midX == anchor.midX)
        #expect(menu.maxY < anchor.minY)
        #expect(visible.contains(fallback))
    }

    @Test func menuStaysOnSecondaryDisplayAtEitherEdge() {
        let visible = CGRect(x: -1280, y: -260, width: 1280, height: 680)
        for x in [visible.minX, visible.maxX - 22] {
            let button = CGRect(x: x, y: visible.maxY, width: 22, height: 32)
            #expect(visible.contains(ControlPanelController.frame(in: visible, anchor: button)))
        }
    }

    @Test func smallVisibleAreaDoesNotPushPanelOffscreen() {
        let small = CGRect(x: 0, y: 50, width: 340, height: 356)
        #expect(ControlPanelController.frame(in: small, anchor: nil) == small)
    }
}
