import Foundation

// MARK: - Task & Recurrence Models

public enum TaskBucket: String, Codable, CaseIterable, Sendable {
    case inbox
    case today
    case scheduled
}

public enum TaskStatus: String, Codable, CaseIterable, Sendable {
    case todo
    case inProgress
    case done
    case archived
}

public enum TaskPriority: String, Codable, CaseIterable, Comparable, Sendable {
    case low
    case medium
    case high

    private var rank: Int {
        switch self {
        case .low: return 0
        case .medium: return 1
        case .high: return 2
        }
    }

    public static func < (lhs: TaskPriority, rhs: TaskPriority) -> Bool {
        lhs.rank < rhs.rank
    }

    public var displayName: String {
        switch self {
        case .low: return "低"
        case .medium: return "中"
        case .high: return "高"
        }
    }
}

public enum RecurrenceFrequency: String, Codable, CaseIterable, Sendable {
    case daily
    case weekly
}

public struct RecurrenceRule: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var taskTemplateId: UUID
    public var frequency: RecurrenceFrequency
    /// 1 = Sunday ... 7 = Saturday (Calendar.current weekday convention)
    public var weekdays: [Int]
    public var targetCountPerWeek: Int
    public var preferredTimeOfDay: String?
    public var isActive: Bool

    public init(
        id: UUID = UUID(),
        taskTemplateId: UUID = UUID(),
        frequency: RecurrenceFrequency,
        weekdays: [Int] = [],
        targetCountPerWeek: Int = 1,
        preferredTimeOfDay: String? = nil,
        isActive: Bool = true
    ) {
        self.id = id
        self.taskTemplateId = taskTemplateId
        self.frequency = frequency
        self.weekdays = weekdays
        self.targetCountPerWeek = max(1, targetCountPerWeek)
        self.preferredTimeOfDay = preferredTimeOfDay
        self.isActive = isActive
    }
}

public struct TaskItem: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var notes: String
    public var bucket: TaskBucket
    public var status: TaskStatus
    public var priority: TaskPriority
    public var dueAt: Date?
    public var scheduledStart: Date?
    public var estimatedMinutes: Int
    public var isHardDeadline: Bool
    public var deferCount: Int
    public var parentTaskId: UUID?
    public var recurrenceRuleId: UUID?
    public var tags: [String]
    public var createdAt: Date
    public var completedAt: Date?

    public init(
        id: UUID = UUID(),
        title: String,
        notes: String = "",
        bucket: TaskBucket = .inbox,
        status: TaskStatus = .todo,
        priority: TaskPriority = .medium,
        dueAt: Date? = nil,
        scheduledStart: Date? = nil,
        estimatedMinutes: Int = 25,
        isHardDeadline: Bool = false,
        deferCount: Int = 0,
        parentTaskId: UUID? = nil,
        recurrenceRuleId: UUID? = nil,
        tags: [String] = [],
        createdAt: Date = Date(),
        completedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.notes = notes
        self.bucket = bucket
        self.status = status
        self.priority = priority
        self.dueAt = dueAt
        self.scheduledStart = scheduledStart
        self.estimatedMinutes = estimatedMinutes
        self.isHardDeadline = isHardDeadline
        self.deferCount = deferCount
        self.parentTaskId = parentTaskId
        self.recurrenceRuleId = recurrenceRuleId
        self.tags = tags
        self.createdAt = createdAt
        self.completedAt = completedAt
    }

    public var effectiveTargetDate: Date? {
        scheduledStart ?? dueAt
    }
}

public struct TaskCompletionLog: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var taskId: UUID
    public var taskTitle: String
    public var recurrenceRuleId: UUID?
    public var completedAt: Date
    public var actualDurationMin: Int
    public var source: String

    public init(
        id: UUID = UUID(),
        taskId: UUID,
        taskTitle: String,
        recurrenceRuleId: UUID? = nil,
        completedAt: Date = Date(),
        actualDurationMin: Int = 25,
        source: String = "card"
    ) {
        self.id = id
        self.taskId = taskId
        self.taskTitle = taskTitle
        self.recurrenceRuleId = recurrenceRuleId
        self.completedAt = completedAt
        self.actualDurationMin = actualDurationMin
        self.source = source
    }
}

