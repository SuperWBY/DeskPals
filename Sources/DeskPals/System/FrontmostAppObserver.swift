import AppKit
import DeskPalsCore
import Foundation

struct ObservedAppContext: Equatable {
    var category: AppContextCategory
    var bundleId: String
    var appName: String
    var pid: pid_t
}

/// Observes foreground application switches and macOS Space changes via NSWorkspace (no screen recording).
final class FrontmostAppObserver {
    var onContextChanged: ((ObservedAppContext, Bool) -> Void)?
    private var observers: [NSObjectProtocol] = []
    private(set) var currentContext: ObservedAppContext = ObservedAppContext(
        category: .idle,
        bundleId: "",
        appName: "Finder",
        pid: 0
    )

    func start() {
        stop()
        let nc = NSWorkspace.shared.notificationCenter
        observers.append(
            nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                self?.handleAppChange(app, spaceChanged: false)
            }
        )
        observers.append(
            nc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.handleAppChange(NSWorkspace.shared.frontmostApplication, spaceChanged: true)
            }
        )
        handleAppChange(NSWorkspace.shared.frontmostApplication, spaceChanged: false)
    }

    func stop() {
        let nc = NSWorkspace.shared.notificationCenter
        for obs in observers {
            nc.removeObserver(obs)
        }
        observers.removeAll()
    }

    private func handleAppChange(_ app: NSRunningApplication?, spaceChanged: Bool) {
        guard let app else { return }
        let bundleId = app.bundleIdentifier ?? ""
        let name = app.localizedName ?? ""
        // Ignore our own app switching to keep pet's accompaniment natural
        if bundleId == Bundle.main.bundleIdentifier {
            return
        }
        let category = Self.classify(bundleId: bundleId, appName: name)
        let ctx = ObservedAppContext(category: category, bundleId: bundleId, appName: name, pid: app.processIdentifier)
        currentContext = ctx
        onContextChanged?(ctx, spaceChanged)
    }

    static func classify(bundleId: String, appName: String) -> AppContextCategory {
        let id = bundleId.lowercased()
        let name = appName.lowercased()

        if id.contains("xcode") || id.contains("vscode") || id.contains("cursor") || id.contains("antigravity")
            || id.contains("terminal") || id.contains("iterm") || id.contains("warp") || id.contains("jetbrains")
            || id.contains("sublime") || id.contains("zed") || name.contains("code") || name.contains("terminal") {
            return .coding
        }

        if id.contains("zoom") || id.contains("tencent.meeting") || id.contains("webex") || id.contains("keynote")
            || name.contains("腾讯会议") || name.contains("zoom") {
            return .meeting
        }

        if id.contains("safari") || id.contains("chrome") || id.contains("arc") || id.contains("edge")
            || id.contains("firefox") || id.contains("brave") {
            return .browser
        }

        if id.contains("obsidian") || id.contains("notion") || id.contains("pages") || id.contains("notes")
            || id.contains("word") || id.contains("typora") || id.contains("bear") || id.contains("ulysses") {
            return .writing
        }

        if id.contains("feishu") || id.contains("lark") || id.contains("xinwechat") || id.contains("wechat")
            || id.contains("slack") || id.contains("discord") || id.contains("messages") || id.contains("telegram") {
            return .chat
        }

        if id.contains("quicktime") || id.contains("iina") || id.contains("vlc") || id.contains("music")
            || id.contains("spotify") || id.contains("bilibili") || id.contains("netflix") {
            return .media
        }

        return .idle
    }
}
