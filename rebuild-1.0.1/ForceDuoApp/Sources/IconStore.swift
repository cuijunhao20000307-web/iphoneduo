import UIKit

// Presentation only: never change the installed bundle ID or SDK settings.
enum AppPresentation {
    static let chineseTitles: [String: String] = [
        "com.tencent.tmgp.dfm": "三角洲行动",
        "com.mihoyo.hsodv2cn": "崩坏学园2",
        "com.netmarble.fgok": "命运-冠位指定（韩服）",
        "com.riotgames.league.wildrift": "英雄联盟手游（国际服）",
        "com.tencent.kihan": "火影忍者",
        "com.netease.yyslscn": "燕云十六声",
        "com.wepie.snakegame": "贪吃蛇大作战",
        "com.tencent.mhadv": "怪物猎人：旅人（国际服）",
        "tv.danmaku.bilianime": "哔哩哔哩",
        "com.bot.doubao": "豆包",
        "com.intsig.camscannerlite": "扫描全能王",
        "com.starbucks.starbuckskr": "星巴克（韩国）",
        "com.jawebs.baedal": "배달의민족",
        "kr.co.saramin.brandapp": "사람인",
        "kr.or.keis.mo": "고용24",
        "kr.or.nhic.www": "건강보험",
        "com.hanabank.oqf": "하나원큐",
        "com.scbank.ma30": "SC제일은행",
        "com.shinhan.sbank": "SuperSOL",
        "jp.sammynet.next.orti0001": "777Real",
        "jp.sammynet.next.orti0144": "777Real：为美好的世界献上祝福！"
    ]

    static func knownTitle(_ id: String) -> String? {
        chineseTitles[id.lowercased()]
    }

    static func title(id: String, fallback: String, storeName: String? = nil) -> String {
        if let known = knownTitle(id) { return known }
        if let storeName, !storeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return storeName }
        let cleaned = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? id : cleaned
    }

    static func homeStore(for id: String) -> String? {
        let bundle = id.lowercased()
        if bundle == "com.tencent.mhadv" || bundle == "com.riotgames.league.wildrift" { return "tw" }
        if bundle.hasPrefix("jp.") { return "jp" }
        if bundle.hasPrefix("kr.") || bundle.hasPrefix("com.netmarble.") || bundle.hasPrefix("com.samsungcard.") ||
            bundle.hasPrefix("com.shinhan.") || bundle.hasPrefix("com.hanabank.") ||
            ["com.scbank.ma30", "com.starbucks.starbuckskr", "com.jawebs.baedal", "com.mozzet.lookpin"].contains(bundle) { return "kr" }
        if bundle.hasPrefix("com.tencent.") || bundle.hasPrefix("com.netease.") ||
            bundle.hasPrefix("com.mihoyo.") || bundle.hasPrefix("com.wepie.") ||
            bundle.hasPrefix("com.bot.") || bundle.hasPrefix("com.dygame.") ||
            bundle.hasPrefix("tv.danmaku.") { return "cn" }
        return nil
    }

    static func trackID(for id: String) -> String? {
        switch id.lowercased() {
        case "com.tencent.kihan": return "955396648"
        case "com.netease.yyslscn": return "6475668638"
        case "com.wepie.snakegame": return "1120536875"
        case "com.tencent.mhadv": return "6444520814"
        case "tv.danmaku.bilianime": return "736536022"
        case "com.jawebs.baedal": return "378084485"
        case "jp.sammynet.next.orti0001": return "1545088576"
        default: return nil
        }
    }
}

/// Fetches app icons by bundle ID from the public App Store lookup API and caches them on disk.
/// Sideloaded apps that are not on the App Store fall back to the letter avatar.
enum IconStore {
    private static let missKey = "displayMetadataMisses.v3"
    private static let namesKey = "displayMetadataNames.v3"

