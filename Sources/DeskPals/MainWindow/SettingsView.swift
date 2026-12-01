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
    @State private var showAdvancedAI: Bool = false
    @State private var showGreetingHours: Bool = false
    @State private var showSystemBackup: Bool = false
    @State private var keychainDenied: Bool = KeychainHelper.wasAccessDeniedThisSession

    private var palette: ThemePalette {
        ThemePalette.resolve(coordinator.settings.themeMode)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // 1. AI Assistant (clean by default; advanced connection collapsed)
                settingsCard(title: "AI 助手") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            Text("API Key")
                                .frame(width: 88, alignment: .leading)
                            SecureField("输入 OpenCode Go API Key", text: $apiKeyInput)
                                .textFieldStyle(.roundedBorder)
                            ApplePillButton(
                                title: "保存",
                                textColor: palette.primaryText,
                                fill: palette.selectedFill,
                                hoverFill: palette.hoverFill
                            ) {
                                let ok = KeychainHelper.saveAPIKey(apiKeyInput)
                                keychainDenied = KeychainHelper.wasAccessDeniedThisSession
                                if ok {
                                    connectionStatus = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        ? "已清除 API Key"
                                        : "已安全保存到本机钥匙串"
                                } else {
                                    connectionStatus = "保存到钥匙串失败，请再试一次"
                                }
                            }
                        }

                        if keychainDenied {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "key.fill")
                                    .foregroundColor(palette.accent)
                                    .frame(width: 28, height: 28)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("这次没读到钥匙串里的 Key（可能点了取消）。噜噜会先用本地暖心台词陪你，不会反复弹窗。")
                                        .font(.system(size: 12))
                                        .foregroundColor(palette.secondaryText)
                                        .fixedSize(horizontal: false, vertical: true)
                                    ApplePillButton(
                                        title: "重试读取钥匙串",
                                        textColor: .white,
                                        fill: palette.accent,
                                        hoverFill: palette.accent.opacity(0.86),
                                        horizontalPadding: 10,
                                        verticalPadding: 6,
                                        fontSize: 11.5,
                                        minHeight: 28
                                    ) {
                                        if let key = KeychainHelper.retryLoadAPIKey() {
                                            apiKeyInput = key
                                            keychainDenied = false
                                            connectionStatus = "已重新读取 API Key"
                                        } else {
                                            keychainDenied = KeychainHelper.wasAccessDeniedThisSession
                                            connectionStatus = keychainDenied
                                                ? "仍未授权钥匙串访问"
                                                : "钥匙串里还没有 API Key"
                                        }
                                    }
                                }
                            }
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(palette.accent.opacity(0.10))
                            )
                        }

                        HStack(spacing: 10) {
                            Text("思考深度")
                                .frame(width: 88, alignment: .leading)
                            Picker("", selection: Binding(
                                get: { coordinator.settings.openCodeReasoningEffort },
                                set: { v in coordinator.updateSettings { $0.openCodeReasoningEffort = v } }
                            )) {
                                ForEach(AIReasoningEffort.allCases, id: \.self) { effort in
                                    Text(effort.displayName).tag(effort)
                                }
                            }
                            .pickerStyle(.segmented)
                        }

                        HStack(alignment: .center, spacing: 10) {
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
                                if isTesting {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Text("测试连接")
                                }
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

                        AppleCollapsibleSection(
                            title: "高级连接设置",
                            isExpanded: $showAdvancedAI,
                            palette: palette
                        ) {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("快捷预设")
                                        .frame(width: 88, alignment: .leading)
                                    HStack(spacing: 6) {
                                        ForEach(OpenCodeEndpointPreset.all) { preset in
                                            let isActive = coordinator.settings.openCodeBaseURL
                                                .trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) == preset.baseURL
                                            ApplePillButton(
                                                title: preset.label,
                                                textColor: isActive ? .white : palette.primaryText,
                                                fill: isActive ? palette.accent : palette.selectedFill,
                                                hoverFill: isActive ? palette.accent.opacity(0.88) : palette.hoverFill,
                                                horizontalPadding: 10,
                                                verticalPadding: 5,
                                                fontSize: 11
                                            ) {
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
                                            }
                                        }
                                    }
                                }

                                HStack {
                                    Text("接口风格")
                                        .frame(width: 88, alignment: .leading)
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
                                        .frame(width: 88, alignment: .leading)
                                    TextField("https://opencode.ai/inference/go/openai/v1", text: Binding(
                                        get: { coordinator.settings.openCodeBaseURL },
                                        set: { v in coordinator.updateSettings { $0.openCodeBaseURL = v } }
                                    ))
                                    .textFieldStyle(.roundedBorder)
                                }

                                HStack {
                                    Text("快记模型")
                                        .frame(width: 88, alignment: .leading)
                                    TextField("glm-5.3-flash", text: Binding(
                                        get: { coordinator.settings.openCodeFastModel },
                                        set: { v in coordinator.updateSettings { $0.openCodeFastModel = v } }
                                    ))
                                    .textFieldStyle(.roundedBorder)

                                    Text("复盘模型")
                                        .frame(width: 66, alignment: .trailing)
                                    TextField("glm-5.3", text: Binding(
                                        get: { coordinator.settings.openCodeReviewModel },
                                        set: { v in coordinator.updateSettings { $0.openCodeReviewModel = v } }
                                    ))
                                    .textFieldStyle(.roundedBorder)
                                }
                            }
                            .padding(.top, 4)
                        }
                    }
                }

                // 2. Feishu Calendar & Tasks Sync
                settingsCard(title: "飞书日程与任务") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("自动同步我的飞书日程和待办任务（每 5 分钟）", isOn: Binding(
                            get: { coordinator.settings.feishuSyncEnabled },
                            set: { v in
                                coordinator.updateSettings { $0.feishuSyncEnabled = v }
                                if v {
                                    Task { await coordinator.syncFeishuNow(silent: true) }
                                }
                            }
                        ))

                        HStack(spacing: 10) {
                            Text(coordinator.feishuStatusText)
                                .font(.system(size: 12))
                                .foregroundColor(palette.secondaryText)
                            Spacer()
                            Button {
                                Task { await coordinator.syncFeishuNow(silent: false) }
                            } label: {
                                if coordinator.isSyncingFeishu {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Text("立即同步")
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(!coordinator.settings.feishuSyncEnabled || coordinator.isSyncingFeishu)
                        }
                    }
                }

                // 3. Appearance & Shortcut
                settingsCard(title: "外观与快捷键") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("界面外观")
                                .frame(width: 88, alignment: .leading)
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
                            Text("快记热键")
                                .frame(width: 88, alignment: .leading)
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
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .top) {
                                Text("点击宠物")
                                    .frame(width: 88, alignment: .leading)
                                Text(DoubleClickAction.petHead.settingsHint)
                                    .font(.system(size: 12))
                                    .foregroundColor(palette.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Text("快记请用上方热键；右键菜单也可打开今日卡片。")
                                .font(.system(size: 11))
                                .foregroundColor(palette.secondaryText.opacity(0.9))
                                .padding(.leading, 88)
                        }
                    }
                }

                // 4. Pet Companion Behavior
                settingsCard(title: "宠物陪伴") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Text("宠物大小")
                                .frame(width: 88, alignment: .leading)
                            ApplePillButton(title: "小", textColor: palette.primaryText, fill: palette.selectedFill, hoverFill: palette.hoverFill) {
                                coordinator.setPetScale(0.75)
                            }
                            ApplePillButton(title: "中", textColor: palette.primaryText, fill: palette.selectedFill, hoverFill: palette.hoverFill) {
                                coordinator.setPetScale(1.0)
                            }
                            ApplePillButton(title: "大", textColor: palette.primaryText, fill: palette.selectedFill, hoverFill: palette.hoverFill) {
                                coordinator.setPetScale(1.35)
                            }
                            Slider(
                                value: Binding(
                                    get: { coordinator.settings.petScale },
                                    set: { coordinator.setPetScale($0) }
                                ),
                                in: 0.5...1.8
                            )
                            Text("\(Int(coordinator.settings.petScale * 100))%")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundColor(palette.secondaryText)
                                .frame(width: 42, alignment: .trailing)
                        }

                        Toggle("固定在当前桌面位置（关闭则智能伴随当前窗口）", isOn: Binding(
                            get: { coordinator.settings.isPinned },
                            set: { _ in coordinator.togglePinnedMode() }
                        ))

                        Toggle("空闲时偶尔自己在桌面散步", isOn: Binding(
                            get: { coordinator.settings.autonomousRoamingEnabled },
                            set: { v in coordinator.updateSettings { $0.autonomousRoamingEnabled = v } }
                        ))

                        Toggle("鼠标停在宠物身上时显示今日小提示", isOn: Binding(
                            get: { coordinator.settings.hoverSummaryEnabled },
                            set: { v in coordinator.updateSettings { $0.hoverSummaryEnabled = v } }
                        ))

                        Toggle("开机自动启动 DeskPals", isOn: Binding(
                            get: { launchAtLogin },
                            set: { v in
                                launchAtLogin = v
                                _ = LaunchAtLoginHelper.setEnabled(v)
                            }
                        ))
                    }
                }

                // 5. Living-Pet Gentle Check-ins
                settingsCard(title: "宠物轻声问候") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("在你打字停顿或切换工作时，轻声问候并提醒", isOn: Binding(
                            get: { coordinator.settings.gentleCheckInsEnabled },
                            set: { v in coordinator.updateSettings { $0.gentleCheckInsEnabled = v } }
                        ))

                        HStack {
                            Text("陪伴频率")
                                .frame(width: 88, alignment: .leading)
                            Picker("", selection: Binding(
                                get: { coordinator.settings.companionChatterFrequency },
                                set: { v in coordinator.updateSettings { $0.companionChatterFrequency = v } }
                            )) {
                                ForEach(CompanionChatterFrequency.allCases, id: \.self) { freq in
                                    Text(freq.displayName).tag(freq)
                                }
                            }
                            .pickerStyle(.segmented)
                        }

                        Text("全屏看视频、开会或勿扰时噜噜会先憋着，等你空下来再轻声说；默认「偶尔」。")
                            .font(.system(size: 11.5))
                            .foregroundColor(palette.secondaryText)

                        AppleCollapsibleSection(
                            title: "调整问候时段",
                            isExpanded: $showGreetingHours,
                            palette: palette
                        ) {
                            HStack(spacing: 16) {
                                timeField("早上", hour: Binding(
                                    get: { coordinator.settings.morningBriefHour },
                                    set: { v in coordinator.updateSettings { $0.morningBriefHour = v } }
                                ), minute: Binding(
                                    get: { coordinator.settings.morningBriefMinute },
                                    set: { v in coordinator.updateSettings { $0.morningBriefMinute = v } }
                                ))
                                timeField("下午", hour: Binding(
                                    get: { coordinator.settings.afternoonNudgeHour },
                                    set: { v in coordinator.updateSettings { $0.afternoonNudgeHour = v } }
                                ), minute: Binding(
                                    get: { coordinator.settings.afternoonNudgeMinute },
                                    set: { v in coordinator.updateSettings { $0.afternoonNudgeMinute = v } }
                                ))
                                timeField("晚上", hour: Binding(
                                    get: { coordinator.settings.eveningReviewHour },
                                    set: { v in coordinator.updateSettings { $0.eveningReviewHour = v } }
                                ), minute: Binding(
                                    get: { coordinator.settings.eveningReviewMinute },
                                    set: { v in coordinator.updateSettings { $0.eveningReviewMinute = v } }
                                ))
                            }
                            .padding(.top, 4)
                        }
                    }
                }

                // 6. Permissions & Local Backup (collapsed)
                settingsCard(title: "权限与数据备份") {
                    AppleCollapsibleSection(
                        title: "辅助功能权限与本地导出",
                        isExpanded: $showSystemBackup,
                        palette: palette
                    ) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("窗口贴附权限")
                                    .frame(width: 88, alignment: .leading)
                                Text(hasAccessibility ? "已开启" : "未开启（当前可正常停留在桌面边缘）")
                                    .font(.system(size: 12))
                                    .foregroundColor(hasAccessibility ? palette.success : palette.secondaryText)
                                Spacer()
                                Button("刷新") {
                                    hasAccessibility = WindowTracker.hasAccessibilityPermission()
                                }
                                .controlSize(.small)
                                if !hasAccessibility {
                                    Button("去系统设置") {
                                        _ = WindowTracker.hasAccessibilityPermission(prompt: true)
                                        WindowTracker.openAccessibilitySettings()
                                    }
                                    .controlSize(.small)
                                }
                            }

                            HStack(spacing: 10) {
                                Button("导出 JSON 备份") { exportBackup(asMarkdown: false) }
                                Button("导出 Markdown 周报") { exportBackup(asMarkdown: true) }
                                if !exportNotice.isEmpty {
                                    Text(exportNotice)
                                        .font(.system(size: 11.5))
                                        .foregroundColor(palette.success)
                                }
                            }
                        }
                        .padding(.top, 4)
                    }
                }
            }
            .padding(22)
        }
    }

    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(palette.primaryText)
            content()
                .font(.system(size: 12.5))
                .foregroundColor(palette.primaryText)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(palette.border, lineWidth: 0.8)
        )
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
