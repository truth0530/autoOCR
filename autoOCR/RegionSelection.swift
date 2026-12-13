import AppKit

/// 영역 선택 결과. sourceRect에 바로 쓸 수 있는 값들을 담는다.
struct RegionSelectionResult {
    let rect: CGRect                  // 디스플레이 기준 top-left screen points
    let displayID: CGDirectDisplayID  // 선택이 이뤄진 화면
    let pixelScale: CGFloat           // 해당 화면의 backingScaleFactor
}

/// 창 좌표(bottom-left)와 디스플레이 좌표(top-left), 그리고 이동·크기 조절 히트 테스트.
enum RegionGeometry {
    static let minimumSize: CGFloat = 8
    static let edgeMargin: CGFloat = 10

    struct Edges: OptionSet, Equatable {
        let rawValue: Int
        static let left = Edges(rawValue: 1 << 0)
        static let right = Edges(rawValue: 1 << 1)
        static let bottom = Edges(rawValue: 1 << 2)
        static let top = Edges(rawValue: 1 << 3)
    }

    enum Drag: Equatable {
        case draw
        case move
        case resize(Edges)
    }

    static func windowRect(fromDisplayTopLeft region: CGRect, screenHeight: CGFloat) -> CGRect {
        CGRect(x: region.minX,
               y: screenHeight - region.maxY,
               width: region.width,
               height: region.height)
    }

    static func displayTopLeft(fromWindowRect rect: CGRect, screenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX,
               y: screenHeight - rect.maxY,
               width: rect.width,
               height: rect.height)
    }

    /// 기존 상자 안은 이동, 가장자리는 크기 조절, 밖은 새 드래그.
    static func drag(at point: CGPoint, in rect: CGRect?) -> Drag {
        guard let rect, rect.width >= minimumSize, rect.height >= minimumSize else { return .draw }
        let expanded = rect.insetBy(dx: -edgeMargin, dy: -edgeMargin)
        guard expanded.contains(point) else { return .draw }
        if rect.width <= edgeMargin * 2 || rect.height <= edgeMargin * 2 {
            return .move
        }
        var edges: Edges = []
        if abs(point.x - rect.minX) <= edgeMargin { edges.insert(.left) }
        if abs(point.x - rect.maxX) <= edgeMargin { edges.insert(.right) }
        if abs(point.y - rect.minY) <= edgeMargin { edges.insert(.bottom) }
        if abs(point.y - rect.maxY) <= edgeMargin { edges.insert(.top) }
        if !edges.isEmpty { return .resize(edges) }
        return rect.contains(point) ? .move : .draw
    }

    static func apply(drag: Drag,
                      original: CGRect,
                      from start: CGPoint,
                      to current: CGPoint,
                      bounds: CGRect) -> CGRect {
        switch drag {
        case .draw:
            let rect = CGRect(x: min(start.x, current.x),
                              y: min(start.y, current.y),
                              width: abs(current.x - start.x),
                              height: abs(current.y - start.y))
            return clamp(rect, to: bounds)
        case .move:
            var moved = original.offsetBy(dx: current.x - start.x, dy: current.y - start.y)
            let maxX = max(bounds.minX, bounds.maxX - moved.width)
            let maxY = max(bounds.minY, bounds.maxY - moved.height)
            moved.origin.x = min(max(moved.origin.x, bounds.minX), maxX)
            moved.origin.y = min(max(moved.origin.y, bounds.minY), maxY)
            return moved
        case .resize(let edges):
            var rect = original
            let dx = current.x - start.x
            let dy = current.y - start.y
            if edges.contains(.left) {
                rect.origin.x += dx
                rect.size.width -= dx
            }
            if edges.contains(.right) {
                rect.size.width += dx
            }
            if edges.contains(.bottom) {
                rect.origin.y += dy
                rect.size.height -= dy
            }
            if edges.contains(.top) {
                rect.size.height += dy
            }
            if rect.width < minimumSize {
                if edges.contains(.left) { rect.origin.x = original.maxX - minimumSize }
                rect.size.width = minimumSize
            }
            if rect.height < minimumSize {
                if edges.contains(.bottom) { rect.origin.y = original.maxY - minimumSize }
                rect.size.height = minimumSize
            }
            return clamp(rect, to: bounds)
        }
    }

    static func clamp(_ rect: CGRect, to bounds: CGRect) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return rect }
        var rect = rect
        rect.size.width = min(max(rect.width, 0), bounds.width)
        rect.size.height = min(max(rect.height, 0), bounds.height)
        let maxX = bounds.maxX - rect.width
        let maxY = bounds.maxY - rect.height
        rect.origin.x = min(max(rect.origin.x, bounds.minX), maxX)
        rect.origin.y = min(max(rect.origin.y, bounds.minY), maxY)
        return rect
    }
}

