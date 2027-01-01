import Foundation

/// Prepared copies live in the temporary directory until they are saved or
/// discarded. Quitting the app skips that cleanup and iOS may keep the files.
enum TemporaryCopies {
    /// Copies left by an earlier run. Each has a UUID name, as do the folders
    /// the video encoder writes into. Nothing else here belongs to this plugin.
    static func leftovers(in directory: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.compactMap { name in
            let path = name as NSString
            guard UUID(uuidString: path.deletingPathExtension) != nil,
                  ["", "heic", "jpeg", "mov"].contains(path.pathExtension.lowercased()) else { return nil }
            return directory.appendingPathComponent(name)
        }
    }

    static func remove(_ urls: [URL]) {
        for url in urls { try? FileManager.default.removeItem(at: url) }
    }
}
