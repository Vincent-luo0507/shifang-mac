import AppKit
import QuickLookUI
import UniformTypeIdentifiers

@MainActor final class ShelfController: NSObject {
    let store: ShelfStore
    let prefs: Preferences
    let panel: ShelfPanel
    let canvas: ShelfCanvas
    let backdrop = NSVisualEffectView()
    let hotKey = ShelfHotKey()
    let status: NSStatusItem?
    let embedded: Bool
    let artwork: NSImage
    private var keyboardMonitor: Any?
    private(set) var stopped = false
    let importQueue = DispatchQueue(label: "local.shifang.files", qos: .userInitiated)
    let promiseQueue = OperationQueue()
    var watcher: DragWatcher?
    var previewer: ShelfPreview?
    var tucked = false
    var selection: Set<UUID> = [] { didSet { canvas.selectionChanged() } }
    var anchor: UUID?
    var flashTask: DispatchWorkItem?
    private var collapseTask: DispatchWorkItem?
    private var beforeDrag: (open: Bool, tucked: Bool)?
    private var showGeneration = 0
    var menuActive = false
    var selecting = false
    var receiverCount = 0
    var transientBusy: Bool { receiverCount > 0 || selecting || menuActive || previewer?.isOpen == true }
    var debugMode: Bool = false
    var activeScreen: NSScreen? { panel.screen ?? NSScreen.atPointer }

