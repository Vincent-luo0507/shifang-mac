import AppKit

@main @MainActor
enum EmbeddedTests {
    static var passed = 0
    static func expect(_ ok: @autoclosure () -> Bool, _ message: String) {
        guard ok() else { fatalError(message) }
        passed += 1
    }

    static func main() async throws {
        guard CommandLine.arguments.count == 3 else { exit(64) }
        let temp = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            .appendingPathComponent("Shifang-\(UUID().uuidString)")
        let name = "local.shifang.embedded.tests.\(UUID().uuidString)"
        let prefs = UserDefaults(suiteName: name)!
        defer {
            prefs.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: temp)
        }
        let nsApp = NSApplication.shared
        nsApp.setActivationPolicy(.prohibited)
        let originalMenu = NSMenu(title: "Host")
        nsApp.mainMenu = originalMenu
        let feature = ShifangFeature(testRoot: temp, defaults: prefs, standaloneID: CommandLine.arguments[2])
        let other = ShifangFeature(testRoot: temp, defaults: prefs)
        feature.start()
        guard let c = feature.controller else { fatalError("未能启动测试宿主") }
        expect(c.embedded && !c.panel.isVisible, "启动时不弹窗")
        expect(c.status == nil && nsApp.mainMenu === originalMenu, "不创建额外状态栏或修改宿主菜单")
        expect(c.prefs.shortcut == .rightOptionL, "沿用右 Option + L")
        feature.start()
        expect(feature.controller === c, "重复启动不重复注册")
        let entries = c.mainMenu().items.map(\.title)
        expect(!entries.contains("退出拾放") && !entries.contains("登录时启动"), "不提供宿主退出和登录项开关")
        let testFile = temp.appendingPathComponent("fixture.txt")
        try Data("One".utf8).write(to: testFile)
        let ids = try c.store.add([.reference(testFile)], stack: false)
        try c.store.pin(ids, value: true)
        let finder = c.canvas.find
        finder.isHidden = false
        finder.field.stringValue = "not present"
        finder.search()
        finder.field.stringValue = "fixture"
        finder.search()
        for _ in 0..<50 {
            if Set(finder.ids) == ids { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        expect(Set(finder.ids) == ids && c.selection == ids, "后台查找以最后一次输入为准")
        finder.end()
        expect(finder.isHidden && finder.ids.isEmpty, "结束查找清除匹配结果")
        other.start()
        expect(other.controller == nil, "同一目录不容许第二个写入者")
        expect((other.startupError as? ShelfError) == .inUse, "锁冲突可识别")
        c.quitOrHide()
        expect(!c.panel.isVisible && !c.stopped, "在内置版请求退出只隐藏窗口")
        c.finishDrag(ids, operation: .copy, internalDrop: true, keep: false)
        expect(c.store.count == 1, "应用内排序不移除项目")
        feature.stop()
        expect(c.stopped && feature.controller == nil, "停止后解除占用")
        do {
            try c.store.remove(ids)
            fatalError("已交接的控制器仍在写入")
        } catch ShelfError.inUse { passed += 1 }
        other.reconcile()
        expect(other.controller?.store.groups.first?.pinned == true, "交接后恢复固定状态")
        other.stop()
        let standalone = try ShelfStore(root: temp, exclusive: true)
        let note = try standalone.makeText("只在测试目录中的文字")
        try standalone.add([note], stack: false)
        standalone.close()
        feature.start()
        expect(feature.controller?.store.count == 2, "读取独立版新增记录")
        expect(feature.controller?.store.items(in: ids).first?.path == testFile.path, "文件引用保持不变")
        // 启动一个真实的无窗口进程，覆盖独立版加入、退出和内置版恢复三个步骤。
        let fixture = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("Accessory.app")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.environment = ["SHIFANG_TEST_DIRECTORY": temp.path]
        let helper = try await NSWorkspace.shared.openApplication(at: fixture, configuration: config)
        expect(helper.bundleIdentifier == CommandLine.arguments[2], "测试进程独立启动")
        for _ in 0..<100 {
            if feature.controller == nil { break }
            try await Task.sleep(for: .milliseconds(35))
        }
        expect(feature.controller == nil, "无窗口独立版运行时，内置版让出数据锁")
        let during = try ShelfStore(root: temp, exclusive: true)
        try during.pin(ids, value: false)
        during.close()
        try Data().write(to: temp.appendingPathComponent("stop-fixture"))
        for _ in 0..<140 {
            if feature.controller != nil && helper.isTerminated { break }
            try await Task.sleep(for: .milliseconds(35))
        }
        expect(helper.isTerminated && feature.controller != nil, "无窗口进程退出后自动接管")
        expect(feature.controller?.store.selected(ids).first?.pinned == false, "接管前重新加载独立版改动")
        feature.stop()
        feature.stop()
        expect(nsApp.mainMenu === originalMenu, "宿主菜单保持不变")
        print("PASS · \(passed) embedded integration checks")
    }
}