// MARK: - Reminders, Memory & Co-Pilot

public enum ReminderType: String, Codable, Sendable {
    case morning
    case preReminder
    case due
    case nudge
    case evening
    case weekly
}

public struct ReminderEvent: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var taskId: UUID?
    public var type: ReminderType
    public var message: String
    public var isHardDeadline: Bool
    public var scheduledAt: Date
    public var deliveredAt: Date?
    public var userResponse: String?

    public init(
        id: UUID = UUID(),
        taskId: UUID? = nil,
        type: ReminderType,
        message: String,
        isHardDeadline: Bool = false,
        scheduledAt: Date = Date(),
        deliveredAt: Date? = nil,
        userResponse: String? = nil
    ) {
        self.id = id
        self.taskId = taskId
        self.type = type
        self.message = message
        self.isHardDeadline = isHardDeadline
        self.scheduledAt = scheduledAt
        self.deliveredAt = deliveredAt
        self.userResponse = userResponse
    }
}

public enum MemoryCategory: String, Codable, CaseIterable, Sendable {
    case peakHours
    case procrastination
    case preference

    public var displayName: String {
        switch self {
        case .peakHours: return "高效时段"
        case .procrastination: return "卡壳倾向"
        case .preference: return "节奏偏好"
        }
    }
}

public struct HabitMemoryItem: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var category: MemoryCategory
    public var content: String
    public var confidence: Double
    public var isEnabled: Bool
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        category: MemoryCategory,
        content: String,
        confidence: Double = 0.8,
        isEnabled: Bool = true,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.category = category
        self.content = content
        self.confidence = confidence
        self.isEnabled = isEnabled
        self.updatedAt = updatedAt
    }
}

public enum ProposalType: String, Codable, Sendable {
    case splitStalledTask = "split_stalled_task"
    case rescheduleOverload = "reschedule_overload"
    case eveningRollover = "evening_rollover"
}

public enum ProposalStatus: String, Codable, Sendable {
    case pending
    case accepted
    case dismissed
}

public struct CoPilotProposal: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var proposalType: ProposalType
    public var targetTaskId: UUID?
    public var reason: String
    public var suggestedSubtasks: [String]
    public var suggestedMoveToDate: Date?
    public var petMood: String
    public var status: ProposalStatus
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        proposalType: ProposalType,
        targetTaskId: UUID? = nil,
        reason: String,
        suggestedSubtasks: [String] = [],
        suggestedMoveToDate: Date? = nil,
        petMood: String = "encourage",
        status: ProposalStatus = .pending,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.proposalType = proposalType
        self.targetTaskId = targetTaskId
        self.reason = reason
        self.suggestedSubtasks = suggestedSubtasks
        self.suggestedMoveToDate = suggestedMoveToDate
        self.petMood = petMood
        self.status = status
        self.createdAt = createdAt
    }
}

// MARK: - Persona, Theme & App Settings

public enum PersonaPresetType: String, Codable, CaseIterable, Sendable {
    case gentle
    case energetic
    case sharp
    case minimal
    case custom

    public var displayName: String {
        switch self {
        case .gentle: return "温柔陪伴"
        case .energetic: return "元气可爱"
        case .sharp: return "毒舌鞭策"
        case .minimal: return "冷静极简"
        case .custom: return "自定义人设"
        }
    }
}

