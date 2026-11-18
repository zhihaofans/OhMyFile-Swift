//
//  RootTabView.swift
//  OhMyFile
//
//  应用主导航：文件 / 最近 / 设置。
//

import CrashKit
import OSLog
import SwiftUI

struct RootTabView: View {
    @AppStorage("settings.appearance") private var appearanceRaw = AppearanceMode.system.rawValue
    @AppStorage("settings.lightAccent") private var lightAccentHex = AccentColorStorage.defaultLightHex
    @AppStorage("settings.darkAccent") private var darkAccentHex = AccentColorStorage.defaultDarkHex

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    @State private var selectedTab: MainTab
    @State private var launchDirectory: LibraryDirectory?
    @State private var shareRefreshToken = UUID()
    @State private var openInboxToken = UUID()
    @State private var filesOpenRequest: FilesOpenRequest?
    @State private var openedExternalFile: ExternalFileRequest?
    @State private var openFileAlert: OpenFileAlert?
    @State private var isImporting = false
    @State private var lockController = AppLockController()
    @State private var crashReport: CrashReport?

    init() {
        let raw = UserDefaults.standard.string(forKey: "settings.launchPage")
            ?? LaunchPage.files.rawValue
        let page = LaunchPage(rawValue: raw) ?? .files

        _selectedTab = State(initialValue: page.mainTab)
        _launchDirectory = State(initialValue: page.directory)
    }

    private var appearance: AppearanceMode {
        AppearanceMode(rawValue: appearanceRaw) ?? .system
    }

