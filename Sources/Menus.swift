import AppKit
import ServiceManagement
import UniformTypeIdentifiers

extension ShelfController {
    func key(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let command = flags.contains(.command)
        let shift = flags.contains(.shift)
        if command {
            switch event.keyCode {
            case 0: selectAll()
            case 3: canvas.find.start()
            case 8: flags.contains(.option) ? copyPaths() : copySelection()
            case 9: paste()
            case 12: quitOrHide()
            case 13: hide()
            case 15: reveal()
            case 31: chooseFiles()
            case 1: saveCopies()
            case 35: togglePin(selection)
            case 5: shift ? split() : merge()
            case 6: shift ? redo() : undo()
            case 51, 117: shift ? clear() : remove(selection)
            case 43: openMenu()
            default: return false
            }
            return true
        }
        switch event.keyCode {
        case 53: hide()
        case 49:
            if selection.isEmpty, let id = store.groups.first?.id { select(id, flags: []) }
            preview(selection)
        case 36, 76: openSelected()
        case 51, 117: remove(selection)
        case 125: navigate(1, flags: flags)
        case 126: navigate(-1, flags: flags)
        default: return false
        }
        return true
    }

    func openMenu() {
        menuActive = true
        cancelCollapse()
        let button = canvas.menuButton
        mainMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: button.isFlipped ? button.bounds.maxY : button.bounds.minY), in: button)
        menuActive = false
    }

    func contextMenu() -> NSMenu {
        let menu = NSMenu(title: "项目")
        menu.autoenablesItems = false
        let selected = store.selected(selection)
        let single = selected.count == 1 && selected[0].items.count == 1
        let pin = selected.allSatisfy(\.pinned)
        menu.item("快速查看", "eye", key: " ", flags: []) { [weak self] in
            guard let self else { return }
            self.preview(self.selection)
        }
        if single {
            menu.item("打开", "arrow.up.right.square", key: "\r", flags: []) { [weak self] in self?.openSelected() }
        }
        menu.item("在访达中显示", "magnifyingglass", key: "r") { [weak self] in self?.reveal() }
        menu.addItem(.separator())
        menu.item("复制", "doc.on.doc", key: "c") { [weak self] in self?.copySelection() }
        if selected.contains(where: { $0.items.contains(where: { $0.isTextual || $0.kind == .image }) }) {
            menu.item("以文件形式复制", "doc") { [weak self] in self?.copySelection(asFiles: true) }
        }
        menu.item("复制路径", "link", key: "c", flags: [.command, .option]) { [weak self] in self?.copyPaths() }
        menu.item("保存副本到…", "square.and.arrow.down", key: "s") { [weak self] in self?.saveCopies() }
        menu.addItem(.separator())
        menu.item(pin ? "取消固定" : "固定到暂存架", pin ? "pin.slash" : "pin", key: "p") { [weak self] in
            guard let self else { return }
            self.togglePin(self.selection)
        }
        if selected.count > 1 {
            menu.item("合并为一组", "square.stack.3d.up", key: "g") { [weak self] in self?.merge() }
        }
        if selected.contains(where: { $0.items.count > 1 }) {
            menu.item("拆分项目", "rectangle.split.3x1", key: "g", flags: [.command, .shift]) { [weak self] in self?.split() }
        }
        menu.addItem(.separator())
        menu.item("从暂存架移除", "xmark.circle", key: "\u{8}", flags: []) { [weak self] in
            guard let self else { return }
            self.remove(self.selection)
        }
        return menu
    }

    func mainMenu() -> NSMenu {
        let menu = NSMenu(title: "拾放")
        menu.autoenablesItems = false
        let open = panel.isVisible && !tucked
        let suffix = prefs.shortcut == .off ? "" : "     " + prefs.shortcut.title
        menu.item((open ? "隐藏暂存架" : "显示暂存架") + suffix, open ? "eye.slash" : "tray") { [weak self] in self?.toggle() }
        menu.item("添加文件或文件夹…", "folder.badge.plus", key: "o") { [weak self] in self?.chooseFiles() }
        menu.item("粘贴到暂存架", "doc.on.clipboard", key: "v") { [weak self] in self?.paste() }
        menu.addItem(.separator())
        menu.item("撤销" + (store.undoStack.last?.label ?? ""), "arrow.uturn.backward", key: "z", enabled: !store.undoStack.isEmpty) { [weak self] in self?.undo() }
        if let name = store.redoStack.last?.label {
            menu.item("重做" + name, "arrow.uturn.forward", key: "z", flags: [.command, .shift]) { [weak self] in self?.redo() }
        }
        if !store.groups.isEmpty {
            menu.item("查找项目", "magnifyingglass", key: "f") { [weak self] in self?.canvas.find.start() }
            menu.item("全选", "checkmark.circle", key: "a") { [weak self] in self?.selectAll() }
            if selection.count > 1 { menu.item("合并所选项目", "square.stack.3d.up", key: "g") { [weak self] in self?.merge() } }
            if store.selected(selection).contains(where: { $0.items.count > 1 }) {
                menu.item("拆分所选项目", "rectangle.split.3x1", key: "g", flags: [.command, .shift]) { [weak self] in self?.split() }
            }
            menu.item("清空未固定项目", "trash", enabled: store.unpinnedCount > 0) { [weak self] in self?.clear() }
        }
        menu.addItem(.separator())
        menu.item("保持展开", "pin", checked: prefs.keepOpen) { [weak self] in
            guard let self else { return }
            self.prefs.keepOpen.toggle()
            if self.prefs.keepOpen { self.show() }
        }
        menu.branch("显示方式", icon: "rectangle.on.rectangle") { m in
            for mode in ShowMode.allCases {
                m.item(mode.title, checked: prefs.showMode == mode) { [weak self] in self?.prefs.showMode = mode }
            }
            m.addItem(.separator())
            for side in ShelfEdge.allCases {
                m.item(side.title, checked: prefs.edge == side) { [weak self] in
                    guard let self else { return }
                    self.prefs.edge = side
                    self.position(on: self.activeScreen, animate: true)
                    self.canvas.refresh()
                }
            }
            m.item("恢复到屏幕中间高度") { [weak self] in
                guard let self else { return }
                self.prefs.heightFraction = 0.5
                self.position(on: self.activeScreen, animate: true)
            }
            m.addItem(.separator())
            for mode in AppearanceMode.allCases {
                m.item(mode.title, checked: prefs.appearance == mode) { [weak self] in
                    self?.prefs.appearance = mode
                    self?.panel.appearance = mode.value
                    self?.canvas.needsDisplay = true
                }
            }
            m.item("显示文件缩略图", checked: prefs.showPreviews) { [weak self] in
                self?.prefs.showPreviews.toggle()
                self?.canvas.resetRows()
            }
        }
        menu.branch("拖放设置", icon: "cursorarrow.motionlines") { m in
            m.item("同时拖入多个文件时自动成组", checked: prefs.stackFiles) { [weak self] in self?.prefs.stackFiles.toggle() }
            m.item("拖出成功后移除未固定项目", checked: prefs.removeAfterDrop) { [weak self] in self?.prefs.removeAfterDrop.toggle() }
            m.addItem(.separator())
            m.item("拖出时仅复制", checked: !prefs.finderDrag) { [weak self] in
                self?.prefs.finderDrag = false
                self?.canvas.needsDisplay = true
            }
            m.item("允许访达移动原件（⌥ 复制）", checked: prefs.finderDrag) { [weak self] in
                self?.prefs.finderDrag = true
                self?.canvas.needsDisplay = true
            }
        }
        menu.branch("显示与隐藏快捷键", icon: "keyboard") { m in
            for key in Shortcut.allCases {
                m.item(key.title, checked: key == prefs.shortcut) { [weak self] in
                    guard let self, key != self.prefs.shortcut else { return }
                    if self.hotKey.set(key) { self.prefs.shortcut = key; self.canvas.needsDisplay = true }
                    else {
                        self.show()
                        self.flash("该快捷键已被占用，原设置保持不变", duration: 3)
                    }
                }
            }
        }
        menu.branch("忽略这些应用的拖动", icon: "nosign") { m in
            m.item("添加应用…", "plus") { [weak self] in self?.chooseIgnoredApp() }
            if !prefs.ignoredApps.isEmpty {
                m.addItem(.separator())
                m.item("点按名称可取消忽略", enabled: false) {}
                for (id, label) in prefs.ignoredApps.sorted(by: { $0.value < $1.value }) {
                    m.item(label, "minus.circle") { [weak self] in self?.prefs.ignoredApps.removeValue(forKey: id) }
                }
            }
        }
        if !debugMode && !embedded {
            let login = SMAppService.mainApp.status
            menu.item("登录时启动", "power", checked: login == .enabled || login == .requiresApproval) { [weak self] in self?.toggleLogin() }
        }
        menu.addItem(.separator())
        menu.item("使用说明", "questionmark.circle") { [weak self] in self?.help() }
        if !embedded { menu.item("退出拾放", "power", key: "q") { NSApp.terminate(nil) } }
        return menu
    }

    func toggleLogin() {
        do {
            let service = SMAppService.mainApp
            switch service.status {
            case .enabled, .requiresApproval: try service.unregister()
            default:
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            show()
            flash("设置失败，请在系统设置的登录项中添加拾放", duration: 4)
        }
    }

    func chooseIgnoredApp() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.applicationBundle]
        picker.allowsMultipleSelection = true
        picker.canChooseDirectories = false
        picker.canChooseFiles = true
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        picker.prompt = "忽略拖动"
        picker.title = "从这些应用拖动时，不自动显示暂存架"
        picker.level = .floating
        selecting = true
        NSApp.activate(ignoringOtherApps: true)
        picker.begin { [weak self] reply in
            guard let self else { return }
            self.selecting = false
            if reply == .OK {
                for app in picker.urls {
                    guard let bundle = Bundle(url: app)?.bundleIdentifier else { continue }
                    self.prefs.ignoredApps[bundle] = app.deletingPathExtension().lastPathComponent
                }
            }
        }
    }
    func help() {
        let alert = NSAlert()
        alert.messageText = "拾放 · 文件暂存架"
        let access = embedded ? "在暂存架上点“…”可修改设置。" : "点击菜单栏托盘可显示或隐藏，右键点击可修改设置。"
        alert.icon = artwork
        alert.informativeText = """
        把文件、图片、文字或链接拖进暂存架。切到目标应用后，再把项目拖出去。暂存只记录原文件的位置，清空不会删除原文件。

        按空格或双击可预览。按住 ⌘ 点选多个项目，右键可合并、拆分、固定或保存副本。按住 ⇧ 拖出可保留项目，按住 ⌥ 可把文字或链接拖成文件。

        拖动标题栏可调整位置。\(access)⎋ 隐藏，⌘Z 撤销，⌘V 粘贴。

        数据保存在这台 Mac 上。拾放只在你选择粘贴时读取剪贴板。
        """
        alert.addButton(withTitle: "知道了")
        alert.window.level = .floating
        selecting = true
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        selecting = false
    }
}