public struct PersonaConfig: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var presetType: PersonaPresetType
    public var systemPrompt: String
    public var nudgeFrequency: String
    public var isSelected: Bool

    public init(
        id: String,
        name: String,
        presetType: PersonaPresetType,
        systemPrompt: String,
        nudgeFrequency: String = "balanced",
        isSelected: Bool = false
    ) {
        self.id = id
        self.name = name
        self.presetType = presetType
        self.systemPrompt = systemPrompt
        self.nudgeFrequency = nudgeFrequency
        self.isSelected = isSelected
    }

    public static let defaults: [PersonaConfig] = [
        PersonaConfig(
            id: "gentle",
            name: "温柔陪伴",
            presetType: .gentle,
            systemPrompt: "你是用户的温柔桌面伙伴，说话轻声暖心、从不指责拖延，擅长把大任务拆成无压力的一小步，气泡文案控制在40字内。",
            isSelected: true
        ),
        PersonaConfig(
            id: "energetic",
            name: "元气可爱",
            presetType: .energetic,
            systemPrompt: "你是元气满满的可爱像素小宠，喜欢用轻快有感染力的口吻给用户加油打气，完成任务时热情庆祝，气泡文案控制在40字内。"
        ),
        PersonaConfig(
            id: "sharp",
            name: "毒舌鞭策",
            presetType: .sharp,
            systemPrompt: "你是嘴硬心软的毒舌桌面监工，喜欢一针见血吐槽拖延但仍然帮用户拆解出可执行的下一步，不人身攻击，气泡文案控制在40字内。"
        ),
        PersonaConfig(
            id: "minimal",
            name: "冷静极简",
            presetType: .minimal,
            systemPrompt: "你是高效克制的极简助理，直接给核心结论、时间和可执行动作，少用感叹号和修饰词，气泡文案控制在35字内。"
        )
    ]
}

public enum ThemeMode: String, Codable, CaseIterable, Sendable {
    case warmPaper
    case dark
    case system

    public var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .warmPaper: return "浅色"
        case .dark: return "深色"
        }
    }
}

public enum AIReasoningEffort: String, Codable, CaseIterable, Sendable {
    case low
    case high
    case max

    public var displayName: String {
        switch self {
        case .low: return "极速（最低思考）"
        case .high: return "均衡"
        case .max: return "深度"
        }
    }
}

/// Legacy preference key retained for settings migration.
/// Click routing is fixed: single-click = pet interact, double-click = today card.
/// `quickCapture` remains available only via hotkey / menu.
public enum DoubleClickAction: String, Codable, CaseIterable, Sendable {
    case petHead
    case quickCapture

    public var displayName: String {
        switch self {
        case .petHead: return "单击互动 · 双击今日卡片"
        case .quickCapture: return "单击互动 · 快记请用热键"
        }
    }

    public var settingsHint: String {
        "单击和噜噜互动；双击打开今日卡片。快记请用全局热键。"
    }
}

/// How often 噜噜 initiates idle chatter / gentle check-ins.
public enum CompanionChatterFrequency: String, Codable, CaseIterable, Sendable {
    case quiet
    case occasional
    case chatty

    public var displayName: String {
        switch self {
        case .quiet: return "安静"
        case .occasional: return "偶尔"
        case .chatty: return "多陪陪"
        }
    }

    /// Minimum gap between organic companion lines (idle / undated / catch-up).
    public var minGapBetweenChatterSeconds: TimeInterval {
        switch self {
        case .quiet: return .infinity
        case .occasional: return 25 * 60
        case .chatty: return 12 * 60
        }
    }
}

public enum OpenCodeAPIStyle: String, Codable, CaseIterable, Sendable {
    case openAICompatible
    case anthropicCompatible

    public var displayName: String {
        switch self {
        case .openAICompatible: return "OpenAI Compatible (/v1/chat/completions)"
        case .anthropicCompatible: return "Anthropic Compatible (/v1/messages)"
        }
    }
}

