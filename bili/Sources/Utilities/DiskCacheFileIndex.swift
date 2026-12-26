import Foundation

/// Owned by each cache's lock. File discovery and deletion stay on its I/O queue.
nonisolated struct DiskCacheFileIndex: Sendable {
    struct Entry: Sendable {
        let bytes: Int
        var lastAccess: Date
    }

    private var entries: [String: Entry] = [:]
    private(set) var isIndexed = false
    private(set) var totalBytes = 0
    var capacityBytes: Int

    init(capacityBytes: Int) {
        self.capacityBytes = capacityBytes
    }

    static func scan(_ directory: URL) -> [String: Entry] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        else { return [:] }
        var files = [String: Entry](minimumCapacity: urls.count)
        for url in urls {
            let values = try? url.resourceValues(forKeys: keys)
            files[url.lastPathComponent] = Entry(
                bytes: max(values?.fileSize ?? 0, 0), lastAccess: values?.contentModificationDate ?? .distantPast)
        }
        return files
    }

    mutating func mergeScannedFiles(_ files: [String: Entry]) {
        for (key, entry) in files where entries[key] == nil {
            entries[key] = entry
            totalBytes += entry.bytes
        }
        isIndexed = true
    }

    mutating func touch(_ key: String) -> (indexed: Bool, found: Bool) {
        guard entries[key] != nil else { return (isIndexed, false) }
        entries[key]?.lastAccess = Date()
        return (isIndexed, true)
    }

    mutating func record(_ key: String, bytes: Int) {
        let entry = Entry(bytes: max(0, bytes), lastAccess: Date())
        let previous = entries.updateValue(entry, forKey: key)
        totalBytes += entry.bytes - (previous?.bytes ?? 0)
    }

    mutating func remove(_ key: String) {
        if let removed = entries.removeValue(forKey: key) { totalBytes -= removed.bytes }
    }

    mutating func clear() {
        entries.removeAll()
        totalBytes = 0
        isIndexed = true
    }

    mutating func evict(to targetBytes: Int) -> [String] {
        guard totalBytes > targetBytes else { return [] }
        var victims = [String]()
        for (key, _) in entries.sorted(by: { $0.value.lastAccess < $1.value.lastAccess }) {
            guard totalBytes > targetBytes else { break }
            remove(key)
            victims.append(key)
        }
        return victims
    }
}
