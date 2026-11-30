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
    }
    public var action: String?
    public var tasks: [Item]
    public var petAck: String?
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
/// with fast timeout and graceful local fallback.
public final class OpenCodeGoClient: @unchecked Sendable {
    private let session: URLSession
    private let iso = ISO8601DateFormatter()

    public init(timeoutSeconds: TimeInterval = 12) {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = timeoutSeconds
        config.timeoutIntervalForResource = timeoutSeconds + 5
        self.session = URLSession(configuration: config)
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
        {"action":"create_tasks","tasks":[{"title":"...","bucket":"inbox|today|scheduled","dueAt":"ISO8601或null","scheduledStart":"ISO8601或null","frequency":"daily|weekly|null","weekdays":[1..7],"targetCountPerWeek":1,"priority":"low|medium|high","estimatedMinutes":25,"isHardDeadline":false,"tags":["工作"]}],"petAck":"一句可爱短确认"}
        仅输出 JSON，不要包含 Markdown 代码块或额外解释。当前基准时间：\(iso.string(from: now))。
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
            let drafts = payload.tasks.map { item -> ParsedTaskDraft in
                let due = item.dueAt.flatMap { iso.date(from: $0) }
                let start = item.scheduledStart.flatMap { iso.date(from: $0) }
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
                return ParsedTaskDraft(
                    title: item.title,
                    bucket: bucket,
                    dueAt: due,
                    scheduledStart: start,
                    recurrence: rule,
                    priority: item.priority.flatMap { TaskPriority(rawValue: $0) } ?? .medium,
                    estimatedMinutes: item.estimatedMinutes ?? 25,
                    isHardDeadline: item.isHardDeadline ?? false,
                    tags: item.tags ?? []
                )
            }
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
                suggestedMoveToDate: dto.suggestedMoveToDate.flatMap { iso.date(from: $0) },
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

    private func complete(
        settings: AppSettings,
        apiKey: String,
        model: String,
        systemPrompt: String,
        userPrompt: String
    ) async throws -> String {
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

            let body: [String: Any] = [
                "model": model,
                "temperature": 0.4,
                "messages": [
                    ["role": "system", "content": systemPrompt],
                    ["role": "user", "content": userPrompt]
                ]
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)

            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                let text = String(data: data, encoding: .utf8) ?? ""
                throw OpenCodeError.httpStatus(http.statusCode, text)
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let first = choices.first,
                  let msg = first["message"] as? [String: Any],
                  let content = msg["content"] as? String else {
                throw OpenCodeError.emptyResponse
            }
            return content

        case .anthropicCompatible:
            let urlString = base.hasSuffix("/messages") ? base : "\(base)/messages"
            guard let url = URL(string: urlString) else { throw OpenCodeError.invalidEndpoint }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

            let body: [String: Any] = [
                "model": model,
                "max_tokens": 800,
                "system": systemPrompt,
                "messages": [
                    ["role": "user", "content": userPrompt]
                ]
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)

            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                let text = String(data: data, encoding: .utf8) ?? ""
                throw OpenCodeError.httpStatus(http.statusCode, text)
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let contentArr = json["content"] as? [[String: Any]],
                  let text = contentArr.first(where: { ($0["type"] as? String) == "text" })?["text"] as? String else {
                throw OpenCodeError.emptyResponse
            }
            return text
        }
    }
}
