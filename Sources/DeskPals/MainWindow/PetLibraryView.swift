import AppKit
import DeskPalsCore
import SwiftUI

private enum PetLibrarySubTab: String, CaseIterable {
    case installed = "已安装宠物"
    case petdexOnline = "Petdex 在线库 (5,340+)"
}

struct PetLibraryView: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var subTab: PetLibrarySubTab = .installed
    @State private var searchQuery: String = ""
    @State private var onlineQuery: String = ""
    @State private var customPersonaPrompt: String = ""
    @State private var importError: String?

    private var palette: ThemePalette {
        ThemePalette.resolve(coordinator.settings.themeMode)
    }

    private var filteredPacks: [LoadedPetPack] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return coordinator.petPacks }
        return coordinator.petPacks.filter {
            $0.manifest.name.lowercased().contains(q)
                || $0.manifest.id.lowercased().contains(q)
                || $0.manifest.description.lowercased().contains(q)
                || $0.sourceLabel.lowercased().contains(q)
        }
    }

    private var onlineMatches: [PetdexCatalogEntry] {
        coordinator.searchPetdexCatalog(query: onlineQuery)
    }

    private var installedIds: Set<String> {
        Set(coordinator.petPacks.map(\.id))
    }

    private let actionButtons: [(PetAnimationState, String)] = [
        (.idle, "待机"),
        (.walkRight, "向右跑"),
        (.walkLeft, "向左跑"),
        (.hover, "挥手"),
        (.jump, "跳跃"),
        (.coding, "忙干活"),
        (.writing, "思考"),
        (.sleep, "打盹"),
        (.remind, "提醒/慌")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Sub-tab switcher
                Picker("", selection: $subTab) {
                    ForEach(PetLibrarySubTab.allCases, id: \.self) { t in
                        Text(t.rawValue).tag(t)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: subTab) { _, newValue in
                    if newValue == .petdexOnline {
                        Task { await coordinator.loadPetdexCatalog() }
                    }
                }

                if subTab == .installed {
                    installedTabView
                } else {
                    petdexOnlineTabView
                }

                // Live Action Tester & Size Control
                VStack(alignment: .leading, spacing: 10) {
                    Text("动作试播与体型调节（当前：\(coordinator.currentPet?.manifest.name ?? "-")）")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(palette.primaryText)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(actionButtons, id: \.0) { state, title in
                                Button(title) {
                                    coordinator.previewPetAction(state)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            Button("恢复自动") {
                                coordinator.previewPetAction(nil)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(palette.accent)
                            .controlSize(.small)
                        }
                    }

                    HStack(spacing: 12) {
                        Text("宠物大小")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(palette.primaryText)
                        Button("S") { coordinator.setPetScale(0.75) }.buttonStyle(.bordered).controlSize(.small)
                        Button("M") { coordinator.setPetScale(1.0) }.buttonStyle(.bordered).controlSize(.small)
                        Button("L") { coordinator.setPetScale(1.4) }.buttonStyle(.bordered).controlSize(.small)
                        Slider(
                            value: Binding(
                                get: { coordinator.settings.petScale },
                                set: { coordinator.setPetScale($0) }
                            ),
                            in: 0.5...2.0
                        )
                        Text("\(Int(coordinator.settings.petScale * 100))%")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(palette.secondaryText)
                            .frame(width: 44)
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 12).fill(palette.cardBackground))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.border, lineWidth: 0.8))

                // Decoupled Persona Selection
                VStack(alignment: .leading, spacing: 10) {
                    Text("性格风格配置（皮肤与性格独立解耦）")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(palette.primaryText)

                    HStack(spacing: 8) {
                        ForEach(coordinator.personas) { persona in
                            let selected = persona.isSelected
                            Button {
                                coordinator.selectPersona(id: persona.id)
                                customPersonaPrompt = persona.systemPrompt
                            } label: {
                                Text(persona.name)
                                    .font(.system(size: 12.5, weight: selected ? .bold : .medium))
                                    .foregroundColor(selected ? .white : palette.primaryText)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(selected ? palette.accent : palette.selectedFill))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    TextEditor(text: $customPersonaPrompt)
                        .font(.system(size: 12))
                        .frame(height: 64)
                        .padding(4)
                        .background(RoundedRectangle(cornerRadius: 8).fill(palette.background))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.border, lineWidth: 0.8))
                        .onAppear {
                            customPersonaPrompt = coordinator.currentPersona.systemPrompt
                        }

                    HStack {
                        Spacer()
                        Button("保存当前性格提示词") {
                            coordinator.updateCurrentPersonaPrompt(customPersonaPrompt)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 12).fill(palette.cardBackground))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.border, lineWidth: 0.8))
            }
            .padding(20)
        }
    }

    // MARK: - Installed Pets Tab

    private var installedTabView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(palette.secondaryText)
                    TextField("搜索已安装宠物（自动识别 ~/.hermes/pets 与 .petpack）...", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5))
                        .foregroundColor(palette.primaryText)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10).fill(palette.cardBackground))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.border, lineWidth: 1))

                Button("刷新本地") {
                    coordinator.reloadPetLibrary()
                }
                .buttonStyle(.bordered)

                Button("导入宠物文件夹") {
                    importPetPack()
                }
                .buttonStyle(.bordered)
            }

            if let err = importError {
                Text(err)
                    .font(.system(size: 12))
                    .foregroundColor(.red)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(filteredPacks) { pack in
                    let isSelected = pack.id == coordinator.settings.selectedPetId
                    Button {
                        coordinator.selectPet(id: pack.id)
                    } label: {
                        HStack(spacing: 12) {
                            PetThumbnailView(pack: pack, size: 58)
                                .padding(4)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Color(red: 0.84, green: 0.82, blue: 0.78).opacity(0.55)))

                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(pack.manifest.name)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(palette.primaryText)
                                        .lineLimit(1)
                                    if isSelected {
                                        badgeTag("使用中", color: palette.accent)
                                    }
                                }

                                HStack(spacing: 5) {
                                    badgeTag(pack.sourceLabel, color: pack.format.isPetdexAtlas ? palette.success : palette.secondaryText)
                                    if pack.format.supports16DirLook {
                                        badgeTag("V2 · 16向追视", color: palette.accent)
                                    } else if pack.format.isPetdexAtlas {
                                        badgeTag("V1 · 9态逐帧", color: .blue)
                                    }
                                }

                                Text(pack.id)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundColor(palette.secondaryText)
                                    .lineLimit(1)

                                Text(pack.manifest.description)
                                    .font(.system(size: 11))
                                    .foregroundColor(palette.secondaryText)
                                    .lineLimit(2)
                            }
                            Spacer()
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 12).fill(isSelected ? palette.selectedFill : palette.cardBackground))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(isSelected ? palette.accent : palette.border, lineWidth: isSelected ? 1.4 : 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Petdex Online Registry Tab

    private var petdexOnlineTabView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(palette.secondaryText)
                    TextField("搜索宠物名称、slug 或作者（如 噜噜 / roubao / zhizhi / cache-capy）...", text: $onlineQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5))
                        .foregroundColor(palette.primaryText)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10).fill(palette.cardBackground))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.border, lineWidth: 1))

                Button {
                    Task { await coordinator.loadPetdexCatalog(forceRefresh: true) }
                } label: {
                    if coordinator.isLoadingPetdex {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("刷新目录")
                    }
                }
                .buttonStyle(.bordered)
            }

            if let err = coordinator.petdexError {
                Text(err)
                    .font(.system(size: 12))
                    .foregroundColor(.red)
            }

            if coordinator.isLoadingPetdex && coordinator.petdexCatalog.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在拉取 Petdex 社区宠物目录...")
                        .font(.system(size: 13))
                        .foregroundColor(palette.secondaryText)
                }
                .padding(.vertical, 24)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(onlineMatches) { entry in
                        let isInstalled = installedIds.contains(entry.slug)
                        let isInstalling = coordinator.installingPetSlug == entry.slug
                        HStack(spacing: 10) {
                            onlineThumbView(slug: entry.slug)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(entry.displayName)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundColor(palette.primaryText)
                                    if let kind = entry.kind {
                                        badgeTag(kind, color: palette.secondaryText)
                                    }
                                }
                                Text("\(entry.slug)\(entry.submittedBy.map { " · by \($0)" } ?? "")")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(palette.secondaryText)
                                    .lineLimit(1)
                            }
                            Spacer()

                            if isInstalling {
                                ProgressView().controlSize(.small)
                            } else if isInstalled {
                                Button("使用中/切换") {
                                    coordinator.selectPet(id: entry.slug)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            } else {
                                Button("安装并上桌") {
                                    Task { await coordinator.installPetdexPet(entry) }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(palette.accent)
                                .controlSize(.small)
                            }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(palette.cardBackground))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.border, lineWidth: 0.8))
                    }
                }

                if coordinator.petdexTotalCount > 0 {
                    Text("显示 \(coordinator.petdexTotalCount) 个中的 \(onlineMatches.count) 个——输入关键词以缩小范围")
                        .font(.system(size: 11.5))
                        .foregroundColor(palette.secondaryText)
                }
            }
        }
    }

    @ViewBuilder
    private func onlineThumbView(slug: String) -> some View {
        let thumbURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".hermes/pets/.thumbs/\(slug).png")
        Group {
            if let img = NSImage(contentsOf: thumbURL) {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "pawprint.fill")
                    .font(.system(size: 16))
                    .foregroundColor(palette.secondaryText.opacity(0.6))
            }
        }
        .frame(width: 42, height: 42)
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(red: 0.84, green: 0.82, blue: 0.78).opacity(0.45)))
    }

    private func badgeTag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(color)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.13)))
    }

    private func importPetPack() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "选择 .petpack 或 pet.json 所在文件夹"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try coordinator.importPetPack(from: url)
                importError = nil
            } catch {
                importError = error.localizedDescription
            }
        }
    }
}
