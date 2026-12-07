import Foundation
import ZIPFoundation

struct PatchReport: Sendable {
    let url: URL
    let name: String
    let oldSDK: String
    let newSDK: String
}
enum IPAPatcher {
    static func read(_ entry: Entry, from archive: Archive, limit: Int) throws -> Data {
        guard entry.type == .file, entry.uncompressedSize <= UInt64(limit) else { throw PatchError("文件类型或大小超出测试版范围") }
        var data = Data()
        let crc = try archive.extract(entry, consumer: { chunk in
            guard chunk.count <= limit - data.count else { throw PatchError("解压数据超出限制") }
            data.append(chunk)
        })
        guard crc == entry.checksum, UInt64(data.count) == entry.uncompressedSize else { throw PatchError("ZIP 校验失败") }
        return data
    }
    static func entries(_ archive: Archive) throws -> [String: Entry] {
        var result: [String: Entry] = [:], seen = Set<String>()
        var total: UInt64 = 0
        for e in archive {
            let path = e.path
            let components = path.split(separator: "/", omittingEmptySubsequences: false)
            let parts = e.type == .directory && path.hasSuffix("/") ? Array(components.dropLast()) : components
            guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  !path.contains("\\"), !path.contains("\0"), e.type != .symlink,
                  seen.insert(parts.joined(separator: "/").precomposedStringWithCanonicalMapping.lowercased()).inserted,
                  result.count < 100_000, e.uncompressedSize <= 4_000_000_000 - total else {
                throw PatchError("IPA 包含不安全或不受支持的 ZIP 结构")
            }
            total += e.uncompressedSize
            result[path] = e
        }
        return result
    }
    static func replace(_ path: String, data: Data, in archive: Archive, permissions: UInt16) throws {
        guard let old = archive[path] else { throw PatchError("缺少原始文件") }
        try archive.remove(old)
        try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count),
                             permissions: permissions, compressionMethod: .deflate,
                             provider: { position, size in
            let p = Int(position)
            guard p >= 0, size >= 0, p <= data.count, size <= data.count-p else { throw PatchError("ZIP 写入范围无效") }
            return data.subdata(in: p..<(p+size))
        })
    }
    static func run(_ input: URL) throws -> PatchReport {
        let scoped = input.startAccessingSecurityScopedResource()
        defer { if scoped { input.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Duo-"+UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let output = root.appendingPathComponent("Duo-patched.ipa")
        var success = false
        defer { if !success { try? fm.removeItem(at: root) } }
        let size = try input.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, size <= 2_000_000_000 else { throw PatchError("测试版支持小于 2 GB 的 IPA") }
        try fm.copyItem(at: input, to: output)
        let archive = try Archive(url: output, accessMode: .update)
        let listing = try entries(archive)
        let plistPaths = listing.keys.filter { p in
            let pieces = p.split(separator: "/")
            return pieces.count == 3 && pieces[0] == "Payload" && pieces[1].hasSuffix(".app") && pieces[2] == "Info.plist"
        }
        guard plistPaths.count == 1, let plistPath = plistPaths.first, let plistEntry = listing[plistPath] else {
            throw PatchError("IPA 必须仅包含一个主应用")
        }
        let base = String(plistPath.dropLast("Info.plist".count))
        guard !listing.keys.contains(where: { p in
            let s = p.split(separator: "/")
            return s.count > 2 && (s.dropFirst(2).contains(where: { $0.hasSuffix(".appex") || $0.hasSuffix(".app") }))
        }) else { throw PatchError("测试版暂不支持嵌套 App 或扩展") }
        let oldPlist = try read(plistEntry, from: archive, limit: 4_000_000)
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard var plist = try PropertyListSerialization.propertyList(from: oldPlist, options: [], format: &format) as? [String: Any],
              let exe = plist["CFBundleExecutable"] as? String,
              !exe.isEmpty, exe != ".", exe != "..", !exe.contains("/"), !exe.contains("\\"), !exe.contains("\0"),
              let family = plist["UIDeviceFamily"] as? [Int], family.contains(1) || family.contains(2),
              plist["UIApplicationSceneManifest"] is [String: Any],
              let entry = listing[base+exe] else {
            throw PatchError("应用缺少可用的场景配置或主程序")
        }
        let raw = try read(entry, from: archive, limit: 128_000_000)
        let (patched, old, new) = try MachSDK.patch(raw)
        guard old < new else { throw PatchError("主程序已使用 SDK 27.1 或更新版本，未生成重复补丁") }
        let name = plist["CFBundleDisplayName"] as? String ?? plist["CFBundleName"] as? String ?? exe
        let sdkName = "iphoneos\(new >> 16).\((new >> 8) & 255)"
        plist["DTSDKName"] = sdkName
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: format, options: 0)
        try replace(base+exe, data: patched, in: archive, permissions: 0o755)
        try replace(plistPath, data: plistData, in: archive, permissions: 0o644)
        let verify = try Archive(url: output, accessMode: .read)
        let check = try entries(verify)
        guard Set(check.keys) == Set(listing.keys),
              let v = check[base+exe], let p = check[plistPath],
              try read(v, from: verify, limit: 128_000_000) == patched,
              try read(p, from: verify, limit: 4_000_000) == plistData else {
            throw PatchError("输出文件验证失败")
        }
        success = true
        return PatchReport(url: output, name: name, oldSDK: MachSDK.version(old), newSDK: MachSDK.version(new))
    }
}
