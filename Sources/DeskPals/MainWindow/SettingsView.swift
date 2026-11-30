import AppKit
import DeskPalsCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var apiKeyInput: String = KeychainHelper.loadAPIKey() ?? ""
    @State private var connectionStatus: String = ""
    @State private var isTesting: Bool = false
    @State private var launchAtLogin: Bool = LaunchAtLoginHelper.isEnabled
    @State private var hasAccessibility: Bool = WindowTracker.hasAccessibilityPermission()
    @State private var exportNotice: String = ""

    private var palette: ThemePalette {
        ThemePalette.resolve(coordinator.settings.themeMode)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // 1. OpenCode Go Settings
                settingsCard(title: "OpenCode Go AI 配置（API Key 仅存 macOS Keychain）") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("API Key")
                                .frame(width: 96, alignment: .leading)
                            SecureField("输入 OPENCODE_API_KEY", text: $apiKeyInput)
                                .textFieldStyle(.roundedBorder)
                            Button("保存") {
                                _ = KeychainHelper.saveAPIKey(apiKeyInput)
                                connectionStatus = apiKeyInput.isEmpty ? "已清除 API Key" : "已安全写入 Keychain"
                            }
                        }

                        HStack {
                            Text("快捷预设")
                                .frame(width: 96, alignment: .leading)
                            HStack(spacing: 8) {
                                ForEach(OpenCodeEndpointPreset.all) { preset in
                                    let isActive = coordinator.settings.openCodeBaseURL
                                        .trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) == preset.baseURL
                                    Button {
                                        let currentBase = coordinator.settings.openCodeBaseURL
                                            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
                                        let styleChanged = coordinator.settings.openCodeAPIStyle != preset.apiStyle
                                        let currentPreset = OpenCodeEndpointPreset.all.first(where: { $0.baseURL == currentBase })
                                        coordinator.updateSettings { s in
                                            s.openCodeAPIStyle = preset.apiStyle
                                            s.openCodeBaseURL = preset.baseURL
                                            if styleChanged
                                                || s.openCodeFastModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                                || s.openCodeFastModel == "glm-5"
                                                || s.openCodeFastModel == currentPreset?.fastModel {
                                                s.openCodeFastModel = preset.fastModel
                                            }
                                            if styleChanged
                                                || s.openCodeReviewModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                                || s.openCodeReviewModel == "kimi-k2.5"
                                                || s.openCodeReviewModel == currentPreset?.reviewModel {
                                                s.openCodeReviewModel = preset.reviewModel
                                            }
                                        }
                                        connectionStatus = ""
                                    } label: {
                                        Text(preset.label)
                                            .font(.system(size: 11, weight: .semibold))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(
                                                RoundedRectangle(cornerRadius: 7)
                                                    .fill(isActive ? palette.accent : palette.selectedFill)
                                            )
                                            .foregroundColor(isActive ? .white : palette.primaryText)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        HStack {
                            Text("接口风格")
                                .frame(width: 96, alignment: .leading)
                            Picker("", selection: Binding(
                                get: { coordinator.settings.openCodeAPIStyle },
                                set: { v in coordinator.updateSettings { $0.openCodeAPIStyle = v } }
                            )) {
                                ForEach(OpenCodeAPIStyle.allCases, id: \.self) { style in
                                    Text(style.displayName).tag(style)
                                }
                            }
                            .labelsHidden()
                        }

                        HStack {
                            Text("Base URL")
                                .frame(width: 96, alignment: .leading)
                            TextField("https://opencode.ai/inference/go/openai/v1", text: Binding(
                                get: { coordinator.settings.openCodeBaseURL },
                                set: { v in coordinator.updateSettings { $0.openCodeBaseURL = v } }
                            ))
                            .textFieldStyle(.roundedBorder)
                        }

                        HStack {
                            Text("快记模型")
                                .frame(width: 96, alignment: .leading)
                            TextField("glm-5.3-flash", text: Binding(
                                get: { coordinator.settings.openCodeFastModel },
                                set: { v in coordinator.updateSettings { $0.openCodeFastModel = v } }
                            ))
                            .textFieldStyle(.roundedBorder)

                            Text("复盘模型")
                                .frame(width: 68, alignment: .trailing)
                            TextField("glm-5.3", text: Binding(
                                get: { coordinator.settings.openCodeReviewModel },
                                set: { v in coordinator.updateSettings { $0.openCodeReviewModel = v } }
                            ))
                            .textFieldStyle(.roundedBorder)
                        }

                        Text("说明：已针对 OpenCode Go 订阅自动附带 x-opencode-session 与 User-Agent 请求头；推荐模型 glm-5.3-flash、glm-5.3、deepseek-v4.1-flash、kimi-k3。")
                            .font(.system(size: 11))
                            .foregroundColor(palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(alignment: .top) {
                            Button {
                                isTesting = true
                                _ = KeychainHelper.saveAPIKey(apiKeyInput)
                                Task {
                                    let msg = await coordinator.testOpenCodeConnection(apiKey: apiKeyInput)
                                    await MainActor.run {
                                        self.connectionStatus = msg
                                        self.isTesting = false
                                    }
                                }
                            } label: {
                                if isTesting { ProgressView().controlSize(.small) } else { Text("测试连通性") }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(palette.accent)

                            if !connectionStatus.isEmpty {
                                Text(connectionStatus)
                                    .font(.system(size: 12))
                                    .foregroundColor(connectionStatus.hasPrefix("连接成功") ? palette.success : .red)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }

                // 2. Appearance & Interaction
                settingsCard(title: "外观主题与交互偏好") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("界面主题")
                                .frame(width: 96, alignment: .leading)
                            Picker("", selection: Binding(
                                get: { coordinator.settings.themeMode },
                                set: { v in coordinator.updateSettings { $0.themeMode = v } }
                            )) {
                                ForEach(ThemeMode.allCases, id: \.self) { m in
                                    Text(m.displayName).tag(m)
                                }
                            }
                            .pickerStyle(.segmented)
                        }

                        HStack {
                            Text("双击宠物")
                                .frame(width: 96, alignment: .leading)
                            Picker("", selection: Binding(
                                get: { coordinator.settings.doubleClickAction },
                                set: { v in coordinator.updateSettings { $0.doubleClickAction = v } }
                            )) {
                                ForEach(DoubleClickAction.allCases, id: \.self) { act in
                                    Text(act.displayName).tag(act)
                                }
                            }
                            .pickerStyle(.segmented)
                        }

                        Toggle("鼠标悬停 0.8 秒显示极简任务摘要", isOn: Binding(
                            get: { coordinator.settings.hoverSummaryEnabled },
                            set: { v in coordinator.updateSettings { $0.hoverSummaryEnabled = v } }
                        ))

                        Toggle("钉住宠物位置（关闭则自动跟随当前活跃窗口顶栏/边缘）", isOn: Binding(
                            get: { coordinator.settings.isPinned },
                            set: { _ in coordinator.togglePinnedMode() }
                        ))

                        Toggle("允许宠物在窗口顶栏与 Dock 自主跑跳漫步", isOn: Binding(
                            get: { coordinator.settings.autonomousRoamingEnabled },
                            set: { v in coordinator.updateSettings { $0.autonomousRoamingEnabled = v } }
                        ))

                        Toggle("开启 V2 宠物 16 方向真实鼠标转头追视", isOn: Binding(
                            get: { coordinator.settings.gaze16DirectionEnabled },
                            set: { v in coordinator.updateSettings { $0.gaze16DirectionEnabled = v } }
                        ))

                        HStack {
                            Text("全局快记热键")
                                .frame(width: 96, alignment: .leading)
                            Picker("", selection: Binding(
                                get: {
                                    HotkeyPreset.all.first(where: {
                                        $0.keyCode == coordinator.settings.hotkeyKeyCode
                                            && $0.modifiers == coordinator.settings.hotkeyModifiers
                                    })?.id ?? "opt_k"
                                },
                                set: { presetId in
                                    if let preset = HotkeyPreset.all.first(where: { $0.id == presetId }) {
                                        coordinator.updateGlobalHotkey(keyCode: preset.keyCode, modifiers: preset.modifiers)
                                    }
                                }
                            )) {
                                ForEach(HotkeyPreset.all) { preset in
                                    Text(preset.label).tag(preset.id)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 220)
                            Text("切换即刻生效")
                                .font(.system(size: 11))
                                .foregroundColor(palette.secondaryText)
                        }
                    }
                }

                // 3. Reminder Cadence
                settingsCard(title: "分时段提醒与择机轻推") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 16) {
                            timeField("晨间简报", hour: Binding(
                                get: { coordinator.settings.morningBriefHour },
                                set: { v in coordinator.updateSettings { $0.morningBriefHour = v } }
                            ), minute: Binding(
                                get: { coordinator.settings.morningBriefMinute },
                                set: { v in coordinator.updateSettings { $0.morningBriefMinute = v } }
                            ))
                            timeField("午后轻推", hour: Binding(
                                get: { coordinator.settings.afternoonNudgeHour },
                                set: { v in coordinator.updateSettings { $0.afternoonNudgeHour = v } }
                            ), minute: Binding(
                                get: { coordinator.settings.afternoonNudgeMinute },
                                set: { v in coordinator.updateSettings { $0.afternoonNudgeMinute = v } }
                            ))
                            timeField("晚间结算", hour: Binding(
                                get: { coordinator.settings.eveningReviewHour },
                                set: { v in coordinator.updateSettings { $0.eveningReviewHour = v } }
                            ), minute: Binding(
                                get: { coordinator.settings.eveningReviewMinute },
                                set: { v in coordinator.updateSettings { $0.eveningReviewMinute = v } }
                            ))
                        }
                        Text("说明：普通提醒会自动避开连续打字、全屏视频与会议状态，等待自然停顿后弹出（无需任何录屏权限）。")
                            .font(.system(size: 11.5))
                            .foregroundColor(palette.secondaryText)
                    }
                }

                // 4. Permissions, Backup & Launch
                settingsCard(title: "系统权限、本地备份与启动") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("辅助功能权限")
                                .frame(width: 96, alignment: .leading)
                            Text(hasAccessibility ? "已授权（支持活跃窗口顶栏精准贴附）" : "未授权（当前已优雅降级为屏幕边缘/桌面模式）")
                                .font(.system(size: 12))
                                .foregroundColor(hasAccessibility ? palette.success : palette.accent)
                            Spacer()
                            Button("刷新状态") {
                                hasAccessibility = WindowTracker.hasAccessibilityPermission()
                            }
                            .controlSize(.small)
                            if !hasAccessibility {
                                Button("去系统设置开启") {
                                    _ = WindowTracker.hasAccessibilityPermission(prompt: true)
                                    WindowTracker.openAccessibilitySettings()
                                }
                                .controlSize(.small)
                            }
                        }

                        Toggle("开机自动启动 DeskPals", isOn: Binding(
                            get: { launchAtLogin },
                            set: { v in
                                launchAtLogin = v
                                _ = LaunchAtLoginHelper.setEnabled(v)
                            }
                        ))

                        HStack(spacing: 10) {
                            Button("导出本地 JSON 备份") { exportBackup(asMarkdown: false) }
                            Button("导出 Markdown 日报/周报") { exportBackup(asMarkdown: true) }
                            if !exportNotice.isEmpty {
                                Text(exportNotice)
                                    .font(.system(size: 11.5))
                                    .foregroundColor(palette.success)
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
    }

    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 13.5, weight: .bold))
                .foregroundColor(palette.primaryText)
            content()
                .font(.system(size: 12.5))
                .foregroundColor(palette.primaryText)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(palette.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.border, lineWidth: 0.8))
    }

    private func timeField(_ label: String, hour: Binding<Int>, minute: Binding<Int>) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 12))
            Stepper("", value: hour, in: 0...23).labelsHidden()
            Text(String(format: "%02d:%02d", hour.wrappedValue, minute.wrappedValue))
                .font(.system(size: 12, design: .monospaced))
            Stepper("", value: minute, in: 0...55, step: 5).labelsHidden()
        }
    }

    private func exportBackup(asMarkdown: Bool) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = asMarkdown ? "DeskPals-周报.md" : "DeskPals-backup.json"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                if asMarkdown {
                    try ExportService.exportMarkdownReport(from: coordinator.store, to: url)
                } else {
                    try ExportService.exportJSON(from: coordinator.store, to: url)
                }
                exportNotice = "已导出：\(url.lastPathComponent)"
            } catch {
                exportNotice = "导出失败：\(error.localizedDescription)"
            }
        }
    }
}
