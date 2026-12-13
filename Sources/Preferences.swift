import AppKit
import Carbon.HIToolbox
import IOKit.hidsystem

enum ShelfEdge: String, CaseIterable {
    case left, right
    var title: String { self == .left ? "屏幕左侧" : "屏幕右侧" }
}

enum AppearanceMode: String, CaseIterable {
    case automatic, light, dark
    var title: String {
        switch self { case .automatic: return "跟随系统"; case .light: return "浅色"; case .dark: return "深色" }
    }
    var value: NSAppearance? {
        switch self { case .automatic: return nil; case .light: return NSAppearance(named: .aqua); case .dark: return NSAppearance(named: .darkAqua) }
    }
}

enum ShowMode: String, CaseIterable {
    case start, near, manual
    var title: String {
        switch self {
        case .start: return "开始拖动时"
        case .near: return "拖到屏幕边缘时"
        case .manual: return "仅手动打开"
        }
    }
}

enum Shortcut: String, CaseIterable {
    case rightOptionL, controlOptionY, controlOptionSpace, commandOptionY, f5, off
    var title: String {
        switch self {
        case .rightOptionL: return "右 Option + L"
        case .controlOptionY: return "⌃⌥Y"
        case .controlOptionSpace: return "⌃⌥空格"
        case .commandOptionY: return "⌘⌥Y"
        case .f5: return "F5"
        case .off: return "关闭"
        }
    }
    var key: UInt32 {
        switch self {
        case .rightOptionL: return UInt32(kVK_ANSI_L)
        case .controlOptionY, .commandOptionY: return UInt32(kVK_ANSI_Y)
        case .controlOptionSpace: return UInt32(kVK_Space)
        case .f5: return UInt32(kVK_F5)
        case .off: return 0
        }
    }
    var flags: UInt32 {
        switch self {
        case .rightOptionL: return UInt32(optionKey)
        case .controlOptionSpace, .controlOptionY: return UInt32(controlKey | optionKey)
        case .commandOptionY: return UInt32(cmdKey | optionKey)
        default: return 0
        }
    }
}

final class Preferences {
    let defaults: UserDefaults
    init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: ["removeAfterDrop": true, "stackFiles": true, "keepOpen": false, "heightFraction": 0.5,
                                     "finderDrag": false, "showPreviews": true])
    }

    var ignoredApps: [String: String] {
        get { defaults.dictionary(forKey: "ignoredApps") as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: "ignoredApps") }
    }
    var edge: ShelfEdge {
        get { ShelfEdge(rawValue: defaults.string(forKey: "edge") ?? "") ?? .right }
        set { defaults.set(newValue.rawValue, forKey: "edge") }
    }
    var heightFraction: CGFloat {
        get { max(0, min(1, CGFloat(defaults.double(forKey: "heightFraction")))) }
        set { defaults.set(Double(max(0, min(1, newValue))), forKey: "heightFraction") }
    }
    var showMode: ShowMode {
        get { ShowMode(rawValue: defaults.string(forKey: "showMode") ?? "") ?? .start }
        set { defaults.set(newValue.rawValue, forKey: "showMode") }
    }
    var shortcut: Shortcut {
        get { Shortcut(rawValue: defaults.string(forKey: "shortcut") ?? "") ?? .rightOptionL }
        set { defaults.set(newValue.rawValue, forKey: "shortcut") }
    }
    var appearance: AppearanceMode {
        get { AppearanceMode(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .automatic }
        set { defaults.set(newValue.rawValue, forKey: "appearance") }
    }
    var removeAfterDrop: Bool {
        get { defaults.bool(forKey: "removeAfterDrop") }
        set { defaults.set(newValue, forKey: "removeAfterDrop") }
    }
    var stackFiles: Bool {
        get { defaults.bool(forKey: "stackFiles") }
        set { defaults.set(newValue, forKey: "stackFiles") }
    }
    var keepOpen: Bool {
        get { defaults.bool(forKey: "keepOpen") }
        set { defaults.set(newValue, forKey: "keepOpen") }
    }
    var finderDrag: Bool {
        get { defaults.bool(forKey: "finderDrag") }
        set { defaults.set(newValue, forKey: "finderDrag") }
    }
    var showPreviews: Bool {
        get { defaults.bool(forKey: "showPreviews") }
        set { defaults.set(newValue, forKey: "showPreviews") }
    }
}

