import AppKit
import Foundation

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: ShelfController?
    var earlyURLs: [URL] = []
    var ready = false
    static let bundleID = Bundle.main.bundleIdentifier ?? "local.shifang.DropShelf"
    static let showNotification = Notification.Name(bundleID + ".show")

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        #if !TESTING
        if let other = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first(where: {
            $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated
        }) {
            DistributedNotificationCenter.default().postNotificationName(Self.showNotification, object: nil, userInfo: nil, deliverImmediately: true)
            if let location = other.bundleURL, !earlyURLs.isEmpty {
                NSWorkspace.shared.open(earlyURLs, withApplicationAt: location, configuration: NSWorkspace.OpenConfiguration())
            }
            NSApp.terminate(nil)
            return
        }
        #endif
        prepareController(retries: 15)
    }

    private var finishedLaunching = false
    private func prepareController(retries: Int) {
        do {
            let folder: URL
            let prefs: Preferences
            #if TESTING
            guard let path = ProcessInfo.processInfo.environment["SHELF_TEST_ROOT"] else {
                NSApp.terminate(nil)
                return
            }
            folder = URL(fileURLWithPath: path, isDirectory: true)
            let defaults = UserDefaults(suiteName: "local.shifang.tests.\(ProcessInfo.processInfo.processIdentifier)")!
            prefs = Preferences(defaults)
            let testing = true
            #else
            folder = try ShelfStorage.location()
            prefs = Preferences()
            let testing = false
            #endif
            let store = try ShelfStore(root: folder, exclusive: true)
            let app = ShelfController(store: store, prefs: prefs, testing: testing)
            self.controller = app
            #if !TESTING
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(show), name: Self.showNotification, object: nil)
            NSApp.servicesProvider = self
            #endif
            if finishedLaunching { presentInitialState() }
        } catch ShelfError.inUse {
            if retries > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    self?.prepareController(retries: retries - 1)
                }
                return
            }
            DistributedNotificationCenter.default().postNotificationName(Self.showNotification, object: nil, userInfo: nil, deliverImmediately: true)
            NSApp.terminate(nil)
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "拾放无法打开暂存记录"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        finishedLaunching = true
        presentInitialState()
    }
    private func presentInitialState() {
        guard let controller, !ready else { return }
        ready = true
        #if TESTING
        TestDriver.start(controller)
        #else
        let store = controller.store
        store.pruneAttachments(olderThan: Date(timeIntervalSinceNow: -24 * 60 * 60))
        if earlyURLs.isEmpty {
            controller.show(key: false)
            controller.refreshUI()
        } else {
            controller.addFiles(earlyURLs)
            earlyURLs = []
        }
        #endif
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.show()
        return true
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        if ready { controller?.addFiles(files) }
        else { earlyURLs.append(contentsOf: files) }
    }
    @objc func show() { controller?.show() }
    @objc func addToShelf(_ board: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard controller?.receive(board, allowPromises: false) == true else {
            error.pointee = "未找到可以暂存的内容。"
            return
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) {
        controller?.stop()
        DistributedNotificationCenter.default().removeObserver(self)
    }
}

@main
enum DropShelfApplication {
    @MainActor static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}
