import AppKit
import UniformTypeIdentifiers
import ImageIO

enum ShelfTransfer {
    static let jpeg = NSPasteboard.PasteboardType(UTType.jpeg.identifier)
    static let gif = NSPasteboard.PasteboardType(UTType.gif.identifier)
    static let heic = NSPasteboard.PasteboardType(UTType.heic.identifier)
    static let legacyFiles = NSPasteboard.PasteboardType("NSFilenamesPboardType")
    static let imageTypes: [NSPasteboard.PasteboardType] = [.png, jpeg, gif, heic, .tiff]
    static let promiseTypes = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
    static let readableTypes: [NSPasteboard.PasteboardType] =
        [.fileURL, legacyFiles, .URL, .string, .rtf] + imageTypes + promiseTypes

    static func supports(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.availableType(from: readableTypes) != nil
    }

    static func fileURLs(_ pasteboard: NSPasteboard) -> [URL] {
        guard pasteboard.availableType(from: [.fileURL, legacyFiles]) != nil else { return [] }
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let entries = (pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []).filter(\.isFileURL)
        if !entries.isEmpty { return entries }
        return (pasteboard.propertyList(forType: legacyFiles) as? [String] ?? []).filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0) }
    }

    static func promises(_ pasteboard: NSPasteboard) -> [NSFilePromiseReceiver] {
        guard pasteboard.availableType(from: promiseTypes) != nil else { return [] }
        return pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver] ?? []
    }

    static func importItems(from board: NSPasteboard, store: ShelfStore) throws -> [ShelfItem] {
        let boardItems = board.pasteboardItems ?? []
        var result: [ShelfItem] = []
        for entry in boardItems {
            if let file = entry.string(forType: .fileURL).flatMap(URL.init(string:)), file.isFileURL {
                result.append(.reference(file))
                continue
            }
            if let type = entry.availableType(from: imageTypes), let data = entry.data(forType: type),
               let image = try importImage(data, writer: store.writer) {
                result.append(image)
                continue
            }
            if let address = entry.string(forType: .URL), let url = URL(string: address) {
                if url.isFileURL { result.append(.reference(url)) }
                else { result.append(try store.makeText(address, link: url)) }
                continue
            }
            if let string = entry.string(forType: .string), !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result.append(try store.makeText(string))
                continue
            }
            if let data = entry.data(forType: .rtf), let rich = NSAttributedString(rtf: data, documentAttributes: nil), rich.length > 0 {
                result.append(try store.makeText(rich.string))
            }
        }
        if result.isEmpty { result = fileURLs(board).map(ShelfItem.reference) }
        if result.isEmpty, let string = board.string(forType: .string) { result.append(try store.makeText(string)) }
        guard !result.isEmpty else { throw ShelfError.empty }
        return result
    }

    static func importImage(_ data: Data, writer: AttachmentWriter) throws -> ShelfItem? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let actual = CGImageSourceGetType(source).map({ $0 as String }) else { return nil }
        let stamp = ShelfStore.timeStamp()
        let suffixes = [UTType.png.identifier: "png", UTType.jpeg.identifier: "jpg", UTType.gif.identifier: "gif", UTType.heic.identifier: "heic"]
        if let suffix = suffixes[actual] {
            return try writer.writeAttachment(data, named: "图片-\(stamp).\(suffix)", kind: .image)
        }
        // 大幅或多页 TIFF 保留原始数据，避免为格式转换一次性分配超大的像素缓冲区。
        if actual == UTType.tiff.identifier,
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let w = props[kCGImagePropertyPixelWidth] as? NSNumber, let h = props[kCGImagePropertyPixelHeight] as? NSNumber,
           w.doubleValue * h.doubleValue > 32_000_000 || CGImageSourceGetCount(source) > 1 {
            return try writer.writeAttachment(data, named: "图片-\(stamp).tiff", kind: .image)
        }
        let file = try writer.newAttachmentDirectory().appendingPathComponent("图片-\(stamp).png")
        guard let output = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImageFromSource(output, source, 0, nil)
        guard CGImageDestinationFinalize(output) else { return nil }
        return ShelfItem(kind: .image, path: file.path)
    }

    static func writer(for item: ShelfItem, asFile: Bool, forClipboard: Bool = false) -> NSPasteboardWriting {
        if !asFile, let value = item.content {
            if item.kind == .link {
                let entry = NSPasteboardItem()
                entry.setString(value, forType: .URL)
                entry.setString(value, forType: .string)
                return entry
            }
            if item.kind == .text { return value as NSString }
        }
        if item.kind == .image && !asFile && forClipboard, let image = NSImage(contentsOf: item.url) {
            return image
        }
        return item.url as NSURL
    }

    @discardableResult static func copy(_ items: [ShelfItem], to board: NSPasteboard, asFiles: Bool = false) -> Bool {
        guard !items.isEmpty else { return false }
        let writers: [NSPasteboardWriting]
        if !asFiles && items.count > 1 && items.allSatisfy(\.isTextual) {
            writers = [items.compactMap(\.content).joined(separator: "\n") as NSString]
        } else {
            writers = items.map { writer(for: $0, asFile: asFiles || items.count > 1, forClipboard: true) }
        }
        board.clearContents()
        return board.writeObjects(writers)
    }
}
