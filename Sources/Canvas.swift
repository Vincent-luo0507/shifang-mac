import AppKit

final class ShelfPanel: NSPanel {
    weak var owner: ShelfController?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let owner {
            let find = owner.canvas.find
            if !find.isHidden {
                if find.handle(event) { return }
                if find.field.currentEditor() != nil { super.sendEvent(event); return }
            }
            if owner.key(event) { return }
        }
        super.sendEvent(event)
    }
    override func cancelOperation(_ sender: Any?) { owner?.hide() }
}

final class ShelfCanvas: NSView, NSDraggingSource {
    static let panelWidth: CGFloat = 300
    static let emptyHeight: CGFloat = 246
    static let tabSize = NSSize(width: 40, height: 82)
    static let top: CGFloat = 45
    static let bottom: CGFloat = 43
    let scroll = NSScrollView()
    private let list = ShelfList()
    private var rows: [Int: ShelfRow] = [:]
    weak var owner: ShelfController?
    let menuButton = ShelfButton("ellipsis", tip: "更多操作和设置", size: 15)
    let plus = ShelfButton("plus", tip: "添加文件或文件夹（⌘O）", size: 14)
    let hideButton = ShelfButton("chevron.right", tip: "收起暂存架（Esc 可隐藏）", size: 13)
    let hideLeft = ShelfButton("chevron.left", tip: "收起暂存架（Esc 可隐藏）", size: 13)
    let choose = ShelfButton("folder.badge.plus", title: "选择文件", tip: "添加文件或文件夹（⌘O）", size: 14, style: .prominent)
    let paste = ShelfButton("doc.on.clipboard", title: "粘贴  ⌘V", tip: "将剪贴板内容放到暂存架", size: 13, style: .soft)
    let clear = ShelfButton("trash", title: "清空", tip: "仅移除未固定项目，原件保留", size: 11.5)
    let undo = ShelfButton("arrow.uturn.backward", title: "撤销", tip: "撤销上一步（⌘Z）", size: 11.5)
    let front = ShelfDecoration()
    let find = ShelfSearch()
    let findButton = ShelfButton("magnifyingglass", tip: "查找名称或内容（⌘F）", size: 13)
    private var tracking: NSTrackingArea?
    private var hoverTask: DispatchWorkItem?
    private var dragStart: NSPoint?
    private var dragWindowOrigin: NSPoint?
    private var windowMoved = false
    private var rendering = false
    var tucked: Bool { owner?.tucked ?? false }
    var empty: Bool { owner?.store.groups.isEmpty ?? true }
    var flash: String? { didSet { front.message = flash } }
    var isTarget = false { didSet { front.active = isTarget; needsDisplay = true } }
    var draggingIDs = Set<UUID>()
    var dragAllowsMove = false
    var internalDrop = false
    var suppressRemoval = false
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.panelWidth, height: Self.emptyHeight))
        wantsLayer = true
        layer?.cornerRadius = 20
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        registerForDraggedTypes(ShelfTransfer.readableTypes)
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.documentView = list
        scroll.verticalScrollElasticity = .automatic
        addSubview(scroll)
        [menuButton, plus, hideButton, hideLeft, choose, paste, clear, undo].forEach(addSubview)
        addSubview(findButton)
        addSubview(find)
        addSubview(front)
        findButton.onClick = { [weak self] in self?.find.start() }
        menuButton.onClick = { [weak self] in self?.owner?.openMenu() }
        plus.onClick = { [weak self] in self?.owner?.chooseFiles() }
        choose.onClick = plus.onClick
        paste.onClick = { [weak self] in self?.owner?.paste() }
        clear.onClick = { [weak self] in self?.owner?.clear() }
        undo.onClick = { [weak self] in self?.owner?.undo() }
        hideButton.onClick = { [weak self] in self?.owner?.collapse() }
        hideLeft.onClick = hideButton.onClick
        NotificationCenter.default.addObserver(self, selector: #selector(didScroll), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
    }
    required init?(coder: NSCoder) { fatalError() }
    isolated deinit { NotificationCenter.default.removeObserver(self) }

    func updateHeader() {
        let left = owner?.prefs.edge == .left
        let headerHidden = tucked || !find.isHidden
        menuButton.isHidden = headerHidden
        hideButton.isHidden = headerHidden || left
        hideLeft.isHidden = headerHidden || !left
        plus.isHidden = headerHidden || empty
        findButton.isHidden = headerHidden || empty
        needsDisplay = true
    }
    func refresh(showSelected: Bool = false) {
        rendering = true
        let hasUndo = owner?.store.undoStack.isEmpty == false
        if (tucked || empty) && !find.isHidden { find.end() }
        updateHeader()
        paste.isHidden = tucked || !empty
        choose.isHidden = tucked || !empty
        clear.isHidden = tucked || empty
        clear.isEnabled = (owner?.store.unpinnedCount ?? 0) > 0
        undo.isHidden = tucked || empty || !hasUndo
        scroll.isHidden = tucked || empty
        front.isHidden = tucked
        layer?.cornerRadius = tucked ? 17 : 20
        setAccessibilityLabel(tucked ? "展开暂存架" : "拾放暂存架")
        layoutContent()
        if showSelected, let owner, let index = owner.store.groups.firstIndex(where: { owner.selection.contains($0.id) }) {
            scrollTo(index)
        }
        for (index, row) in rows {
            if tucked || empty || owner?.store.groups.indices.contains(index) != true || owner?.store.groups[index] != row.group {
                row.removeFromSuperview()
                rows.removeValue(forKey: index)
            }
        }
        rendering = false
        updateRows()
        needsDisplay = true
        front.needsDisplay = true
    }

    func resetRows() {
        rows.values.forEach { $0.removeFromSuperview() }
        rows.removeAll()
        updateRows()
    }

    @objc private func didScroll() {
        if !rendering { updateRows() }
    }

    // 只保留可见的行和相邻的两行，长列表不会为每个文件同时请求缩略图。
    private func updateRows() {
        guard let owner, !tucked, !empty, !rendering else { return }
        let visible = scroll.contentView.bounds
        let low = max(0, Int(floor(visible.minY / ShelfRow.height)) - 2)
        let high = max(low, min(owner.store.groups.count, Int(ceil(visible.maxY / ShelfRow.height)) + 2))
        let range = low..<high
        for (index, row) in rows where !range.contains(index) {
            row.removeFromSuperview()
            rows.removeValue(forKey: index)
        }
        for index in range {
            let row: ShelfRow
            if let existing = rows[index] { row = existing }
            else {
                row = ShelfRow(owner.store.groups[index], controller: owner)
                list.addSubview(row)
                rows[index] = row
            }
            row.frame = NSRect(x: 0, y: CGFloat(index) * ShelfRow.height, width: list.bounds.width, height: ShelfRow.height)
            row.selected = owner.selection.contains(row.group.id)
        }
    }

    func refreshMetadata() { rows.values.forEach { $0.updateMeta() } }
    var visibleIDs: Set<UUID> { Set(rows.values.map { $0.group.id }) }
    var visibleRowCount: Int { rows.count }

    func scrollTo(_ index: Int) {
        let rect = NSRect(x: 0, y: CGFloat(index) * ShelfRow.height, width: list.bounds.width, height: ShelfRow.height)
        list.scrollToVisible(rect)
    }
    func selectionChanged() {
        guard let owner else { return }
        for row in rows.values { row.selected = owner.selection.contains(row.group.id) }
        needsDisplay = true
    }
    override func layout() {
        super.layout()
        layoutContent()
        updateRows()
    }
    private func layoutContent() {
        let w = bounds.width, h = bounds.height
        front.frame = bounds
        guard !tucked, w > 120 else { return }
        hideButton.frame = NSRect(x: w - 39, y: 9, width: 28, height: 28)
        hideLeft.frame = hideButton.frame
        menuButton.frame = NSRect(x: w - 69, y: 9, width: 28, height: 28)
        find.frame = NSRect(x: 0, y: 0, width: w, height: Self.top)
        findButton.frame = NSRect(x: w - 129, y: 9, width: 28, height: 28)
        plus.frame = NSRect(x: w - 99, y: 9, width: 28, height: 28)
        choose.frame = NSRect(x: 16, y: h - 50, width: (w - 40) / 2, height: 34)
        paste.frame = NSRect(x: 24 + (w - 40) / 2, y: h - 50, width: (w - 40) / 2, height: 34)
        clear.frame = NSRect(x: w - 72, y: h - 37, width: 61, height: 28)
        undo.frame = NSRect(x: 11, y: h - 37, width: 61, height: 28)
        scroll.frame = NSRect(x: 11, y: Self.top, width: w - 22, height: max(0, h - Self.top - Self.bottom))
        list.frame = NSRect(x: 0, y: 0, width: scroll.contentSize.width, height: CGFloat(owner?.store.groups.count ?? 0) * ShelfRow.height)
        if scroll.contentView.bounds.minY > max(0, list.bounds.height - scroll.contentSize.height) {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, list.bounds.height - scroll.contentSize.height)))
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let inset = bounds.insetBy(dx: 0.7, dy: 0.7)
        let radius: CGFloat = tucked ? 16 : 19
        roundRect(inset, radius, Palette.surface, border: Palette.line, width: 0.8)
        guard let owner else { return }
        if tucked {
            drawSymbol("tray.full.fill", at: NSPoint(x: bounds.midX, y: 27), size: 19, color: Palette.brand)
            text(owner.store.count > 99 ? "99+" : "\(owner.store.count)", in: NSRect(x: 1, y: 43, width: bounds.width - 2, height: 21),
                 font: .monospacedDigitSystemFont(ofSize: 13, weight: .semibold), color: Palette.ink, alignment: .center)
            return
        }
        if find.isHidden {
        drawSymbol("tray.full.fill", at: NSPoint(x: 26, y: 23.5), size: 15, color: Palette.brand)
        text("拾放", in: NSRect(x: 41, y: 8, width: 45, height: 29), font: .systemFont(ofSize: 14, weight: .semibold), color: Palette.ink)
        if !empty {
            let value = "\(owner.store.count)"
            let w = max(22, CGFloat(value.count) * 7 + 12)
            let rect = NSRect(x: 78, y: 14, width: w, height: 18)
            roundRect(rect, 9, Palette.highlight)
            text(value, in: rect, font: .monospacedDigitSystemFont(ofSize: 11, weight: .semibold), color: Palette.brand, alignment: .center)
        } else if owner.prefs.shortcut != .off {
            text(owner.prefs.shortcut.title, in: NSRect(x: 79, y: 9, width: 100, height: 29), font: .systemFont(ofSize: 11, weight: .medium), color: Palette.secondary)
        }
        }
        if empty {
            let zone = NSRect(x: 16, y: 46, width: bounds.width - 32, height: bounds.height - 104)
            let border = NSBezierPath(roundedRect: zone, xRadius: 14, yRadius: 14)
            border.setLineDash([4, 4], count: 2, phase: 0)
            border.lineWidth = 1.1
            Palette.brand.withAlphaComponent(0.035).setFill()
            border.fill()
            Palette.ring.setStroke()
            border.stroke()
            let art = NSRect(x: bounds.midX - 35, y: zone.minY + 8, width: 70, height: 70)
            owner.artwork.draw(in: art, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
            text("拖到这里暂存", in: NSRect(x: 20, y: zone.minY + 80, width: bounds.width - 40, height: 23),
                 font: .systemFont(ofSize: 15, weight: .semibold), color: Palette.ink, alignment: .center)
            text("文件、文件夹、图片、文字或链接", in: NSRect(x: 20, y: zone.minY + 105, width: bounds.width - 40, height: 20),
                 font: .systemFont(ofSize: 12), color: Palette.secondary, alignment: .center)
        } else {
            let hint: String
            if owner.selection.count > 1 { hint = "已选 \(owner.selection.count) 组" }
            else if let group = owner.store.selected(owner.selection).first, group.items.count == 1 && group.items[0].isTextual {
                hint = "⌥ 拖出为文件"
            } else if owner.prefs.finderDrag { hint = "⌥ 拖出以复制" }
            else { hint = "拖出时复制" }
            text(hint, in: NSRect(x: 73, y: bounds.height - 37, width: bounds.width - 146, height: 28),
                 font: .systemFont(ofSize: 11), color: Palette.secondary, alignment: .center)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect, .enabledDuringMouseDrag], owner: self)
        tracking = area
        addTrackingArea(area)
    }
    override func mouseEntered(with event: NSEvent) {
        owner?.cancelCollapse()
        if tucked {
            let task = DispatchWorkItem { [weak self] in
                guard let self, let window = self.window, window.frame.contains(NSEvent.mouseLocation), self.tucked else { return }
                self.owner?.show(key: false, on: window.screen)
            }
            hoverTask?.cancel()
            hoverTask = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: task)
        }
    }
    override func mouseExited(with event: NSEvent) {
        hoverTask?.cancel()
        if !tucked { owner?.scheduleCollapse() }
    }
    override func mouseDown(with event: NSEvent) {
        if tucked { owner?.show(key: true, on: window?.screen); return }
        window?.makeKey()
        let p = convert(event.locationInWindow, from: nil)
        if p.y < Self.top {
            dragStart = NSEvent.mouseLocation
            dragWindowOrigin = window?.frame.origin
            windowMoved = false
        } else {
            owner?.selection = []
            if event.clickCount == 2 && empty { owner?.chooseFiles() }
        }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let dragStart, let dragWindowOrigin else { return }
        let p = NSEvent.mouseLocation
        if hypot(p.x - dragStart.x, p.y - dragStart.y) < 3 { return }
        windowMoved = true
        owner?.cancelCollapse()
        window?.setFrameOrigin(NSPoint(x: dragWindowOrigin.x + p.x - dragStart.x, y: dragWindowOrigin.y + p.y - dragStart.y))
    }
    override func mouseUp(with event: NSEvent) {
        if windowMoved { owner?.finishMove() }
        dragStart = nil
        dragWindowOrigin = nil
        windowMoved = false
    }
    override func rightMouseDown(with event: NSEvent) {
        guard let owner else { return }
        NSMenu.popUpContextMenu(owner.mainMenu(), with: event, for: self)
    }

    private func isOwnDrag(_ sender: NSDraggingInfo) -> Bool { (sender.draggingSource as? ShelfCanvas) === self }
    private func insertionIndex(_ sender: NSDraggingInfo) -> Int {
        let position = list.convert(sender.draggingLocation, from: nil)
        return min(owner?.store.groups.count ?? 0, max(0, Int((position.y / ShelfRow.height).rounded())))
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        owner?.cancelCollapse()
        if tucked { owner?.show(key: false, on: window?.screen) }
        if !isOwnDrag(sender) { isTarget = true }
        return draggingUpdated(sender)
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if isOwnDrag(sender) {
            let p = convert(sender.draggingLocation, from: nil)
            if scroll.frame.contains(p) {
                front.line = list.convert(NSPoint(x: 0, y: CGFloat(insertionIndex(sender)) * ShelfRow.height), to: self).y
                if let event = NSApp.currentEvent { _ = list.autoscroll(with: event) }
                return .move
            }
            front.line = nil
            return []
        }
        let allowed = sender.draggingSourceOperationMask
        if allowed.contains(.copy) { return .copy }
        if allowed.contains(.link) { return .link }
        if allowed.contains(.generic) { return .generic }
        return []
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { isTarget = false; front.line = nil }
    override func draggingEnded(_ sender: NSDraggingInfo) { isTarget = false; front.line = nil }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isOwnDrag(sender) || ShelfTransfer.supports(sender.draggingPasteboard)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isTarget = false
        front.line = nil
        guard let owner else { return false }
        if isOwnDrag(sender) {
            internalDrop = true
            return owner.reorder(draggingIDs, before: insertionIndex(sender))
        }
        return owner.receive(sender.draggingPasteboard, allowPromises: true)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        if context == .withinApplication { return [.copy, .move] }
        return dragAllowsMove ? [.copy, .move, .link, .generic] : [.copy]
    }
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { !dragAllowsMove }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let ids = draggingIDs
        let internalMove = internalDrop
        let keep = suppressRemoval
        draggingIDs = []
        dragAllowsMove = false
        internalDrop = false
        suppressRemoval = false
        front.line = nil
        isTarget = false
        owner?.finishDrag(ids, operation: operation, internalDrop: internalMove, keep: keep)
    }
}

