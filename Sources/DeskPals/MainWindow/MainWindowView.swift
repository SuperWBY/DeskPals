import DeskPalsCore
import SwiftUI

enum MainWindowTab: String, CaseIterable, Identifiable {
    case tasks = "今日与本周"
    case aiReview = "AI 复盘与记忆"
    case petLibrary = "宠物库与性格"
    case settings = "设置"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .tasks: return "checklist"
        case .aiReview: return "sparkles"
        case .petLibrary: return "pawprint.fill"
        case .settings: return "gearshape"
        }
    }
}

struct MainWindowView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Binding var selectedTab: MainWindowTab

    private var palette: ThemePalette {
        ThemePalette.resolve(coordinator.settings.themeMode)
    }

    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    if let pet = coordinator.currentPet, let img = NSImage(contentsOf: pet.previewURL) {
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(pet.manifest.prefersSmoothRendering ? .high : .none)
                            .frame(width: 34, height: 34)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("DeskPals")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(palette.primaryText)
                        Text(coordinator.currentPet?.manifest.name ?? "")
                            .font(.system(size: 11))
                            .foregroundColor(palette.secondaryText)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 14)
                .padding(.bottom, 8)

                ForEach(MainWindowTab.allCases) { tab in
                    Button {
                        selectedTab = tab
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 13, weight: .semibold))
                                .frame(width: 18)
                            Text(tab.rawValue)
                                .font(.system(size: 13, weight: selectedTab == tab ? .semibold : .regular))
                            Spacer()
                        }
                        .foregroundColor(selectedTab == tab ? palette.primaryText : palette.secondaryText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(selectedTab == tab ? palette.selectedFill : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 8)
                }

                Spacer()

                VStack(alignment: .leading, spacing: 4) {
                    Text("场景感知：\(coordinator.currentAppCategory.displayName)")
                    Text("位置模式：\(coordinator.settings.isPinned ? "已钉住" : "智能伴随")")
                }
                .font(.system(size: 11))
                .foregroundColor(palette.secondaryText)
                .padding(12)
            }
            .frame(minWidth: 190, maxWidth: 210)
            .background(palette.background)
        } detail: {
            Group {
                switch selectedTab {
                case .tasks:
                    TasksWeekView(coordinator: coordinator)
                case .aiReview:
                    AIReviewView(coordinator: coordinator)
                case .petLibrary:
                    PetLibraryView(coordinator: coordinator)
                case .settings:
                    SettingsView(coordinator: coordinator)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.background)
        }
        .frame(minWidth: 860, minHeight: 580)
    }
}
