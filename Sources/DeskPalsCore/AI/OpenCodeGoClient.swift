import Foundation

// MARK: - AI Response DTOs

public struct AITaskParsePayload: Codable, Sendable {
    public struct Item: Codable, Sendable {
        public var title: String
        public var bucket: String?
        public var dueAt: String?
        public var scheduledStart: String?
        public var frequency: String?
        public var weekdays: [Int]?
        public var targetCountPerWeek: Int?
        public var priority: String?
        public var estimatedMinutes: Int?
        public var isHardDeadline: Bool?
        public var tags: [String]?
        public var note: String?
    }
    public var action: String?
    public var tasks: [Item]
    public var petAck: String?
}

public struct AIChatMessage: Codable, Equatable, Sendable {
    public var role: String
    public var content: String

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}

public struct AIClarificationQuestion: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var question: String
    public var options: [String]

    enum CodingKeys: String, CodingKey {
        case id
        case question
        case options
    }

    public init(id: String? = nil, question: String, options: [String] = []) {
        self.id = id ?? question
        self.question = question
        self.options = options
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let q = try c.decode(String.self, forKey: .question)
        self.question = q
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? q
        self.options = try c.decodeIfPresent([String].self, forKey: .options) ?? []
    }
}

public enum AITaskPlanStatus: String, Codable, Equatable, Sendable {
    case ready
    case needsClarification = "needs_clarification"
}

public struct AITaskPlanPayload: Codable, Sendable {
    public var status: String?
    public var summary: String?
    public var tasks: [AITaskParsePayload.Item]?
    public var clarificationQuestions: [AIClarificationQuestion]?
    public var petAck: String?
}

public struct AITaskPlanResult: Equatable, Sendable {
    public var status: AITaskPlanStatus
    public var summary: String
    public var drafts: [ParsedTaskDraft]
    public var clarificationQuestions: [AIClarificationQuestion]
    public var petAck: String
    public var rawAssistantJSON: String
    public var usedLocalFallback: Bool
    public var fallbackReason: String?

    public init(
        status: AITaskPlanStatus,
        summary: String,
        drafts: [ParsedTaskDraft],
        clarificationQuestions: [AIClarificationQuestion] = [],
        petAck: String,
        rawAssistantJSON: String = "",
        usedLocalFallback: Bool = false,
        fallbackReason: String? = nil
    ) {
        self.status = status
        self.summary = summary
        self.drafts = drafts
        self.clarificationQuestions = clarificationQuestions
        self.petAck = petAck
        self.rawAssistantJSON = rawAssistantJSON
        self.usedLocalFallback = usedLocalFallback
        self.fallbackReason = fallbackReason
    }
}

public struct AICoPilotProposalPayload: Codable, Sendable {
    public var proposalType: String
    public var targetTaskId: String?
    public var reason: String
    public var suggestedSubtasks: [String]?
    public var suggestedMoveToDate: String?
    public var petMood: String?
}

public struct AIReminderCopyResult: Codable, Sendable {
    public var message: String
    public var petMood: String?
    public var suggestedAction: String?
}

public struct AIWeeklyReviewResult: Codable, Sendable {
    public struct MemoryCandidate: Codable, Sendable {
        public var category: String?
        public var content: String
        public var confidence: Double?
    }
    public var summary: String
    public var highlights: [String]
    public var bottleneck: String
    public var nextWeekAdvice: String
    public var memoryCandidates: [MemoryCandidate]
}

public enum OpenCodeError: Error, LocalizedError {
    case missingAPIKey
    case invalidEndpoint
    case httpStatus(Int, String)
    case emptyResponse
    case decodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "未配置 OpenCode Go API Key（已自动使用本地解析兜底）。"
        case .invalidEndpoint:
            return "OpenCode Go 接口地址无效。"
        case .httpStatus(let code, let body):
            return "OpenCode Go 返回 HTTP \(code)：\(body.prefix(160))"
        case .emptyResponse:
            return "OpenCode Go 返回空响应。"
        case .decodingFailed(let msg):
            return "AI JSON 解析失败：\(msg)"
        }
    }
}

