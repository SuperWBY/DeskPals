import AppKit
import DeskPalsCore
import SwiftUI

private enum PetLibrarySubTab: String, CaseIterable {
    case installed = "我的宠物"
    case petdexOnline = "发现更多"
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
        (.walkRight, "向右走"),
        (.walkLeft, "向左走"),
        (.hover, "招手"),
        (.jump, "开心跳"),
        (.coding, "陪工作"),
        (.sleep, "打盹")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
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
                VStack(alignment: .leading, spacing: 12) {
                    Text("动作预览与大小（当前：\(coordinator.currentPet?.manifest.name ?? "-")）")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(palette.primaryText)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(actionButtons, id: \.0) { state, title in
                                ApplePillButton(
                                    title: title,
                                    textColor: palette.primaryText,
                                    fill: palette.selectedFill,
                                    hoverFill: palette.hoverFill
                                ) {
                                    coordinator.previewPetAction(state)
                                }
                            }
                            ApplePillButton(
                                title: "恢复自动",
                                textColor: .white,
                                fill: palette.accent,
                                hoverFill: palette.accent.opacity(0.86)
                            ) {
                                coordinator.previewPetAction(nil)
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        Text("宠物大小")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(palette.primaryText)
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
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.cardBackground))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.border, lineWidth: 0.8))

                // Persona Selection (clean TextEditor without black dark-mode box)
                VStack(alignment: .leading, spacing: 12) {
                    Text("宠物性格")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(palette.primaryText)

                    HStack(spacing: 8) {
                        ForEach(coordinator.personas) { persona in
                            let selected = persona.isSelected
                            ApplePillButton(
                                title: persona.name,
                                textColor: selected ? .white : palette.primaryText,
                                fill: selected ? palette.accent : palette.selectedFill,
                                hoverFill: selected ? palette.accent.opacity(0.88) : palette.hoverFill,
                                horizontalPadding: 12,
                                verticalPadding: 6,
                                fontSize: 12.5
                            ) {
                                coordinator.selectPersona(id: persona.id)
                                customPersonaPrompt = persona.systemPrompt
                            }
                        }
                    }

                    TextEditor(text: $customPersonaPrompt)
                        .font(.system(size: 12.5))
                        .foregroundColor(palette.primaryText)
                        .scrollContentBackground(.hidden)
                        .frame(height: 66)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.background))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.border, lineWidth: 0.8))
                        .onAppear {
                            customPersonaPrompt = coordinator.currentPersona.systemPrompt
                        }

                    HStack {
                        Spacer()
                        ApplePillButton(
                            title: "保存性格描述",
                            textColor: palette.accent,
                            fill: palette.accent.opacity(0.14),
                            hoverFill: palette.accent.opacity(0.24),
                            horizontalPadding: 12,
                            verticalPadding: 6,
                            fontSize: 12
                        ) {
                            coordinator.updateCurrentPersonaPrompt(customPersonaPrompt)
                        }
                    }
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.cardBackground))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.border, lineWidth: 0.8))
            }
            .padding(22)
        }
    }

    // MARK: - Installed Pets Tab

    private var installedTabView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(palette.secondaryText)
                    TextField("搜索我的宠物...", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5))
                        .foregroundColor(palette.primaryText)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.cardBackground))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.border, lineWidth: 0.8))

                ApplePillButton(title: "刷新", textColor: palette.primaryText, fill: palette.selectedFill, hoverFill: palette.hoverFill, horizontalPadding: 12, verticalPadding: 8) {
                    coordinator.reloadPetLibrary()
                }

                ApplePillButton(title: "导入本地宠物", textColor: palette.primaryText, fill: palette.selectedFill, hoverFill: palette.hoverFill, horizontalPadding: 12, verticalPadding: 8) {
                    importPetPack()
                }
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
                        withAnimation(.snappy(duration: 0.18)) {
                            coordinator.selectPet(id: pack.id)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            PetThumbnailView(pack: pack, size: 58)
                                .padding(4)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.elevatedBackground))

                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(pack.manifest.name)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(palette.primaryText)
                                        .lineLimit(1)
                                    if isSelected {
                                        badgeTag("使用中", color: palette.accent)
                                    }
                                    if pack.format.supports16DirLook {
                                        badgeTag("眼神跟随", color: palette.success)
                                    }
                                }

                                Text(pack.manifest.description)
                                    .font(.system(size: 11.5))
                                    .foregroundColor(palette.secondaryText)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer()
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isSelected ? palette.selectedFill : palette.cardBackground))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(isSelected ? palette.accent : palette.border, lineWidth: isSelected ? 1.4 : 0.8)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                    TextField("搜索宠物名称或作者（如 噜噜 / 肉包 / cat）...", text: $onlineQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5))
                        .foregroundColor(palette.primaryText)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.cardBackground))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.border, lineWidth: 0.8))

                Button {
                    Task { await coordinator.loadPetdexCatalog(forceRefresh: true) }
                } label: {
                    if coordinator.isLoadingPetdex {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("刷新")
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
                    Text("正在加载更多宠物...")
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
                                Text(entry.displayName)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundColor(palette.primaryText)
                                    .lineLimit(1)
                                if let author = entry.submittedBy, !author.isEmpty {
                                    Text("作者：\(author)")
                                        .font(.system(size: 11))
                                        .foregroundColor(palette.secondaryText)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()

                            if isInstalling {
                                ProgressView().controlSize(.small)
                            } else if isInstalled {
                                ApplePillButton(title: "使用", textColor: palette.primaryText, fill: palette.selectedFill, hoverFill: palette.hoverFill) {
                                    coordinator.selectPet(id: entry.slug)
                                }
                            } else {
                                ApplePillButton(title: "领养", textColor: .white, fill: palette.accent, hoverFill: palette.accent.opacity(0.86)) {
                                    Task { await coordinator.installPetdexPet(entry) }
                                }
                            }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.cardBackground))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.border, lineWidth: 0.8))
                    }
                }

                if coordinator.petdexTotalCount > 0 {
                    Text("当前显示 \(onlineMatches.count) / \(coordinator.petdexTotalCount) 位宠物，可输入关键词筛选")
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
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.elevatedBackground))
    }

    private func badgeTag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundColor(color)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
    }

    private func importPetPack() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "选择宠物文件夹"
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
