#!/usr/bin/env python3
"""Integrate the upstream Wallet-only UI and preserve the original ForceDuo engine."""
import json
import re
import shutil
import sys
from pathlib import Path

duo, hot = map(Path, sys.argv[1:3])
sources = duo / "Sources"
dest = sources / "WalletCards"
dest.mkdir(exist_ok=True)
def replace(s, old, new):
    if s.count(old) != 1:
        raise ValueError("Unexpected source context: " + old[:100])
    return s.replace(old, new, 1)
def cut(s, start, end):
    a = s.index(start)
    b = s.index(end, a)
    return s[:a] + s[b:]
def read(p):
    return p.read_text(encoding="utf-8")
def write(p, s):
    p.write_text(s, encoding="utf-8")

# Keep the existing upstream implementation; exclude passcode and wallpaper features.
for n in ["CardArtworkStore.swift", "CardPhotoCropView.swift", "CardPhotoPicker.swift",
          "HotdogFS.swift", "Localization.swift", "Models.swift"]:
    shutil.copy2(hot / "app/Core" / n, dest / n)
for n in ["HotdogAccess.h", "HotdogAccess.m"]:
    shutil.copy2(hot / "app/Hotdog" / n, dest / n)
# Avoid a duplicate Objective-C protocol symbol in the same executable.
p = dest / "HotdogAccess.m"
write(p, read(p).replace("HDVoiceShortcuts", "HCVoiceShortcuts"))

p = hot / "app/Core/AppViewModel.swift"
s = read(p)
s = cut(s, "    // MARK: - Passcode Themes tab", "    // MARK: - Shared")
s = cut(s, "    static var detectedDeviceLanguage", "    /// Where Apple Wallet")
s = cut(s, "    // MARK: - Documents directory scanner", "    // MARK: - Card management")
s = s[:s.index("    // MARK: - Poster Slice")] + "}\n"
s = replace(s, '        scanDocumentsDirectory()\n        posterBoardContainer = UserDefaults.standard.string(forKey: "hotcards.posterboard_container") ?? ""\n        loadSavedTendies()\n', "")
s = replace(s, '''            let targets = [
                Self.passesCardsRoot,
                HotdogFS.libraryRoot + "/Caches",
                HotdogFS.containersRoot + "/Data/Application",
                HotdogFS.mediaRoot,
            ]''', "            let targets = [Self.passesCardsRoot]")
# Do not automatically run a separate upstream diagnostic when launching ForceDuo.
s = replace(s, '''        // Launch argument for unattended device runs: start the access check.
        if ProcessInfo.processInfo.arguments.contains("-hotdog-selftest") {
            runAccessProbe()
        }
''', "")
write(dest / "AppViewModel.swift", s)

