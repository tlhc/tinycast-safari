import Foundation

/// A page in one of the lists: an open tab, a bookmark, a visit or a Reading List item.
struct Entry: Equatable, Sendable {
    struct Place: Equatable, Sendable {
        let window: Int32
        let position: Int32
        /// How many tabs the window had.
        let count: Int32
    }

    /// For an open tab this has the address too, because another tab can move to the same place.
    let id: String
    let section: String
    let title: String
    let address: String
    /// Where the tab is open on this Mac.
    var place: Place?
    var date: Date?
    /// Searched, but not shown.
    var summary = ""

    var name: String { title.isEmpty ? (address.isEmpty ? "Untitled" : address) : title }

    var host: String {
        let host = URLComponents(string: address)?.host ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// What the addresses of all pages of the site start with.
    var site: String? {
        address.prefixMatch(of: /https?:\/\/[^\/?#]+/).map { "\($0.output)/" }
    }

    var markdown: String {
        "[\(name.replacing(/[\[\]\\]/) { "\\\($0.output)" })](\(address))"
    }
}

extension [Entry] {
    /// The entries that have every word of `text`, those with all of them in the title first.
    func matching(_ text: String) -> [Entry] {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return self }
        var inTitle: [Entry] = []
        var elsewhere: [Entry] = []
        for entry in self {
            let title = "\(entry.title)\n\(entry.title.pinyin)"
            if words.allSatisfy({ title.localizedStandardContains($0) }) {
                inTitle.append(entry)
            } else if words.allSatisfy({ "\(title)\n\(entry.address)\n\(entry.summary)".localizedStandardContains($0) }) {
                elsewhere.append(entry)
            }
        }
        return inTitle + elsewhere
    }
}

extension String {
    /// Chinese as people type it: the syllables in one piece, then their first letters.
    fileprivate var pinyin: String {
        guard unicodeScalars.contains(where: \.properties.isIdeographic) else { return "" }
        let syllables = applyingTransform(.toLatin, reverse: false)?.split(separator: " ") ?? []
        return syllables.joined() + "\n" + syllables.compactMap(\.first)
    }
}
