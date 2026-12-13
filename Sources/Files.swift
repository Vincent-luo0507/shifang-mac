import Foundation

enum FileCopies {
    @discardableResult static func copy(_ original: URL, into folder: URL) throws -> URL {
        let fm = FileManager.default
        let location = folder.resolvingSymlinksInPath().standardizedFileURL
        let file = original.resolvingSymlinksInPath().standardizedFileURL
        guard file.path != "/", location.path != file.path, !location.path.hasPrefix(file.path + "/") else { throw ShelfError.invalidContent }
        var destination = folder.appendingPathComponent(original.lastPathComponent)
        let ext = original.pathExtension
        let base = original.deletingPathExtension().lastPathComponent
        var index = 2
        while fm.fileExists(atPath: destination.path) {
            destination = folder.appendingPathComponent("\(base) \(index)" + (ext.isEmpty ? "" : "." + ext))
            index += 1
        }
        try fm.copyItem(at: original, to: destination)
        return destination
    }
}