/// OpenCode Go AI Client supporting OpenAI-compatible & Anthropic-compatible endpoints,
/// with mandatory session header routing, fast timeout, and graceful local fallback.
public final class OpenCodeGoClient: @unchecked Sendable {
    public static let clientUserAgent = "DeskPals/1.0"
    public let speechCache = PetSpeechCache()

    private let session: URLSession
    private let defaultSessionId: String

    public init(timeoutSeconds: TimeInterval = 25, sessionId: String? = nil) {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = timeoutSeconds
        config.timeoutIntervalForResource = timeoutSeconds + 10
        self.session = URLSession(configuration: config)
        self.defaultSessionId = sessionId ?? "deskpals-\(UUID().uuidString.lowercased())"
    }

    public func testConnection(settings: AppSettings, apiKey: String) async throws -> String {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw OpenCodeError.missingAPIKey }
        let reply = try await complete(
            settings: settings,
            apiKey: key,
            model: settings.openCodeFastModel,
            systemPrompt: "你是桌面宠物测试助手，只需简短回复一句中文问候（15字以内）。",
            userPrompt: "请回复：连接成功！"
        )
        return reply
    }

    public func parseTaskWithAI(
        input: String,
        settings: AppSettings,
        apiKey: String?,
        persona: PersonaConfig,
        now: Date = Date()
    ) async -> TaskParseResult {
        let fallback = LocalFallbackParser.parse(input, now: now)
        guard let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            return fallback
        }

        let contract = """
        把用户的自然语言任务录入解析为严格 JSON 对象，格式：
        {"action":"create_tasks","tasks":[{"title":"...","bucket":"inbox|today|scheduled","dueAt":"ISO8601或null","scheduledStart":"ISO8601或null","frequency":"daily|weekly|null","weekdays":[1..7],"targetCountPerWeek":1,"priority":"low|medium|high","estimatedMinutes":25,"isHardDeadline":false,"tags":["工作"],"note":"可选备注"}],"petAck":"一句可爱短确认"}
        仅输出 JSON，不要包含 Markdown 代码块或额外解释。当前基准时间：\(Self.formatLocalISOTime(now))。
        """
        let sys = PromptBuilder.buildSystemPrompt(
            persona: persona,
            memories: [],
            includeMemories: false,
            jsonContractInstruction: contract
        )

        do {
            let raw = try await complete(
                settings: settings,
                apiKey: key,
                model: settings.openCodeFastModel,
                systemPrompt: sys,
                userPrompt: "用户输入：\(input)"
            )
            let payload = try Self.decodeJSON(AITaskParsePayload.self, from: raw)
            let drafts = Self.mapTaskItems(payload.tasks)
            if drafts.isEmpty { return fallback }
            return TaskParseResult(
                action: payload.action ?? "create_tasks",
                drafts: drafts,
                petAck: payload.petAck ?? fallback.petAck
            )
        } catch {
            return fallback
        }
    }

    public func planTasksWithAI(
        conversation: [AIChatMessage],
        existingTasks: [TaskItem],
        memories: [HabitMemoryItem],
        appContext: AppContextCategory,
        persona: PersonaConfig,
        settings: AppSettings,
        apiKey: String?,
        sessionId: String,
        now: Date = Date()
    ) async -> AITaskPlanResult {
        let combinedUserInput = conversation
            .filter { $0.role == "user" }
            .map(\.content)
            .joined(separator: "\n")
        let fallback = LocalFallbackParser.parse(combinedUserInput, now: now)

        guard let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            return AITaskPlanResult(
                status: .ready,
                summary: "离线本地已拆解为 \(fallback.drafts.count) 项任务",
                drafts: fallback.drafts,
                clarificationQuestions: [],
                petAck: fallback.petAck,
                usedLocalFallback: true,
                fallbackReason: nil
            )
        }

        let contextSummary = PromptBuilder.formatContextSummary(now: now, tasks: existingTasks, appContext: appContext)
        let contract = """
        你的任务是把用户的一段话（可能包含多件事、混合目标、模糊时间）拆解为清晰的任务安排。
        严格只输出一个 JSON 对象，不要 Markdown 代码块，不要任何多余文本。JSON 格式如下：
        {
          "status": "ready" 或 "needs_clarification",
          "summary": "一句简短总结，例如：识别出 3 件事项，需要确认两处时间安排",
          "tasks": [
            {
              "title": "清晰简短的任务标题",
              "bucket": "inbox" | "today" | "scheduled",
              "dueAt": "带本地时区的ISO8601字符串如2026-11-30T18:00:00+08:00或null",
              "scheduledStart": "带本地时区的ISO8601字符串或null",
              "frequency": "daily" | "weekly" | null,
              "weekdays": [1..7],
              "targetCountPerWeek": 1,
              "priority": "low" | "medium" | "high",
              "estimatedMinutes": 25,
              "isHardDeadline": false,
              "tags": ["工作"],
              "note": "可选补充说明或null"
            }
          ],
          "clarificationQuestions": [
            {
              "id": "q1",
              "question": "针对模糊点的一句温和追问（不超过30字）",
              "options": ["具体选项1", "具体选项2", "先放随手记不定时"]
            }
          ],
          "petAck": "符合人设的一句简短回应（45字以内）"
        }

        判定规则：
        1. 一段话里若包含多个独立事项，务必全部拆分成多条放进 "tasks" 数组；即便需要追问，也先把已识别的任务作为草稿放进 "tasks"。
        2. 只有当确实存在关键排期歧义时才设 "status": "needs_clarification" 并给出 1~3 个精准问题（每个问题给 2~4 个可直接点击的 options）：
           - 用户写了“找时间/这周看看/帮我排/顺便搞定”但没说哪天或上午/下午/晚上；
           - 同一天新增后明显过载或与已有未完成任务时段冲突，需要询问优先顺序或挪到哪天；
           - 明确需要具体钟点的约会/会议/截止时间但缺少时间点。
        3. 如果时间与优先级已经足够明确（例如“明天上午写周报，晚上8点健身，顺便买咖啡”），或用户在补充对话里已经回答了你的追问（哪怕选择“先放随手记/你帮我定”），直接设为 "status": "ready"，"clarificationQuestions": []，并把所有任务的时间、bucket、优先级落实好。
        4. 当前本地基准时间：\(Self.formatLocalISOTime(now))。输出的 ISO8601 时间必须使用相同本地时区偏移。
        5. weekdays 遵循 1=周日, 2=周一 ... 7=周六。

        \(contextSummary)
        """

        let sys = PromptBuilder.buildSystemPrompt(
            persona: persona,
            memories: memories,
            includeMemories: true,
            jsonContractInstruction: contract
        )

        let msgs = conversation.isEmpty ? [AIChatMessage(role: "user", content: combinedUserInput)] : conversation

        do {
            let raw = try await completeMessages(
                settings: settings,
                apiKey: key,
                model: settings.openCodeFastModel,
                systemPrompt: sys,
                messages: msgs,
                sessionId: sessionId
            )
            let payload = try Self.decodeJSON(AITaskPlanPayload.self, from: raw)
            let drafts = Self.mapTaskItems(payload.tasks ?? [])
            let questions = (payload.clarificationQuestions ?? []).filter {
                !$0.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }

            let resolvedStatus: AITaskPlanStatus
            if payload.status == AITaskPlanStatus.needsClarification.rawValue && !questions.isEmpty {
                resolvedStatus = .needsClarification
            } else {
                resolvedStatus = .ready
            }

            if resolvedStatus == .ready && drafts.isEmpty {
                return AITaskPlanResult(
                    status: .ready,
                    summary: "已识别 \(fallback.drafts.count) 项任务",
                    drafts: fallback.drafts,
                    clarificationQuestions: [],
                    petAck: payload.petAck ?? fallback.petAck,
                    rawAssistantJSON: raw,
                    usedLocalFallback: true,
                    fallbackReason: "AI 未返回有效任务列表，已自动使用本地解析。"
                )
            }

            let defaultSummary = resolvedStatus == .needsClarification
                ? "有 \(questions.count) 个细节想和你确认一下～"
                : "已为你拆解并排好 \(drafts.count) 项任务"

            return AITaskPlanResult(
                status: resolvedStatus,
                summary: (payload.summary?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? payload.summary!
                    : defaultSummary,
                drafts: drafts,
                clarificationQuestions: resolvedStatus == .needsClarification ? questions : [],
                petAck: (payload.petAck?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? payload.petAck!
                    : (resolvedStatus == .needsClarification ? "先帮你捋清楚这几件事再排时间～" : "排好啦，确认没问题就存入清单！"),
                rawAssistantJSON: raw,
                usedLocalFallback: false,
                fallbackReason: nil
            )
        } catch {
            return AITaskPlanResult(
                status: .ready,
                summary: "AI 暂未连上，已由本地智能拆出 \(fallback.drafts.count) 项草稿",
                drafts: fallback.drafts,
                clarificationQuestions: [],
                petAck: fallback.petAck,
                usedLocalFallback: true,
                fallbackReason: error.localizedDescription
            )
        }
    }

    public func askCoPilot(
        question: String,
        tasks: [TaskItem],
        memories: [HabitMemoryItem],
        appContext: AppContextCategory,
        persona: PersonaConfig,
        settings: AppSettings,
        apiKey: String?,
        now: Date = Date()
    ) async -> String {
        guard let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            let openCount = tasks.filter { $0.status == .todo || $0.status == .inProgress }.count
            return "（离线模式）当前还有 \(openCount) 件未完成任务。配置 OpenCode Go API Key 后我可以帮你智能排期和复盘哦！"
        }

        let sys = PromptBuilder.buildSystemPrompt(
            persona: persona,
            memories: memories,
            includeMemories: true,
            jsonContractInstruction: "直接用简洁清晰的中文回复用户问题（120字以内），给出可落地的建议。"
        )
        let ctx = PromptBuilder.formatContextSummary(now: now, tasks: tasks, appContext: appContext)
        do {
            return try await complete(
                settings: settings,
                apiKey: key,
                model: settings.openCodeReviewModel,
                systemPrompt: sys,
                userPrompt: "\(ctx)\n\n用户提问：\(question)"
            )
        } catch {
            return "暂时没连上 OpenCode Go（\(error.localizedDescription)），但我帮你守着本地任务呢。"
        }
    }

    public func generateStalledProposal(
        for task: TaskItem,
        tasks: [TaskItem],
        memories: [HabitMemoryItem],
        persona: PersonaConfig,
        settings: AppSettings,
        apiKey: String?,
        now: Date = Date()
    ) async -> CoPilotProposal {
        let localProposal = CoPilotProposal(
            proposalType: .splitStalledTask,
            targetTaskId: task.id,
            reason: "「\(task.title)」已经顺延 \(task.deferCount) 次啦，拆成 10 分钟热身步会更容易开干。",
            suggestedSubtasks: [
                "打开相关页面并列出 3 个关键词（5分钟）",
                "完成「\(task.title)」的最小草稿或第一步（10分钟）"
            ],
            petMood: "encourage"
        )

        guard let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            return localProposal
        }

        let contract = """
        输出严格 JSON 对象帮用户拆解卡壳任务：
        {"proposalType":"split_stalled_task","targetTaskId":"\(task.id.uuidString)","reason":"简短温和原因","suggestedSubtasks":["第一步(5分钟)","第二步(10分钟)"],"petMood":"encourage"}
        仅输出 JSON。
        """
        let sys = PromptBuilder.buildSystemPrompt(
            persona: persona,
            memories: memories,
            includeMemories: true,
            jsonContractInstruction: contract
        )
        let ctx = PromptBuilder.formatContextSummary(now: now, tasks: tasks, appContext: .idle)

        do {
            let raw = try await complete(
                settings: settings,
                apiKey: key,
                model: settings.openCodeReviewModel,
                systemPrompt: sys,
                userPrompt: "\(ctx)\n\n请针对延期了 \(task.deferCount) 次的任务「\(task.title)」(id: \(task.id.uuidString)) 提出拆解建议。"
            )
            let dto = try Self.decodeJSON(AICoPilotProposalPayload.self, from: raw)
            return CoPilotProposal(
                proposalType: ProposalType(rawValue: dto.proposalType) ?? .splitStalledTask,
                targetTaskId: dto.targetTaskId.flatMap { UUID(uuidString: $0) } ?? task.id,
                reason: dto.reason,
                suggestedSubtasks: dto.suggestedSubtasks ?? localProposal.suggestedSubtasks,
                suggestedMoveToDate: dto.suggestedMoveToDate.flatMap { Self.parseFlexibleDate($0) },
                petMood: dto.petMood ?? "encourage"
            )
        } catch {
            return localProposal
        }
    }

    public func generateReminderCopy(
        for task: TaskItem,
        minutesLeft: Int?,
        appContext: AppContextCategory,
        persona: PersonaConfig,
        settings: AppSettings,
        apiKey: String?
    ) async -> String {
        let fallback = LocalFallbackParser.offlineReminderCopy(
            for: task.title,
            minutesLeft: minutesLeft,
            persona: persona.presetType
        )
        guard let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            return fallback
        }

        let contract = """
        生成一句气泡提醒文案，严格输出 JSON：
        {"message":"不超过40字的自然提醒","petMood":"remind_gentle","suggestedAction":"start_now"}
        仅输出 JSON。
        """
        let sys = PromptBuilder.buildSystemPrompt(
            persona: persona,
            memories: [],
            includeMemories: false,
            jsonContractInstruction: contract
        )
        let prompt = "任务：\(task.title)，剩余分钟：\(minutesLeft.map(String.init) ?? "未定")，用户当前场景：\(appContext.displayName)。"
        do {
            let raw = try await complete(
                settings: settings,
                apiKey: key,
                model: settings.openCodeFastModel,
                systemPrompt: sys,
                userPrompt: prompt
            )
            let res = try Self.decodeJSON(AIReminderCopyResult.self, from: raw)
            return res.message.isEmpty ? fallback : res.message
        } catch {
            return fallback
        }
    }

    /// First-person companion line for 噜噜. Fast timeout; falls back to `PetSpeechLibrary`.
    public func generateCompanionLine(
        moment: PetSpeechLibrary.Moment,
        persona: PersonaConfig,
        settings: AppSettings,
        apiKey: String?,
        openTodayCount: Int = 0,
        doneTodayCount: Int = 0,
        nextTaskTitle: String? = nil,
        completedTitle: String? = nil,
        recentLines: [String] = [],
        now: Date = Date()
    ) async -> String {
        let hour = Calendar.current.component(.hour, from: now)
        let ctx = PetSpeechLibrary.SpeechContext(
            openTodayCount: openTodayCount,
            doneTodayCount: doneTodayCount,
            nextTaskTitle: nextTaskTitle,
            completedTitle: completedTitle,
            hour: hour
        )
        let fallback = PetSpeechLibrary.line(
            for: moment,
            persona: persona.presetType,
            context: ctx,
            recentLines: recentLines
        )
        guard let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            return fallback
        }

        let cacheKey = PetSpeechCache.cacheKey(
            moment: moment,
            personaId: persona.id,
            openToday: openTodayCount,
            nextTitle: nextTaskTitle
        )
        if let cached = speechCache.cachedLine(for: cacheKey, now: now) {
            return cached
        }
        if speechCache.shouldThrottle(now: now) {
            return fallback
        }
        speechCache.markAttempt(now: now)

        let momentHint: String
        switch moment {
        case .pokeInteract: momentHint = "用户轻轻点了你一下，请用第一人称回应互动"
        case .popoverGreeting: momentHint = "用户打开了今日卡片，请用第一人称说一句温暖问候（像在跟他说话，不是仪表盘）"
        case .morning: momentHint = "早上见面问候"
        case .afternoon: momentHint = "下午轻声关心"
        case .evening: momentHint = "晚间收尾问候"
        case .idleCheckIn: momentHint = "用户空闲片刻，轻声打个招呼，不要催促"
        case .taskComplete: momentHint = "用户刚完成一件事，真诚鼓励"
        case .pinned: momentHint = "用户把你钉在桌面某处"
        case .undatedNudge: momentHint = "轻声提起一件还没定时间的小事"
        case .inboxNudge: momentHint = "轻声提起随手记里的一件小事"
        }

        let avoid = recentLines.suffix(8).joined(separator: " / ")
        let contract = """
        你是桌面宠物噜噜。用第一人称说一句中文气泡台词。
        严格输出 JSON：{"message":"不超过40个汉字的温暖口语","petMood":"warm"}
        要求：不指责、不催促、不像说明书；避免「待办/同步/顺延」等工具腔；不要重复近期台词。
        仅输出 JSON。
        """
        let sys = PromptBuilder.buildSystemPrompt(
            persona: persona,
            memories: [],
            includeMemories: false,
            jsonContractInstruction: contract
        )
        let prompt = """
        场景：\(momentHint)
        当前时间小时：\(hour)
        今日未完成：\(openTodayCount)，今日已完成：\(doneTodayCount)
        下一件：\(nextTaskTitle ?? "无")
        刚完成：\(completedTitle ?? "无")
        近期台词（勿重复）：\(avoid.isEmpty ? "无" : avoid)
        """

        do {
            let line: String = try await withThrowingTaskGroup(of: String.self) { group in
                group.addTask {
                    let raw = try await self.complete(
                        settings: settings,
                        apiKey: key,
                        model: settings.openCodeFastModel,
                        systemPrompt: sys,
                        userPrompt: prompt
                    )
                    let res = try Self.decodeJSON(AIReminderCopyResult.self, from: raw)
                    let trimmed = res.message.trimmingCharacters(in: .whitespacesAndNewlines)
                    return trimmed.isEmpty ? fallback : String(trimmed.prefix(40))
                }
                group.addTask {
                    try await Task.sleep(nanoseconds: 2_800_000_000)
                    throw OpenCodeError.emptyResponse
                }
                let first = try await group.next()!
                group.cancelAll()
                return first
            }
            if line != fallback {
                speechCache.store(line, for: cacheKey, now: now)
            }
            return line
        } catch {
            return fallback
        }
    }

    public func generateWeeklyReview(
        tasks: [TaskItem],
        logs: [TaskCompletionLog],
        memories: [HabitMemoryItem],
        persona: PersonaConfig,
        settings: AppSettings,
        apiKey: String?,
        now: Date = Date()
    ) async -> AIWeeklyReviewResult {
        let openTasks = tasks.filter { $0.status == .todo || $0.status == .inProgress }
        let stalled = openTasks.filter { $0.deferCount >= 2 }
        let localReview = AIWeeklyReviewResult(
            summary: "近 7 天共完成 \(logs.count) 件任务，当前还有 \(openTasks.count) 件待推进。",
            highlights: logs.prefix(3).map { "完成：\($0.taskTitle)" },
            bottleneck: stalled.first.map { "「\($0.title)」顺延次数较多（\($0.deferCount)次），建议拆成小步启动。" } ?? "本周整体节奏稳健，未发现明显阻塞任务。",
            nextWeekAdvice: "每天先放 1-2 件最重要的小步任务，其余放进随手记避免过载。",
            memoryCandidates: []
        )

        guard let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            return localReview
        }

        let contract = """
        总结本周完成情况与下周建议，严格输出 JSON：
        {"summary":"...","highlights":["..."],"bottleneck":"...","nextWeekAdvice":"...","memoryCandidates":[{"category":"peakHours|procrastination|preference","content":"简短习惯规律","confidence":0.8}]}
        仅输出 JSON。
        """
        let sys = PromptBuilder.buildSystemPrompt(
            persona: persona,
            memories: memories,
            includeMemories: true,
            jsonContractInstruction: contract
        )
        let logText = logs.prefix(25).map { "- \($0.taskTitle)" }.joined(separator: "\n")
        let ctx = PromptBuilder.formatContextSummary(now: now, tasks: tasks, appContext: .idle)

        do {
            let raw = try await complete(
                settings: settings,
                apiKey: key,
                model: settings.openCodeReviewModel,
                systemPrompt: sys,
                userPrompt: "\(ctx)\n\n近7天完成清单(\(logs.count))：\n\(logText)"
            )
            return try Self.decodeJSON(AIWeeklyReviewResult.self, from: raw)
        } catch {
            return localReview
        }
    }

    // MARK: - Transport & JSON Helpers

    public static func mapTaskItems(_ items: [AITaskParsePayload.Item]) -> [ParsedTaskDraft] {
        items.compactMap { item -> ParsedTaskDraft? in
            let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            let due = parseFlexibleDate(item.dueAt)
            let start = parseFlexibleDate(item.scheduledStart)
            let freq = item.frequency.flatMap { RecurrenceFrequency(rawValue: $0) }
            let rule = freq.map {
                RecurrenceRule(
                    frequency: $0,
                    weekdays: item.weekdays ?? [],
                    targetCountPerWeek: item.targetCountPerWeek ?? 1
                )
            }
            let bucket = item.bucket.flatMap { TaskBucket(rawValue: $0) }
                ?? ((start ?? due) != nil ? .scheduled : .inbox)
            let note = item.note?.trimmingCharacters(in: .whitespacesAndNewlines)
            return ParsedTaskDraft(
                title: title,
                bucket: bucket,
                dueAt: due,
                scheduledStart: start,
                recurrence: rule,
                priority: item.priority.flatMap { TaskPriority(rawValue: $0) } ?? .medium,
                estimatedMinutes: max(5, item.estimatedMinutes ?? 25),
                isHardDeadline: item.isHardDeadline ?? false,
                tags: item.tags ?? [],
                note: (note?.isEmpty == false) ? note : nil
            )
        }
    }

    public static func formatLocalISOTime(_ date: Date) -> String {
        let iso = ISO8601DateFormatter()
        iso.timeZone = .current
        iso.formatOptions = [.withInternetDateTime]

        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.timeZone = .current
        df.dateFormat = "EEEE"
        return "\(iso.string(from: date)) (\(df.string(from: date)))"
    }

    public static func parseFlexibleDate(_ raw: String?) -> Date? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }

        let fracISO = ISO8601DateFormatter()
        fracISO.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fracISO.date(from: trimmed) {
            return d
        }

        let plainISO = ISO8601DateFormatter()
        plainISO.formatOptions = [.withInternetDateTime]
        if let d = plainISO.date(from: trimmed) {
            return d
        }

        let localFormats = [
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd HH:mm",
            "yyyy-MM-dd"
        ]
        for format in localFormats {
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.timeZone = .current
            df.dateFormat = format
            if let d = df.date(from: trimmed) {
                return d
            }
        }
        return nil
    }

    public static func decodeJSON<T: Decodable>(_ type: T.Type, from rawText: String) throws -> T {
        let cleaned = extractJSONText(from: rawText)
        guard let data = cleaned.data(using: .utf8) else {
            throw OpenCodeError.decodingFailed("UTF-8 编码失败")
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw OpenCodeError.decodingFailed(error.localizedDescription)
        }
    }

    private static func extractJSONText(from raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```") {
            if let firstNewline = s.firstIndex(of: "\n") {
                s = String(s[s.index(after: firstNewline)...])
            }
            if let lastFence = s.range(of: "```", options: .backwards) {
                s = String(s[..<lastFence.lowerBound])
            }
        }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if let firstBrace = s.firstIndex(of: "{"), let lastBrace = s.lastIndex(of: "}") {
            return String(s[firstBrace...lastBrace])
        }
        return s
    }

    public static func buildURLRequest(
        settings: AppSettings,
        apiKey: String,
        model: String,
        systemPrompt: String,
        messages: [AIChatMessage],
        sessionId: String,
        includeReasoningEffort: Bool = true
    ) throws -> URLRequest {
        let base = settings.openCodeBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !base.isEmpty else { throw OpenCodeError.invalidEndpoint }

        switch settings.openCodeAPIStyle {
        case .openAICompatible:
            let urlString = base.hasSuffix("/chat/completions") ? base : "\(base)/chat/completions"
            guard let url = URL(string: urlString) else { throw OpenCodeError.invalidEndpoint }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            req.setValue(clientUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue(sessionId, forHTTPHeaderField: "x-opencode-session")

            var apiMessages: [[String: String]] = [["role": "system", "content": systemPrompt]]
            for msg in messages {
                apiMessages.append(["role": msg.role, "content": msg.content])
            }
            var body: [String: Any] = [
                "model": model,
                "temperature": 0.35,
                "messages": apiMessages
            ]
            if includeReasoningEffort {
                body["reasoning_effort"] = settings.openCodeReasoningEffort.rawValue
            }
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            return req

        case .anthropicCompatible:
            let urlString = base.hasSuffix("/messages") ? base : "\(base)/messages"
            guard let url = URL(string: urlString) else { throw OpenCodeError.invalidEndpoint }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            req.setValue(clientUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue(sessionId, forHTTPHeaderField: "x-opencode-session")

            let apiMessages = messages.map { ["role": $0.role, "content": $0.content] }
            let body: [String: Any] = [
                "model": model,
                "max_tokens": 1600,
                "system": systemPrompt,
                "messages": apiMessages
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            return req
        }
    }

    private func complete(
        settings: AppSettings,
        apiKey: String,
        model: String,
        systemPrompt: String,
        userPrompt: String
    ) async throws -> String {
        try await completeMessages(
            settings: settings,
            apiKey: apiKey,
            model: model,
            systemPrompt: systemPrompt,
            messages: [AIChatMessage(role: "user", content: userPrompt)],
            sessionId: defaultSessionId
        )
    }

    private func completeMessages(
        settings: AppSettings,
        apiKey: String,
        model: String,
        systemPrompt: String,
        messages: [AIChatMessage],
        sessionId: String
    ) async throws -> String {
        let req = try Self.buildURLRequest(
            settings: settings,
            apiKey: apiKey,
            model: model,
            systemPrompt: systemPrompt,
            messages: messages,
            sessionId: sessionId,
            includeReasoningEffort: true
        )

        var (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let text = String(data: data, encoding: .utf8) ?? ""
            let lower = text.lowercased()
            if settings.openCodeAPIStyle == .openAICompatible,
               http.statusCode == 400,
               (lower.contains("reasoning_effort") || lower.contains("effort") || lower.contains("unknown parameter")) {
                let retryReq = try Self.buildURLRequest(
                    settings: settings,
                    apiKey: apiKey,
                    model: model,
                    systemPrompt: systemPrompt,
                    messages: messages,
                    sessionId: sessionId,
                    includeReasoningEffort: false
                )
                (data, resp) = try await session.data(for: retryReq)
                if let retryHttp = resp as? HTTPURLResponse, !(200...299).contains(retryHttp.statusCode) {
                    let retryText = String(data: data, encoding: .utf8) ?? ""
                    throw OpenCodeError.httpStatus(retryHttp.statusCode, retryText)
                }
            } else {
                throw OpenCodeError.httpStatus(http.statusCode, text)
            }
        }

        switch settings.openCodeAPIStyle {
        case .openAICompatible:
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let first = choices.first,
                  let msg = first["message"] as? [String: Any] else {
                throw OpenCodeError.emptyResponse
            }
            if let content = (msg["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !content.isEmpty {
                return content
            }
            if let reasoning = (msg["reasoning_content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               reasoning.contains("{"), reasoning.contains("}") {
                return reasoning
            }
            throw OpenCodeError.emptyResponse

        case .anthropicCompatible:
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let contentArr = json["content"] as? [[String: Any]],
                  let text = contentArr.first(where: { ($0["type"] as? String) == "text" })?["text"] as? String,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw OpenCodeError.emptyResponse
            }
            return text
        }
    }
}
