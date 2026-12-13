import AppKit
import Foundation

/// 在菜单栏应用内托管拾放。宿主从启动到退出持有这个对象，不需要另起进程。
@MainActor public final class ShifangFeature: NSObject {
    static let identifier = "local.shifang.DropShelf"
    static let showNotification = Notification.Name(identifier + ".show")
    private let directory: URL?
    private let settings: UserDefaults?
    private let standaloneID: String
    private let testing: Bool
    private var observing = false
    private var recovery: DispatchWorkItem?
    private var retries = 0
    private var runningApps: NSKeyValueObservation?
    private var independentRunning = false
    private(set) var controller: ShelfController?
    private(set) var startupError: Error?

    public override init() {
        directory = nil
        settings = nil
        standaloneID = Self.identifier
        testing = false
        super.init()
    }

    init(testRoot: URL, defaults: UserDefaults, standaloneID: String = "local.shifang.fixture.\(UUID().uuidString)") {
        directory = testRoot
        settings = defaults
        self.standaloneID = standaloneID
        testing = true
        super.init()
    }

    /// 只启用手势和快捷键，不弹出窗口，也不向宿主插入菜单或状态栏图标。
    public func start() {
        guard !observing else { return }
        observing = true
        retries = 0
        // LSUIElement 应用退出时系统不发送普通退出通知。只在运行列表变化时重新判断。
        runningApps = NSWorkspace.shared.observe(\.runningApplications, options: []) { @Sendable [weak self] _, _ in
            DispatchQueue.main.async { [weak self] in self?.reconsider() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(reconsider), name: NSWorkspace.didWakeNotification, object: nil)
        if !testing {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(raiseShelf), name: Self.showNotification, object: nil)
        }
        reconsider()
    }

    /// 宿主可以从自己的菜单调用这个入口。独立版运行时由独立版响应。
    public func show() {
        guard observing else { return }
        if controller == nil { reconsider() }
        if let controller { controller.show(); return }
        if independentRunning || (startupError as? ShelfError) == .inUse {
            DistributedNotificationCenter.default().postNotificationName(
                Self.showNotification, object: nil, userInfo: nil, deliverImmediately: true)
            return
        }
        if let startupError {
            let alert = NSAlert()
            alert.messageText = "暂存架暂时不可用"
            alert.informativeText = startupError.localizedDescription
            alert.runModal()
        }
    }

    public func stop() {
        guard observing else { return }
        observing = false
        recovery?.cancel()
        recovery = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        runningApps?.invalidate()
        runningApps = nil
        independentRunning = false
        closeController()
    }

    @objc private func raiseShelf() { controller?.show() }
    @objc private func reconsider() {
        guard observing else { return }
        let active = NSRunningApplication.runningApplications(withBundleIdentifier: standaloneID)
            .contains { !$0.isTerminated && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        if independentRunning != active { retries = 0 }
        independentRunning = active
        reconcile()
    }

    private func recheck(after delay: TimeInterval) {
        recovery?.cancel()
        let next = DispatchWorkItem { [weak self] in self?.reconsider() }
        recovery = next
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: next)
    }

    private func closeController() {
        controller?.stop()
        controller = nil
    }

    func reconcile() {
        guard observing else { return }
        guard !independentRunning else {
            if let controller, controller.receiverCount > 0 || !controller.canvas.draggingIDs.isEmpty {
                recheck(after: 0.25)
                return
            }
            closeController()
            return
        }
        guard controller == nil else { return }
        do {
            let location = try directory ?? ShelfStorage.location()
            let store = try ShelfStore(root: location, exclusive: true)
            let defaults = settings ?? UserDefaults(suiteName: Self.identifier)
            guard let defaults else { throw ShelfError.inaccessible }
            let shelf = ShelfController(store: store, prefs: Preferences(defaults), testing: testing, embedded: true)
            controller = shelf
            startupError = nil
            retries = 0
            store.pruneAttachments(olderThan: Date(timeIntervalSinceNow: -86400))
        } catch {
            startupError = error
            if case ShelfError.inUse = error, !testing, retries < 3 {
                // 进程刚退出时，系统通知可能先于文件锁释放。
                retries += 1
                recheck(after: Double(retries) * 0.25)
            }
        }
    }

    isolated deinit { stop() }
}
