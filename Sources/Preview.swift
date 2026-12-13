import AppKit
import QuickLookUI

final class PreviewWindow: NSPanel {
    weak var preview: ShelfPreview?
    override var canBecomeKey: Bool { true }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            switch event.keyCode {
            case 49, 53: preview?.close(); return
            case 123, 126: preview?.move(-1); return
            case 124, 125: preview?.move(1); return
            case 13 where event.modifierFlags.contains(.command): preview?.close(); return
            default: break
            }
        }
        super.sendEvent(event)
    }
}

@MainActor final class ShelfPreview: NSObject, NSWindowDelegate {
    private weak var owner: ShelfController?
    private var panel: PreviewWindow?
    private var index = 0
    private var items: [ShelfItem] = []
    var isOpen: Bool { panel?.isVisible == true }
    private var preview: QLPreviewView?
    private var content: NSView?
    private var countLabel: NSTextField?
    private var previousButton: ShelfButton?
    private var nextButton: ShelfButton?

    init(owner: ShelfController) {
        self.owner = owner
        super.init()
    }
    func present(_ items: [ShelfItem]) {
        guard let owner, !items.isEmpty, let screen = owner.activeScreen else { return }
        if isOpen { close() }
        self.items = items
        index = 0
        let screenFrame = screen.visibleFrame
        let w = min(640, max(260, screenFrame.width - owner.panel.frame.width - 72))
        let h = min(500, screenFrame.height - 100)
        let panel = PreviewWindow(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                                  styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        self.panel = panel
        panel.delegate = self
        panel.preview = self
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.appearance = owner.prefs.appearance.value
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.minSize = NSSize(width: 270, height: 220)
        let x = owner.prefs.edge == .right ? owner.panel.frame.minX - w - 12 : owner.panel.frame.maxX + 12
        let y = min(screenFrame.maxY - panel.frame.height - 12, max(screenFrame.minY + 12, owner.panel.frame.midY - panel.frame.height / 2))
        panel.setFrameOrigin(NSPoint(x: max(screenFrame.minX + 10, min(x, screenFrame.maxX - w - 10)), y: y))
        if items.count > 1, let view = panel.contentView {
            let prev = ShelfButton("chevron.left", tip: "上一项")
            let next = ShelfButton("chevron.right", tip: "下一项")
            prev.onClick = { [weak self] in self?.move(-1) }
            next.onClick = { [weak self] in self?.move(1) }
            previousButton = prev
            nextButton = next
            prev.frame = NSRect(x: w/2 - 85, y: 6, width: 30, height: 28)
            next.frame = NSRect(x: w/2 + 55, y: 6, width: 30, height: 28)
            let label = NSTextField(labelWithString: "")
            label.alignment = .center
            label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            label.frame = NSRect(x: w/2 - 53, y: 10, width: 106, height: 19)
            countLabel = label
            for button in [prev, next, label] as [NSView] {
                button.autoresizingMask = [.minXMargin, .maxXMargin, .maxYMargin]
                view.addSubview(button)
            }
        }
        update()
        panel.makeKeyAndOrderFront(nil)
    }

    func move(_ delta: Int) {
        guard items.indices.contains(index + delta) else { return }
        index += delta
        update()
    }

    private func update() {
        guard let panel, let view = panel.contentView, items.indices.contains(index) else { return }
        let item = items[index]
        panel.title = String(item.displayName.prefix(120))
        let margin: CGFloat = items.count > 1 ? 40 : 0
        let visible = NSRect(x: 0, y: margin, width: view.bounds.width, height: view.bounds.height - margin)
        preview?.close()
        preview = nil
        content?.removeFromSuperview()
        if let string = item.content {
            let scrollView = NSTextView.scrollableTextView()
            scrollView.frame = visible
            if let textView = scrollView.documentView as? NSTextView {
                textView.isEditable = false
                textView.isSelectable = true
                textView.font = .systemFont(ofSize: 16)
                textView.textContainerInset = NSSize(width: 20, height: 20)
                textView.string = string
                textView.textColor = .labelColor
            }
            content = scrollView
        } else {
            let view = QLPreviewView(frame: visible, style: .normal)
            view?.autostarts = false
            view?.previewItem = item.url as NSURL
            preview = view
            content = view
        }
        if let content {
            content.autoresizingMask = [.width, .height]
            view.addSubview(content)
        }
        countLabel?.stringValue = "\(index + 1) / \(items.count)"
        previousButton?.isEnabled = index > 0
        nextButton?.isEnabled = index + 1 < items.count
    }
    func close() { panel?.close() }
    func windowWillClose(_ notification: Notification) {
        preview?.close()
        preview = nil
        content = nil
        panel = nil
        items.removeAll()
        countLabel = nil
        previousButton = nil
        nextButton = nil
        if owner?.panel.isVisible == true { owner?.panel.makeKey() }
    }
}
