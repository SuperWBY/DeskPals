import AppKit
import DeskPalsCore
import Foundation
import SwiftUI
import UserNotifications

@MainActor
final class AppCoordinator: ObservableObject {
    @Published var tasks: [TaskItem] = []
    @Published var recurrenceRules: [RecurrenceRule] = []
    @Published var completionLogs: [TaskCompletionLog] = []
    @Published var habitMemories: [HabitMemoryItem] = []
    @Published var proposals: [CoPilotProposal] = []
    @Published var personas: [PersonaConfig] = []
    @Published var settings: AppSettings
    @Published var petPacks: [LoadedPetPack] = []
    @Published var petdexCatalog: [PetdexCatalogEntry] = []
    @Published var petdexTotalCount: Int = 0
    @Published var isLoadingPetdex: Bool = false
    @Published var installingPetSlug: String?
    @Published var petdexError: String?
    @Published var currentAppCategory: AppContextCategory = .idle
    @Published var focusSecondsRemaining: Int = 0
    @Published var selectedMainTab: MainWindowTab = .tasks
    @Published var captureSession: QuickCaptureDraftSession = .empty()
    @Published var feishuMetaByTaskId: [UUID: FeishuExternalMeta] = [:]
    @Published var isSyncingFeishu: Bool = false
    @Published var feishuStatusText: String = "未同步"
    @Published var feishuLastSyncedAt: Date?
    @Published var isPetHidden: Bool = false
    @Published var lastUndoCompleteAvailable: Bool = false

    let store: SQLiteStore
    private let packLoader = PetPackLoader()
    private let petdexClient = PetdexCatalogClient()
    private let stateMachine = PetStateMachine()
    private let aiClient = OpenCodeGoClient()
    private let reminderEngine = ReminderEngine()
    private let feishuSync = FeishuSyncService()

    private let appObserver = FrontmostAppObserver()
    private let windowTracker = WindowTracker()
    private let idleDetector = ActivityIdleDetector()
    private let anchorCoordinator = AnchorCoordinator()
    private let locomotion = PetLocomotionController()
    private var lastTrackedWindowInfo: TrackedWindowInfo?
    private lazy var hotkeyManager = GlobalHotkeyManager { [weak self] in
        self?.toggleQuickCapture()
    }

    private let petPanel = PetPanelController()
    private let bubblePanel = BubblePanelController()
    private lazy var quickCapture = QuickCapturePanelController(coordinator: self)
    private lazy var todayPopover = TodayPopoverController(coordinator: self)
    private var mainWindow: NSWindow?

    private var tickTimer: Timer?
    private var feishuSyncTimer: Timer?
    private var focusTimer: Timer?
    private var contextDebounceWorkItem: DispatchWorkItem?
    private var isFullscreenWindowActive = false
    private var appJustSwitchedFlag = false
    private var recentSpeechLines: [String] = []
    private var lastCompletedTaskSnapshot: TaskItem?
    private var lastEnrichmentUndo: (taskId: UUID, before: TaskItem)?
    private var previousActiveAppForCapture: NSRunningApplication?
    private var undoActionKind: UndoBubbleKind = .none

    private enum UndoBubbleKind {
        case none
        case complete
        case enrichment
    }

    var currentPet: LoadedPetPack? {
        petPacks.first(where: { $0.id == settings.selectedPetId }) ?? petPacks.first
    }

    var currentPersona: PersonaConfig {
        personas.first(where: { $0.isSelected }) ?? personas.first ?? PersonaConfig.defaults[0]
    }

    var hotkeyDisplayLabel: String {
        GlobalHotkeyManager.describe(keyCode: settings.hotkeyKeyCode, modifiers: settings.hotkeyModifiers)
    }

    init() {
        do {
            self.store = try SQLiteStore()
            self.settings = try store.loadSettings()
        } catch {
            fatalError("Failed to initialize DeskPals local SQLite store: \(error)")
        }

        loadAllStateFromDisk()
        configureCallbacks()
        startObservers()
        refreshPetVisualsAndPosition(animated: false)
        petPanel.show()
    }

    private func loadAllStateFromDisk() {
        petPacks = packLoader.loadAllPacks()
        // Auto-migrate legacy built-in static IDs to genuine Hermes/Petdex animated versions if installed
        let migrationMap: [String: String] = [
            "lulu-capybara": "lulu-capybara-2",
            "zhizhi": "pet-package-zhizhi3-0"
        ]
        if let migratedId = migrationMap[settings.selectedPetId],
           petPacks.contains(where: { $0.id == migratedId }) {
            updateSettings { $0.selectedPetId = migratedId }
        } else if !petPacks.contains(where: { $0.id == settings.selectedPetId }), let first = petPacks.first {
            updateSettings { $0.selectedPetId = first.id }
        }
        tasks = (try? store.fetchAllTasks()) ?? []
        recurrenceRules = (try? store.fetchRecurrenceRules()) ?? []
        completionLogs = (try? store.fetchCompletionLogs()) ?? []
        habitMemories = (try? store.fetchHabitMemories()) ?? []
        proposals = (try? store.fetchProposals()) ?? []
        personas = (try? store.fetchPersonas()) ?? PersonaConfig.defaults
        if let draftJSON = try? store.getKV(key: "quick_capture_draft_v1"),
           let draftData = draftJSON.data(using: .utf8),
           let loadedDraft = try? JSONDecoder().decode(QuickCaptureDraftSession.self, from: draftData) {
            captureSession = loadedDraft
        } else {
            captureSession = .empty()
        }

        if let feishuJSON = try? store.getKV(key: "feishu_meta_index_v1"),
           let feishuData = feishuJSON.data(using: .utf8),
           let loadedFeishu = try? JSONDecoder().decode([String: FeishuExternalMeta].self, from: feishuData) {
            var map: [UUID: FeishuExternalMeta] = [:]
            for (k, v) in loadedFeishu {
                if let uuid = UUID(uuidString: k) {
                    map[uuid] = v
                }
            }
            feishuMetaByTaskId = map
        }

        if (try? store.getKV(key: "did_migrate_hotkey_opt_k")) == nil {
            try? store.setKV(key: "did_migrate_hotkey_opt_k", value: "1")
            if settings.hotkeyKeyCode == 49 && settings.hotkeyModifiers == 2048 {
                updateSettings {
                    $0.hotkeyKeyCode = 40
                    $0.hotkeyModifiers = 2048
                }
            }
        }

        if (try? store.getKV(key: "did_migrate_opencode_go_v2")) == nil {
            try? store.setKV(key: "did_migrate_opencode_go_v2", value: "1")
            let normalizedURL = settings.openCodeBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            if normalizedURL == "https://opencode.ai/zen/v1"
                || settings.openCodeFastModel == "glm-5"
                || settings.openCodeReviewModel == "kimi-k2.5" {
                updateSettings {
                    if normalizedURL == "https://opencode.ai/zen/v1" {
                        $0.openCodeBaseURL = "https://opencode.ai/inference/go/openai/v1"
                    }
                    if $0.openCodeFastModel == "glm-5" {
                        $0.openCodeFastModel = "glm-5.3-flash"
                    }
                    if $0.openCodeReviewModel == "kimi-k2.5" {
                        $0.openCodeReviewModel = "glm-5.3"
                    }
                }
            }
        }

        if tasks.isEmpty && (try? store.getKV(key: "did_seed_welcome")) == nil {
            try? store.setKV(key: "did_seed_welcome", value: "1")
            let sampleToday = TaskItem(
                title: "按 \(hotkeyDisplayLabel) 试试用自然语言添加第一条任务",
                bucket: .today,
                priority: .medium,
                estimatedMinutes: 5,
                tags: ["新手引导"]
            )
            let sampleInbox = TaskItem(
                title: "在「设置」填入 OpenCode Go Key 解锁 AI 排期与周复盘",
                bucket: .inbox,
                priority: .low,
                estimatedMinutes: 5,
                tags: ["配置"]
            )
            try? store.upsertTask(sampleToday)
            try? store.upsertTask(sampleInbox)
            tasks = (try? store.fetchAllTasks()) ?? []
        }
    }

