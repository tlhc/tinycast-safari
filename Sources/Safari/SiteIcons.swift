import Foundation
import ImageIO

/// The site icons Safari keeps, so that showing a page asks no one on the network about it.
final class SiteIcons {
    private let files: SafariFiles
    /// Inside the data folder, the only place Tinycast takes pictures from.
    private let folder: URL
    private var icons: [String: URL] = [:]
    private var known: Set<String> = []

    init(files: SafariFiles, dataFolder: URL) {
        self.files = files
        folder = dataFolder.appending(path: "icons")
        clear()
    }

    /// The pictures tell which sites were visited, so they go with the list.
    /// The next start removes what a killed process left.
    func clear() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Looks for the icons of all pages in one query.
    func find(for entries: [Entry]) {
        let sites = Set(entries.compactMap(\.site)).subtracting(known)
        guard !sites.isEmpty else { return }
        known.formUnion(sites)
        icons.merge((try? files.icons(of: sites)) ?? [:]) { $1 }
    }

    func image(for entry: Entry) -> ExtensionUI.Image {
        guard let site = entry.site, icons[site] != nil else { return .symbol("globe") }
        return .init(.deferred(site))
    }

    /// Safari's files are ICO, which Tinycast doesn't draw. Returns the path of a PNG in the data folder.
    func picture(of site: String) -> String? {
        guard let icon = icons[site], let source = CGImageSourceCreateWithURL(icon as CFURL, nil) else { return nil }
        let sizes = (0..<CGImageSourceGetCount(source)).compactMap { CGImageSourceCreateImageAtIndex(source, $0, nil) }
        guard let largest = sizes.max(by: { $0.width < $1.width }) else { return nil }
        let picture = folder.appending(path: "\(icon.lastPathComponent).png")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let file = CGImageDestinationCreateWithURL(picture as CFURL, "public.png" as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(file, largest, nil)
        return CGImageDestinationFinalize(file) ? "icons/\(picture.lastPathComponent)" : nil
    }
}
