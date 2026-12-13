import AppKit
import QuickLookThumbnailing
import UniformTypeIdentifiers

@MainActor final class ThumbCache {
    static let shared = ThumbCache()
    private let icons = NSCache<NSString, NSImage>()
    init() { icons.countLimit = 120 }
    func key(_ url: URL) -> String {
        let time = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
        return (url.path + "@\(time)")
    }
    func load(_ url: URL, completion: @escaping @MainActor @Sendable (NSImage) -> Void) -> QLThumbnailGenerator.Request? {
        guard let type = UTType(filenameExtension: url.pathExtension),
              type.conforms(to: .image) || type.conforms(to: .pdf) || type.conforms(to: .movie) else { return nil }
        let cacheKey = key(url)
        if let loaded = icons.object(forKey: cacheKey as NSString) { completion(loaded); return nil }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: NSSize(width: 48, height: 48), scale: 2, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] rep, _ in
            guard let pixels = rep?.cgImage else { return }
            DispatchQueue.main.async {
                let image = NSImage(cgImage: pixels, size: NSSize(width: pixels.width / 2, height: pixels.height / 2))
                self?.icons.setObject(image, forKey: cacheKey as NSString)
                completion(image)
            }
        }
        return request
    }
}

func fileDetail(_ item: ShelfItem) -> String {
    switch item.kind {
    case .link: return item.content ?? "链接"
    case .text: return "文字  ·  \(item.content?.count ?? 0) 个字符"
    default:
        let info = try? item.url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey, .isPackageKey])
        let parent = item.url.deletingLastPathComponent()
        let folderName = NSHomeDirectory() == parent.path ? "个人文件夹" : parent.lastPathComponent
        let detail: String
        if info?.isDirectory == true {
            detail = info?.isPackage == true ? "文件包" : "文件夹"
        } else if let size = info?.fileSize {
            detail = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        } else { detail = "文件" }
        if item.kind == .image { return "图片  ·  \(detail)" }
        if item.kind == .received { return "已接收  ·  \(detail)" }
        return folderName.isEmpty ? detail : "\(detail)  ·  \(folderName)"
    }
}

