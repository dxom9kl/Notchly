import Foundation
import UniformTypeIdentifiers

/// Filtering uses names and the shelf's own provenance only. No Spotlight
/// query, recursive directory walk or iCloud download is needed.
struct SmartShelf: Equatable {
    enum Group: String, CaseIterable {
        case all, pinned, downloads, images, media, documents, folders, archives, other

        static func kind(_ url: URL) -> Self {
            if url.hasDirectoryPath { return .folders }
            let ext = url.pathExtension.lowercased()
            if ["7z","gz","rar","tgz","zip","dmg","xz","tar","bz2"].contains(ext) { return .archives }
            if ["doc","docx","xls","xlsx","ppt","pptx","md","pages","numbers","key","epub","odt"].contains(ext) { return .documents }
            guard let type = UTType(filenameExtension:ext) else { return .other }
            if type.conforms(to:.image) { return .images }
            if type.conforms(to:.audiovisualContent) { return .media }
            if type.conforms(to:.archive) { return .archives }
            if type.conforms(to:.text) || type.conforms(to:.pdf) || type.conforms(to:.spreadsheet)
                || type.conforms(to:.presentation) { return .documents }
            return .other
        }
    }

    var group: Group = .all
    var query = ""
    var showsTransfers: Bool { (group == .all || group == .downloads) && query.isEmpty }

    func visible(_ items:[URL], pinned:Set<String>, downloads:Set<String>) -> [URL] {
        if self == SmartShelf(), pinned.isEmpty { return items }
        let words = query.split(whereSeparator:\.isWhitespace).map(String.init)
        var first = [URL](), rest = [URL]()
        for url in items {
            let pin = pinned.contains(url.path)
            switch group {
            case .all: break
            case .downloads: if !downloads.contains(url.path) { continue }
            case .pinned: if !pin { continue }
            default: if Self.Group.kind(url) != group { continue }
            }
            guard words.allSatisfy({ url.lastPathComponent.localizedStandardContains($0) }) else { continue }
            if pin { first.append(url) } else { rest.append(url) }
        }
        return first + rest
    }

    static func range(in items:[URL], anchor:URL?, end:URL) -> Set<URL> {
        guard let b = items.firstIndex(of:end) else { return [] }
        guard let anchor, let a = items.firstIndex(of:anchor) else { return [end] }
        return Set(items[min(a,b)...max(a,b)])
    }
}
