import Foundation

/// 4-Layer Prompt Builder:
/// 1) System JSON Contract
/// 2) Persona Style Layer
/// 3) Local Habit Memory Layer (optional for fast capture)
/// 4) Real-Time Context Layer (time, tasks, foreground app)
public enum PromptBuilder {
    public static func buildSystemPrompt(
        persona: PersonaConfig,
        memories: [HabitMemoryItem],
        includeMemories: Bool,
        jsonContractInstruction: String
    ) -> String {
        var sections: [String] = []

        sections.append("""
        [系统基础约束]
        你是运行在用户 macOS 桌面上的 AI 宠物任务副驾。
        严格遵守以下规则：
        1. \(jsonContractInstruction)
        2. 禁止虚构不存在的任务 ID。
        3. 面向用户展示的气泡文案或 ack 必须自然口语化、有温度、绝不指责或制造负罪感，控制在 45 个汉字以内。
        """)

        sections.append("""
        [性格风格层]
        当前人设：\(persona.name)
        \(persona.systemPrompt)
        """)

        let activeMemories = memories.filter(\.isEnabled).prefix(6)
        if includeMemories && !activeMemories.isEmpty {
            let memLines = activeMemories.map { "- [\($0.category.displayName)] \($0.content)" }.joined(separator: "\n")
            sections.append("""
            [轻度本地习惯记忆]
            \(memLines)
            """)
        }

        return sections.joined(separator: "\n\n")
    }

    public static func formatContextSummary(
        now: Date,
        tasks: [TaskItem],
        appContext: AppContextCategory
    ) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "yyyy-MM-dd HH:mm (EEEE)"

        let open = tasks.filter { $0.status == .todo || $0.status == .inProgress }
        let doneToday = tasks.filter {
            $0.status == .done && ($0.completedAt.map { Calendar.current.isDateInToday($0) } ?? false)
        }

        let openLines = open.prefix(15).map { t -> String in
            let timeStr = t.effectiveTargetDate.map { ISO8601DateFormatter().string(from: $0) } ?? "无时间"
            return "- id:\(t.id.uuidString) | \(t.title) | 分类:\(t.bucket.rawValue) | 优先级:\(t.priority.rawValue) | 延期:\(t.deferCount)次 | 时间:\(timeStr)"
        }.joined(separator: "\n")

        return """
        [实时上下文]
        当前时间：\(df.string(from: now))
        当前前台场景：\(appContext.displayName)
        今日已完成数：\(doneToday.count)
        当前未完成任务(\(open.count))：
        \(openLines.isEmpty ? "(暂无)" : openLines)
        """
    }
}
