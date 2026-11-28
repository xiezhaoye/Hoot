import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum HistoryGroup: String, Codable, CaseIterable {
    case normal, ocr, translate
}

public struct HistoryEntry: Codable, Identifiable, Equatable {
    public let id: UUID
    public var date: Date
    public var width: Int
    public var height: Int
    public var group: HistoryGroup
    /// File name inside the history folder; entries from older versions have none and use "<id>.png".
    public var fileName: String?

    public init(id: UUID = UUID(), date: Date, width: Int, height: Int, group: HistoryGroup = .normal, fileName: String? = nil) {
        self.id = id; self.date = date; self.width = width; self.height = height; self.group = group; self.fileName = fileName
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        date = try c.decode(Date.self, forKey: .date)
        width = try c.decode(Int.self, forKey: .width)
        height = try c.decode(Int.self, forKey: .height)
        group = try c.decodeIfPresent(HistoryGroup.self, forKey: .group) ?? .normal
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName)
    }
}

/// Keeps the most recent screenshots as PNG files plus a small JSON index.
public final class HistoryStore {
    public private(set) var entries: [HistoryEntry] = []   // newest first
    private var retentionLimit: Int
    public var limit: Int {
        get { retentionLimit }
        set { try? setLimit(newValue) }
    }
    private var indexLoadError: Error?
    private let directory: URL
    private var thumbCache: [UUID: CGImage] = [:]
    private var indexURL: URL { directory.appendingPathComponent("index.json") }

    public init(directory: URL, limit: Int = 50) {
        self.directory = directory
        retentionLimit = max(1, limit)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: indexURL.path) {
                let decoded = try JSONDecoder().decode([HistoryEntry].self, from: Data(contentsOf: indexURL))
                entries = decoded.filter { FileManager.default.fileExists(atPath: file(for: $0).path) }
            }
        } catch {
            indexLoadError = error
        }
    }

    private func file(for entry: HistoryEntry) -> URL { directory.appendingPathComponent(entry.fileName ?? "\(entry.id.uuidString).png") }

    private func file(_ id: UUID) -> URL {
        entries.first { $0.id == id }.map(file(for:)) ?? directory.appendingPathComponent("\(id.uuidString).png")
    }

    /// "<prefix> yyyy-MM-dd HH.mm.ss.<ext>", numbered when that name is taken.
    private func uniqueName(prefix: String, date: Date, format: ImageFormat) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let base = "\(prefix) \(f.string(from: date))"
        var name = "\(base).\(format.fileExtension)", n = 2
        while FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) {
            name = "\(base) \(n).\(format.fileExtension)"; n += 1
        }
        return name
    }

    @discardableResult
    public func add(_ image: CGImage, date: Date = Date(), group: HistoryGroup = .normal,
                    format: ImageFormat = .png, namePrefix: String = "截图") -> HistoryEntry? {
        try? addChecked(image, date: date, group: group, format: format, namePrefix: namePrefix)
    }

    @discardableResult
    public func addChecked(_ image: CGImage, date: Date = Date(), group: HistoryGroup = .normal,
                           format: ImageFormat = .png, namePrefix: String = "截图") throws -> HistoryEntry {
        try checkIndex()
        let name = uniqueName(prefix: namePrefix, date: date, format: format)
        let entry = HistoryEntry(date: date, width: image.width, height: image.height, group: group, fileName: name)
        let url = file(for: entry)
        try encode(image, to: url)
        do {
            try replaceIndex(keeping: Array(([entry] + entries).prefix(retentionLimit)))
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        return entry
    }

    public func update(_ id: UUID, with image: CGImage) {
        try? updateChecked(id, with: image)
    }

    public func updateChecked(_ id: UUID, with image: CGImage) throws {
        try checkIndex()
        guard let i = entries.firstIndex(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
        let url = file(for: entries[i])
        let previous = try Data(contentsOf: url)
        try encode(image, to: url)
        var updated = entries
        updated[i].width = image.width
        updated[i].height = image.height
        do {
            try replaceIndex(keeping: updated)
        } catch {
            thumbCache[id] = nil
            try previous.write(to: url, options: .atomic)
            throw error
        }
        thumbCache[id] = nil
    }

    public func setGroup(_ id: UUID, _ group: HistoryGroup) {
        guard let i = entries.firstIndex(where: { $0.id == id }), entries[i].group != group else { return }
        var updated = entries
        updated[i].group = group
        try? replaceIndex(keeping: updated)
    }

    public func image(for id: UUID) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(file(id) as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// Decoded once per entry and kept until the entry changes or goes away.
    public func thumbnail(for id: UUID, maxPixel: Int = 240) -> CGImage? {
        if let cached = thumbCache[id] { return cached }
        guard let src = CGImageSourceCreateWithURL(file(id) as CFURL, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
              ] as CFDictionary) else { return nil }
        thumbCache[id] = thumb
        return thumb
    }

    public func remove(_ id: UUID) {
        try? removeChecked(id)
    }

    public func removeChecked(_ id: UUID) throws {
        guard entries.contains(where: { $0.id == id }) else { return }
        try replaceIndex(keeping: entries.filter { $0.id != id })
    }

    public func setLimit(_ limit: Int) throws {
        let next = max(1, limit)
        if entries.count > next { try replaceIndex(keeping: Array(entries.prefix(next))) }
        retentionLimit = next
    }

    private func checkIndex() throws {
        if let error = indexLoadError { throw error }
    }

    private func replaceIndex(keeping next: [HistoryEntry]) throws {
        try checkIndex()
        try JSONEncoder().encode(next).write(to: indexURL, options: .atomic)
        // Commit the index first. If cleanup is interrupted, old files remain recoverable on disk.
        let kept = Set(next.map(\.id))
        let removed = entries.filter { !kept.contains($0.id) }
        entries = next
        for entry in removed {
            thumbCache[entry.id] = nil
            try? FileManager.default.removeItem(at: file(for: entry))
        }
    }

    private func encode(_ image: CGImage, to url: URL) throws {
        let staging = directory.appendingPathComponent(".hoot-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: staging) }
        guard ImageFormat.from(extension: url.pathExtension).encode(image, to: staging) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: staging)
        } else {
            try FileManager.default.moveItem(at: staging, to: url)
        }
    }
}