    private func configureCallbacks() {
        let canvas = petPanel.canvasView

        // Single-click: interact with 噜噜 (debounced in PetCanvasView).
        // Double-click: open/toggle today's card.
        canvas.onSingleClick = { [weak self] in
            self?.interactWithPet()
        }

        canvas.onDoubleClick = { [weak self] in
            guard let self else { return }
            self.todayPopover.toggle(nearPetFrame: self.petPanel.panel.frame)
        }

        canvas.onHoverStart = { [weak self] in
            self?.locomotion.cancel()
            self?.stateMachine.setHovering(true)
            self?.refreshPetSprite()
        }

        canvas.onHoverSummaryRequested = { [weak self] in
            guard let self, self.settings.hoverSummaryEnabled else { return }
            let openToday = self.tasks.filter { ($0.status == .todo || $0.status == .inProgress) && $0.bucket != .inbox }
            let summary: String
            if let next = openToday.sorted(by: { ($0.effectiveTargetDate ?? .distantFuture) < ($1.effectiveTargetDate ?? .distantFuture) }).first {
                summary = "待做 \(openToday.count) 件 · 下一件：\(next.title)"
            } else {
                summary = "今天待办已清空！按 \(self.hotkeyDisplayLabel) 随时记一条"
            }
            self.bubblePanel.showBubble(
                message: summary,
                task: nil,
                nearPetFrame: self.petPanel.panel.frame,
                theme: self.settings.themeMode,
                autoDismissSeconds: 4.0
            )
        }

        canvas.onHoverEnd = { [weak self] in
            self?.stateMachine.setHovering(false)
            self?.refreshPetSprite()
        }

        canvas.onRubStarted = { [weak self] in
            self?.stateMachine.setRubbing(true)
            self?.refreshPetSprite()
        }

        canvas.onRubEnded = { [weak self] in
            self?.stateMachine.setRubbing(false)
            self?.refreshPetSprite()
        }

        canvas.onRapidPoke = { [weak self] in
            guard let self else { return }
            self.stateMachine.triggerOneShot(.poke, badge: nil, duration: 1.2)
            self.refreshPetSprite()
            let line = self.currentPersona.presetType == .sharp
                ? "别戳啦，怪痒的～"
                : "哎呀，被戳痒啦～"
            self.showQuickPetBubble(line)
        }

        canvas.onDragBegan = { [weak self] in
            self?.locomotion.cancel()
            self?.todayPopover.hide()
            self?.bubblePanel.hide()
            self?.stateMachine.setDragging(true)
            self?.refreshPetSprite()
        }

        canvas.onDragMoved = { [weak self] newOrigin in
            self?.petPanel.move(to: newOrigin, animated: false)
            self?.locomotion.syncCurrentOrigin(newOrigin)
        }

        canvas.onDragEnded = { [weak self] in
            guard let self else { return }
            self.stateMachine.setDragging(false)
            let frame = self.petPanel.panel.frame
            let snapped = self.anchorCoordinator.snapAfterDrag(origin: frame.origin, size: frame.size)
            self.petPanel.move(to: snapped.snappedOrigin, animated: true)
            self.locomotion.syncCurrentOrigin(snapped.snappedOrigin)

            self.updateSettings { s in
                s.isPinned = true
                s.pinnedScreenId = snapped.screenId
                s.pinnedNormalizedX = snapped.normX
                s.pinnedNormalizedY = snapped.normY
            }
            self.stateMachine.setContext(appCategory: self.currentAppCategory, anchor: snapped.mode)
            self.refreshPetSprite()
            // 钉住后噜噜说一声，菜单可恢复跟随
            self.speakMoment(.pinned, autoDismiss: 4.0)
        }

        locomotion.onMoveStep = { [weak self] pt in
            self?.petPanel.move(to: pt, animated: false)
        }

        locomotion.onLocomotionStateChanged = { [weak self] st in
            self?.stateMachine.setLocomotionState(st)
            self?.refreshPetSprite()
        }

        canvas.onScaleDelta = { [weak self] delta in
            guard let self else { return }
            self.setPetScale(self.settings.petScale + delta)
        }

        canvas.contextMenuProvider = { [weak self] in
            self?.buildContextMenu() ?? NSMenu()
        }

        bubblePanel.onStartNow = { [weak self] task in
            self?.startFocusTimer(minutes: task.estimatedMinutes, task: task)
        }
        bubblePanel.onSnooze15 = { [weak self] task in
            self?.deferTask(task, byMinutes: 15)
        }
        bubblePanel.onComplete = { [weak self] task in
            self?.completeTask(task, source: "bubble")
        }
        bubblePanel.onResumeDraft = { [weak self] in
            self?.quickCapture.show()
        }
        bubblePanel.onUndo = { [weak self] in
            guard let self else { return }
            switch self.undoActionKind {
            case .complete:
                self.undoLastCompletedTask()
            case .enrichment:
                self.undoLastEnrichment()
            case .none:
                break
            }
        }
        bubblePanel.onDismiss = { [weak self] in
            self?.stateMachine.setUrgentReminding(false)
            self?.stateMachine.setGentleReminding(false)
            self?.refreshPetSprite()
        }
    }

    private func startObservers() {
        hotkeyManager.register(keyCode: settings.hotkeyKeyCode, modifiers: settings.hotkeyModifiers)

        appObserver.onContextChanged = { [weak self] ctx, spaceChanged in
            guard let self else { return }
            self.contextDebounceWorkItem?.cancel()

            let applyBlock = { [weak self] in
                guard let self else { return }
                self.currentAppCategory = ctx.category
                self.appJustSwitchedFlag = true
                let winInfo = self.windowTracker.activeWindowInfo(for: ctx.pid)
                self.lastTrackedWindowInfo = winInfo
                self.isFullscreenWindowActive = winInfo?.isFullscreen ?? false

                let size = self.currentPetDisplaySize()
                let placement = self.anchorCoordinator.computePlacement(
                    petSize: size,
                    settings: self.settings,
                    windowInfo: winInfo
                )
                if !self.settings.isPinned {
                    if spaceChanged {
                        self.locomotion.cancel()
                        self.petPanel.move(to: placement.origin, animated: false)
                        self.locomotion.syncCurrentOrigin(placement.origin)
                    } else {
                        self.locomotion.transition(from: self.petPanel.panel.frame.origin, to: placement.origin)
                    }
                }
                self.stateMachine.setContext(appCategory: ctx.category, anchor: placement.mode)
                self.refreshPetSprite()
            }

            if spaceChanged {
                applyBlock()
            } else {
                let item = DispatchWorkItem(block: applyBlock)
                self.contextDebounceWorkItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: item)
            }
        }
        appObserver.start()