/// 系统的普通全局快捷键无法区分左右 Option。
/// 左 Option 按下时临时注销 ⌥L。收到快捷键后再核对设备标志，避免将左键当成右键。
@MainActor final class ShelfHotKey {
    private var key: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var rightMonitor: Any?
    private var localMonitor: Any?
    private var rightIsDown = false
    private var active: Shortcut = .off
    private var lastFire: TimeInterval = 0
    private var conflictShown = false
    var pressed: (() -> Void)?
    var conflict: (() -> Void)?

    init() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == 0x53484647, id.id == 1 else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<ShelfHotKey>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { owner.fire() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    private func fire() {
        let now = ProcessInfo.processInfo.systemUptime
        guard active != .off, now - lastFire > 0.16 else { return }
        if active == .rightOptionL {
            let flags = NSEvent.ModifierFlags(rawValue: UInt(CGEventSource.flagsState(.combinedSessionState).rawValue))
            guard Self.rightOnly(flags, code: 0, wasDown: rightIsDown) else { return }
        }
        lastFire = now
        pressed?()
    }
    private func register(_ shortcut: Shortcut) -> EventHotKeyRef? {
        guard handler != nil, shortcut != .off else { return nil }
        var result: EventHotKeyRef?
        let status = RegisterEventHotKey(shortcut.key, shortcut.flags, EventHotKeyID(signature: 0x53484647, id: 1),
                                         GetApplicationEventTarget(), 0, &result)
        return status == noErr ? result : nil
    }
    private func unregister() {
        if let key { UnregisterEventHotKey(key) }
        key = nil
    }
    private func unwatch() {
        if let rightMonitor { NSEvent.removeMonitor(rightMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        rightMonitor = nil
        localMonitor = nil
        rightIsDown = false
    }

    static func rightOnly(_ flags: NSEvent.ModifierFlags, code: UInt16, wasDown: Bool) -> Bool {
        guard flags.contains(.option) else { return false }
        let right = flags.rawValue & UInt(NX_DEVICERALTKEYMASK) != 0
        let left = flags.rawValue & UInt(NX_DEVICELALTKEYMASK) != 0
        if right || left { return right && !left }
        if code == kVK_RightOption { return true }
        if code == kVK_Option { return false }
        return wasDown
    }

    private func flagsChanged(_ event: NSEvent) {
        guard active == .rightOptionL else { return }
        rightIsDown = Self.rightOnly(event.modifierFlags, code: event.keyCode, wasDown: rightIsDown)
        let leftFlag = event.modifierFlags.rawValue & UInt(NX_DEVICELALTKEYMASK) != 0
        let pause = event.modifierFlags.contains(.option) && (leftFlag || !rightIsDown)
        if pause {
            unregister()
        } else {
            restoreRegistration()
        }
    }

    private func restoreRegistration() {
        guard active == .rightOptionL, key == nil else { return }
        key = register(.rightOptionL)
        if key == nil && !conflictShown { conflictShown = true; conflict?() }
    }

    func resetMomentary() {
        guard active == .rightOptionL else { return }
        let flags = NSEvent.ModifierFlags(rawValue: UInt(CGEventSource.flagsState(.combinedSessionState).rawValue))
        rightIsDown = Self.rightOnly(flags, code: 0, wasDown: false)
        if flags.contains(.option) && !rightIsDown { unregister() }
        else { restoreRegistration() }
    }

    func set(_ shortcut: Shortcut) -> Bool {
        if active == shortcut { return true }
        var next: EventHotKeyRef?
        if shortcut != .off {
            next = register(shortcut)
            guard next != nil else { return false }
        }
        unregister()
        unwatch()
        active = shortcut
        conflictShown = false
        if shortcut == .rightOptionL {
            key = next
            rightMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                self?.flagsChanged(event)
            }
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                self?.flagsChanged(event)
                return event
            }
            if rightMonitor == nil || localMonitor == nil {
                unregister()
                unwatch()
                active = .off
                return false
            }
            resetMomentary()
            return true
        }
        key = next
        return true
    }

    isolated deinit {
        unwatch()
        unregister()
        if let handler { RemoveEventHandler(handler) }
    }
}
