import AppKit

// 测试用后台应用仅用于验证 LSUIElement 生命周期，不读用户数据，不创建窗口。
@main @MainActor final class Fixture: NSObject, NSApplicationDelegate {
    static func main() {
        guard let folder = ProcessInfo.processInfo.environment["SHIFANG_TEST_DIRECTORY"],
              Bundle.main.bundleIdentifier?.hasPrefix("local.shifang.fixture.") == true else { exit(64) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = Fixture()
        app.delegate = delegate
        let stop = URL(fileURLWithPath: folder).appendingPathComponent("stop-fixture")
        let until = Date(timeIntervalSinceNow: 12)
        let timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
            if FileManager.default.fileExists(atPath: stop.path) || Date() > until {
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
        }
        withExtendedLifetime((delegate, timer)) { app.run() }
    }
}
