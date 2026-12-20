import AppKit
import Foundation
import Observation

public struct ShelfItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let url: URL
    public let fileName: String

    public init(id: UUID = UUID(), url: URL) {
        self.id = id
        self.url = url.standardizedFileURL
        self.fileName = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
    }
}

@MainActor
@Observable
public final class ShelfStore {
    public private(set) var items: [ShelfItem] = []
    @ObservationIgnored private var iconCache: [UUID: NSImage] = [:]

    public init() {}

    public func add(urls: [URL]) {
        for rawURL in urls {
            let normalized = rawURL.standardizedFileURL
            guard normalized.isFileURL else { continue }
            guard !items.contains(where: { $0.url == normalized }) else { continue }
            items.insert(ShelfItem(url: normalized), at: 0)
        }
        if items.count > 20 {
            let evicted = items.dropFirst(20)
            for item in evicted {
                iconCache.removeValue(forKey: item.id)
            }
            items = Array(items.prefix(20))
        }
    }

    public func remove(id: UUID) {
        items.removeAll { $0.id == id }
        iconCache.removeValue(forKey: id)
    }

    public func clear() {
        items.removeAll()
        iconCache.removeAll()
    }

    public func icon(for item: ShelfItem) -> NSImage {
        if let cached = iconCache[item.id] {
            return cached
        }
        let icon = NSWorkspace.shared.icon(forFile: item.url.path)
        icon.size = NSSize(width: 26, height: 26)
        iconCache[item.id] = icon
        return icon
    }

    public func revealInFinder(_ item: ShelfItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    public func airDropAll() {
        let urls = items.map(\.url)
        guard !urls.isEmpty else { return }
        if let airDrop = NSSharingService(named: .sendViaAirDrop),
           airDrop.canPerform(withItems: urls) {
            airDrop.perform(withItems: urls)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }
}
