import Foundation

public struct ExportBundle: Codable {
    public var exportedAt: Date
    public var settings: AppSettings
    public var tasks: [TaskItem]
    public var recurrenceRules: [RecurrenceRule]
    public var completionLogs: [TaskCompletionLog]
    public var habitMemories: [HabitMemoryItem]
    public var personas: [PersonaConfig]
}

public enum ExportService {
    public static func exportJSON(from store: SQLiteStore, to url: URL) throws {
        let bundle = ExportBundle(
            exportedAt: Date(),
            settings: try store.loadSettings(),
            tasks: try store.fetchAllTasks(),
            recurrenceRules: try store.fetchRecurrenceRules(),
            completionLogs: try store.fetchCompletionLogs(),
            habitMemories: try store.fetchHabitMemories(),
            personas: try store.fetchPersonas()
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(bundle)
        try data.write(to: url, options: .atomic)
    }

    public static func exportMarkdownReport(from store: SQLiteStore, to url: URL, now: Date = Date()) throws {
        let tasks = try store.fetchAllTasks()
        let logs = try store.fetchCompletionLogs(since: Calendar.current.date(byAdding: .day, value: -7, to: now))
        let memories = try store.fetchHabitMemories()

        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "yyyy-MM-dd HH:mm"

        var md = "# DeskPals 本地任务与周复盘导出\n\n"
        md += "- 导出时间：\(df.string(from: now))\n"
        md += "- 近 7 天完成任务数：\(logs.count)\n\n"

        md += "## 待处理任务\n\n"
        let openTasks = tasks.filter { $0.status == .todo || $0.status == .inProgress }
        if openTasks.isEmpty {
            md += "- 暂无待办任务。\n"
        } else {
            for t in openTasks {
                let timeStr = t.effectiveTargetDate.map { df.string(from: $0) } ?? "未排期"
                md += "- [ ] **\(t.title)**（优先级：\(t.priority.displayName) · \(timeStr)）\n"
            }
        }

        md += "\n## 近 7 天已完成\n\n"
        if logs.isEmpty {
            md += "- 暂无完成记录。\n"
        } else {
            for l in logs {
                md += "- [x] \(l.taskTitle) — \(df.string(from: l.completedAt))\n"
            }
        }

        if !memories.isEmpty {
            md += "\n## 习惯记忆摘要\n\n"
            for m in memories where m.isEnabled {
                md += "- [\(m.category.displayName)] \(m.content)\n"
            }
        }

        try md.write(to: url, atomically: true, encoding: .utf8)
    }
}
