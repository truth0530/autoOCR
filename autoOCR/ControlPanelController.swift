import SwiftUI
import AppKit
import Combine

/// 메뉴 막대, Dock, 전역 단축키가 공유하는 유일한 패널.
@MainActor
final class ControlPanelController {
    static let shared = ControlPanelController()
    private var item: NSStatusItem?
    private var captureObserver: AnyCancellable?
    private var panel: ControlPanel?
    private weak var manager: OCRManager?

    func connect(_ manager: OCRManager) {
        self.manager = manager
        updateVisibility()
        // OCR 결과나 처리 중 상태가 바뀔 때마다 메뉴 아이콘을 다시 만들지 않는다.
        captureObserver = manager.$isCapturing.removeDuplicates().sink { [weak self] capturing in
            self?.updateIcon(capturing)
        }
    }

    func updateVisibility() {
        guard let manager else { return }
        if !manager.showMenuBarIcon {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        guard item == nil else { return }
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item = status
        status.button?.target = self
        status.button?.action = #selector(click)
        status.button?.setAccessibilityLabel("autoOCR")
        updateIcon(manager.isCapturing)
    }

    private func updateIcon(_ capturing: Bool) {
        guard let button = item?.button else { return }
        let label = capturing ? "autoOCR 인식 중" : "autoOCR"
        button.toolTip = label
        button.image = NSImage(systemSymbolName: capturing ? "record.circle" : "text.viewfinder",
                               accessibilityDescription: label)
        button.image?.isTemplate = true
    }

    @objc private func click() {
        // MenuBarAgent finishes dispatching the status click before focus changes.
        DispatchQueue.main.async { [weak self] in
            guard let self, let manager = self.manager else { return }
            self.toggle(manager: manager)
        }
    }

    func toggle(manager: OCRManager) {
        if let panel, panel.isVisible, panel.isOnActiveSpace {
            hide()
        } else {
            show(manager: manager)
        }
    }

    static func frame(in visible: CGRect, anchor: CGRect?) -> CGRect {
        let w = min(360, visible.width)
        let h = min(388, visible.height)
        let center = anchor?.midX ?? (visible.maxX - w / 2 - 8)
        let x = min(max(visible.minX, center - w / 2), visible.maxX - w)
        let top = min(visible.maxY, anchor?.minY ?? visible.maxY)
        return CGRect(x: x.rounded(), y: max(visible.minY, top - h - 6), width: w, height: h)
    }

    func show(manager: OCRManager) {
        guard !AutoOCRRuntime.isQuitting, !manager.isSelectingRegion else { return }
        manager.refreshScreenAccess()
        let button = item?.button
        let anchor = button?.window.flatMap { window -> CGRect? in
            guard window.isVisible, let button else { return nil }
            return window.convertToScreen(button.convert(button.bounds, to: nil))
        }
        let screen = NSScreen.screens.first { screen in
            guard let anchor else { return false }
            return screen.frame.intersects(anchor)
        } ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let screen else { return }
        let frame = Self.frame(in: screen.visibleFrame,
                               anchor: anchor.flatMap { screen.frame.intersects($0) ? $0 : nil })
        let window = panel ?? ControlPanel()
        panel = window
        window.setFrame(frame, display: false)
        if !(window.contentView is NSHostingView<ContentView>) {
            let host = NSHostingView(rootView: ContentView(ocrManager: manager))
            host.sizingOptions = []
            host.frame = CGRect(origin: .zero, size: frame.size)
            window.contentView = host
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func hide() {
        guard let panel, panel.attachedSheet == nil else { return }
        panel.orderOut(nil)
        // 닫힌 패널에서 누적 텍스트를 계속 레이아웃하지 않는다.
        DispatchQueue.main.async { [weak panel] in
            guard let panel, !panel.isVisible else { return }
            panel.contentView = nil
        }
    }
}

private final class ControlPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        title = "autoOCR"
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = WindowChrome.settings
    }

    override var canBecomeKey: Bool { true }
    override func resignKey() {
        super.resignKey()
        DispatchQueue.main.async { [weak self] in
            guard let self, isVisible, !isKeyWindow, !NSApp.isActive else { return }
            ControlPanelController.shared.hide()
        }
    }
    override func cancelOperation(_ sender: Any?) { ControlPanelController.shared.hide() }
}