public struct OpenCodeEndpointPreset: Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let apiStyle: OpenCodeAPIStyle
    public let baseURL: String
    public let fastModel: String
    public let reviewModel: String

    public init(
        id: String,
        label: String,
        apiStyle: OpenCodeAPIStyle,
        baseURL: String,
        fastModel: String,
        reviewModel: String
    ) {
        self.id = id
        self.label = label
        self.apiStyle = apiStyle
        self.baseURL = baseURL
        self.fastModel = fastModel
        self.reviewModel = reviewModel
    }

    public static let all: [OpenCodeEndpointPreset] = [
        OpenCodeEndpointPreset(
            id: "go_openai",
            label: "OpenCode Go (OpenAI)",
            apiStyle: .openAICompatible,
            baseURL: "https://opencode.ai/inference/go/openai/v1",
            fastModel: "glm-5.3-flash",
            reviewModel: "glm-5.3"
        ),
        OpenCodeEndpointPreset(
            id: "go_anthropic",
            label: "OpenCode Go (Anthropic)",
            apiStyle: .anthropicCompatible,
            baseURL: "https://opencode.ai/inference/go/anthropic/v1",
            fastModel: "qwen3.8-flash",
            reviewModel: "claude-haiku-5-5"
        ),
        OpenCodeEndpointPreset(
            id: "zen_payg",
            label: "OpenCode 按量计费",
            apiStyle: .openAICompatible,
            baseURL: "https://opencode.ai/zen/v1",
            fastModel: "glm-5.3-flash",
            reviewModel: "glm-5.3"
        )
    ]
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var selectedPetId: String
    public var petScale: Double
    public var isPinned: Bool
    public var pinnedScreenId: String?
    public var pinnedNormalizedX: Double
    public var pinnedNormalizedY: Double
    public var themeMode: ThemeMode
    public var doubleClickAction: DoubleClickAction
    public var hoverSummaryEnabled: Bool
    public var dndUntil: Date?
    public var morningBriefHour: Int
    public var morningBriefMinute: Int
    public var afternoonNudgeHour: Int
    public var afternoonNudgeMinute: Int
    public var eveningReviewHour: Int
    public var eveningReviewMinute: Int
    public var maxNudgeDelayMinutes: Int
    public var openCodeBaseURL: String
    public var openCodeFastModel: String
    public var openCodeReviewModel: String
    public var openCodeAPIStyle: OpenCodeAPIStyle
    public var hotkeyKeyCode: UInt32
    public var hotkeyModifiers: UInt32
    public var unlockedMilestoneBadges: [String]
    public var autonomousRoamingEnabled: Bool
    public var gaze16DirectionEnabled: Bool
    public var openCodeReasoningEffort: AIReasoningEffort
    public var gentleCheckInsEnabled: Bool
    public var companionChatterFrequency: CompanionChatterFrequency
    public var feishuSyncEnabled: Bool

    public init(
        selectedPetId: String = "lulu-capybara-2",
        petScale: Double = 1.0,
        isPinned: Bool = false,
        pinnedScreenId: String? = nil,
        pinnedNormalizedX: Double = 0.88,
        pinnedNormalizedY: Double = 0.14,
        themeMode: ThemeMode = .system,
        doubleClickAction: DoubleClickAction = .petHead,
        hoverSummaryEnabled: Bool = true,
        dndUntil: Date? = nil,
        morningBriefHour: Int = 9,
        morningBriefMinute: Int = 30,
        afternoonNudgeHour: Int = 14,
        afternoonNudgeMinute: Int = 30,
        eveningReviewHour: Int = 21,
        eveningReviewMinute: Int = 0,
        maxNudgeDelayMinutes: Int = 10,
        openCodeBaseURL: String = "https://opencode.ai/inference/go/openai/v1",
        openCodeFastModel: String = "glm-5.3-flash",
        openCodeReviewModel: String = "glm-5.3",
        openCodeAPIStyle: OpenCodeAPIStyle = .openAICompatible,
        hotkeyKeyCode: UInt32 = 40, // kVK_ANSI_K (⌥ + K)
        hotkeyModifiers: UInt32 = 2048, // optionKey (0x0800)
        unlockedMilestoneBadges: [String] = [],
        autonomousRoamingEnabled: Bool = true,
        gaze16DirectionEnabled: Bool = true,
        openCodeReasoningEffort: AIReasoningEffort = .low,
        gentleCheckInsEnabled: Bool = true,
        companionChatterFrequency: CompanionChatterFrequency = .occasional,
        feishuSyncEnabled: Bool = true
    ) {
        self.selectedPetId = selectedPetId
        self.petScale = petScale
        self.isPinned = isPinned
        self.pinnedScreenId = pinnedScreenId
        self.pinnedNormalizedX = pinnedNormalizedX
        self.pinnedNormalizedY = pinnedNormalizedY
        self.themeMode = themeMode
        self.doubleClickAction = doubleClickAction
        self.hoverSummaryEnabled = hoverSummaryEnabled
        self.dndUntil = dndUntil
        self.morningBriefHour = morningBriefHour
        self.morningBriefMinute = morningBriefMinute
        self.afternoonNudgeHour = afternoonNudgeHour
        self.afternoonNudgeMinute = afternoonNudgeMinute
        self.eveningReviewHour = eveningReviewHour
        self.eveningReviewMinute = eveningReviewMinute
        self.maxNudgeDelayMinutes = maxNudgeDelayMinutes
        self.openCodeBaseURL = openCodeBaseURL
        self.openCodeFastModel = openCodeFastModel
        self.openCodeReviewModel = openCodeReviewModel
        self.openCodeAPIStyle = openCodeAPIStyle
        self.hotkeyKeyCode = hotkeyKeyCode
        self.hotkeyModifiers = hotkeyModifiers
        self.unlockedMilestoneBadges = unlockedMilestoneBadges
        self.autonomousRoamingEnabled = autonomousRoamingEnabled
        self.gaze16DirectionEnabled = gaze16DirectionEnabled
        self.openCodeReasoningEffort = openCodeReasoningEffort
        self.gentleCheckInsEnabled = gentleCheckInsEnabled
        self.companionChatterFrequency = companionChatterFrequency
        self.feishuSyncEnabled = feishuSyncEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        self.selectedPetId = try c.decodeIfPresent(String.self, forKey: .selectedPetId) ?? d.selectedPetId
        self.petScale = try c.decodeIfPresent(Double.self, forKey: .petScale) ?? d.petScale
        self.isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? d.isPinned
        self.pinnedScreenId = try c.decodeIfPresent(String.self, forKey: .pinnedScreenId)
        self.pinnedNormalizedX = try c.decodeIfPresent(Double.self, forKey: .pinnedNormalizedX) ?? d.pinnedNormalizedX
        self.pinnedNormalizedY = try c.decodeIfPresent(Double.self, forKey: .pinnedNormalizedY) ?? d.pinnedNormalizedY
        self.themeMode = try c.decodeIfPresent(ThemeMode.self, forKey: .themeMode) ?? d.themeMode
        self.doubleClickAction = try c.decodeIfPresent(DoubleClickAction.self, forKey: .doubleClickAction) ?? d.doubleClickAction
        self.hoverSummaryEnabled = try c.decodeIfPresent(Bool.self, forKey: .hoverSummaryEnabled) ?? d.hoverSummaryEnabled
        self.dndUntil = try c.decodeIfPresent(Date.self, forKey: .dndUntil)
        self.morningBriefHour = try c.decodeIfPresent(Int.self, forKey: .morningBriefHour) ?? d.morningBriefHour
        self.morningBriefMinute = try c.decodeIfPresent(Int.self, forKey: .morningBriefMinute) ?? d.morningBriefMinute
        self.afternoonNudgeHour = try c.decodeIfPresent(Int.self, forKey: .afternoonNudgeHour) ?? d.afternoonNudgeHour
        self.afternoonNudgeMinute = try c.decodeIfPresent(Int.self, forKey: .afternoonNudgeMinute) ?? d.afternoonNudgeMinute
        self.eveningReviewHour = try c.decodeIfPresent(Int.self, forKey: .eveningReviewHour) ?? d.eveningReviewHour
        self.eveningReviewMinute = try c.decodeIfPresent(Int.self, forKey: .eveningReviewMinute) ?? d.eveningReviewMinute
        self.maxNudgeDelayMinutes = try c.decodeIfPresent(Int.self, forKey: .maxNudgeDelayMinutes) ?? d.maxNudgeDelayMinutes
        self.openCodeBaseURL = try c.decodeIfPresent(String.self, forKey: .openCodeBaseURL) ?? d.openCodeBaseURL
        self.openCodeFastModel = try c.decodeIfPresent(String.self, forKey: .openCodeFastModel) ?? d.openCodeFastModel
        self.openCodeReviewModel = try c.decodeIfPresent(String.self, forKey: .openCodeReviewModel) ?? d.openCodeReviewModel
        self.openCodeAPIStyle = try c.decodeIfPresent(OpenCodeAPIStyle.self, forKey: .openCodeAPIStyle) ?? d.openCodeAPIStyle
        self.hotkeyKeyCode = try c.decodeIfPresent(UInt32.self, forKey: .hotkeyKeyCode) ?? d.hotkeyKeyCode
        self.hotkeyModifiers = try c.decodeIfPresent(UInt32.self, forKey: .hotkeyModifiers) ?? d.hotkeyModifiers
        self.unlockedMilestoneBadges = try c.decodeIfPresent([String].self, forKey: .unlockedMilestoneBadges) ?? d.unlockedMilestoneBadges
        self.autonomousRoamingEnabled = try c.decodeIfPresent(Bool.self, forKey: .autonomousRoamingEnabled) ?? d.autonomousRoamingEnabled
        self.gaze16DirectionEnabled = try c.decodeIfPresent(Bool.self, forKey: .gaze16DirectionEnabled) ?? d.gaze16DirectionEnabled
        self.openCodeReasoningEffort = try c.decodeIfPresent(AIReasoningEffort.self, forKey: .openCodeReasoningEffort) ?? d.openCodeReasoningEffort
        self.gentleCheckInsEnabled = try c.decodeIfPresent(Bool.self, forKey: .gentleCheckInsEnabled) ?? d.gentleCheckInsEnabled
        self.companionChatterFrequency = try c.decodeIfPresent(CompanionChatterFrequency.self, forKey: .companionChatterFrequency) ?? d.companionChatterFrequency
        self.feishuSyncEnabled = try c.decodeIfPresent(Bool.self, forKey: .feishuSyncEnabled) ?? d.feishuSyncEnabled
    }
}

