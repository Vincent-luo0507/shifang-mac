import AppKit

@main
@MainActor enum StoreTests {
    static var checked = 0
    static func expect(_ check: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try check() else { throw NSError(domain: "ShelfTests", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
        checked += 1
    }
    static func main() throws {
        let fm = FileManager.default
        func fileID(_ url: URL) throws -> UInt64 { (try fm.attributesOfItem(atPath: url.path)[.systemFileNumber] as! NSNumber).uint64Value }
        let root = fm.temporaryDirectory.appendingPathComponent("DropShelfTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let a = root.appendingPathComponent("a/同名 📖.txt"), b = root.appendingPathComponent("b/同名 📖.txt")
        for file in [a, b] {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(file.path.utf8).write(to: file)
        }
        let output = root.appendingPathComponent("copies")
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        let x = try FileCopies.copy(a, into: output)
        let y = try FileCopies.copy(b, into: output)
        try expect(x != y && x.lastPathComponent == a.lastPathComponent, "同名文件需要自动编号。")
        try expect(try String(contentsOf: x, encoding: .utf8) == a.path && String(contentsOf: y, encoding: .utf8) == b.path, "不能覆盖已有副本。")
        do {
            _ = try FileCopies.copy(root, into: output)
            try expect(false, "不应允许复制目录到其自身。")
        } catch ShelfError.invalidContent { try expect(true, "已阻止目录递归复制。") }
        let home = root.appendingPathComponent("Data")
        var store = try ShelfStore(root: home)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.writeObjects([a as NSURL, b as NSURL])
        let refs = try ShelfTransfer.importItems(from: board, store: store)
        try expect(refs.map(\.path) == [a.path, b.path], "两个同名文件应当分别保留。")
        let group = try store.add(refs, stack: true)
        try expect(store.groups.count == 1 && store.count == 2, "多个文件应当成组。")
        try store.pin(group, value: true)
        try store.clearUnpinned()
        try store.remove(group, unlessPinned: true)
        try expect(store.count == 2 && store.groups[0].pinned, "固定项目应当保留。")
        try expect(try store.add(refs, stack: false) == group, "重复文件应当定位到已有记录。")
        let split = try store.split(group)
        try expect(split.count == 2 && store.groups.allSatisfy(\.pinned), "拆分后应当保留固定状态。")
        let second = store.groups[1].id
        try store.reorder([second], before: 0)
        try expect(store.groups[0].id == second, "向前调整顺序。")
        try store.reorder([second], before: 2)
        try expect(store.groups[1].id == second, "向后调整顺序。")
        let merged = try store.merge(split)
        try store.pin(merged, value: false)
        try store.remove(merged, unlessPinned: true)
        try expect(store.count == 0, "未固定的项目应当可以移除。")
        try expect(try String(contentsOf: a, encoding: .utf8) == a.path && String(contentsOf: b, encoding: .utf8) == b.path, "移除时不修改原件。")
        try store.undo()
        try expect(store.count == 2, "撤销应恢复整组。")
        try store.redo()
        try expect(store.count == 0, "重做移除。")
        try store.undo()
        let moved = root.appendingPathComponent("a/改名.txt")
        try fm.moveItem(at: a, to: moved)
        store = try ShelfStore(root: home)
        _ = try store.refresh()
        try expect(try fileID(store.groups[0].items[0].url) == fileID(moved), "改名后应当能找到文件。")
        try expect(ShelfTransfer.copy(store.groups[0].items, to: board), "复制到独立测试粘贴板。")
        try expect(try ShelfTransfer.fileURLs(board).map(fileID) == [fileID(moved),fileID(b)], "文件应当能以 URL 形式拖出。")
        let sample = "第一行\n第二行\n  "
        board.clearContents()
        board.setString(sample, forType: .string)
        let note = try ShelfTransfer.importItems(from: board, store: store)[0]
        try expect(note.kind == .text && note.content == sample, "文字应保留空格和换行。")
        try expect(try String(contentsOf: note.url, encoding: .utf8) == sample, "另存为文本文件时内容应当一致。")
        let link = try store.makeText("https://example.org/notes?q=1")
        try expect(link.kind == .link && link.url.pathExtension == "webloc", "网页链接应支持导出。")
        try expect(try store.makeText("javascript:alert(1)").kind == .text, "非网页文本应当作为纯文字。")
        try expect(ShelfTransfer.copy([link], to: board) && board.string(forType: .string) == link.content, "复制链接应当提供普通文本。")
        try expect(ShelfTransfer.copy([note,link], to: board) && board.string(forType: .string) == sample + "\n" + link.content!, "多段文字可合并复制。")
        let bmp = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 6, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let png = bmp.representation(using: .png, properties: [:])!
        board.clearContents()
        board.setData(png, forType: .png)
        let image = try ShelfTransfer.importItems(from: board, store: store)[0]
        try expect(image.kind == .image && (try Data(contentsOf: image.url)) == png, "截图应当保留原始 PNG 数据。")
        let tiff = bmp.representation(using: .tiff, properties: [:])!
        let converted = try ShelfTransfer.importImage(tiff, writer: store.writer)
        try expect(converted?.url.pathExtension == "png", "常规 TIFF 截图应转换为 PNG。")
        try expect(try Data(contentsOf: converted!.url).starts(with: [137,80,78,71]), "转换后的图片需符合 PNG 格式。")
        try expect(try ShelfTransfer.importImage(Data([1,2,3]), writer: store.writer) == nil, "无效的图片需要拒绝。")
        try expect(try store.makeText("中文段落\nhttps://example.org").kind == .text, "文字中的链接不应吞掉其他行。")
        try store.add([note,link,image], stack: false)
        store = try ShelfStore(root: home)
        try expect(store.count == 5 && store.groups.count == 4, "重启后内容应当恢复。")
        try store.clearUnpinned()
        store.pruneAttachments(olderThan: .distantFuture)
        try expect(image.exists && note.exists && link.exists, "可撤销的附件不可清理。")
        store = try ShelfStore(root: home)
        let foreign = store.attachments.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: foreign, withIntermediateDirectories: false)
        let unrelated = foreign.appendingPathComponent("不可清理.txt")
        try Data([7]).write(to: unrelated)
        store.pruneAttachments(olderThan: .distantFuture)
        try expect(try Data(contentsOf: unrelated) == Data([7]), "清理必须跳过没有附件标记的目录。")
        try expect(!image.exists && !note.exists && !link.exists, "应清理不再使用的附件。")
        try expect(fm.fileExists(atPath: moved.path) && fm.fileExists(atPath: b.path), "清理不可影响原件。")
        let remembered = try store.makeText("固定内容")
        let keep = try store.add([remembered], stack: false)
        try store.pin(keep, value: true)
        store = try ShelfStore(root: home)
        store.pruneAttachments(olderThan: .distantFuture)
        try expect(remembered.exists && store.groups.first?.pinned == true, "重启后不可清理仍在架上的附件。")
        try expect(ShelfTransfer.copy([remembered], to: board, asFiles:true) && ShelfTransfer.fileURLs(board).first?.lastPathComponent == remembered.url.lastPathComponent, "文字可按文件形式导出。")
        let corrupt = Data("broken".utf8)
        try corrupt.write(to: home.appendingPathComponent("Shelf.plist"))
        store = try ShelfStore(root: home)
        try expect(store.loadWarning != nil, "索引不可读时需要提示。")
        let recoveryFile = try fm.contentsOfDirectory(at: home, includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("Shelf-recovery-") }!
        try expect(try Data(contentsOf: recoveryFile) == corrupt, "损坏的记录应当独立保留。")
        print("PASS · \(checked) checks")
    }
}
