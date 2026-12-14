import UIKit

// Presentation metadata only: never change bundle IDs or SDK state.
enum AppPresentation {
    static let titles: [String: String] = [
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
        "jp.sammynet.next.orti0144": "777Real：为美好的世界献上祝福！"
    ]

    static func knownTitle(_ id: String) -> String? { titles[id.lowercased()] }

    static func title(id: String, fallback: String, storeName: String? = nil) -> String {
        if let known = knownTitle(id) { return known }
        if let name = storeName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        let name = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? id : name
    }

    static func homeStore(for id: String) -> String? {
        let bundle = id.lowercased()
        if ["com.tencent.mhadv", "com.riotgames.league.wildrift"].contains(bundle) { return "tw" }
        if bundle.hasPrefix("jp.") { return "jp" }
        if bundle.hasPrefix("kr.") || bundle.hasPrefix("com.netmarble.") || bundle.hasPrefix("com.samsungcard.") || bundle.hasPrefix("com.shinhan.") || bundle.hasPrefix("com.hanabank.") || ["com.scbank.ma30", "com.starbucks.starbuckskr", "com.jawebs.baedal", "com.mozzet.lookpin"].contains(bundle) { return "kr" }
        if ["com.tencent.", "com.netease.", "com.mihoyo.", "com.wepie.", "com.bot.", "com.dygame.", "tv.danmaku."].contains(where: { bundle.hasPrefix($0) }) { return "cn" }
        return nil
    }

    static func storefronts(for id: String, region: String? = Locale.current.region?.identifier.lowercased()) -> [String] {
        var seen = Set<String>()
        let order: [String?] = [homeStore(for: id), "cn", "tw", region, "kr", "jp", "hk", "us"]
        return order.compactMap { $0 }.filter { seen.insert($0).inserted }
    }
}

// Public App Store lookup; names and icons are independent optional results.
enum IconStore {
    private static let missKey = "displayMetadataMisses.v21"
    private static let namesKey = "displayMetadataNames.v21"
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
        if id.caseInsensitiveCompare(Bundle.main.bundleIdentifier ?? "") == .orderedSame,
           let own = UIImage(named: "OwnListIcon") { return own }
        return UIImage(contentsOfFile: file(id).path)
    }

    static func cachedNames() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: namesKey) as? [String: String] ?? [:]
    }

    static func saveNames(_ names: [String: String]) {
        UserDefaults.standard.set(names, forKey: namesKey)
    }

    static func recentlyMissed(_ id: String) -> Bool {
        guard let misses = UserDefaults.standard.dictionary(forKey: missKey) as? [String: Double],
              let when = misses[id] else { return false }
        return Date().timeIntervalSince1970 - when < retryAfter
    }

    static func markMissed(_ ids: [String]) {
        var misses = UserDefaults.standard.dictionary(forKey: missKey) as? [String: Double] ?? [:]
        let now = Date().timeIntervalSince1970
        misses = misses.filter { now - $0.value < retryAfter }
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

    static func fetch(_ id: String, needsIcon: Bool, needsName: Bool) async -> (UIImage?, String?) {
        let session = URLSession.shared
        var foundIcon: UIImage?
        var foundName: String?
        for country in AppPresentation.storefronts(for: id) {
            if Task.isCancelled { break }
            var components = URLComponents(string: "https://itunes.apple.com/lookup")!
            components.queryItems = [URLQueryItem(name: "bundleId", value: id),
                                     URLQueryItem(name: "country", value: country),
                                     URLQueryItem(name: "entity", value: "software")]
            guard let url = components.url else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 8
            guard let (data, response) = try? await session.data(for: request),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let item = (try? JSONDecoder().decode(Lookup.self, from: data))?.results
                    .first(where: { $0.bundleId?.caseInsensitiveCompare(id) == .orderedSame }) else { continue }
            if needsName, foundName == nil,
               let name = item.trackName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { foundName = name }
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
            if (!needsIcon || foundIcon != nil) && (!needsName || foundName != nil) { break }
        }
        return (foundIcon, foundName)
    }
}

extension AppCatalog {
    func loadIcons() async {
        guard !loadingDisplayMetadata else { return }
        loadingDisplayMetadata = true
        defer { loadingDisplayMetadata = false }
        var names = IconStore.cachedNames()
        for app in apps {
            if icons[app.id] == nil { icons[app.id] = IconStore.cached(app.id) }
            if let name = names[app.id] { nameOverrides[app.id] = name }
        }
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
                if let name { nameOverrides[id] = name; names[id] = name }
                if !Task.isCancelled && ((needsIcon && image == nil) || (needsName && name == nil)) { misses.append(id) }
                if !Task.isCancelled, let (next, icon, name) = queue.next() {
                    group.addTask {
                        let result = await IconStore.fetch(next, needsIcon: icon, needsName: name)
                        return (next, result.0, result.1, icon, name)
                    }
                }
            }
        }
        IconStore.saveNames(names)
        IconStore.markMissed(misses)
    }
}
