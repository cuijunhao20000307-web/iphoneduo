import UIKit

// Display metadata only. Keep the original bundle ID as the row identity and settings key.
enum AppPresentation {
    static func title(id: String, fallback: String, locale: Locale = .current) -> String {
        let bundle = id.lowercased()
        let language = locale.language.languageCode?.identifier
        switch bundle {
        case "com.tencent.tmgp.dfm":
            return "三角洲行动"
        case "com.mihoyo.hsodv2cn":
            return "崩坏学园2"
        case "com.netmarble.fgok":
            if language == "ko" { return "페이트/그랜드 오더" }
            if language == "zh" { return "Fate/Grand Order（韩服）" }
            return "Fate/Grand Order (KR)"
        case "com.riotgames.league.wildrift":
            if language == "ko" { return "리그 오브 레전드: 와일드 리프트" }
            if language == "zh" { return "英雄联盟手游（国际服）" }
            return "League of Legends: Wild Rift"
        default:
            let cleaned = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? id : cleaned
        }
    }

    static func homeStore(for id: String) -> String? {
        switch id.lowercased() {
        case "com.tencent.tmgp.dfm", "com.mihoyo.hsodv2cn": return "cn"
        case "com.netmarble.fgok": return "kr"
        default: return nil
        }
    }
}

/// Fetches app icons by bundle ID from the public App Store lookup API and caches them on disk.
/// Sideloaded apps that are not on the App Store fall back to the letter avatar.
enum IconStore {
    private static let missKey = "iconMisses.regionAware.v1"
    private static let retryAfter: TimeInterval = 30 * 60

    static let directory: URL = {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AppIcons", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private static func file(_ id: String) -> URL {
        directory.appendingPathComponent(id.replacingOccurrences(of: "/", with: "_") + ".png")
    }

    static func cached(_ id: String) -> UIImage? {
        UIImage(contentsOfFile: file(id).path)
    }

    static func recentlyMissed(_ id: String) -> Bool {
        guard let misses = UserDefaults.standard.dictionary(forKey: missKey) as? [String: Double],
              let when = misses[id] else { return false }
        return Date().timeIntervalSince1970 - when < retryAfter
    }

    static func markMissed(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        var misses = UserDefaults.standard.dictionary(forKey: missKey) as? [String: Double] ?? [:]
        let now = Date().timeIntervalSince1970
        for id in ids { misses[id] = now }
        UserDefaults.standard.set(misses, forKey: missKey)
    }

    private struct Lookup: Decodable {
        struct Item: Decodable {
            let bundleId: String?
            let artworkUrl512: String?
            let artworkUrl100: String?
            let artworkUrl60: String?
        }
        let results: [Item]
    }

    private static func storefronts(for id: String) -> [String] {
        var seen = Set<String>()
        return [AppPresentation.homeStore(for: id), Locale.current.region?.identifier.lowercased(), "us"]
            .compactMap { $0 }
            .filter { seen.insert($0).inserted }
    }

    /// Looks up the bundle ID in the App Store and downloads a 180 px icon.
    static func fetch(_ id: String) async -> UIImage? {
        let session = URLSession.shared
        for country in storefronts(for: id) {
            var components = URLComponents(string: "https://itunes.apple.com/lookup")!
            components.queryItems = [
                URLQueryItem(name: "bundleId", value: id),
                URLQueryItem(name: "country", value: country),
                URLQueryItem(name: "entity", value: "software"),
            ]
            guard let url = components.url,
                  let (data, response) = try? await session.data(from: url),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let item = (try? JSONDecoder().decode(Lookup.self, from: data))?.results
                    .first(where: { $0.bundleId?.caseInsensitiveCompare(id) == .orderedSame })
            else { continue }
            // Use Apple's actual artwork URLs; try other sizes if one is unavailable.
            var image: UIImage?
            for artwork in [item.artworkUrl100, item.artworkUrl512, item.artworkUrl60].compactMap({ $0 }) {
                guard let imageURL = URL(string: artwork), imageURL.scheme == "https",
                      let (bytes, response) = try? await session.data(from: imageURL),
                      let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      let decoded = UIImage(data: bytes) else { continue }
                image = decoded
                break
            }
            guard let image else { continue }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let icon = UIGraphicsImageRenderer(size: CGSize(width: 180, height: 180), format: format).image { _ in
                image.draw(in: CGRect(x: 0, y: 0, width: 180, height: 180))
            }
            if let png = icon.pngData() { try? png.write(to: file(id), options: .atomic) }
            return icon
        }
        return nil
    }
}

extension AppCatalog {
    func loadIcons() async {
        let ids = apps.map(\.id).filter { icons[$0] == nil }
        for id in ids {
            if let image = IconStore.cached(id) { icons[id] = image }
        }
        let remaining = ids.filter { icons[$0] == nil && !IconStore.recentlyMissed($0) }
        guard !remaining.isEmpty else { return }
        var misses: [String] = []
        await withTaskGroup(of: (String, UIImage?).self) { group in
            var queue = remaining.makeIterator()
            for _ in 0..<6 {
                guard let id = queue.next() else { break }
                group.addTask { (id, await IconStore.fetch(id)) }
            }
            while let (id, image) = await group.next() {
                if let image { icons[id] = image } else { misses.append(id) }
                if let next = queue.next() {
                    group.addTask { (next, await IconStore.fetch(next)) }
                }
            }
        }
        IconStore.markMissed(misses)
    }
}
