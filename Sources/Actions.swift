import AppKit
import UniformTypeIdentifiers
import ImageIO

extension ShelfController {
    func chooseFiles() {
        guard !selecting else { return }
        let chooser = NSOpenPanel()
        chooser.canChooseFiles = true
        chooser.canChooseDirectories = true
        chooser.allowsMultipleSelection = true
        chooser.resolvesAliases = false
        chooser.prompt = "暂存"
        chooser.title = "选择要暂存的文件或文件夹"
        chooser.level = .floating
        selecting = true
        NSApp.activate(ignoringOtherApps: true)
        chooser.begin { [weak self] result in
            guard let self else { return }
            self.selecting = false
            if result == .OK { self.addFiles(chooser.urls) }
        }
    }

    func addFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let stacking = prefs.stackFiles
        let screen = panel.isVisible ? activeScreen : NSScreen.atPointer
        if !panel.isVisible || tucked { show(key: false, on: screen) }
        if urls.count >= 24 {
            receiverCount += 1
            flash("正在暂存 \(urls.count) 个项目…", duration: 15)
            importQueue.async {
                let items = urls.map { ShelfItem.reference($0) }
                DispatchQueue.main.async {
                    self.receiverCount -= 1
                    self.canvas.flash = nil
                    _ = self.addItems(items, stack: stacking)
                }
            }
        } else {
            _ = addItems(urls.map(ShelfItem.reference), stack: stacking)
        }
    }

    @discardableResult func addItems(_ items: [ShelfItem], stack: Bool? = nil) -> Bool {
        let oldCount = store.count
        do {
            let ids = try store.add(items, stack: stack ?? prefs.stackFiles)
            selection = ids
            anchor = store.groups.first { ids.contains($0.id) }?.id
            let screen = panel.isVisible ? activeScreen : NSScreen.atPointer
            show(key: false, on: screen, animate: false)
            refreshUI(revealSelection: true)
            if store.count == oldCount { flash("已定位到暂存架中的原项目") }
            else if items.count > 1 && store.count - oldCount != items.count { flash("已略过重复项目") }
            scheduleCollapse(delay: 4)
            return true
        } catch { report(error); return false }
    }

    func paste() {
        if !panel.isVisible || tucked { show() }
        _ = receive(.general, allowPromises: false)
    }

    @discardableResult func receive(_ board: NSPasteboard, allowPromises: Bool) -> Bool {
        if allowPromises { acceptingExternalDrop() }
        do {
            // 先取得系统交给本次拖放的 URL，再把批量书签生成放在后台完成。
            let types = board.types ?? []
            if types.contains(.fileURL) || types.contains(ShelfTransfer.legacyFiles) {
                let urls = ShelfTransfer.fileURLs(board)
                if !urls.isEmpty && (urls.count >= (board.pasteboardItems?.count ?? 0) || !types.contains(.string)) {
                    addFiles(urls)
                    return true
                }
            }
            if allowPromises && !types.contains(.fileURL) {
                let promises = ShelfTransfer.promises(board)
                if !promises.isEmpty {
                    try receivePromises(promises)
                    return true
                }
            }
            if let entries = board.pasteboardItems, entries.count == 1, let entry = entries.first,
               let type = entry.availableType(from: ShelfTransfer.imageTypes), let data = entry.data(forType: type),
               CGImageSourceCreateWithData(data as CFData, nil) != nil {
                importRaster(data)
                return true
            }
            let items = try ShelfTransfer.importItems(from: board, store: store)
            return addItems(items)
        } catch { report(error); return false }
    }

    private func importRaster(_ data: Data) {
        if !panel.isVisible || tucked { show(key: false) }
        receiverCount += 1
        if data.count > 4_000_000 { flash("正在处理图片…", duration: 12) }
        let writer = store.writer
        importQueue.async {
            let decoded = Result { () throws -> ShelfItem in
                guard let item = try ShelfTransfer.importImage(data, writer: writer) else { throw ShelfError.invalidContent }
                return item
            }
            DispatchQueue.main.async {
                self.receiverCount -= 1
                self.canvas.flash = nil
                switch decoded {
                case .success(let item): _ = self.addItems([item])
                case .failure(let error): self.report(error)
                }
            }
        }
    }

    private func receivePromises(_ promises: [NSFilePromiseReceiver]) throws {
        let directories = try promises.map { _ in try store.writer.newAttachmentDirectory() }
        if !panel.isVisible || tucked { show(key: false) }
        flash("正在从来源应用接收文件…", duration: 12)
        for (promise, directory) in zip(promises, directories) {
            receiverCount += 1
            var outstanding = true
            let done: @MainActor @Sendable () -> Void = { [weak self] in
                guard let self, outstanding else { return }
                outstanding = false
                self.receiverCount = max(0, self.receiverCount - 1)
            }
            let timeout = DispatchWorkItem { [weak self] in
                guard outstanding else { return }
                done()
                self?.flash("文件仍在传输，收到后会自动加入")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 45, execute: timeout)
            promise.receivePromisedFiles(atDestination: directory, options: [:], operationQueue: promiseQueue) { @Sendable [weak self] file, error in
                DispatchQueue.main.async {
                    done()
                    guard let self else { return }
                    if let error { self.report(error); return }
                    guard file.isFileURL, file.standardizedFileURL.path.hasPrefix(directory.standardizedFileURL.path + "/"),
                          FileManager.default.fileExists(atPath: file.path) else { self.report(ShelfError.inaccessible); return }
                    self.canvas.flash = nil
                    _ = self.addItems([ShelfItem(kind: .received, path: file.path)])
                }
            }
        }
    }

    func accessible(_ ids: Set<UUID>, requireFiles: Bool = false) -> [ShelfItem] {
        guard !ids.isEmpty else { return [] }
        refreshReferences(ids)
        let items = store.items(in: ids)
        if items.contains(where: { (requireFiles || !$0.isTextual) && !$0.exists }) {
            flash(items.count > 1 ? "部分原件不可用，请先拆分后检查" : "找不到原件，请检查位置或权限", duration: 3.2)
            return []
        }
        return items
    }

    func beginDrag(for id: UUID, event: NSEvent) {
        if !selection.contains(id) { select(id, flags: []) }
        let ids = selection
        let options = event.modifierFlags
        let asFiles = options.contains(.option) || store.items(in: ids).count > 1
        let items = accessible(ids, requireFiles: asFiles)
        guard !items.isEmpty else { return }
        let p = canvas.convert(event.locationInWindow, from: nil)
        var drags: [NSDraggingItem] = []
        drags.reserveCapacity(items.count)
        var typeIcons: [String: NSImage] = [:]
        for (index, item) in items.enumerated() {
            let writer = ShelfTransfer.writer(for: item, asFile: asFiles)
            let drag = NSDraggingItem(pasteboardWriter: writer)
            let base = NSRect(x: p.x - 20, y: p.y - 20, width: 40, height: 40)
            let offset = min(CGFloat(index), 3) * 3
            let icon: NSImage
            if index < 4 {
                icon = NSWorkspace.shared.icon(forFile: item.path)
            } else {
                let ext = item.url.pathExtension.lowercased()
                if let cached = typeIcons[ext] { icon = cached }
                else {
                    icon = NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data)
                    typeIcons[ext] = icon
                }
            }
            drag.setDraggingFrame(base.offsetBy(dx: offset, dy: offset), contents: icon)
            drags.append(drag)
        }
        cancelCollapse()
        canvas.draggingIDs = ids
        canvas.dragAllowsMove = prefs.finderDrag && items.allSatisfy { $0.kind == .file }
        canvas.suppressRemoval = options.contains(.shift)
        canvas.internalDrop = false
        let session = canvas.beginDraggingSession(with: drags, event: event, source: canvas)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .stack
    }

    func finishDrag(_ ids: Set<UUID>, operation: NSDragOperation, internalDrop: Bool, keep: Bool) {
        guard !internalDrop, !operation.isEmpty, !operation.contains(.delete) else { return }
        guard !operation.intersection([.copy, .move, .generic, .link]).isEmpty else { return }
        if prefs.removeAfterDrop && !keep {
            _ = change { try store.remove(ids, unlessPinned: true, label: "拖出") }
        }
        if store.groups.isEmpty && !prefs.keepOpen { hide() }
        else {
            if operation.contains(.move) || prefs.finderDrag { refreshReferences(ids) }
            if !prefs.keepOpen { scheduleCollapse(delay: 1.4) }
        }
    }

    func copySelection(asFiles: Bool = false) {
        let items = accessible(selection, requireFiles: asFiles)
        guard !items.isEmpty else { return }
        if ShelfTransfer.copy(items, to: .general, asFiles: asFiles) { flash("已复制到剪贴板") }
        else { flash("复制失败，请重试") }
    }
    func copyPaths() {
        let items = store.items(in: selection)
        guard !items.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(items.map(\.path).joined(separator: "\n"), forType: .string)
        flash("已复制文件路径")
    }
    func reveal() {
        let items = accessible(selection, requireFiles: true)
        if !items.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(items.map(\.url)) }
    }
    func openSelected() {
        let items = accessible(selection, requireFiles: true)
        guard items.count == 1, let item = items.first else { return }
        let url: URL
        if item.kind == .link, let address = item.content, let web = URL(string: address),
           ["http", "https"].contains(web.scheme?.lowercased() ?? "") { url = web }
        else { url = item.url }
        if !NSWorkspace.shared.open(url) { flash("无法打开项目") }
    }

    func saveCopies() {
        let items = accessible(selection, requireFiles: true)
        guard !items.isEmpty, !selecting else { return }
        let chooser = NSOpenPanel()
        chooser.title = "选择保存副本的位置"
        chooser.prompt = "保存到这里"
        chooser.canChooseFiles = false
        chooser.canChooseDirectories = true
        chooser.canCreateDirectories = true
        chooser.allowsMultipleSelection = false
        chooser.level = .floating
        selecting = true
        NSApp.activate(ignoringOtherApps: true)
        chooser.begin { [weak self] reply in
            guard let self else { return }
            self.selecting = false
            guard reply == .OK, let folder = chooser.url else { return }
            self.receiverCount += 1
            self.flash("正在保存副本…", duration: 10)
            self.importQueue.async {
                var errors: [String] = []
                for item in items {
                    do { try FileCopies.copy(item.url, into: folder) }
                    catch { errors.append(item.displayName) }
                }
                let failed = errors.count
                DispatchQueue.main.async {
                    self.receiverCount -= 1
                    if failed > 0 { self.flash("已保存 \(items.count - failed) 项，另有 \(failed) 项失败", duration: 4) }
                    else { self.flash("已保存 \(items.count) 个副本") }
                }
            }
        }
    }

    func preview(_ ids: Set<UUID>) {
        let items = accessible(ids, requireFiles: true)
        guard !items.isEmpty else { return }
        selection = ids
        if previewer == nil { previewer = ShelfPreview(owner: self) }
        previewer?.present(items)
    }
}
