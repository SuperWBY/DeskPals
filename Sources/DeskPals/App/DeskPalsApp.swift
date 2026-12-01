import AppKit
import DeskPalsCore
import SwiftUI

final class DeskPalsAppDelegate: NSObject, NSApplicationDelegate {
    var coordinator: AppCoordinator?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if coordinator == nil {
            coordinator = AppCoordinator()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct DeskPalsApp: App {
    @NSApplicationDelegateAdaptor(DeskPalsAppDelegate.self) var appDelegate

    var body: some Scene {
        MenuBarExtra("DeskPals", systemImage: "pawprint.fill") {
            Button("快速记一条 (\(appDelegate.coordinator?.hotkeyDisplayLabel ?? "⌥ + K"))") {
                appDelegate.coordinator?.toggleQuickCapture()
            }
            Button("打开今日与本周工作台") {
                appDelegate.coordinator?.openMainWindow(tab: .tasks)
            }
            Button("切换宠物与性格库") {
                appDelegate.coordinator?.openMainWindow(tab: .petLibrary)
            }
            Button("AI 复盘与习惯记忆") {
                appDelegate.coordinator?.openMainWindow(tab: .aiReview)
            }
            Button("设置与 OpenCode Go") {
                appDelegate.coordinator?.openMainWindow(tab: .settings)
            }
            Divider()
            Button(appDelegate.coordinator?.isPetHidden == true ? "显示噜噜" : "暂时隐藏噜噜") {
                appDelegate.coordinator?.togglePetHidden()
            }
            if appDelegate.coordinator?.settings.isPinned == true {
                Button("继续跟着我走") {
                    appDelegate.coordinator?.togglePinnedMode()
                }
            }
            Divider()
            Button("退出 DeskPals") {
                NSApp.terminate(nil)
            }
        }
    }
}