        locomotion.startRoamingSchedule { [weak self] in
            guard let self else { return nil }
            let isDND = self.settings.dndUntil.map { $0 > Date() } ?? false
            guard self.settings.autonomousRoamingEnabled,
                  !self.settings.isPinned,
                  !isDND,
                  !self.isFullscreenWindowActive,
                  self.currentAppCategory != .meeting,
                  self.idleDetector.secondsSinceLastKeyOrMouseInput() >= 5.0,
                  !self.stateMachine.isDragging,
                  !self.stateMachine.isHovering else {
                return nil
            }
            let size = self.currentPetDisplaySize()
            if let win = self.lastTrackedWindowInfo, !win.isFullscreen, win.frame.width > size.width + 160 {
                let minX = win.frame.minX + 115
                let maxX = win.frame.maxX - size.width - 20
                let screen = NSScreen.screens.first(where: { $0.frame.intersects(win.frame) }) ?? NSScreen.main ?? NSScreen.screens.first!
                let clampedMin = max(screen.visibleFrame.minX + 8, minX)
                let clampedMax = min(screen.visibleFrame.maxX - size.width - 8, maxX)
                let y = min(max(screen.visibleFrame.minY, win.frame.maxY - 6), screen.visibleFrame.maxY - size.height)
                if clampedMax > clampedMin + 40 {
                    return (true, clampedMin...clampedMax, y)
                }
            }
            let screen = NSScreen.main ?? NSScreen.screens.first!
            let vis = screen.visibleFrame
            return (true, (vis.minX + 30)...max(vis.minX + 40, vis.maxX - size.width - 30), vis.minY + 6)
        }

        idleDetector.onPointerMoved = { [weak self] pt in
            self?.petPanel.canvasView.updatePointerGlobalLocation(pt)
        }
        idleDetector.start()

