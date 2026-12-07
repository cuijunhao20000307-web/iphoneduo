import SwiftUI
import UniformTypeIdentifiers

@main struct DuoIPAApp: App {
    var body: some Scene { WindowGroup { PatcherView() } }
}
struct PatcherView: View {
    @State private var importer = false
    @State private var busy = false
    @State private var authorized = false
    @State private var report: PatchReport?
    @State private var failure: String?
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("独立 IPA 适配 · 0.1.0 Beta", systemImage: "iphone.gen3.radiowaves.left.and.right")
                        .font(.headline)
                    Text("适用于 iOS 27.3 的独立文件处理实验。无需访问 LaunchServices，不修改已安装的应用。")
                }
                Section("导入") {
                    Toggle("我有权修改该未加密 IPA", isOn: $authorized)
                        .disabled(busy)
                    Button("从文件导入并生成适配 IPA", systemImage: "square.and.arrow.down") { importer = true }
                        .disabled(!authorized || busy)
                    if busy { ProgressView("正在处理及验证…") }
                    if let failure { Text(failure).foregroundStyle(.red).textSelection(.enabled) }
                }
                if let report {
                    Section("输出") {
                        LabeledContent("应用", value: report.name)
                        LabeledContent("SDK", value: report.oldSDK + " → " + report.newSDK)
                        ShareLink(item: report.url) { Label("导出 IPA", systemImage: "square.and.arrow.up") }
                        Text("仅文件结构验证完成。必须使用有效证书和配置描述文件重新签名；尚未验证安装、运行及全屏显示。")
                            .font(.footnote)
                    }
                }
                Section("限制") {
                    Text("保留原始 IPA；不解密、不注入、不绕过签名。仅支持单架构 ARM64/ARM64e 且已有应用场景配置的 IPA。暂不支持嵌套应用及扩展，框架不修改。原有游戏音频和黑屏问题不保证修复。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Duo IPA 适配")
            .fileImporter(isPresented: $importer, allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .zip]) { result in
                switch result {
                case .success(let url): start(url)
                case .failure(let error): failure = error.localizedDescription
                }
            }
        }
    }
    private func start(_ url: URL) {
        guard authorized, !busy else { return }
        busy = true
        failure = nil
        if let old = report { try? FileManager.default.removeItem(at: old.url.deletingLastPathComponent()) }
        report = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try IPAPatcher.run(url) }
            }.value
            busy = false
            switch result {
            case .success(let value): report = value
            case .failure(let error): failure = error.localizedDescription
            }
        }
    }
}