s = read(hot / "app/UI/ContentView.swift")
s = s[:s.index("// MARK: - Passcode Theme Tab")]
s = replace(s, "struct ContentView: View {", "struct HotCardsContentView: View {")
s = cut(s, "            PasscodeThemeTab()", "        }\n        .alert")
s = replace(s, "Apple Wallet skins, passcode themes and wallpapers through the hotd0g sandbox escape", "Wallet card artwork customization")
s = replace(s, "    @State private var showCredits = false\n", "    @State private var showCredits = false\n    @State private var confirmArtworkWrite = false\n")
s = replace(s, "            vm.flashCards()\n", "            confirmArtworkWrite = true\n")
s = replace(s, '            .alert("Couldn\\'t Load Photo", isPresented: $photoLoadFailed) {'.replace("\\'", "'"), '''            .confirmationDialog("Apply card artwork?", isPresented: $confirmArtworkWrite, titleVisibility: .visible) {
                Button("Apply artwork") { vm.flashCards() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Save your original artwork before applying. Only use this on your own device.")
            }
            .alert("Couldn't Load Photo", isPresented: $photoLoadFailed) {''')
write(dest / "HotCardsContentView.swift", s)

s = read(hot / "app/UI/AccessTab.swift")
s = replace(s, "Custom Wallet card skins, passcode themes and wallpapers on-device. File access comes from the hotd0g sandbox escape (iOS 15.0 – 27.3 RC); no pairing record and no VPN are needed.", "Wallet card artwork customization")
write(dest / "AccessTab.swift", s)

# The wallet view model is created only when this sheet is opened.
write(dest / "WalletCardsEntry.swift", '''import SwiftUI

struct WalletCardsEntry: View {
    @Environment(\\.dismiss) private var dismiss
    @StateObject private var wallet = AppViewModel()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Wallet Cards", systemImage: "creditcard.fill")
                    .font(.headline)
                Spacer()
                Button("Close") { dismiss() }
                    .disabled(wallet.cardFlashPhase == .running)
            }
            .padding()
            Divider()
            HotCardsContentView()
                .environmentObject(wallet)
        }
        .interactiveDismissDisabled(wallet.cardFlashPhase == .running)
    }
}
''')
p = sources / "App.swift"
s = read(p)
s = replace(s, "    @State private var visibility: NavigationSplitViewVisibility = .automatic", "    @State private var visibility: NavigationSplitViewVisibility = .automatic\n    @State private var showWalletCards = false")
s = replace(s, "Sidebar(filter: $filter)", "Sidebar(filter: $filter, showWalletCards: $showWalletCards)")
s = replace(s, "AppListView(filter: filter ?? .all, filterBinding: $filter)", "AppListView(filter: filter ?? .all, filterBinding: $filter, showWalletCards: $showWalletCards)")
s = replace(s, "        .navigationSplitViewStyle(.balanced)", "        .navigationSplitViewStyle(.balanced)\n        .sheet(isPresented: $showWalletCards) { WalletCardsEntry() }")
s = replace(s, "    @Binding var filter: AppFilter?\n", "    @Binding var filter: AppFilter?\n    @Binding var showWalletCards: Bool\n")
s = replace(s, '            Section("Device") {', '''            Section {
                Button("Wallet Cards", systemImage: "creditcard.fill") { showWalletCards = true }
            }
            Section("Device") {''')
s = replace(s, "    @Binding var filterBinding: AppFilter?\n", "    @Binding var filterBinding: AppFilter?\n    @Binding var showWalletCards: Bool\n")
s = replace(s, "        .toolbar {\n            ToolbarItem(placement: .topBarTrailing) {\n                Menu {", '''        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showWalletCards = true } label: {
                    Image(systemName: "creditcard.fill")
                }
                .accessibilityLabel(Text("Wallet Cards"))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {''')
write(p, s)

p = sources / "Bridge.h"
write(p, read(p) + '\n#import "WalletCards/HotdogAccess.h"\n')

# Merge existing localization keys without overwriting the ForceDuo translations.
catalog = json.loads(read(hot / "app/Localizable.xcstrings"))["strings"]
extra = {
    "Wallet card artwork customization": "钱包卡面自定义",
    "Apply card artwork?": "确认替换卡面？",
    "Apply artwork": "应用卡面",
    "Save your original artwork before applying. Only use this on your own device.": "应用前请保存原始卡面，仅在自己的设备上使用。",
}
for lang in ["en", "zh-Hans"]:
    p = sources / (lang + ".lproj") / "Localizable.strings"
    s = read(p)
    existing = set(re.findall(r'(?m)^\s*("(?:\\.|[^"\\])*")\s*=', s))
    pairs = {}
    for key, entry in catalog.items():
        value = entry.get("localizations", {}).get(lang, {}).get("stringUnit", {}).get("value")
        pairs[key] = value if value is not None else key
    pairs.update(extra if lang == "zh-Hans" else {k:k for k in extra})
    lines = []
    for key, value in pairs.items():
        q = json.dumps(key, ensure_ascii=False)
        if q not in existing:
            lines.append(q + " = " + json.dumps(value, ensure_ascii=False) + ";")
    write(p, s + "\n// HotCards Wallet artwork localization\n" + "\n".join(lines) + "\n")

p = duo / "project.yml"
s = read(p)
s = replace(s, "targets:\n", '''packages:
  ZIPFoundation:
    url: https://github.com/weichsel/ZIPFoundation
    from: 0.9.21
targets:
''')
s = replace(s, "    sources: [Sources]\n", '''    sources: [Sources]
    dependencies:
      - package: ZIPFoundation
''')
s = replace(s, 'MARKETING_VERSION: "2.1"', 'MARKETING_VERSION: "2.2"')
s = replace(s, 'CURRENT_PROJECT_VERSION: "5"', 'CURRENT_PROJECT_VERSION: "6"')
s = replace(s, "        INFOPLIST_KEY_CFBundleDisplayName: Force Duo", '''        INFOPLIST_KEY_CFBundleDisplayName: Force Duo
        INFOPLIST_KEY_NSPhotoLibraryAddUsageDescription: Save Wallet card artwork to Photos.
        INFOPLIST_KEY_NSPhotoLibraryUsageDescription: Select an image for card artwork.''')
write(p, s)
licenses = duo / "ThirdPartyNotices" / "HotCards"
licenses.mkdir(parents=True, exist_ok=True)
for name in ["LICENSE", "LICENSE-AirCard-iOS", "NOTICE"]:
    shutil.copy2(hot / name, licenses / name)
print("Wallet module integrated; ForceDuo engine untouched.")