/// 전체 화면 오버레이를 띄워 사용자가 사각형 영역을 드래그로 선택하게 한다.
@MainActor
final class RegionSelectionController {
    private var window: SelectionWindow?
    private var cancelled = false

    /// 마우스가 있는 화면에 오버레이를 띄우고 선택 결과를 반환한다. 취소 시 nil.
    /// `existing`이 같은 화면의 영역이면 그 상자를 보여 주고 이동·크기 조절을 받는다.
    func selectRegion(existing: RegionSelectionResult? = nil) async -> RegionSelectionResult? {
        cancelled = false
        // 캡처할 화면을 가리지 않도록 메뉴바 패널을 먼저 닫는다.
        dismissMenuBarPanel()
        // 패널이 사라지고 화면이 정리될 짧은 시간을 준 뒤 오버레이를 띄운다.
        try? await Task.sleep(nanoseconds: 150_000_000)
        if cancelled || AutoOCRRuntime.isQuitting { return nil }

        return await withCheckedContinuation { continuation in
            if cancelled || AutoOCRRuntime.isQuitting {
                continuation.resume(returning: nil)
                return
            }
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
            let displayID = Self.displayID(of: screen)
            let existingRect: CGRect? = {
                guard let existing, existing.displayID == displayID, let screen else { return nil }
                return RegionGeometry.windowRect(fromDisplayTopLeft: existing.rect,
                                                 screenHeight: screen.frame.height)
            }()
            let window = SelectionWindow(screen: screen, existingRect: existingRect) { [weak self] result in
                self?.window = nil
                continuation.resume(returning: result)
            }
            self.window = window
            if cancelled || AutoOCRRuntime.isQuitting {
                window.cancelSelection()
                return
            }
            window.present()
        }
    }

    /// 종료나 재진입 때 떠 있는 선택을 닫고 대기를 끝낸다.
    func cancel() {
        cancelled = true
        window?.cancelSelection()
    }

    /// 열려 있는 MenuBarExtra 패널을 닫는다.
    private func dismissMenuBarPanel() {
        // 패널이 열려 있으면 그 창이 key window이므로 숨긴다. (다음 클릭 시 다시 열림)
        NSApp.keyWindow?.orderOut(nil)
    }

    fileprivate static func displayID(of screen: NSScreen?) -> CGDirectDisplayID {
        (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
            .uint32Value ?? CGMainDisplayID()
    }
}

/// 드래그로 영역을 선택받는 반투명 전체 화면 창.
final class SelectionWindow: NSWindow {
    fileprivate var selectionRect: CGRect?
    private let confirmButton = NSButton(title: "확인", target: nil, action: nil)
    private let cancelButton = NSButton(title: "취소", target: nil, action: nil)
    private let actionBar = NSView()
    private let hint = NSTextField(labelWithString: "")
    private let overlay = SelectionOverlayView()
    private var gesture: Gesture?

    private struct Gesture {
        let drag: RegionGeometry.Drag
        let origin: CGPoint
        let original: CGRect
        let previous: CGRect?
    }

    private let targetScreen: NSScreen?
    private var completion: ((RegionSelectionResult?) -> Void)?
    private var hasCompleted = false