final class ShelfDecoration: NSView {
    var message: String? { didSet { needsDisplay = true } }
    var active = false { didSet { needsDisplay = true } }
    var line: CGFloat? { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        if active {
            let rect = bounds.insetBy(dx: 4, dy: 4)
            roundRect(rect, 17, Palette.surface.withAlphaComponent(0.96), border: Palette.brand, width: 2)
            drawSymbol("tray.and.arrow.down.fill", at: NSPoint(x: bounds.midX, y: bounds.midY - 15), size: 27, color: Palette.brand)
            text("松开即可暂存", in: NSRect(x: 10, y: bounds.midY + 7, width: bounds.width - 20, height: 24),
                 font: .systemFont(ofSize: 14, weight: .semibold), color: Palette.ink, alignment: .center)
        } else if let y = line {
            roundRect(NSRect(x: 16, y: min(bounds.height - 43, max(44, y)) - 1.5, width: bounds.width - 32, height: 3), 1.5, Palette.brand)
        } else if let message {
            let font = NSFont.systemFont(ofSize: 12, weight: .medium)
            let w = min(bounds.width - 22, ceil((message as NSString).size(withAttributes: [.font: font]).width) + 28)
            let rect = NSRect(x: (bounds.width - w) / 2, y: 8, width: w, height: 31)
            roundRect(rect, 12, NSColor(hex: 0x142E30, alpha: 0.97))
            text(message, in: rect.insetBy(dx: 9, dy: 0), font: font, color: .white, alignment: .center)
        }
    }
}
