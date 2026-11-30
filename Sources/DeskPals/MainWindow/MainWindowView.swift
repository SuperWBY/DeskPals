import DeskPalsCore
import SwiftUI

enum MainWindowTab: String, CaseIterable, Identifiable {
    case tasks = "日程"
    case petLibrary = "宠物"
    case aiReview = "复盘"
    case settings = "设置"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .tasks: return "calendar"
        case .petLibrary: return "pawprint.fill"
        case .aiReview: return "sparkles"
        case .settings: return "gearshape"
        }
    }
}

struct MainWindowView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Binding var selectedTab: MainWindowTab
    @State private var hoveredTab: MainWindowTab?

    private var palette: ThemePalette {
        ThemePalette.resolve(coordinator.settings.themeMode)
    }

    private var isDNDActive: Bool {
        coordinator.settings.dndUntil.map { $0 > Date() } ?? false
    }

    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    if let pet = coordinator.currentPet {
                        PetThumbnailView(pack: pet, size: 36)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(coordinator.currentPet?.manifest.name ?? "DeskPals")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundColor(palette.primaryText)
                            .lineLimit(1)
                        Text(isDNDActive ? "勿扰休息中" : "安静陪伴中")
                            .font(.system(size: 11))
                            .foregroundColor(palette.secondaryText)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 10)

                ForEach(MainWindowTab.allCases) { tab in
                    let isSelected = (selectedTab == tab)
                    let isHovered = (hoveredTab == tab)
                    Button {
                        withAnimation(.snappy(duration: 0.18)) {
                            selectedTab = tab
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundColor(isSelected ? palette.accent : palette.secondaryText)
                                .frame(width: 20)
                            Text(tab.rawValue)
                                .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                                .foregroundColor(palette.primaryText)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isSelected ? palette.selectedFill : (isHovered ? palette.selectedFill.opacity(0.6) : Color.clear))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        withAnimation(.easeOut(duration: 0.12)) {
                            hoveredTab = hovering ? tab : (hoveredTab == tab ? nil : hoveredTab)
                        }
                    }
                    .padding(.horizontal, 8)
                }

                Spacer()

                if coordinator.settings.feishuSyncEnabled {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(coordinator.feishuLastSyncedAt != nil ? palette.success : palette.secondaryText.opacity(0.5))
                            .frame(width: 6, height: 6)
                        Text(coordinator.feishuLastSyncedAt != nil ? "飞书日程已连接" : "飞书等待同步")
                            .font(.system(size: 11))
                            .foregroundColor(palette.secondaryText)
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                }
            }
            .frame(minWidth: 185, maxWidth: 205)
            .background(
                VisualEffectBackground(
                    material: .sidebar,
                    blendingMode: .behindWindow,
                    state: .followsWindowActiveState
                )
            )
        } detail: {
            Group {
                switch selectedTab {
                case .tasks:
                    TasksWeekView(coordinator: coordinator)
                case .petLibrary:
                    PetLibraryView(coordinator: coordinator)
                case .aiReview:
                    AIReviewView(coordinator: coordinator)
                case .settings:
                    SettingsView(coordinator: coordinator)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.background)
        }
        .preferredColorScheme(ThemePalette.preferredColorScheme(for: coordinator.settings.themeMode))
        .frame(minWidth: 860, minHeight: 580)
    }
}