    private var tintColor: Color {
        colorScheme == .dark
            ? AccentColorStorage.color(from: darkAccentHex)
            : AccentColorStorage.color(from: lightAccentHex)
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            filesTab
            recentTab
            toolsTab
            settingsTab
        }
        .preferredColorScheme(appearance.colorScheme)
        .tint(tintColor)
        .onOpenURL { url in
            if url.isFileURL {
                handleOpenFile(url)
            } else if url.scheme == "ohmyfile" {
                selectedTab = .files
                shareRefreshToken = UUID()
                openInboxToken = UUID()
            }
        }
        .sheet(item: $openedExternalFile) { request in
            ExternalFilePreviewView(url: request.url)
        }
        .alert(
            crashReport?.title ?? String(localized: "Crash Report"),
            isPresented: Binding(
                get: { crashReport != nil },
                set: { if !$0 { crashReport = nil } }
            )
        ) {
            Button("OK", role: .cancel) { crashReport = nil }
        } message: {
            Text(crashReport?.details ?? "")
        }
        .alert(item: $openFileAlert) { alert in
            switch alert {
            case .unsupported(let url):
                return Alert(
                    title: Text("Unsupported Format"),
                    message: Text("This file type cannot be previewed. Import it anyway?"),
                    primaryButton: .default(Text("Import")) {
                        importFile(url)
                    },
                    secondaryButton: .cancel()
                )
            case .error(let message):
                return Alert(
                    title: Text("Error"),
                    message: Text(message),
                    dismissButton: .cancel(Text("OK"))
                )
            }
        }
        .overlay {
            if isImporting {
                ProgressView("Importing…")
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .overlay {
            if lockController.isLocked {
                LockScreenView(controller: lockController)
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background || phase == .inactive {
                lockController.lock()
            } else if phase == .active {
                consumePendingImport()
            }

            AppLog.general.info("scene phase: \(scenePhaseLabel(phase), privacy: .public)")
        }
        .task {
            consumePendingImport()
            checkCrashReport()
            clearExpiredTrashIfNeeded()
        }
    }

    private var filesTab: some View {
        FilesView(
            refreshToken: shareRefreshToken,
            openInboxToken: openInboxToken,
            initialDirectory: launchDirectory,
            openRequest: filesOpenRequest
        )
        .tabItem { Label("Files", systemImage: "folder.fill") }
        .tag(MainTab.files)
    }

    private var recentTab: some View {
        RecentView(onShowInFolder: { url in
            showInFolder(url)
        })
        .tabItem { Label("Recent", systemImage: "clock.fill") }
        .tag(MainTab.recent)
    }

    private var toolsTab: some View {
        ToolsView()
            .tabItem { Label("Tools", systemImage: "wrench.and.screwdriver.fill") }
            .tag(MainTab.tools)
    }

    private var settingsTab: some View {
        SettingsView(lockController: lockController)
            .tabItem { Label("Settings", systemImage: "gearshape.fill") }
            .tag(MainTab.settings)
    }

    private func showInFolder(_ url: URL) {
        if let directory = FileLibrary.rootDirectory(for: url) {
            let library = FileLibrary()
            let folderURL: URL? = {
                guard directory != .trash,
                      let sub = library.relativeDirectoryPath(for: url, in: directory),
                      !sub.isEmpty,
                      let root = library.directoryURL(for: directory) else {
                    return nil
                }
                return root.appendingPathComponent(sub, isDirectory: true)
            }()

            filesOpenRequest = .internalFolder(
                FileOpenRequest(directory: directory, folderURL: folderURL)
            )
        } else if let location = MountedFoldersStore().containingFolder(for: url) {
            filesOpenRequest = .externalFolder(location.folder, location.folderURL)
        } else {
            return
        }

        selectedTab = .files
    }

    private func scenePhaseLabel(_ phase: ScenePhase) -> String {
        switch phase {
        case .active:
            return "active"
        case .inactive:
            return "inactive"
        case .background:
            return "background"
        @unknown default:
            return "unknown"
        }
    }

    private func clearExpiredTrashIfNeeded() {
        let days = UserDefaults.standard.integer(forKey: "settings.trashAutoClearDays")
        guard days > 0 else { return }

        Task {
            let removed = await Task.detached {
                (try? FileLibrary().clearExpiredTrash(olderThan: days)) ?? 0
            }.value

            if removed > 0 {
                AppLog.general.info("trash auto cleared: \(removed, privacy: .public)")
                shareRefreshToken = UUID()
            }
        }
    }

    private func checkCrashReport() {
        crashReport = CrashRecorder.shared.takePendingReport()
    }

    private func consumePendingImport() {
        Task {
            // 给分享扩展写入 App Group UserDefaults 留出同步时间。
            try? await Task.sleep(nanoseconds: 300_000_000)

            guard let defaults = UserDefaults(suiteName: "group.me.zzhhoo.OhMyFile") else { return }
            defaults.synchronize()

            let pending = defaults.integer(forKey: "pendingImportCount")
            guard pending > 0 else { return }

            defaults.set(0, forKey: "pendingImportCount")
            defaults.synchronize()
            AppLog.imports.info("share import count: \(pending, privacy: .public)")
            selectedTab = .files
            shareRefreshToken = UUID()
            openInboxToken = UUID()
        }
    }

    private func handleOpenFile(_ url: URL) {
        if FileCapabilityResolver.capability(for: url).canPreview {
            openedExternalFile = ExternalFileRequest(url: url)
        } else {
            openFileAlert = .unsupported(url)
        }
    }

    private func importFile(_ url: URL) {
        isImporting = true

        Task {
            let outcome = await Task.detached { () -> (URL?, String?) in
                let accessing = url.startAccessingSecurityScopedResource()
                defer {
                    if accessing {
                        url.stopAccessingSecurityScopedResource()
                    }
                }

                do {
                    return (try FileLibrary().importFile(from: url), nil)
                } catch {
                    let nsError = error as NSError
                    AppLog.imports.error("import failed: \(url.lastPathComponent, privacy: .public) domain=\(nsError.domain, privacy: .public) code=\(nsError.code, privacy: .public)")
                    return (nil, error.localizedDescription)
                }
            }.value

            isImporting = false

            if outcome.0 != nil {
                AppLog.imports.info("external import succeeded: \(url.lastPathComponent, privacy: .public)")
                selectedTab = .files
                shareRefreshToken = UUID()
                openInboxToken = UUID()
            } else {
                openFileAlert = .error(outcome.1 ?? "")
            }
        }
    }
}

private struct ExternalFileRequest: Identifiable {
    let url: URL
    var id: URL { url }
}

enum LaunchPage: String, CaseIterable {
    case settings
    case recent
    case tools
    case files
    case inbox
    case downloads
    case trash

    var mainTab: MainTab {
        switch self {
        case .settings:
            return .settings
        case .recent:
            return .recent
        case .tools:
            return .tools
        default:
            return .files
        }
    }

    var directory: LibraryDirectory? {
        switch self {
        case .inbox:
            return .inbox
        case .downloads:
            return .downloads
        case .trash:
            return .trash
        default:
            return nil
        }
    }
}

private enum OpenFileAlert: Identifiable {
    case unsupported(URL)
    case error(String)

    var id: String {
        switch self {
        case .unsupported(let url):
            return "unsupported-\(url.absoluteString)"
        case .error(let message):
            return "error-\(message)"
        }
    }
}

enum MainTab: Hashable {
    case files
    case recent
    case tools
    case settings
}

struct FileOpenRequest: Identifiable, Hashable {
    let id = UUID()
    let directory: LibraryDirectory
    let folderURL: URL?
}

struct FilesOpenRequest: Identifiable, Hashable {
    let id = UUID()
    let directory: LibraryDirectory?
    let folderURL: URL?
    let mountedFolder: MountedFolder?
    let mountedFolderURL: URL?

    static func internalFolder(_ request: FileOpenRequest) -> FilesOpenRequest {
        FilesOpenRequest(
            directory: request.directory,
            folderURL: request.folderURL,
            mountedFolder: nil,
            mountedFolderURL: nil
        )
    }

    static func externalFolder(_ folder: MountedFolder, _ folderURL: URL) -> FilesOpenRequest {
        FilesOpenRequest(
            directory: nil,
            folderURL: nil,
            mountedFolder: folder,
            mountedFolderURL: folderURL
        )
    }
}
