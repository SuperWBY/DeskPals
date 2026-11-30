import AppKit
import DeskPalsCore
import SwiftUI

struct PetLibraryView: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var searchQuery: String = ""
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

    private let actionButtons: [(PetAnimationState, String)] = [
        (.idle, "待机"),
        (.hover, "打招呼"),
        (.coding, "敲代码"),
        (.drag, "被拎起"),
        (.happy, "开心"),
        (.remind, "提醒"),
        (.sleep, "打盹"),
        (.poke, "被戳")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Search Bar + Import Button (matching reference screenshots)
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(palette.secondaryText)
                        TextField("搜索宠物...", text: $searchQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13.5))
                            .foregroundColor(palette.primaryText)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(palette.cardBackground))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.border, lineWidth: 1))

                    Button("导入 .petpack") {
                        importPetPack()
                    }
                    .buttonStyle(.bordered)
                }

                if let err = importError {
                    Text(err)
                        .font(.system(size: 12))
                        .foregroundColor(.red)
                }

                // 2-Column Pet Grid inspired by user's reference UI
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(filteredPacks) { pack in
                        let isSelected = pack.id == coordinator.settings.selectedPetId
                        Button {
                            coordinator.selectPet(id: pack.id)
                        } label: {
                            HStack(spacing: 12) {
                                Group {
                                    if let img = NSImage(contentsOf: pack.previewURL) {
                                        Image(nsImage: img)
                                            .resizable()
                                            .interpolation(pack.manifest.prefersSmoothRendering ? .high : .none)
                                            .aspectRatio(contentMode: .fit)
                                    } else {
                                        Image(systemName: "pawprint")
                                    }
                                }
                                .frame(width: 58, height: 58)
                                .padding(4)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Color(red: 0.84, green: 0.82, blue: 0.78).opacity(0.55)))

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(pack.manifest.name)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(palette.primaryText)
                                        if isSelected {
                                            Text("使用中")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundColor(palette.accent)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Capsule().fill(palette.accent.opacity(0.14)))
                                        }
                                    }
                                    Text(pack.id)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundColor(palette.secondaryText)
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

                // Live Action Tester & Size Control
                VStack(alignment: .leading, spacing: 10) {
                    Text("动作试播与体型调节（当前：\(coordinator.currentPet?.manifest.name ?? "-")）")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(palette.primaryText)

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
                        .frame(height: 68)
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

    private func importPetPack() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "选择 .petpack 文件夹"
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