final class ShelfRow: NSView {
    static let height: CGFloat = 62
    let group: ShelfGroup
    let leading: ShelfItem
    weak var controller: ShelfController?
    private let previewButton = ShelfButton("eye", tip: "快速查看（空格）", size: 12)
    private let pinButton: ShelfButton
    private let removeButton = ShelfButton("xmark", tip: "从暂存架移除，不删除原文件", size: 11)
    private var tracking: NSTrackingArea?
    private var hovered = false
    private var pressedAt: NSPoint?
    private var selectOnRelease = false
    private var requestedThumb = false
    private var thumb: NSImage?
    private var fileIcon: NSImage?
    private var thumbRequest: QLThumbnailGenerator.Request?
    private var detail = ""
    private var missing = false
    var selected: Bool = false { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(_ group: ShelfGroup, controller: ShelfController) {
        self.group = group
        self.leading = group.items[0]
        self.controller = controller
        pinButton = ShelfButton(group.pinned ? "pin.fill" : "pin", tip: group.pinned ? "取消固定" : "固定，拖出或清空时保留", size: 12)
        super.init(frame: .zero)
        [previewButton, pinButton, removeButton].forEach(addSubview)
        previewButton.onClick = { [weak self] in self?.controller?.preview([group.id]) }
        pinButton.onClick = { [weak self] in self?.controller?.togglePin([group.id]) }
        removeButton.onClick = { [weak self] in self?.controller?.remove([group.id]) }
        if group.pinned { pinButton.normalColor = Palette.brand }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        updateMeta()
        showActions(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    isolated deinit { if let thumbRequest { QLThumbnailGenerator.shared.cancel(thumbRequest) } }

    func updateMeta() {
        missing = !leading.isTextual && !leading.exists
        if group.items.count > 1 {
            detail = group.items.prefix(4).map(\.displayName).joined(separator: "、")
            if group.items.count > 4 { detail += "…" }
        } else { detail = missing ? "找不到原件，请检查位置" : fileDetail(leading) }
        toolTip = group.items.prefix(8).map { String(($0.content ?? $0.path).prefix(320)) }.joined(separator: "\n")
        setAccessibilityLabel(group.label + "，" + detail + (group.pinned ? "，已固定" : ""))
        needsDisplay = true
    }
    override func accessibilityPerformPress() -> Bool { controller?.preview([group.id]); return true }

    override func layout() {
        super.layout()
        let x = bounds.maxX - 30
        removeButton.frame = NSRect(x: x, y: 17, width: 25, height: 25)
        pinButton.frame = NSRect(x: hovered ? x - 26 : x - 3, y: 17, width: 25, height: 25)
        previewButton.frame = NSRect(x: x - 52, y: 17, width: 25, height: 25)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect, .enabledDuringMouseDrag], owner: self)
        tracking = area
        addTrackingArea(area)
        if let window { showActions(visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))) }
    }
    private func showActions(_ show: Bool) {
        hovered = show
        previewButton.isHidden = !show
        pinButton.isHidden = !show && !group.pinned
        removeButton.isHidden = !show
        needsLayout = true
        needsDisplay = true
    }
    override func mouseEntered(with event: NSEvent) { showActions(true) }
    override func mouseExited(with event: NSEvent) { showActions(false) }

    override func mouseDown(with event: NSEvent) {
        guard let controller else { return }
        window?.makeKey()
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event); return }
        pressedAt = event.locationInWindow
        let modified = !event.modifierFlags.intersection([.command, .shift]).isEmpty
        selectOnRelease = selected && controller.selection.count > 1 && !modified
        if !selectOnRelease { controller.select(group.id, flags: event.modifierFlags) }
        if event.clickCount == 2 {
            pressedAt = nil
            selectOnRelease = false
            controller.preview([group.id])
        }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let pressedAt, hypot(event.locationInWindow.x - pressedAt.x, event.locationInWindow.y - pressedAt.y) >= 3 else { return }
        self.pressedAt = nil
        selectOnRelease = false
        controller?.beginDrag(for: group.id, event: event)
    }
    override func mouseUp(with event: NSEvent) {
        if selectOnRelease { controller?.select(group.id, flags: []) }
        pressedAt = nil
        selectOnRelease = false
    }
    override func rightMouseDown(with event: NSEvent) {
        guard let controller else { return }
        if !selected { controller.select(group.id, flags: []) }
        NSMenu.popUpContextMenu(controller.contextMenu(), with: event, for: self)
    }

    private func drawLeading(_ r: NSRect) {
        if group.items.count > 1 {
            roundRect(r.offsetBy(dx: 4, dy: -4), 7, Palette.brand.withAlphaComponent(0.26))
            roundRect(r.offsetBy(dx: 2, dy: -2), 7, Palette.brand.withAlphaComponent(0.55))
            roundRect(r, 7, Palette.card, border: Palette.ring, width: 0.5)
        }
        let iconRect = group.items.count > 1 ? r.insetBy(dx: 2, dy: 2) : r
        if missing || leading.isTextual {
            let name = missing ? "exclamationmark.triangle" : leading.kind == .link ? "link" : "text.alignleft"
            let color = missing ? Palette.warning : leading.kind == .link ? Palette.adaptive(0x007E80, 0x5DE0C8) : Palette.brand
            roundRect(iconRect, 9, color.withAlphaComponent(0.12))
            drawSymbol(name, at: NSPoint(x: iconRect.midX, y: iconRect.midY), size: 17, color: color)
        } else {
            if !requestedThumb && controller?.prefs.showPreviews == true {
                requestedThumb = true
                thumbRequest = ThumbCache.shared.load(leading.url) { [weak self] image in
                    self?.thumb = image
                    self?.needsDisplay = true
                }
            }
            if fileIcon == nil && thumb == nil { fileIcon = NSWorkspace.shared.icon(forFile: leading.path) }
            if let image = thumb ?? fileIcon {
                let s = min(iconRect.width / max(image.size.width, 1), iconRect.height / max(image.size.height, 1))
                let target = NSRect(x: iconRect.midX - image.size.width * s / 2, y: iconRect.midY - image.size.height * s / 2,
                                    width: image.size.width * s, height: image.size.height * s)
                NSGraphicsContext.saveGraphicsState()
                if thumb != nil { NSBezierPath(roundedRect: target, xRadius: 5, yRadius: 5).addClip() }
                image.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        if group.items.count > 1 {
            let value = group.items.count > 999 ? "999+" : "\(group.items.count)"
            let w = max(17, CGFloat(value.count) * 6.4 + 7)
            let badge = NSRect(x: r.maxX + 5 - w, y: r.maxY - 12, width: w, height: 16)
            roundRect(badge, 8, Palette.accent, border: Palette.card, width: 1)
            text(value, in: badge, font: .monospacedDigitSystemFont(ofSize: 10, weight: .semibold), color: .white, alignment: .center)
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        let box = bounds.insetBy(dx: 1, dy: 2.5).offsetBy(dx: 0, dy: -0.5)
        roundRect(box, 12, selected ? Palette.highlight : Palette.card, border: selected ? Palette.brand.withAlphaComponent(0.62) : Palette.line, width: selected ? 1.1 : 0.5)
        drawLeading(NSRect(x: 12, y: 12, width: 36, height: 36))
        let available = max(48, bounds.width - 60 - (hovered ? 85 : (group.pinned ? 38 : 13)))
        text(group.label, in: NSRect(x: 59, y: 10, width: available, height: 21),
             font: .systemFont(ofSize: 13, weight: .medium), color: Palette.ink,
             truncation: leading.kind == .file ? .byTruncatingMiddle : .byTruncatingTail)
        text(detail, in: NSRect(x: 59, y: 31, width: available, height: 18),
             font: .systemFont(ofSize: 11), color: missing ? Palette.warning : Palette.secondary)
    }
}

final class ShelfList: NSView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
}