    static func cachedNames() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: namesKey) as? [String: String] ?? [:]
    }

    static func saveName(_ name: String, id: String) {
        var names = cachedNames()
        names[id] = name
        UserDefaults.standard.set(names, forKey: namesKey)
    }

    static func ownIcon(_ id: String) -> UIImage? {
        guard id == Bundle.main.bundleIdentifier else { return nil }
        let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        let names = primary?["CFBundleIconFiles"] as? [String] ?? []
        for name in names.reversed() {
            if let image = UIImage(named: name) { return image }
        }
        return UIImage(named: "AppIcon")
    }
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
            let trackName: String?
            let artworkUrl512: String?
            let artworkUrl100: String?
            let artworkUrl60: String?
        }
        let results: [Item]
    }

    private static func storefronts(for id: String) -> [String] {
        var seen = Set<String>()
        return [AppPresentation.homeStore(for: id), "cn", "tw", "hk", Locale.current.region?.identifier.lowercased(), "kr", "jp", "us"]
            .compactMap { $0 }
            .filter { seen.insert($0).inserted }
    }

    /// Match exact bundle IDs, even when falling back to a verified numeric store ID.
    static func fetch(_ id: String, needsIcon: Bool, needsName: Bool) async -> (UIImage?, String?) {
        let session = URLSession.shared
        var foundIcon: UIImage?
        var foundName: String?
        for country in storefronts(for: id) {
            if Task.isCancelled { break }
            var queries = [URLQueryItem(name: "bundleId", value: id)]
            if let trackID = AppPresentation.trackID(for: id) {
                queries.append(URLQueryItem(name: "id", value: trackID))
            }
            for query in queries {
                if Task.isCancelled { break }
                var components = URLComponents(string: "https://itunes.apple.com/lookup")!
                components.queryItems = [query, URLQueryItem(name: "country", value: country),
                                         URLQueryItem(name: "entity", value: "software")]
                guard let url = components.url else { continue }
                var request = URLRequest(url: url)
                request.timeoutInterval = 8
                guard let (data, response) = try? await session.data(for: request),
                      let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      let item = (try? JSONDecoder().decode(Lookup.self, from: data))?.results
                        .first(where: { $0.bundleId?.caseInsensitiveCompare(id) == .orderedSame })
                else { continue }
                if foundName == nil, let name = item.trackName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                    foundName = name
                }
                if needsIcon && foundIcon == nil {
                    for artwork in [item.artworkUrl100, item.artworkUrl512, item.artworkUrl60].compactMap({ $0 }) {
                        guard let imageURL = URL(string: artwork), imageURL.scheme == "https" else { continue }
                        var imageRequest = URLRequest(url: imageURL)
                        imageRequest.timeoutInterval = 8
                        guard let (bytes, response) = try? await session.data(for: imageRequest),
                              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                              let image = UIImage(data: bytes) else { continue }
                        let format = UIGraphicsImageRendererFormat()
                        format.scale = 1
                        let icon = UIGraphicsImageRenderer(size: CGSize(width: 180, height: 180), format: format).image { _ in
                            image.draw(in: CGRect(x: 0, y: 0, width: 180, height: 180))
                        }
                        if let png = icon.pngData() { try? png.write(to: file(id), options: .atomic) }
                        foundIcon = icon
                        break
                    }
                }
                if (!needsIcon || foundIcon != nil) && (!needsName || foundName != nil) {
                    return (foundIcon, foundName)
                }
            }
        }
        return (foundIcon, foundName)
    }
}

extension AppCatalog {
    func loadIcons() async {
        let names = IconStore.cachedNames()
        for app in apps {
            if icons[app.id] == nil {
                icons[app.id] = IconStore.ownIcon(app.id) ?? IconStore.cached(app.id)
            }
            if let name = names[app.id] { nameOverrides[app.id] = name }
        }
        // Missing names must be fetched even when the artwork was cached in an older build.
        let remaining = apps.compactMap { app -> (String, Bool, Bool)? in
            let needsIcon = icons[app.id] == nil
            let needsName = AppPresentation.knownTitle(app.id) == nil && nameOverrides[app.id] == nil
            guard (needsIcon || needsName) && !IconStore.recentlyMissed(app.id) else { return nil }
            return (app.id, needsIcon, needsName)
        }
        guard !remaining.isEmpty else { return }
        var misses: [String] = []
        await withTaskGroup(of: (String, UIImage?, String?, Bool, Bool).self) { group in
            var queue = remaining.makeIterator()
            for _ in 0..<4 {
                guard let (id, icon, name) = queue.next() else { break }
                group.addTask {
                    let result = await IconStore.fetch(id, needsIcon: icon, needsName: name)
                    return (id, result.0, result.1, icon, name)
                }
            }
            while let (id, image, name, needsIcon, needsName) = await group.next() {
                if let image { icons[id] = image }
                if let name { nameOverrides[id] = name; IconStore.saveName(name, id: id) }
                if !Task.isCancelled && ((needsIcon && image == nil) || (needsName && name == nil)) { misses.append(id) }
                if !Task.isCancelled, let (next, icon, name) = queue.next() {
                    group.addTask {
                        let result = await IconStore.fetch(next, needsIcon: icon, needsName: name)
                        return (next, result.0, result.1, icon, name)
                    }
                }
            }
        }
        IconStore.markMissed(misses)
    }
}
