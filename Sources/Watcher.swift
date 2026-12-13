import AppKit

extension NSScreen {
    static var atPointer: NSScreen? {
        let location = NSEvent.mouseLocation
        return screens.first { $0.frame.contains(location) } ?? main ?? screens.first
    }
}

/// 系统拖放开始后，部分来源应用不会继续发送鼠标移动事件。
/// 按下鼠标时短暂检查拖放板的版本，松开立即停表，空闲时没有轮询。
@MainActor final class DragWatcher {
    weak var owner: ShelfController?
    private var monitor: Any?
    private var localMonitor: Any?
    private var timer: Timer?
    private let board = NSPasteboard(name: .drag)
    private var previous: Int = 0
    private var candidate = false
    private var start = NSPoint.zero
    private var lastScreen: NSScreen?
    private var announced = false
    private var optedOut = false
    var tracking: Bool { timer != nil }

    init(owner: ShelfController) {
        self.owner = owner
        previous = board.changeCount
        let mouseEvents: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown]
        if owner.embedded {
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseEvents) { [weak self] event in
                if let self, let owner = self.owner, event.window !== owner.panel,
                   let window = event.window, window.level == .normal {
                    self.observe(event)
                }
                return event
            }
        }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: mouseEvents) { [weak self] event in
            self?.observe(event)
        }
    }
    isolated deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        timer?.invalidate()
    }

    private func observe(_ event: NSEvent) {
        guard let owner, owner.canvas.draggingIDs.isEmpty else { return }
        switch event.type {
        case .leftMouseDown, .rightMouseDown:
            finish()
            if !owner.panel.frame.contains(NSEvent.mouseLocation) { owner.outsideClick() }
            guard event.type == .leftMouseDown, owner.prefs.showMode != .manual else { return }
            previous = board.changeCount
            start = NSEvent.mouseLocation
            begin()
        case .leftMouseDragged:
            if timer == nil && owner.prefs.showMode != .manual { begin() }
        case .leftMouseUp: finish()
        default: break
        }
    }

    private func begin() {
        let timer = Timer(timeInterval: 0.055, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        timer.tolerance = 0.012
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    private func check() {
        guard let owner, NSEvent.pressedMouseButtons & 1 != 0 else { finish(); return }
        guard owner.prefs.showMode != .manual, owner.canvas.draggingIDs.isEmpty, !optedOut else { return }
        let point = NSEvent.mouseLocation
        guard candidate || hypot(point.x - start.x, point.y - start.y) > 3 else { return }
        if !candidate {
            let version = board.changeCount
            guard version != previous, ShelfTransfer.supports(board) else { return }
            let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
            if owner.prefs.ignoredApps.keys.contains(bundleID) { optedOut = true; return }
            candidate = true
        }
        guard let screen = NSScreen.atPointer else { return }
        if announced && screen == lastScreen { return }
        if owner.prefs.showMode == .near {
            let distance = owner.prefs.edge == .right ? screen.visibleFrame.maxX - point.x : point.x - screen.visibleFrame.minX
            if distance > 88 { return }
        }
        lastScreen = screen
        announced = true
        owner.detectedDrag(screen)
    }

    private func finish() {
        guard timer != nil else { return }
        timer?.invalidate()
        timer = nil
        previous = board.changeCount
        if announced { owner?.externalDragFinished() }
        candidate = false
        announced = false
        optedOut = false
        lastScreen = nil
    }
}
