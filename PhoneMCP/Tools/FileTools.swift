import Foundation

/// Files in this app's own folder, which the owner sees in the Files app under On My iPhone > Phone MCP.
@MainActor
enum FileTools {
    private static let maxRead = 512 * 1024

    static let all: [Tool] = [
        Tool(name: "list_files", group: .files,
             description: "Lists the files in the Phone MCP folder.",
             run: list),
        Tool(name: "read_file", group: .files,
             description: "Reads a text file from the Phone MCP folder, up to 512 KB.",
             schema: object(["path": text("Path from list_files")], required: ["path"]),
             run: read),
        Tool(name: "write_file", group: .files,
             description: "Creates or replaces a text file in the Phone MCP folder.",
             schema: object(["path": text("Such as notes/today.txt"), "content": text("The whole text")], required: ["path", "content"]),
             asks: true,
             run: write),
        Tool(name: "delete_file", group: .files,
             description: "Deletes a file from the Phone MCP folder.",
             schema: object(["path": text("Path from list_files")], required: ["path"]),
             asks: true,
             run: delete),
    ]

    private static var folder: URL { URL.documentsDirectory.resolvingSymlinksInPath().standardizedFileURL }

    /// Refuses paths that lead out of the folder, also through symbolic links.
    private static func file(_ args: Args) throws -> URL {
        let url = folder.appendingPathComponent(try args.need("path")).standardizedFileURL
        let real = url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent)
        guard real.path.hasPrefix(folder.path + "/") else { throw ToolError("Only the Phone MCP folder can be used.") }
        return real
    }

    private static func existing(_ args: Args) throws -> URL {
        let url = try file(args)
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey]), info.isRegularFile == true else {
            throw ToolError("There is no file at that path.")
        }
        return url
    }

    private static func list(_ args: Args) async throws -> ToolOutput {
        let root = folder.path + "/"
        var found: [[String: Any]] = []
        for path in try FileManager.default.subpathsOfDirectory(atPath: folder.path).prefix(500) {
            guard let info = try? URL(fileURLWithPath: root + path).resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                  info.isRegularFile == true else { continue }
            found.append(["path": path, "bytes": info.fileSize ?? 0, "changed": Dates.text(info.contentModificationDate)])
        }
        return .json(found)
    }

    private static func read(_ args: Args) async throws -> ToolOutput {
        let url = try existing(args)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maxRead + 1) ?? Data()
        guard data.count <= maxRead else { throw ToolError("That file is larger than 512 KB.") }
        guard let content = String(data: data, encoding: .utf8) else { throw ToolError("That is not a text file.") }
        return .text(content)
    }

    private static func write(_ args: Args) async throws -> ToolOutput {
        let url = try file(args)
        guard let content = args.raw["content"] as? String else { throw ToolError("Missing \"content\".") }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: url, options: .atomic)
        return .text("Saved \(url.lastPathComponent).")
    }

    private static func delete(_ args: Args) async throws -> ToolOutput {
        let url = try existing(args)
        try FileManager.default.removeItem(at: url)
        return .text("Deleted \(url.lastPathComponent).")
    }
}