public enum FeishuItemKind: String, Codable, Equatable, Sendable {
    case calendarEvent
    case task
}

public struct FeishuExternalMeta: Codable, Equatable, Sendable {
    public var kind: FeishuItemKind
    public var externalId: String
    public var appLink: String?
    public var meetingURL: String?
    public var organizerName: String?
    public var endAt: Date?

    public init(
        kind: FeishuItemKind,
        externalId: String,
        appLink: String? = nil,
        meetingURL: String? = nil,
        organizerName: String? = nil,
        endAt: Date? = nil
    ) {
        self.kind = kind
        self.externalId = externalId
        self.appLink = appLink
        self.meetingURL = meetingURL
        self.organizerName = organizerName
        self.endAt = endAt
    }
}

public struct QuickCaptureDraftSession: Codable, Equatable, Sendable {
    public var sessionId: String
    public var draftInputText: String
    public var conversation: [AIChatMessage]
    public var stageRaw: String
    public var planSummary: String
    public var planPetAck: String
    public var clarificationQuestions: [AIClarificationQuestion]
    public var selectedOptions: [Int: String]
    public var drafts: [ParsedTaskDraft]
    public var excludedDraftIndices: [Int]
    public var updatedAt: Date
    public var remindedUnfinishedAt: Date?

    public init(
        sessionId: String = "deskpals-qc-\(UUID().uuidString.lowercased())",
        draftInputText: String = "",
        conversation: [AIChatMessage] = [],
        stageRaw: String = "idle",
        planSummary: String = "",
        planPetAck: String = "",
        clarificationQuestions: [AIClarificationQuestion] = [],
        selectedOptions: [Int: String] = [:],
        drafts: [ParsedTaskDraft] = [],
        excludedDraftIndices: [Int] = [],
        updatedAt: Date = Date(),
        remindedUnfinishedAt: Date? = nil
    ) {
        self.sessionId = sessionId
        self.draftInputText = draftInputText
        self.conversation = conversation
        self.stageRaw = stageRaw
        self.planSummary = planSummary
        self.planPetAck = planPetAck
        self.clarificationQuestions = clarificationQuestions
        self.selectedOptions = selectedOptions
        self.drafts = drafts
        self.excludedDraftIndices = excludedDraftIndices
        self.updatedAt = updatedAt
        self.remindedUnfinishedAt = remindedUnfinishedAt
    }