    init(screen: NSScreen?,
         existingRect: CGRect?,
         completion: @escaping (RegionSelectionResult?) -> Void) {
        self.targetScreen = screen
        let frame = screen?.frame ?? NSScreen.main?.frame ?? .zero
        super.init(contentRect: frame,
                   styleMask: [.borderless],
                   backing: .buffered,
                   defer: false)
        self.completion = completion
        // 프로그램적으로 만든 NSWindow는 close() 시 스스로 해제되어 ARC와 이중 해제로 크래시가 난다.
        // ARC가 생명주기를 관리하도록 자동 해제를 끈다.
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = NSColor.black.withAlphaComponent(0.3)
        level = .screenSaver
        ignoresMouseEvents = false
        collectionBehavior = WindowChrome.overlay
        // Keep the controls outside the drawing view: updateLayer replaces its sublayers.
        let root = NSView(frame: CGRect(origin: .zero, size: frame.size))
        contentView = root
        overlay.frame = root.bounds
        overlay.autoresizingMask = [.width, .height]
        overlay.wantsLayer = true
        root.addSubview(overlay)
        actionBar.wantsLayer = true
        actionBar.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.83).cgColor
        actionBar.layer?.cornerRadius = 12
        actionBar.appearance = NSAppearance(named: .darkAqua)
        root.addSubview(actionBar)
        hint.textColor = .white
        hint.font = .systemFont(ofSize: 14, weight: .medium)
        hint.lineBreakMode = .byTruncatingTail
        actionBar.addSubview(hint)
        for button in [cancelButton, confirmButton] {
            button.bezelStyle = .rounded
            button.controlSize = .large
            button.target = self
            actionBar.addSubview(button)
        }
        cancelButton.action = #selector(cancelSelection)
        confirmButton.action = #selector(confirmSelection)
        confirmButton.keyEquivalent = "\r"
        if let existingRect {
            let bounds = contentView?.bounds ?? CGRect(origin: .zero, size: frame.size)
            selectionRect = RegionGeometry.clamp(existingRect, to: bounds)
        }
        refreshSelection()
    }

    override var canBecomeKey: Bool { true }

    func present() {
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }

    private func refreshSelection() {
        overlay.needsDisplay = true
        confirmButton.isEnabled = gesture == nil && selectionResult() != nil
        guard gesture == nil, let bounds = contentView?.bounds else { return }
        hint.stringValue = confirmButton.isEnabled
            ? "상자 이동 · 가장자리 조절 · Enter 확인 · Esc 취소"
            : "자막 영역을 드래그하세요 (최소 8 × 8) · Esc 취소"
        let width = min(540, bounds.width - 16)
        var frame = CGRect(x: (bounds.width - width) / 2, y: bounds.maxY - 112,
                           width: width, height: 52)
        if let rect = selectionRect, rect.insetBy(dx: -10, dy: -10).intersects(frame),
           rect.minY > 96 {
            frame.origin.y = 28
        }
        actionBar.frame = frame
        hint.frame = CGRect(x: 16, y: 16, width: max(0, width - 205), height: 20)
        cancelButton.frame = CGRect(x: width - 180, y: 7, width: 84, height: 38)
        confirmButton.frame = CGRect(x: width - 94, y: 7, width: 84, height: 38)
    }

    @objc private func confirmSelection() {
        guard gesture == nil, let result = selectionResult() else { return }
        finish(with: result)
    }

    @objc func cancelSelection() {
        finish(with: nil)
    }

    // MARK: - 마우스 / 키보드

    override func mouseDown(with event: NSEvent) {
        let point = event.locationInWindow
        let drag = RegionGeometry.drag(at: point, in: selectionRect)
        let original = selectionRect ?? CGRect(origin: point, size: .zero)
        gesture = Gesture(drag: drag, origin: point, original: original, previous: selectionRect)
        if drag == .draw {
            selectionRect = CGRect(origin: point, size: .zero)
        }
        refreshSelection()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let gesture else { return }
        selectionRect = RegionGeometry.apply(drag: gesture.drag,
                                             original: gesture.original,
                                             from: gesture.origin,
                                             to: event.locationInWindow,
                                             bounds: contentView?.bounds ?? .zero)
        refreshSelection()
    }