    init(store: ShelfStore, prefs: Preferences, testing: Bool = false, embedded: Bool = false) {
        self.embedded = embedded
        self.status = embedded ? nil : NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if embedded, let url = Bundle.main.url(forResource: "Shifang", withExtension: "png"),
           let icon = NSImage(contentsOf: url) {
            artwork = icon
        } else { artwork = NSApp.applicationIconImage }
        self.store = store
        self.prefs = prefs
        self.debugMode = testing
        canvas = ShelfCanvas()
        panel = ShelfPanel(contentRect: canvas.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        canvas.owner = self
        canvas.find.owner = self
        panel.owner = self
        panel.title = "拾放"
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.acceptsMouseMovedEvents = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        panel.animationBehavior = .none
        backdrop.frame = canvas.bounds
        backdrop.material = .popover
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.wantsLayer = true
        backdrop.layer?.masksToBounds = true
        backdrop.layer?.cornerCurve = .continuous
        backdrop.layer?.cornerRadius = 20
        canvas.autoresizingMask = [.width, .height]
        backdrop.addSubview(canvas)
        panel.contentView = backdrop
        panel.appearance = prefs.appearance.value
        promiseQueue.maxConcurrentOperationCount = 3
        setupStatus()
        hotKey.pressed = { [weak self] in self?.toggle() }
        hotKey.conflict = { [weak self] in
            self?.show(key: false)
            self?.flash("右 Option + L 已被占用，可从菜单更换", duration: 4)
        }
        if embedded {
            // 宿主菜单可能也定义了 ⌘O 或 ⌘P。只处理本窗口收到的组合键。
            keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, !self.stopped, event.window === self.panel, self.panel.isKeyWindow,
                      event.modifierFlags.contains(.command) else { return event }
                let find = self.canvas.find
                if !find.isHidden {
                    if find.handle(event) { return nil }
                    if find.field.currentEditor() != nil { return event }
                }
                return self.key(event) ? nil : event
            }
        }
        if !testing {
            if !hotKey.set(prefs.shortcut) {
                if !embedded { prefs.shortcut = .off }
                DispatchQueue.main.async { [weak self] in self?.flash("快捷键已占用，请从菜单重新选择") }
            }
            watcher = DragWatcher(owner: self)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screenChanged), name: NSWorkspace.didWakeNotification, object: nil)
    }
    func stop() {
        guard !stopped else { return }
        stopped = true
        store.close()
        flashTask?.cancel()
        watcher = nil
        if let keyboardMonitor { NSEvent.removeMonitor(keyboardMonitor); self.keyboardMonitor = nil }
        _ = hotKey.set(.off)
        hotKey.pressed = nil
        hotKey.conflict = nil
        hide()
        if let status { NSStatusBar.system.removeStatusItem(status) }
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    func quitOrHide() {
        if embedded { hide() } else { NSApp.terminate(nil) }
    }

    isolated deinit {
        if let keyboardMonitor { NSEvent.removeMonitor(keyboardMonitor) }
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    private func setupStatus() {
        guard let button = status?.button else { return }
        button.image = symbol("tray.and.arrow.down", size: 16, weight: .medium)
        button.image?.isTemplate = true
        button.imagePosition = .imageOnly
        button.setAccessibilityLabel("拾放")
        button.toolTip = "拾放 · 单击显示或隐藏，右键打开菜单"
        button.target = self
        button.action = #selector(statusClick)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        let target = StatusDropTarget(frame: button.bounds)
        target.owner = self
        target.autoresizingMask = [.width, .height]
        button.addSubview(target)
    }
    @objc func statusClick() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            guard let button = status?.button else { return }
            menuActive = true
            mainMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 3), in: button)
            menuActive = false
        } else { toggle() }
    }
    @objc func screenChanged() {
        hotKey.resetMomentary()
        guard panel.isVisible else { return }
        position(on: panel.screen ?? NSScreen.atPointer, animate: false)
    }
    func toggle() {
        if panel.isVisible && !tucked { hide() } else { show(key: true, on: NSScreen.atPointer) }
    }
    func show(key: Bool = true, on screen: NSScreen? = nil, animate: Bool = true) {
        guard !stopped else { return }
        cancelCollapse()
        let wasHidden = !panel.isVisible
        let expand = tucked
        tucked = false
        showGeneration += 1
        position(on: screen ?? NSScreen.atPointer, animate: false)
        canvas.refresh()
        if wasHidden || expand { refreshReferences(canvas.visibleIDs, leadingOnly: true) }
        if wasHidden && animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { panel.alphaValue = 0.1 }
        else { panel.alphaValue = 1 }
        panel.orderFrontRegardless()
        if key {
            panel.makeKey()
            panel.makeFirstResponder(canvas)
        }
        if panel.alphaValue < 1 {
            NSAnimationContext.runAnimationGroup { c in
                c.duration = 0.115
                panel.animator().alphaValue = 1
            }
        }
        if let warning = store.loadWarning, wasHidden { flash(warning, duration: 4) }
    }
    func hide() {
        cancelCollapse()
        showGeneration += 1
        previewer?.close()
        if !canvas.find.isHidden { canvas.find.end() }
        panel.orderOut(nil)
        panel.alphaValue = 1
        tucked = false
        canvas.isTarget = false
        canvas.flash = nil
    }
    func collapse() {
        cancelCollapse()
        if store.groups.isEmpty { hide(); return }
        previewer?.close()
        tucked = true
        panel.resignKey()
        position(on: activeScreen, animate: false)
        canvas.refresh()
    }
    func cancelCollapse() {
        collapseTask?.cancel()
        collapseTask = nil
    }
    func scheduleCollapse(delay: Double = 2.4, force: Bool = false) {
        cancelCollapse()
        guard panel.isVisible, !tucked, force || !prefs.keepOpen else { return }
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.panel.isVisible, !self.tucked,
                  self.canvas.draggingIDs.isEmpty, !self.canvas.isTarget, !self.transientBusy,
                  self.watcher?.tracking != true else { return }
            if !force && (self.panel.frame.contains(NSEvent.mouseLocation) || self.panel.isKeyWindow) { return }
            self.collapse()
        }
        collapseTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: task)
    }
    func outsideClick() {
        guard panel.isVisible, !tucked, !transientBusy, !prefs.keepOpen else { return }
        if panel.isKeyWindow { panel.resignKey() }
        scheduleCollapse(delay: 0.33)
    }
    func detectedDrag(_ screen: NSScreen) {
        if beforeDrag == nil { beforeDrag = (panel.isVisible, tucked) }
        guard !transientBusy, canvas.draggingIDs.isEmpty else { return }
        if !panel.isVisible || tucked || panel.screen != screen { show(key: false, on: screen) }
        cancelCollapse()
    }
    /// 访达可能在完成接收之后才通知鼠标松开。两种通知次序下都保留新加入的内容。
    func acceptingExternalDrop() {
        beforeDrag = nil
        showGeneration += 1
        cancelCollapse()
    }
    func externalDragFinished() {
        guard let prior = beforeDrag else { return }
        beforeDrag = nil
        let generation = showGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            guard let self, self.showGeneration == generation, !self.canvas.isTarget, !self.transientBusy,
                  self.canvas.draggingIDs.isEmpty else { return }
            if !prior.open { self.hide() }
            else if prior.tucked { self.collapse() }
            else if !self.prefs.keepOpen { self.scheduleCollapse() }
        }
    }

    func position(on screen: NSScreen?, animate: Bool = false) {
        guard let screen else { return }
        let frame = screen.visibleFrame
        let size: NSSize
        if tucked { size = ShelfCanvas.tabSize }
        else {
            let listHeight = CGFloat(min(6, store.groups.count)) * ShelfRow.height + ShelfCanvas.top + ShelfCanvas.bottom
            size = NSSize(width: ShelfCanvas.panelWidth, height: min(frame.height - 26, store.groups.isEmpty ? ShelfCanvas.emptyHeight : listHeight))
        }
        let gutter: CGFloat = tucked ? 3 : 12
        let x = prefs.edge == .right ? frame.maxX - size.width - gutter : frame.minX + gutter
        let y = max(frame.minY + 10, min(frame.maxY - size.height - 10, frame.minY + frame.height * prefs.heightFraction - size.height / 2))
        let target = NSRect(x: round(x), y: round(y), width: size.width, height: size.height)
        backdrop.layer?.cornerRadius = tucked ? 17 : 20
        if panel.frame != target {
            panel.setFrame(target, display: true, animate: animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            panel.invalidateShadow()
        }
    }
    func finishMove() {
        guard let screen = NSScreen.atPointer ?? activeScreen else { return }
        let rect = screen.visibleFrame
        prefs.edge = panel.frame.midX < rect.midX ? .left : .right
        prefs.heightFraction = (panel.frame.midY - rect.minY) / rect.height
        position(on: screen, animate: true)
        canvas.refresh()
    }

    func flash(_ message: String, duration: Double = 1.6) {
        flashTask?.cancel()
        canvas.flash = message
        let task = DispatchWorkItem { [weak self] in self?.canvas.flash = nil }
        flashTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: task)
        NSAccessibility.post(element: canvas, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
    func report(_ error: Error) {
        if !panel.isVisible || tucked { show(key: false, on: activeScreen) }
        flash(error.localizedDescription, duration: 4)
    }
    func refreshUI(revealSelection: Bool = false) {
        selection.formIntersection(store.groups.map(\.id))
        if store.groups.isEmpty && tucked { hide() }
        if panel.isVisible { position(on: activeScreen) }
        canvas.refresh(showSelected: revealSelection)
        if !canvas.find.isHidden { canvas.find.search() }
        status?.button?.image = symbol(store.count > 0 ? "tray.full.fill" : "tray.and.arrow.down", size: 16)
        status?.button?.image?.isTemplate = true
        status?.button?.toolTip = "拾放 · \(store.count) 个项目 · 单击显示或隐藏，右键打开菜单"
    }
    func refreshReferences(_ ids: Set<UUID>, leadingOnly: Bool = false) {
        guard !ids.isEmpty else { return }
        do {
            if try store.refresh(ids, missingOnly: true, leadingOnly: leadingOnly) { canvas.refresh() }
            else { canvas.refreshMetadata() }
        } catch { report(error) }
    }

    @discardableResult func change(_ body: () throws -> Void) -> Bool {
        do {
            try body()
            refreshUI()
            return true
        } catch {
            report(error)
            return false
        }
    }

    func select(_ id: UUID, flags: NSEvent.ModifierFlags) {
        if flags.contains(.shift), let anchor, let i = store.groups.firstIndex(where: { $0.id == anchor }),
           let j = store.groups.firstIndex(where: { $0.id == id }) {
            let ids = Set(store.groups[min(i,j)...max(i,j)].map(\.id))
            selection = flags.contains(.command) ? selection.union(ids) : ids
        } else if flags.contains(.command) {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
            anchor = id
        } else {
            selection = [id]
            anchor = id
        }
    }
    func selectAll() { selection = Set(store.groups.map(\.id)); anchor = store.groups.first?.id }
    func navigate(_ distance: Int, flags: NSEvent.ModifierFlags) {
        guard !store.groups.isEmpty else { return }
        let selectedIndex = distance > 0 ? store.groups.lastIndex { selection.contains($0.id) } : store.groups.firstIndex { selection.contains($0.id) }
        let index = min(store.groups.count - 1, max(0, (selectedIndex ?? (distance > 0 ? -1 : store.groups.count)) + distance))
        select(store.groups[index].id, flags: flags)
        canvas.scrollTo(index)
    }

    func togglePin(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let pin = !store.selected(ids).allSatisfy(\.pinned)
        _ = change { try store.pin(ids, value: pin) }
    }
    func clear() {
        guard store.unpinnedCount > 0 else { return }
        if change({ try store.clearUnpinned() }) {
            flash("已清空未固定项目，可按 ⌘Z 撤销")
        }
    }
    func remove(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let index = store.groups.firstIndex { ids.contains($0.id) } ?? 0
        if change({ try store.remove(ids) }) {
            if selection.isEmpty, !store.groups.isEmpty {
                let next = store.groups[min(index, store.groups.count - 1)].id
                select(next, flags: [])
            }
            if store.groups.isEmpty { flash("已移除，可按 ⌘Z 撤销") }
        }
    }
    func undo() {
        guard let name = store.undoStack.last?.label else { flash("没有可撤销的操作"); return }
        if change({ try store.undo() }) {
            if !panel.isVisible || tucked { show() }
            flash("已撤销\(name)")
        }
    }
    func redo() {
        guard let name = store.redoStack.last?.label else { return }
        if change({ try store.redo() }) { flash("已重做\(name)") }
    }
    func split() { _ = change { selection = try store.split(selection) } }
    func merge() { _ = change { selection = try store.merge(selection) } }
    func reorder(_ ids: Set<UUID>, before index: Int) -> Bool { change { try store.reorder(ids, before: index) } }
}

final class StatusDropTarget: NSView {
    weak var owner: ShelfController?
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes(ShelfTransfer.readableTypes)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !(sender.draggingSource is ShelfCanvas) else { return [] }
        owner?.status?.button?.highlight(true)
        return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { owner?.status?.button?.highlight(false) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        owner?.status?.button?.highlight(false)
        guard !(sender.draggingSource is ShelfCanvas) else { return false }
        return owner?.receive(sender.draggingPasteboard, allowPromises: true) ?? false
    }
}