    public static func empty() -> QuickCaptureDraftSession {
        QuickCaptureDraftSession()
    }

    public var hasUnfinishedContent: Bool {
        !draftInputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !drafts.isEmpty
            || !clarificationQuestions.isEmpty
            || !conversation.isEmpty
    }

    public var shortPreviewSnippet: String {
        let raw: String
        let trimmedInput = draftInputText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedInput.isEmpty {
            raw = trimmedInput
        } else if let firstUser = conversation.first(where: { $0.role == "user" })?.content
            .trimmingCharacters(in: .whitespacesAndNewlines), !firstUser.isEmpty {
            raw = firstUser
        } else if let firstDraft = drafts.first?.title
            .trimmingCharacters(in: .whitespacesAndNewlines), !firstDraft.isEmpty {
            raw = firstDraft
        } else {
            return "几件事"
        }

        let firstLine = raw.components(separatedBy: .newlines).first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? raw
        if firstLine.count > 16 {
            return String(firstLine.prefix(16)) + "…"
        }
        return firstLine
    }
}

// MARK: - Pet Pack & State Machine Models

public enum PetAnimationState: String, Codable, CaseIterable, Sendable {
    case idle
    case hover
    case walk
    case walkLeft = "walk_left"
    case walkRight = "walk_right"
    case jump
    case coding
    case writing
    case browser
    case media
    case sitEdge = "sit_edge"
    case peekSide = "peek_side"
    case drag
    case happy
    case remind
    case sleep
    case poke