    override func mouseUp(with event: NSEvent) {
        guard let gesture else { return }
        let rect = RegionGeometry.apply(drag: gesture.drag,
                                        original: gesture.original,
                                        from: gesture.origin,
                                        to: event.locationInWindow,
                                        bounds: contentView?.bounds ?? .zero)
        self.gesture = nil
        // A click or tiny redraw keeps the last good selection, including adjustments.
        selectionRect = rect.width >= RegionGeometry.minimumSize && rect.height >= RegionGeometry.minimumSize
            ? rect : gesture.previous
        refreshSelection()
    }

    // Route drags on the canvas directly. AppKit still tracks real button clicks.
    // Once a drag starts, keep it even when the pointer crosses the action bar.
    override func sendEvent(_ event: NSEvent) {
        guard !hasCompleted else { return }
        switch event.type {
        case .leftMouseDown where !actionBar.frame.contains(event.locationInWindow):
            mouseDown(with: event)
            return
        case .leftMouseDragged where gesture != nil:
            mouseDragged(with: event)
            return
        case .leftMouseUp where gesture != nil:
            mouseUp(with: event)
            return
        case .keyDown where event.modifierFlags.intersection([.command, .control, .option]).isEmpty:
            switch event.keyCode {
            case 36, 76: confirmSelection(); return
            case 53: cancelSelection(); return
            default: break
            }
        default: break
        }
        super.sendEvent(event)
    }

    // MARK: - 좌표 변환

    /// 창 좌표(bottom-left, points) → 디스플레이 기준 화면 좌표(top-left, points).
    private func selectionResult() -> RegionSelectionResult? {
        guard let rect = selectionRect,
              rect.width >= RegionGeometry.minimumSize,
              rect.height >= RegionGeometry.minimumSize else { return nil }

        let screen = targetScreen ?? NSScreen.main
        let screenHeight = screen?.frame.height ?? 0
        let topLeft = RegionGeometry.displayTopLeft(fromWindowRect: rect, screenHeight: screenHeight)
        let displayID = RegionSelectionController.displayID(of: screen)
        let scale = screen?.backingScaleFactor ?? 2
        return RegionSelectionResult(rect: topLeft, displayID: displayID, pixelScale: scale)
    }

    private func finish(with result: RegionSelectionResult?) {
        guard !hasCompleted else { return }
        hasCompleted = true
        let completion = self.completion
        self.completion = nil
        close()
        completion?(result)
    }
}

/// 선택 사각형과 크기 라벨을 그리는 오버레이 뷰.
private final class SelectionOverlayView: NSView {
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        guard let layer else { return }
        layer.backgroundColor = NSColor.black.withAlphaComponent(0.3).cgColor

        let scale = window?.screen?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        var sublayers: [CALayer] = []

        if let rect = (window as? SelectionWindow)?.selectionRect, rect.width >= 1, rect.height >= 1 {
            let selectionLayer = CALayer()
            selectionLayer.frame = rect
            selectionLayer.borderColor = NSColor.systemRed.cgColor
            selectionLayer.borderWidth = 2.0
            selectionLayer.backgroundColor = NSColor.systemRed.withAlphaComponent(0.08).cgColor
            sublayers.append(selectionLayer)

            for corner in [
                CGPoint(x: rect.minX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.minX, y: rect.maxY),
                CGPoint(x: rect.maxX, y: rect.maxY)
            ] {
                let handle = CALayer()
                handle.frame = CGRect(x: corner.x - 4, y: corner.y - 4, width: 8, height: 8)
                handle.backgroundColor = NSColor.white.cgColor
                handle.borderColor = NSColor.systemRed.cgColor
                handle.borderWidth = 1
                handle.cornerRadius = 1
                sublayers.append(handle)
            }

            let infoLayer = CATextLayer()
            infoLayer.string = "크기: \(Int(rect.width)) × \(Int(rect.height))"
            infoLayer.fontSize = 12
            infoLayer.foregroundColor = NSColor.white.cgColor
            infoLayer.backgroundColor = NSColor.black.withAlphaComponent(0.7).cgColor
            infoLayer.cornerRadius = 4
            infoLayer.alignmentMode = .center
            infoLayer.frame = CGRect(x: rect.minX, y: rect.maxY + 8, width: 130, height: 20)
            infoLayer.contentsScale = scale
            sublayers.append(infoLayer)
        }

        layer.sublayers = sublayers
    }
}