        tickTimer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.evaluateRemindersAndOverload()
            }
        }

        feishuSyncTimer = Timer.scheduledTimer(withTimeInterval: 300.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.syncFeishuNow(silent: true)
            }
        }

        if settings.feishuSyncEnabled {
            Task { @MainActor [weak self] in
                await self?.syncFeishuNow(silent: true)
            }
        }

        // Check reminders immediately on launch — do not wait for the first 15s tick.
        evaluateRemindersAndOverload()
        requestNotificationAuthorizationIfNeeded()
    }

    // MARK: - Task Actions & AI Flows

    var hasConfiguredAPIKey: Bool {
        guard let key = KeychainHelper.loadAPIKey()?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }
        return !key.isEmpty
    }

    func saveCaptureSession(_ session: QuickCaptureDraftSession) {
        captureSession = session
        if let data = try? JSONEncoder().encode(session),
           let json = String(data: data, encoding: .utf8) {
            try? store.setKV(key: "quick_capture_draft_v1", value: json)
        }
    }

    func clearCaptureSession() {
        saveCaptureSession(.empty())
    }

    func openQuickCapture() {
        todayPopover.hide()
        previousActiveAppForCapture = NSWorkspace.shared.frontmostApplication
        quickCapture.show()
    }

    func toggleQuickCapture() {
        todayPopover.hide()
        if quickCapture.isVisible {
            quickCapture.hide()
        } else {
            previousActiveAppForCapture = NSWorkspace.shared.frontmostApplication
            quickCapture.show()
        }
    }

    func restoreFocusAfterQuickCapture() {
        let previous = previousActiveAppForCapture
        previousActiveAppForCapture = nil
        // Yield a beat so the panel can resign key, then return focus to the prior app.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            if let previous, previous.bundleIdentifier != Bundle.main.bundleIdentifier {
                previous.activate()
            }
        }
    }

    func planTasksWithAI(conversation: [AIChatMessage], sessionId: String) async -> AITaskPlanResult {
        let key = KeychainHelper.loadAPIKey()
        return await aiClient.planTasksWithAI(
            conversation: conversation,
            existingTasks: tasks,
            memories: habitMemories,
            appContext: currentAppCategory,
            persona: currentPersona,
            settings: settings,
            apiKey: key,
            sessionId: sessionId
        )
    }

    func commitParsedDrafts(_ drafts: [ParsedTaskDraft], petAck: String?) {
        let ids = persistDrafts(drafts)
        guard !ids.isEmpty else { return }
        reloadTasksAndLogs()
        stateMachine.triggerOneShot(.happy, badge: "✓", duration: 1.8)
        refreshPetSprite()
        petPanel.canvasView.triggerSpringBounce(intensity: 0.16)
        let ack = (petAck?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? petAck!
            : "已为你排好 \(ids.count) 项任务啦！"
        showQuickPetBubble(ack)
    }

    @discardableResult
    private func persistDrafts(_ drafts: [ParsedTaskDraft]) -> [UUID] {
        var createdIds: [UUID] = []
        for draft in drafts {
            if var rec = draft.recurrence {
                let taskId = UUID()
                rec.taskTemplateId = taskId
                try? store.upsertRecurrenceRule(rec)
                let task = TaskItem(
                    id: taskId,
                    title: draft.title,
                    notes: draft.note ?? "",
                    bucket: draft.bucket,
                    status: .todo,
                    priority: draft.priority,
                    dueAt: draft.dueAt,
                    scheduledStart: draft.scheduledStart,
                    estimatedMinutes: draft.estimatedMinutes,
                    isHardDeadline: draft.isHardDeadline,
                    recurrenceRuleId: rec.id,
                    tags: draft.tags
                )
                try? store.upsertTask(task)
                createdIds.append(task.id)
            } else {
                let task = TaskItem(
                    title: draft.title,
                    notes: draft.note ?? "",
                    bucket: draft.bucket,
                    status: .todo,
                    priority: draft.priority,
                    dueAt: draft.dueAt,
                    scheduledStart: draft.scheduledStart,
                    estimatedMinutes: draft.estimatedMinutes,
                    isHardDeadline: draft.isHardDeadline,
                    tags: draft.tags
                )
                try? store.upsertTask(task)
                createdIds.append(task.id)
            }
        }
        return createdIds
    }

    func captureTaskImmediately(rawText: String) {
        let localParsed = LocalFallbackParser.parse(rawText)
        let createdIds = persistDrafts(localParsed.drafts)

        reloadTasksAndLogs()
        stateMachine.triggerOneShot(.happy, badge: "✓", duration: 1.5)
        refreshPetSprite()
        showQuickPetBubble(localParsed.petAck)

        // AI structuring runs in background; can be undone. Never blocks Enter.
        if let key = KeychainHelper.loadAPIKey(), !key.isEmpty, createdIds.count == 1, let targetId = createdIds.first {
            let persona = currentPersona
            let currentSettings = settings
            // Snapshot after local persist so undo restores the instant local version.
            let beforeSnapshot = tasks.first(where: { $0.id == targetId })
            Task {
                let aiParsed = await aiClient.parseTaskWithAI(
                    input: rawText,
                    settings: currentSettings,
                    apiKey: key,
                    persona: persona
                )
                await MainActor.run {
                    guard let firstDraft = aiParsed.drafts.first,
                          var existing = self.tasks.first(where: { $0.id == targetId }),
                          existing.status == .todo else { return }
                    let before = beforeSnapshot ?? existing
                    let titleChanged = firstDraft.title != existing.title
                    let timeChanged = firstDraft.dueAt != existing.dueAt || firstDraft.scheduledStart != existing.scheduledStart
                    existing.title = firstDraft.title
                    if let note = firstDraft.note, !note.isEmpty {
                        existing.notes = note
                    }
                    existing.bucket = firstDraft.bucket
                    existing.dueAt = firstDraft.dueAt
                    existing.scheduledStart = firstDraft.scheduledStart
                    existing.priority = firstDraft.priority
                    existing.estimatedMinutes = firstDraft.estimatedMinutes
                    existing.isHardDeadline = firstDraft.isHardDeadline
                    if !firstDraft.tags.isEmpty {
                        existing.tags = firstDraft.tags
                    }
                    try? self.store.upsertTask(existing)
                    self.reloadTasksAndLogs()
                    if titleChanged || timeChanged {
                        self.lastEnrichmentUndo = (targetId, before)
                        self.undoActionKind = .enrichment
                        self.bubblePanel.showBubble(
                            message: "我帮你轻轻理了一下，不合适可以撤销～",
                            task: existing,
                            mode: .undoEnrichment,
                            nearPetFrame: self.petPanel.panel.frame,
                            theme: self.settings.themeMode,
                            autoDismissSeconds: 10.0
                        )
                    }
                }
            }
        }
    }

    func completeTask(_ task: TaskItem, source: String) {
        lastCompletedTaskSnapshot = task
        lastUndoCompleteAvailable = true
        try? store.markTaskCompleted(task, source: source)
        reloadTasksAndLogs()
        stateMachine.setUrgentReminding(false)
        stateMachine.setGentleReminding(false)
        stateMachine.triggerOneShot(.happy, badge: "🎉", duration: 2.2)
        refreshPetSprite()
        petPanel.canvasView.triggerSpringBounce(intensity: 0.2)

        if let meta = feishuMetaByTaskId[task.id], meta.kind == .task {
            let guid = meta.externalId
            Task {
                _ = await self.feishuSync.completeFeishuTask(guid: guid)
            }
        }

        // Encouragement + 「我点错了」 undo affordance
        let remainingToday = tasks.filter { ($0.status == .todo || $0.status == .inProgress) && $0.bucket == .today }.count
        var ctx = currentSpeechContext()
        ctx.completedTitle = task.title
        ctx.openTodayCount = remainingToday
        let fallback = PetSpeechLibrary.line(
            for: .taskComplete,
            persona: currentPersona.presetType,
            context: ctx,
            recentLines: recentSpeechLines
        )
        rememberSpeechLine(fallback)
        undoActionKind = .complete
        bubblePanel.showBubble(
            message: fallback,
            task: task,
            mode: .undoComplete,
            nearPetFrame: petPanel.panel.frame,
            theme: settings.themeMode,
            autoDismissSeconds: 9.0
        )

        if hasConfiguredAPIKey {
            let persona = currentPersona
            let settingsSnap = settings
            let key = KeychainHelper.loadAPIKey()
            let recent = recentSpeechLines
            Task {
                let line = await self.aiClient.generateCompanionLine(
                    moment: .taskComplete,
                    persona: persona,
                    settings: settingsSnap,
                    apiKey: key,
                    openTodayCount: remainingToday,
                    doneTodayCount: ctx.doneTodayCount,
                    nextTaskTitle: ctx.nextTaskTitle,
                    completedTitle: task.title,
                    recentLines: recent
                )
                await MainActor.run {
                    if line != fallback {
                        self.rememberSpeechLine(line)
                        self.undoActionKind = .complete
                        self.bubblePanel.showBubble(
                            message: line,
                            task: task,
                            mode: .undoComplete,
                            nearPetFrame: self.petPanel.panel.frame,
                            theme: self.settings.themeMode,
                            autoDismissSeconds: 9.0
                        )
                    }
                }
            }
        }
    }

    func undoLastCompletedTask() {
        guard let snapshot = lastCompletedTaskSnapshot else { return }
        try? store.uncompleteTask(snapshot)
        lastCompletedTaskSnapshot = nil
        lastUndoCompleteAvailable = false
        undoActionKind = .none
        reloadTasksAndLogs()
        showQuickPetBubble("没关系，我帮你改回来啦。")
    }

    func undoLastEnrichment() {
        guard let undo = lastEnrichmentUndo else { return }
        try? store.upsertTask(undo.before)
        lastEnrichmentUndo = nil
        undoActionKind = .none
        reloadTasksAndLogs()
        showQuickPetBubble("好，还是按你原来记的来～")
    }

    func setPetHidden(_ hidden: Bool) {
        isPetHidden = hidden
        if hidden {
            todayPopover.hide()
            bubblePanel.hide()
            locomotion.cancel()
            petPanel.hide()
        } else {
            petPanel.show()
            refreshPetVisualsAndPosition(animated: false)
            showQuickPetBubble("我回来啦～")
        }
    }

    func togglePetHidden() {
        setPetHidden(!isPetHidden)
    }

    func openFeishuLink(for task: TaskItem) {
        guard let meta = feishuMetaByTaskId[task.id] else { return }
        let raw = meta.meetingURL ?? meta.appLink
        if let raw, let url = URL(string: raw) {
            NSWorkspace.shared.open(url)
        }
    }

    func syncFeishuNow(silent: Bool = false) async {
        guard settings.feishuSyncEnabled, !isSyncingFeishu else { return }
        isSyncingFeishu = true
        defer { isSyncingFeishu = false }

        let result = await feishuSync.syncAll(daysAhead: 7)
        if result.isConnected {
            let existingById = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
            var activeMeta: [UUID: FeishuExternalMeta] = [:]

            for synced in result.items {
                activeMeta[synced.id] = synced.meta
                var mergedTask = synced.task
                if let prev = existingById[synced.id] {
                    if prev.status == .done || mergedTask.status == .done {
                        mergedTask.status = .done
                        mergedTask.completedAt = prev.completedAt ?? mergedTask.completedAt
                    }
                    mergedTask.deferCount = prev.deferCount
                }
                try? store.upsertTask(mergedTask)
            }

            // Reconcile previously synced Feishu items that disappeared upstream
            let activeIds = Set(activeMeta.keys)
            for (oldId, oldMeta) in feishuMetaByTaskId where !activeIds.contains(oldId) {
                if var prev = existingById[oldId], prev.status == .todo || prev.status == .inProgress {
                    switch oldMeta.kind {
                    case .task:
                        try? store.markTaskCompleted(prev, source: "feishu_sync")
                    case .calendarEvent:
                        prev.status = .archived
                        try? store.upsertTask(prev)
                    }
                }
            }

            feishuMetaByTaskId = activeMeta
            var encodedMeta: [String: FeishuExternalMeta] = [:]
            for (k, v) in activeMeta {
                encodedMeta[k.uuidString] = v
            }
            if let data = try? JSONEncoder().encode(encodedMeta),
               let json = String(data: data, encoding: .utf8) {
                try? store.setKV(key: "feishu_meta_index_v1", value: json)
            }

            reloadTasksAndLogs()
            feishuLastSyncedAt = result.syncedAt
            feishuStatusText = "已同步 \(result.calendarCount) 个日程 · \(result.taskCount) 个飞书任务"
            if !silent {
                showQuickPetBubble("飞书日程已同步好啦，今天和这周的会我都帮你记着～")
            }
        } else {
            feishuStatusText = result.errorMessage ?? "未检测到飞书登录态"
            if !silent {
                showQuickPetBubble(feishuStatusText)
            }
        }
    }

    func deferTask(_ task: TaskItem, byMinutes minutes: Int) {
        _ = try? store.deferTask(task, byMinutes: minutes)
        reloadTasksAndLogs()
        stateMachine.setUrgentReminding(false)
        stateMachine.setGentleReminding(false)
        refreshPetSprite()
        showQuickPetBubble("好哒，往后顺延 \(minutes) 分钟，到点我再轻声叫你。")
    }

    func deferTaskToTomorrow(_ task: TaskItem) {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
        let morning = Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: tomorrow) ?? tomorrow
        _ = try? store.deferTask(task, toDate: morning)
        reloadTasksAndLogs()
    }

    func moveTaskToToday(_ task: TaskItem) {
        var updated = task
        updated.bucket = .today
        try? store.upsertTask(updated)
        reloadTasksAndLogs()
    }

    func deleteTask(_ task: TaskItem) {
        try? store.deleteTask(id: task.id)
        reloadTasksAndLogs()
    }

    func askAI(question: String) async -> String {
        let key = KeychainHelper.loadAPIKey()
        return await aiClient.askCoPilot(
            question: question,
            tasks: tasks,
            memories: habitMemories,
            appContext: currentAppCategory,
            persona: currentPersona,
            settings: settings,
            apiKey: key
        )
    }

    func testOpenCodeConnection(apiKey: String) async -> String {
        do {
            let reply = try await aiClient.testConnection(settings: settings, apiKey: apiKey)
            return "连接成功：\(reply)"
        } catch {
            return "连接失败：\(error.localizedDescription)"
        }
    }

    func analyzeStalledTasksNow() {
        let stalled = tasks.filter { ($0.status == .todo || $0.status == .inProgress) && $0.deferCount >= 2 }
        guard let target = stalled.first else {
            showQuickPetBubble("太稳啦，目前没有连续拖延的任务需要拆解！")
            return
        }
        let key = KeychainHelper.loadAPIKey()
        let snapshotTasks = tasks
        let snapshotMemories = habitMemories
        let persona = currentPersona
        let currentSettings = settings
        Task {
            let prop = await aiClient.generateStalledProposal(
                for: target,
                tasks: snapshotTasks,
                memories: snapshotMemories,
                persona: persona,
                settings: currentSettings,
                apiKey: key
            )
            await MainActor.run {
                try? self.store.upsertProposal(prop)
                self.proposals = (try? self.store.fetchProposals()) ?? []
                self.showQuickPetBubble("发现「\(target.title)」有点卡壳，我准备了拆解提议，点我看详情～")
            }
        }
    }

    func acceptProposal(_ proposal: CoPilotProposal) {
        var updatedProp = proposal
        updatedProp.status = .accepted
        try? store.upsertProposal(updatedProp)

        for stepTitle in proposal.suggestedSubtasks {
            let sub = TaskItem(
                title: stepTitle,
                bucket: .today,
                priority: .medium,
                estimatedMinutes: 10,
                parentTaskId: proposal.targetTaskId,
                tags: ["AI拆解"]
            )
            try? store.upsertTask(sub)
        }
        reloadTasksAndLogs()
        proposals = (try? store.fetchProposals()) ?? []
        stateMachine.triggerOneShot(.happy, badge: "💡", duration: 2.0)
        refreshPetSprite()
    }

    func dismissProposal(_ proposal: CoPilotProposal) {
        var updatedProp = proposal
        updatedProp.status = .dismissed
        try? store.upsertProposal(updatedProp)
        proposals = (try? store.fetchProposals()) ?? []
    }

    func runWeeklyReview() async -> AIWeeklyReviewResult {
        let key = KeychainHelper.loadAPIKey()
        let weekAgo = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
        let recentLogs = (try? store.fetchCompletionLogs(since: weekAgo)) ?? completionLogs
        return await aiClient.generateWeeklyReview(
            tasks: tasks,
            logs: recentLogs,
            memories: habitMemories,
            persona: currentPersona,
            settings: settings,
            apiKey: key
        )
    }

    func addHabitMemory(category: MemoryCategory, content: String, confidence: Double = 0.85) {
        let item = HabitMemoryItem(category: category, content: content, confidence: confidence)
        try? store.upsertHabitMemory(item)
        habitMemories = (try? store.fetchHabitMemories()) ?? []
    }

    func toggleHabitMemory(_ item: HabitMemoryItem, enabled: Bool) {
        var updated = item
        updated.isEnabled = enabled
        updated.updatedAt = Date()
        try? store.upsertHabitMemory(updated)
        habitMemories = (try? store.fetchHabitMemories()) ?? []
    }

    func deleteHabitMemory(_ item: HabitMemoryItem) {
        try? store.deleteHabitMemory(id: item.id)
        habitMemories = (try? store.fetchHabitMemories()) ?? []
    }

    // MARK: - Focus Timer & Reminder Polling

    func startFocusTimer(minutes: Int, task: TaskItem?) {
        focusTimer?.invalidate()
        focusSecondsRemaining = max(60, minutes * 60)
        stateMachine.setFocusing(true)
        refreshPetSprite()
        let titleHint = task.map { "「\($0.title)」" } ?? "当前任务"
        showQuickPetBubble("专注 \(minutes) 分钟开始！我陪着你一起做 \(titleHint)～")

        focusTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.focusSecondsRemaining > 1 {
                    self.focusSecondsRemaining -= 1
                } else {
                    self.stopFocusTimer(completedNaturally: true)
                }
            }
        }
    }

    func stopFocusTimer(completedNaturally: Bool = false) {
        focusTimer?.invalidate()
        focusTimer = nil
        focusSecondsRemaining = 0
        stateMachine.setFocusing(false)
        if completedNaturally {
            stateMachine.triggerOneShot(.happy, badge: "🎉", duration: 2.5)
            showQuickPetBubble("专注时间到啦！辛苦了，起来活动一下肩膀吧～")
        }
        refreshPetSprite()
    }

    private func evaluateRemindersAndOverload() {
        let now = Date()

        // Auto-complete ended Feishu calendar meetings in real time
        var didAutoCompleteMeeting = false
        for task in tasks where task.status == .todo || task.status == .inProgress {
            guard let meta = feishuMetaByTaskId[task.id],
                  meta.kind == .calendarEvent,
                  let endAt = meta.endAt,
                  endAt <= now else {
                continue
            }
            var completed = task
            completed.status = .done
            completed.completedAt = endAt
            try? store.upsertTask(completed)
            didAutoCompleteMeeting = true
        }
        if didAutoCompleteMeeting {
            reloadTasksAndLogs()
        }

        let isDND = settings.dndUntil.map { $0 > now } ?? false
        stateMachine.setDND(isDND)

        let todayOpenCount = tasks.filter { ($0.status == .todo || $0.status == .inProgress) && $0.bucket == .today }.count
        stateMachine.setOverloaded(todayOpenCount >= 8)

        // Temporarily hidden pet: keep state ticking but don't surface bubbles.
        guard !isPetHidden else { return }

        let env = NudgeEnvironment(
            isDND: isDND,
            isFullscreenVideoOrPresentation: isFullscreenWindowActive,
            isInMeeting: currentAppCategory == .meeting,
            secondsSinceLastInput: idleDetector.secondsSinceLastKeyOrMouseInput(),
            appJustSwitched: appJustSwitchedFlag
        )
        appJustSwitchedFlag = false

        let result = reminderEngine.poll(
            tasks: tasks,
            settings: settings,
            persona: currentPersona,
            env: env,
            appContext: currentAppCategory,
            now: now
        )

        // Multiple due reminders stay in engine queue; we deliver one per poll after bubble shows.
        if let first = result.toDeliver.first {
            deliverReminderPayload(first)
        } else if captureSession.hasUnfinishedContent,
                  captureSession.remindedUnfinishedAt == nil,
                  !quickCapture.isVisible,
                  now.timeIntervalSince(captureSession.updatedAt) >= 12 * 60,
                  !isDND,
                  !isFullscreenWindowActive,
                  currentAppCategory != .meeting,
                  env.secondsSinceLastInput >= 4.0 {
            var updated = captureSession
            updated.remindedUnfinishedAt = now
            saveCaptureSession(updated)
            stateMachine.setGentleReminding(true)
            refreshPetSprite()
            bubblePanel.showBubble(
                message: "对了，你刚才记到一半的「\(updated.shortPreviewSnippet)」我还帮你留着呢，有空接着说完～",
                task: nil,
                mode: .unfinishedDraft,
                nearPetFrame: petPanel.panel.frame,
                theme: settings.themeMode,
                autoDismissSeconds: 11.0
            )
        }
    }

    private func deliverReminderPayload(_ payload: PendingBubblePayload) {
        if payload.isUrgent {
            stateMachine.setUrgentReminding(true)
        } else {
            stateMachine.setGentleReminding(true)
        }
        refreshPetSprite()

        let fallbackMessage = payload.event.message
        // Mark delivered only after the bubble is shown (not when merely queued/suppressed).
        bubblePanel.showBubble(
            message: fallbackMessage,
            task: payload.task,
            mode: payload.task != nil ? .taskReminder : .casual,
            nearPetFrame: petPanel.panel.frame,
            theme: settings.themeMode,
            autoDismissSeconds: payload.isUrgent ? 14.0 : 9.0
        )
        reminderEngine.markDelivered(deliveryKey: payload.deliveryKey)
        rememberSpeechLine(fallbackMessage)

        if payload.isUrgent {
            sendSystemNotificationFallback(title: currentPet?.manifest.name ?? "噜噜", body: fallbackMessage)
        }

        // Optionally polish the line with AI without blocking; refresh bubble if better.
        guard hasConfiguredAPIKey, let task = payload.task else { return }
        let persona = currentPersona
        let settingsSnap = settings
        let key = KeychainHelper.loadAPIKey()
        let minutesLeft: Int? = {
            guard let target = task.effectiveTargetDate else { return nil }
            return max(0, Int(ceil(target.timeIntervalSinceNow / 60)))
        }()
        Task {
            let polished = await self.aiClient.generateReminderCopy(
                for: task,
                minutesLeft: minutesLeft,
                appContext: self.currentAppCategory,
                persona: persona,
                settings: settingsSnap,
                apiKey: key
            )
            await MainActor.run {
                if polished != fallbackMessage, !polished.isEmpty {
                    self.rememberSpeechLine(polished)
                    self.bubblePanel.showBubble(
                        message: polished,
                        task: task,
                        mode: .taskReminder,
                        nearPetFrame: self.petPanel.panel.frame,
                        theme: self.settings.themeMode,
                        autoDismissSeconds: payload.isUrgent ? 14.0 : 9.0
                    )
                }
            }
        }
    }

    private var didRequestNotificationAuth = false

    private func requestNotificationAuthorizationIfNeeded() {
        guard !didRequestNotificationAuth else { return }
        didRequestNotificationAuth = true
        // Ask at a calm launch moment; if denied we stay bubble-only.
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .notDetermined:
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
            default:
                break
            }
        }
    }

    private func sendSystemNotificationFallback(title: String, body: String) {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                return // Denied → bubbles only
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            UNUserNotificationCenter.current().add(req)
        }
    }

    // MARK: - Slash Commands, Pet Library & Settings

    func executeSlashCommand(_ raw: String) {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").map(String.init)
        guard let cmd = parts.first?.lowercased() else { return }

        switch cmd {
        case "/dnd":
            let mins = parseDurationMinutes(parts.dropFirst().first) ?? 60
            let currentlyDND = settings.dndUntil.map { $0 > Date() } ?? false
            if currentlyDND && parts.count == 1 {
                updateSettings { $0.dndUntil = nil }
                stateMachine.setDND(false)
                showQuickPetBubble("勿扰模式已关闭，我醒来陪你啦！")
            } else {
                updateSettings { $0.dndUntil = Date().addingTimeInterval(TimeInterval(mins * 60)) }
                stateMachine.setDND(true)
                showQuickPetBubble("好的，接下来 \(mins) 分钟我乖乖打盹不打扰你。")
            }
            refreshPetSprite()

        case "/focus":
            let mins = parseDurationMinutes(parts.dropFirst().first) ?? 25
            let topTask = tasks.first(where: { ($0.status == .todo || $0.status == .inProgress) && $0.bucket == .today })
            startFocusTimer(minutes: mins, task: topTask)

        case "/week":
            openMainWindow(tab: .tasks)

        case "/pin":
            togglePinnedMode()

        case "/size":
            let arg = parts.dropFirst().first?.lowercased()
            switch arg {
            case "s": setPetScale(0.75)
            case "l": setPetScale(1.4)
            default: setPetScale(1.0)
            }

        case "/pet":
            openMainWindow(tab: .petLibrary)

        default:
            showQuickPetBubble("暂不认识指令 \(cmd)，试试 /dnd、/focus、/week 或 /pet～")
        }
    }

    private func parseDurationMinutes(_ token: String?) -> Int? {
        guard let token = token?.lowercased() else { return nil }
        if token.hasSuffix("h"), let v = Int(token.dropLast()) { return v * 60 }
        if token.hasSuffix("m"), let v = Int(token.dropLast()) { return v }
        return Int(token)
    }

    func selectPet(id: String) {
        updateSettings { $0.selectedPetId = id }
        stateMachine.setPreviewOverride(nil)
        refreshPetVisualsAndPosition(animated: true)
        stateMachine.triggerOneShot(.happy, badge: "✨", duration: 1.8)
        refreshPetSprite()
    }

    func previewPetAction(_ state: PetAnimationState?) {
        stateMachine.setPreviewOverride(state)
        refreshPetSprite()
    }

    func importPetPack(from url: URL) throws {
        _ = try packLoader.importPack(from: url)
        petPacks = packLoader.loadAllPacks()
    }

    func loadPetdexCatalog(forceRefresh: Bool = false) async {
        if !forceRefresh && !petdexCatalog.isEmpty { return }
        isLoadingPetdex = true
        petdexError = nil
        do {
            let resp = try await petdexClient.fetchCatalog(forceRefresh: forceRefresh)
            petdexCatalog = resp.pets
            petdexTotalCount = resp.total
            isLoadingPetdex = false
        } catch {
            petdexError = error.localizedDescription
            isLoadingPetdex = false
        }
    }

    func searchPetdexCatalog(query: String) -> [PetdexCatalogEntry] {
        petdexClient.search(query: query, in: petdexCatalog, limit: 60)
    }

    func reloadPetLibrary() {
        petPacks = packLoader.loadAllPacks()
        refreshPetVisualsAndPosition(animated: false)
    }

    func installPetdexPet(_ entry: PetdexCatalogEntry) async {
        installingPetSlug = entry.slug
        petdexError = nil
        do {
            try? FileManager.default.createDirectory(at: packLoader.sharedHermesPetsDirectory, withIntermediateDirectories: true)
            _ = try await petdexClient.install(entry: entry, into: packLoader.sharedHermesPetsDirectory)
            petPacks = packLoader.loadAllPacks()
            selectPet(id: entry.slug)
            installingPetSlug = nil
            showQuickPetBubble("已安装到 Hermes 共享库并换上「\(entry.displayName)」啦！")
        } catch {
            installingPetSlug = nil
            petdexError = "安装 \(entry.displayName) 失败：\(error.localizedDescription)"
        }
    }

    func selectPersona(id: String) {
        var updated: [PersonaConfig] = []
        for var p in personas {
            p.isSelected = (p.id == id)
            try? store.savePersona(p)
            updated.append(p)
        }
        personas = updated
    }

    func updateCurrentPersonaPrompt(_ prompt: String) {
        var current = currentPersona
        current.systemPrompt = prompt
        try? store.savePersona(current)
        personas = (try? store.fetchPersonas()) ?? personas
    }

    func setPetScale(_ newScale: Double) {
        let clamped = min(2.0, max(0.5, newScale))
        updateSettings { $0.petScale = clamped }
        refreshPetVisualsAndPosition(animated: false)
    }

    func togglePinnedMode() {
        let nextPinned = !settings.isPinned
        updateSettings { $0.isPinned = nextPinned }
        if nextPinned {
            speakMoment(.pinned, autoDismiss: 4.0)
        } else {
            showQuickPetBubble("好，我继续跟着你走啦。")
            refreshPetVisualsAndPosition(animated: true)
        }
    }

    func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        var copy = settings
        mutate(&copy)
        settings = copy
        try? store.saveSettings(copy)
        applyAppearanceToWindows()
    }

    private func applyAppearanceToWindows() {
        let appearance = ThemePalette.nsAppearance(for: settings.themeMode)
        mainWindow?.appearance = appearance
        quickCapture.applyAppearance(settings.themeMode)
        todayPopover.applyAppearance(settings.themeMode)
    }

    func updateGlobalHotkey(keyCode: UInt32, modifiers: UInt32) {
        updateSettings {
            $0.hotkeyKeyCode = keyCode
            $0.hotkeyModifiers = modifiers
        }
        hotkeyManager.register(keyCode: keyCode, modifiers: modifiers)
        showQuickPetBubble("全局快记快捷键已更新为 \(hotkeyDisplayLabel)，立即生效！")
    }

    func openMainWindow(tab: MainWindowTab = .tasks) {
        selectedMainTab = tab
        if mainWindow == nil {
            let root = MainWindowView(
                coordinator: self,
                selectedTab: Binding(
                    get: { [weak self] in self?.selectedMainTab ?? .tasks },
                    set: { [weak self] in self?.selectedMainTab = $0 }
                )
            )
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 920, height: 620),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.title = "DeskPals"
            win.toolbarStyle = .unified
            win.backgroundColor = .windowBackgroundColor
            win.appearance = ThemePalette.nsAppearance(for: settings.themeMode)
            win.center()
            win.isReleasedWhenClosed = false
            win.contentView = NSHostingView(rootView: root)
            self.mainWindow = win
        }
        applyAppearanceToWindows()
        NSApp.activate(ignoringOtherApps: true)
        mainWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Visual Refresh Helpers

    private func reloadTasksAndLogs() {
        tasks = (try? store.fetchAllTasks()) ?? []
        recurrenceRules = (try? store.fetchRecurrenceRules()) ?? []
        completionLogs = (try? store.fetchCompletionLogs()) ?? []
    }

    private func currentPetDisplaySize() -> CGSize {
        let base = currentPet?.manifest.frameSize ?? PetFrameSize(width: 256, height: 256)
        let defaultScale = currentPet?.manifest.defaultScale ?? 0.44
        let w = max(56, min(260, CGFloat(base.width) * CGFloat(defaultScale) * CGFloat(settings.petScale)))
        let h = max(56, min(280, CGFloat(base.height) * CGFloat(defaultScale) * CGFloat(settings.petScale)))
        return CGSize(width: w, height: h)
    }

    private func refreshPetVisualsAndPosition(animated: Bool) {
        let size = currentPetDisplaySize()
        let winInfo = windowTracker.activeWindowInfo(for: appObserver.currentContext.pid)
        let placement = anchorCoordinator.computePlacement(petSize: size, settings: settings, windowInfo: winInfo)
        petPanel.setSize(size, anchorOrigin: placement.origin)
        locomotion.syncCurrentOrigin(placement.origin)
        if animated {
            petPanel.move(to: placement.origin, animated: true)
        }
        stateMachine.setContext(appCategory: currentAppCategory, anchor: placement.mode)
        refreshPetSprite()
    }

    private func refreshPetSprite() {
        guard let pack = currentPet else { return }
        let snap = stateMachine.resolve()
        let resolved = packLoader.resolveState(snap.state, in: pack)
        let badge = snap.badge ?? resolved.suggestedBadge
        petPanel.canvasView.update(
            resolved: resolved,
            format: pack.format,
            prefersSmooth: pack.manifest.prefersSmoothRendering,
            badge: badge,
            gaze16Enabled: settings.gaze16DirectionEnabled
        )
    }

    func interactWithPet() {
        stateMachine.triggerOneShot(.happy, badge: "❤️", duration: 2.2)
        refreshPetSprite()
        petPanel.canvasView.triggerSpringBounce(intensity: 0.12)
        speakMoment(.pokeInteract, autoDismiss: 4.5)
    }

    /// Warm first-person greeting for the today card header (AI with offline fallback).
    func refreshPopoverGreeting(completion: @escaping (String) -> Void) {
        let ctx = currentSpeechContext()
        let fallback = PetSpeechLibrary.line(
            for: .popoverGreeting,
            persona: currentPersona.presetType,
            context: ctx,
            recentLines: recentSpeechLines
        )
        completion(fallback)
        rememberSpeechLine(fallback)

        guard hasConfiguredAPIKey else { return }
        let persona = currentPersona
        let settingsSnap = settings
        let key = KeychainHelper.loadAPIKey()
        let openCount = ctx.openTodayCount
        let doneCount = ctx.doneTodayCount
        let nextTitle = ctx.nextTaskTitle
        let recent = recentSpeechLines
        Task {
            let line = await self.aiClient.generateCompanionLine(
                moment: .popoverGreeting,
                persona: persona,
                settings: settingsSnap,
                apiKey: key,
                openTodayCount: openCount,
                doneTodayCount: doneCount,
                nextTaskTitle: nextTitle,
                recentLines: recent
            )
            await MainActor.run {
                if line != fallback {
                    self.rememberSpeechLine(line)
                    completion(line)
                }
            }
        }
    }

    private func rememberSpeechLine(_ line: String) {
        recentSpeechLines.append(line)
        if recentSpeechLines.count > 24 {
            recentSpeechLines.removeFirst(recentSpeechLines.count - 24)
        }
    }

    private func currentSpeechContext() -> PetSpeechLibrary.SpeechContext {
        let openToday = tasks.filter { ($0.status == .todo || $0.status == .inProgress) && $0.bucket == .today }
        let doneToday = tasks.filter {
            $0.status == .done && ($0.completedAt.map { Calendar.current.isDateInToday($0) } ?? false)
        }
        let next = openToday.sorted {
            ($0.effectiveTargetDate ?? .distantFuture) < ($1.effectiveTargetDate ?? .distantFuture)
        }.first
        return PetSpeechLibrary.SpeechContext(
            openTodayCount: openToday.count,
            doneTodayCount: doneToday.count,
            nextTaskTitle: next?.title,
            hour: Calendar.current.component(.hour, from: Date())
        )
    }

    private func speakMoment(_ moment: PetSpeechLibrary.Moment, autoDismiss: TimeInterval = 5.5) {
        let ctx = currentSpeechContext()
        let fallback = PetSpeechLibrary.line(
            for: moment,
            persona: currentPersona.presetType,
            context: ctx,
            recentLines: recentSpeechLines
        )
        showQuickPetBubble(fallback, autoDismiss: autoDismiss)
        rememberSpeechLine(fallback)

        guard hasConfiguredAPIKey else { return }
        let persona = currentPersona
        let settingsSnap = settings
        let key = KeychainHelper.loadAPIKey()
        let recent = recentSpeechLines
        Task {
            let line = await self.aiClient.generateCompanionLine(
                moment: moment,
                persona: persona,
                settings: settingsSnap,
                apiKey: key,
                openTodayCount: ctx.openTodayCount,
                doneTodayCount: ctx.doneTodayCount,
                nextTaskTitle: ctx.nextTaskTitle,
                completedTitle: ctx.completedTitle,
                recentLines: recent
            )
            await MainActor.run {
                if line != fallback {
                    self.rememberSpeechLine(line)
                    self.showQuickPetBubble(line, autoDismiss: autoDismiss)
                }
            }
        }
    }

    private func showQuickPetBubble(_ text: String, autoDismiss: TimeInterval = 5.5) {
        bubblePanel.showBubble(
            message: text,
            task: nil,
            nearPetFrame: petPanel.panel.frame,
            theme: settings.themeMode,
            autoDismissSeconds: autoDismiss
        )
    }

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "快速记一条 (\(hotkeyDisplayLabel))", action: #selector(menuQuickCapture), keyEquivalent: "").target = self
        menu.addItem(withTitle: "今日卡片（双击宠物）", action: #selector(menuTodayCard), keyEquivalent: "").target = self
        menu.addItem(withTitle: "打开完整工作台 & 宠物库", action: #selector(menuMainWindow), keyEquivalent: "").target = self
        menu.addItem(.separator())

        if settings.isPinned {
            menu.addItem(withTitle: "继续跟着我走", action: #selector(menuResumeFollow), keyEquivalent: "").target = self
        } else {
            menu.addItem(withTitle: "钉住当前位置", action: #selector(menuTogglePin), keyEquivalent: "").target = self
        }

        let roamTitle = settings.autonomousRoamingEnabled ? "暂停自由跑跳漫步" : "开启自由跑跳漫步"
        menu.addItem(withTitle: roamTitle, action: #selector(menuToggleRoam), keyEquivalent: "").target = self

        let isDND = settings.dndUntil.map { $0 > Date() } ?? false
        menu.addItem(withTitle: isDND ? "关闭勿扰模式" : "开启 1 小时勿扰", action: #selector(menuToggleDND), keyEquivalent: "").target = self

        menu.addItem(withTitle: isPetHidden ? "显示噜噜" : "暂时隐藏噜噜", action: #selector(menuToggleHidePet), keyEquivalent: "").target = self

        let sizeMenu = NSMenu()
        sizeMenu.addItem(withTitle: "小 (S)", action: #selector(menuSizeSmall), keyEquivalent: "").target = self
        sizeMenu.addItem(withTitle: "中 (M)", action: #selector(menuSizeMedium), keyEquivalent: "").target = self
        sizeMenu.addItem(withTitle: "大 (L)", action: #selector(menuSizeLarge), keyEquivalent: "").target = self
        let sizeItem = NSMenuItem(title: "宠物大小", action: nil, keyEquivalent: "")
        sizeItem.submenu = sizeMenu
        menu.addItem(sizeItem)

        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 DeskPals", action: #selector(menuQuit), keyEquivalent: "q").target = self
        return menu
    }

    @objc private func menuQuickCapture() { toggleQuickCapture() }
    @objc private func menuTodayCard() { todayPopover.toggle(nearPetFrame: petPanel.panel.frame) }
    @objc private func menuMainWindow() { openMainWindow(tab: .petLibrary) }
    @objc private func menuTogglePin() { togglePinnedMode() }
    @objc private func menuResumeFollow() {
        if settings.isPinned { togglePinnedMode() }
    }
    @objc private func menuToggleHidePet() { togglePetHidden() }
    @objc private func menuToggleRoam() {
        updateSettings { $0.autonomousRoamingEnabled.toggle() }
        if !settings.autonomousRoamingEnabled { locomotion.cancel() }
    }
    @objc private func menuToggleDND() { executeSlashCommand("/dnd 1h") }
    @objc private func menuSizeSmall() { setPetScale(0.75) }
    @objc private func menuSizeMedium() { setPetScale(1.0) }
    @objc private func menuSizeLarge() { setPetScale(1.4) }
    @objc private func menuQuit() { NSApp.terminate(nil) }
}