    public var isOneShotByDefault: Bool {
        switch self {
        case .happy, .poke, .jump: return true
        default: return false
        }
    }

    public var displayName: String {
        switch self {
        case .idle: return "待机"
        case .hover: return "打招呼"
        case .walk: return "散步"
        case .walkLeft: return "向左跑"
        case .walkRight: return "向右跑"
        case .jump: return "跳跃"
        case .coding: return "陪写代码"
        case .writing: return "陪写文档"
        case .browser: return "浏览网页"
        case .media: return "佛系摸鱼"
        case .sitEdge: return "趴窗口沿"
        case .peekSide: return "侧边探头"
        case .drag: return "被拎起"
        case .happy: return "开心庆祝"
        case .remind: return "提醒你"
        case .sleep: return "打盹休眠"
        case .poke: return "被戳反应"
        }
    }
}

public enum AppContextCategory: String, Codable, CaseIterable, Sendable {
    case coding
    case browser
    case writing
    case chat
    case media
    case meeting
    case idle

    public var displayName: String {
        switch self {
        case .coding: return "开发 / 终端"
        case .browser: return "浏览器"
        case .writing: return "文档 / 写作"
        case .chat: return "即时通讯"
        case .media: return "影音娱乐"
        case .meeting: return "会议 / 演示"
        case .idle: return "桌面闲置"
        }
    }
}

public enum SpatialAnchorMode: String, Codable, CaseIterable, Sendable {
    case desktopPinned
    case windowTopEdge
    case screenSideLeft
    case screenSideRight
    case dockTopEdge
}

public struct PetFrameSize: Codable, Equatable, Sendable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

public struct PetPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct PetAnchorConfig: Codable, Equatable, Sendable {
    public var bottomOffset: Double
    public var headBadgeOffset: PetPoint
    public var bubbleOriginOffset: PetPoint

