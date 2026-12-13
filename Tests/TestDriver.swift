import AppKit

@MainActor enum TestDriver {
    static var snapshots: [String] = []
    static var passed = 0
    static var app: ShelfController!
    static var root: URL { app.store.root }
    static func log(_ string: String) {
        FileHandle.standardOutput.write(Data((string + "\n").utf8))
    }
    static func check(_ condition: Bool, _ label: String) {
        if !condition { log("FAIL  " + label); exit(1) }
        passed += 1
        log("PASS  " + label)
    }
    static func later(_ after: Double, _ block: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + after, execute: block)
    }
    static func snap(_ name: String) {
        let view = app.backdrop
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let bytes = rep.representation(using: .png, properties: [:]) { try? bytes.write(to: root.appendingPathComponent(name + ".png")) }
        snapshots.append(name)
    }
    static func start(_ controller: ShelfController) {
        app = controller
        controller.panel.appearance = NSAppearance(named: .aqua)
        controller.show(key: false, animate: false)
        later(0.3) {
            snap("01-empty")
            check(controller.prefs.shortcut == .rightOptionL, "默认使用右 Option + L")
            check(!ShelfHotKey.rightOnly(.init(rawValue: 0x80020), code: 58, wasDown: false), "左 Option 不触发")
            check(ShelfHotKey.rightOnly(.init(rawValue: 0x80040), code: 61, wasDown: false), "识别右 Option")
            check(!ShelfHotKey.rightOnly(.init(rawValue: 0x80060), code: 61, wasDown: true), "同时按下左右 Option 时不触发")
            check(!ShelfHotKey.rightOnly([], code: 61, wasDown: true), "松开 Option 时解除按下状态")
            check(controller.panel.isVisible && controller.canvas.bounds.height == 246, "显示空架")
            let store = controller.store
            let folder = root.appendingPathComponent("工作资料")
            try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let sample = folder.appendingPathComponent("项目提纲.txt")
            try! Data(String(repeating: "确认项目分工及时间安排。\n", count: 32).utf8).write(to: sample)
            let image = folder.appendingPathComponent("拾放图标.icns")
            try! FileManager.default.copyItem(at: Bundle.main.url(forResource: "ShelfPocket", withExtension: "icns")!, to:image)
            let items: [ShelfItem] = [.reference(sample), try! store.makeText("https://developer.apple.com/swift/"), try! store.makeText("本周要整理的会议笔记"), .reference(image)]
            _ = controller.addItems(items, stack: false)
            controller.selection = [store.groups[1].id]
            controller.togglePin([store.groups[2].id])
            later(0.24) {
                snap("02-list")
                check(store.count == 4 && controller.canvas.visibleRowCount == 4, "混合内容列表")
                controller.panel.appearance = NSAppearance(named: .darkAqua)
                later(0.2) {
                    snap("03-dark")
                    controller.selectAll()
                    controller.merge()
                    controller.canvas.flash = nil
                    check(store.groups.count == 1 && store.groups[0].pinned, "合并保留固定项")
                    snap("04-stack")
                    controller.collapse()
                    snap("05-tab")
                    check(controller.tucked && controller.panel.frame.width == ShelfCanvas.tabSize.width, "收起到边缘")
                    controller.show(key: false)
                    controller.finishDrag(controller.selection, operation: [], internalDrop: false, keep: false)
                    check(store.count == 4, "取消拖动时保留")
                    controller.finishDrag(controller.selection, operation: .copy, internalDrop: false, keep: false)
                    check(store.count == 4, "成功拖出固定项目时保留")
                    controller.togglePin(controller.selection)
                    controller.finishDrag(controller.selection, operation: .copy, internalDrop: false, keep: true)
                    check(store.count == 4, "临时保留")
                    controller.finishDrag(controller.selection, operation: .copy, internalDrop: false, keep: false)
                    check(store.count == 0 && !controller.panel.isVisible, "成功拖出未固定项目后清空并隐藏")
                    controller.undo()
                    controller.canvas.flash = nil
                    check(store.count == 4 && controller.panel.isVisible, "撤销拖出")
                    controller.selectAll()
                    controller.split()
                    check(store.groups.count == 4, "拆分所选项目")
                    controller.selection = [store.groups[0].id]
                    controller.preview(controller.selection)
                    later(0.4) {
                        check(controller.previewer?.isOpen == true, "快速查看窗口")
                        controller.previewer?.close()
                        controller.panel.appearance = NSAppearance(named: .aqua)
                        controller.clear()
                        controller.canvas.flash = nil
                        let many: [ShelfItem] = (0..<1000).map { ShelfItem(kind: .text, path: sample.path, content: "测试条目 \($0)") }
                        _ = controller.addItems(many, stack: false)
                        controller.selection = []
                        later(0.1) {
                            check(controller.canvas.visibleRowCount <= 10 && store.count == 1000, "千项列表按可见范围创建视图")
                            controller.canvas.scrollTo(999)
                            later(0.14) {
                                snap("06-long")
                                check(controller.canvas.visibleIDs.contains(store.groups.last!.id), "滚动至最后一项")
                                check(controller.canvas.visibleRowCount <= 10, "离开屏幕后释放视图")
                                exerciseSearch()
                            }
                        }
                    }
                }
            }
        }
    }

    static func exerciseSearch() {
        let finder = app.canvas.find
        finder.start()
        finder.field.stringValue = "条目 980"
        finder.search()
        later(0.24) {
            snap("07-search")
            check(finder.ids.count == 1 && app.selection.contains(app.store.groups[980].id), "查找定位到第 981 项")
            finder.field.stringValue = "条目 99"
            finder.search()
            later(0.25) {
                check(finder.ids.count == 11, "查找多个相同前缀")
                finder.move(1)
                check(app.selection.contains(app.store.groups[990].id), "向下查找")
                finder.end()
                app.clear()
                app.canvas.flash = nil
                exerciseBatch()
            }
        }
    }
    static func exerciseBatch() {
        let batch = root.appendingPathComponent("Batch")
        try! FileManager.default.createDirectory(at: batch, withIntermediateDirectories: true)
        let urls = (0..<1000).map { batch.appendingPathComponent("文件 \($0).txt") }
        for url in urls { try! Data([42]).write(to: url) }
        let start = Date()
        app.addFiles(urls)
        log("Main thread addFiles returned in " + String(format: "%.2f ms", Date().timeIntervalSince(start) * 1000))
        checkBatch(start: start, ticks: 0)
    }

    static func checkBatch(start: Date, ticks: Int) {
        let elapsed = Date().timeIntervalSince(start)
        if app.store.count == 1000 {
            log("1000 files ready " + String(format: "%.2f ms", elapsed * 1000) + " · main run loop ticks \(ticks)")
            check(app.store.groups.count == 1 && ticks >= 1, "生成一千个文件的位置记录时主线程可响应")
            exerciseImage()
            return
        }
        checkDeadline(elapsed)
        later(0.01) { checkBatch(start: start, ticks: ticks + 1) }
    }

    static func checkDeadline(_ elapsed: Double) {
        if elapsed > 12 { check(false, "批量导入超时") }
    }

    static func exerciseImage() {
        app.clear()
        app.hide()
        let board = NSPasteboard.withUniqueName()
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2560, pixelsHigh: 1440, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        board.setData(bitmap.representation(using: .tiff, properties: [:])!, forType: .tiff)
        let start = Date()
        app.detectedDrag(NSScreen.main!)
        check(app.receive(board, allowPromises: true), "接收 2560 × 1440 图片")
        app.externalDragFinished()
        board.releaseGlobally()
        log("Image input return " + String(format: "%.2f ms",Date().timeIntervalSince(start)*1000))
        later(0.8) {
            check(app.store.groups.first?.items.first?.kind == .image, "异步转换截图")
            check(app.panel.isVisible, "在接收后收到鼠标松开通知时保持展开")
            app.clear()
            app.hide()
            app.detectedDrag(NSScreen.main!)
            app.externalDragFinished()
            let textBoard = NSPasteboard.withUniqueName()
            textBoard.setString("拖入测试文字", forType:.string)
            check(app.receive(textBoard, allowPromises:true), "接收文字")
            textBoard.releaseGlobally()
            later(0.3) {
                check(app.panel.isVisible && app.store.count == 1, "在接收前收到松开通知时保持展开")
                app.clear()
                app.hide()
                app.detectedDrag(NSScreen.main!)
                app.externalDragFinished()
                later(0.3) {
                    check(!app.panel.isVisible, "在别处完成拖动则恢复隐藏")
                    log("PASS · \(passed) UI checks")
                    NSApp.terminate(nil)
                }
            }
        }
    }
}