    public init(
        bottomOffset: Double = 4,
        headBadgeOffset: PetPoint = PetPoint(x: 0, y: -6),
        bubbleOriginOffset: PetPoint = PetPoint(x: 0, y: -10)
    ) {
        self.bottomOffset = bottomOffset
        self.headBadgeOffset = headBadgeOffset
        self.bubbleOriginOffset = bubbleOriginOffset
    }
}

public struct PetSpriteStateSpec: Codable, Equatable, Sendable {
    public var sheet: String
    public var frames: Int
    public var fps: Double
    public var loop: Bool

    public init(sheet: String, frames: Int, fps: Double, loop: Bool) {
        self.sheet = sheet
        self.frames = frames
        self.fps = fps
        self.loop = loop
    }
}

public struct PetPackManifest: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var id: String
    public var name: String
    public var author: String
    public var version: String
    public var description: String
    public var renderMode: String?
    public var frameSize: PetFrameSize
    public var defaultScale: Double
    public var anchor: PetAnchorConfig
    public var states: [String: PetSpriteStateSpec]

    public var prefersSmoothRendering: Bool {
        renderMode != "pixelated"
    }
}

public enum PetPackageFormat: Equatable, Sendable {
    case deskPalsMultiSheet
    case petdexAtlas(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int, supports16DirLook: Bool)

    public var isPetdexAtlas: Bool {
        if case .petdexAtlas = self { return true }
        return false
    }

    public var supports16DirLook: Bool {
        if case .petdexAtlas(_, _, _, _, let supports) = self { return supports }
        return false
    }
}

public struct PetdexPetJSON: Codable, Equatable, Sendable {
    public var id: String
    public var displayName: String
    public var description: String?
    public var spriteVersionNumber: Int?
    public var spritesheetPath: String?

    public init(
        id: String,
        displayName: String,
        description: String? = nil,
        spriteVersionNumber: Int? = 1,
        spritesheetPath: String? = "spritesheet.webp"
    ) {
        self.id = id
        self.displayName = displayName
        self.description = description
        self.spriteVersionNumber = spriteVersionNumber
        self.spritesheetPath = spritesheetPath
    }
}

public struct PetdexCatalogEntry: Codable, Identifiable, Equatable, Sendable {
    public var id: String { slug }
    public var slug: String
    public var displayName: String
    public var kind: String?
    public var submittedBy: String?
    public var spritesheetUrl: String
    public var petJsonUrl: String?
    public var zipUrl: String?
    public var spriteVersionNumber: Int?

    public init(
        slug: String,
        displayName: String,
        kind: String? = nil,
        submittedBy: String? = nil,
        spritesheetUrl: String,
        petJsonUrl: String? = nil,
        zipUrl: String? = nil,
        spriteVersionNumber: Int? = 1
    ) {
        self.slug = slug
        self.displayName = displayName
        self.kind = kind
        self.submittedBy = submittedBy
        self.spritesheetUrl = spritesheetUrl
        self.petJsonUrl = petJsonUrl
        self.zipUrl = zipUrl
        self.spriteVersionNumber = spriteVersionNumber
    }
}

public struct PetdexCatalogResponse: Codable, Sendable {
    public var generatedAt: String?
    public var total: Int
    public var pets: [PetdexCatalogEntry]
}

public struct LoadedPetPack: Identifiable, Equatable, Sendable {
    public var id: String { manifest.id }
    public var manifest: PetPackManifest
    public var rootURL: URL
    public var previewURL: URL
    public var isBuiltIn: Bool
    public var format: PetPackageFormat
    public var sourceLabel: String
    public var atlasURL: URL?

    public init(
        manifest: PetPackManifest,
        rootURL: URL,
        previewURL: URL,
        isBuiltIn: Bool,
        format: PetPackageFormat = .deskPalsMultiSheet,
        sourceLabel: String = "内置",
        atlasURL: URL? = nil
    ) {
        self.manifest = manifest
        self.rootURL = rootURL
        self.previewURL = previewURL
        self.isBuiltIn = isBuiltIn
        self.format = format
        self.sourceLabel = sourceLabel
        self.atlasURL = atlasURL
    }
}
