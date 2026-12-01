import Foundation
import SQLite3

private let SQLITE_TRANSIENT_DESTRUCTOR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum SQLiteStoreError: Error, LocalizedError {
    case openFailed(String)
    case prepareFailed(String)
    case stepFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg), .prepareFailed(let msg), .stepFailed(let msg):
            return msg
        }
    }
}

/// Thread-safe local SQLite storage in WAL mode.
/// All user tasks, recurring rules, completion logs, habit memories, co-pilot proposals,
/// personas, and app settings live strictly on disk.
public final class SQLiteStore: @unchecked Sendable {
    public let databaseURL: URL
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "com.deskpals.sqlite.store")
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(databaseURL: URL? = nil) throws {
        let resolvedURL: URL
        if let databaseURL {
            resolvedURL = databaseURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            resolvedURL = appSupport.appendingPathComponent("DeskPals", isDirectory: true)
                .appendingPathComponent("deskpals.sqlite")
        }
        try FileManager.default.createDirectory(
            at: resolvedURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        self.databaseURL = resolvedURL

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec

        try open()
        try migrate()
        try seedDefaultPersonasIfNeeded()
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    private func open() throws {
        var handle: OpaquePointer?
        if sqlite3_open_v2(
            databaseURL.path,
            &handle,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
            nil
        ) != SQLITE_OK {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown SQLite open error"
            sqlite3_close(handle)
            throw SQLiteStoreError.openFailed(msg)
        }
        self.db = handle
        try exec("PRAGMA journal_mode=WAL;")
        try exec("PRAGMA synchronous=NORMAL;")
    }

    private func migrate() throws {
        let schema = """
        CREATE TABLE IF NOT EXISTS tasks (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            notes TEXT NOT NULL DEFAULT '',
            bucket TEXT NOT NULL,
            status TEXT NOT NULL,
            priority TEXT NOT NULL,
            due_at REAL,
            scheduled_start REAL,
            estimated_minutes INTEGER NOT NULL DEFAULT 25,
            is_hard_deadline INTEGER NOT NULL DEFAULT 0,
            defer_count INTEGER NOT NULL DEFAULT 0,
            parent_task_id TEXT,
            recurrence_rule_id TEXT,
            tags_json TEXT NOT NULL DEFAULT '[]',
            created_at REAL NOT NULL,
            completed_at REAL
        );
        CREATE INDEX IF NOT EXISTS idx_tasks_status ON tasks(status);
        CREATE INDEX IF NOT EXISTS idx_tasks_bucket ON tasks(bucket);

        CREATE TABLE IF NOT EXISTS recurrence_rules (
            id TEXT PRIMARY KEY,
            task_template_id TEXT NOT NULL,
            frequency TEXT NOT NULL,
            weekdays_json TEXT NOT NULL DEFAULT '[]',
            target_count_per_week INTEGER NOT NULL DEFAULT 1,
            preferred_time TEXT,
            is_active INTEGER NOT NULL DEFAULT 1
        );

        CREATE TABLE IF NOT EXISTS completion_logs (
            id TEXT PRIMARY KEY,
            task_id TEXT NOT NULL,
            task_title TEXT NOT NULL,
            recurrence_rule_id TEXT,
            completed_at REAL NOT NULL,
            actual_duration_min INTEGER NOT NULL DEFAULT 25,
            source TEXT NOT NULL DEFAULT 'card'
        );
        CREATE INDEX IF NOT EXISTS idx_logs_completed ON completion_logs(completed_at);

        CREATE TABLE IF NOT EXISTS reminder_events (
            id TEXT PRIMARY KEY,
            task_id TEXT,
            type TEXT NOT NULL,
            message TEXT NOT NULL,
            is_hard_deadline INTEGER NOT NULL DEFAULT 0,
            scheduled_at REAL NOT NULL,
            delivered_at REAL,
            user_response TEXT
        );

        CREATE TABLE IF NOT EXISTS habit_memories (
            id TEXT PRIMARY KEY,
            category TEXT NOT NULL,
            content TEXT NOT NULL,
            confidence REAL NOT NULL DEFAULT 0.8,
            is_enabled INTEGER NOT NULL DEFAULT 1,
            updated_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS copilot_proposals (
            id TEXT PRIMARY KEY,
            proposal_type TEXT NOT NULL,
            target_task_id TEXT,
            reason TEXT NOT NULL,
            suggested_subtasks_json TEXT NOT NULL DEFAULT '[]',
            suggested_move_to_date REAL,
            pet_mood TEXT NOT NULL DEFAULT 'encourage',
            status TEXT NOT NULL DEFAULT 'pending',
            created_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS personas (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            preset_type TEXT NOT NULL,
            system_prompt TEXT NOT NULL,
            nudge_frequency TEXT NOT NULL DEFAULT 'balanced',
            is_selected INTEGER NOT NULL DEFAULT 0
        );

        CREATE TABLE IF NOT EXISTS kv_store (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );
        """
        try exec(schema)
    }

    private func seedDefaultPersonasIfNeeded() throws {
        let existing = try fetchPersonas()
        if existing.isEmpty {
            for persona in PersonaConfig.defaults {
                try savePersona(persona)
            }
        }
    }

    private func exec(_ sql: String) throws {
        try queue.sync {
            var errMsg: UnsafeMutablePointer<CChar>?
            if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
                let message = errMsg.map { String(cString: $0) } ?? "SQLite exec error"
                sqlite3_free(errMsg)
                throw SQLiteStoreError.stepFailed(message)
            }
        }
    }

    private func bindText(_ stmt: OpaquePointer?, index: Int32, value: String?) {
        if let value {
            sqlite3_bind_text(stmt, index, value, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func bindOptionalDouble(_ stmt: OpaquePointer?, index: Int32, value: Double?) {
        if let value {
            sqlite3_bind_double(stmt, index, value)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func columnString(_ stmt: OpaquePointer?, index: Int32) -> String? {
        guard let cStr = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cStr)
    }

    private func columnOptionalDate(_ stmt: OpaquePointer?, index: Int32) -> Date? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
        return Date(timeIntervalSince1970: sqlite3_column_double(stmt, index))
    }

    // MARK: - Tasks

    public func upsertTask(_ task: TaskItem) throws {
        let tagsJSON = (try? String(data: encoder.encode(task.tags), encoding: .utf8)) ?? "[]"
        let sql = """
        INSERT INTO tasks (
            id, title, notes, bucket, status, priority, due_at, scheduled_start,
            estimated_minutes, is_hard_deadline, defer_count, parent_task_id,
            recurrence_rule_id, tags_json, created_at, completed_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            title=excluded.title,
            notes=excluded.notes,
            bucket=excluded.bucket,
            status=excluded.status,
            priority=excluded.priority,
            due_at=excluded.due_at,
            scheduled_start=excluded.scheduled_start,
            estimated_minutes=excluded.estimated_minutes,
            is_hard_deadline=excluded.is_hard_deadline,
            defer_count=excluded.defer_count,
            parent_task_id=excluded.parent_task_id,
            recurrence_rule_id=excluded.recurrence_rule_id,
            tags_json=excluded.tags_json,
            completed_at=excluded.completed_at;
        """
        try queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw SQLiteStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: task.id.uuidString)
            bindText(stmt, index: 2, value: task.title)
            bindText(stmt, index: 3, value: task.notes)
            bindText(stmt, index: 4, value: task.bucket.rawValue)
            bindText(stmt, index: 5, value: task.status.rawValue)
            bindText(stmt, index: 6, value: task.priority.rawValue)
            bindOptionalDouble(stmt, index: 7, value: task.dueAt?.timeIntervalSince1970)
            bindOptionalDouble(stmt, index: 8, value: task.scheduledStart?.timeIntervalSince1970)
            sqlite3_bind_int(stmt, 9, Int32(task.estimatedMinutes))
            sqlite3_bind_int(stmt, 10, task.isHardDeadline ? 1 : 0)
            sqlite3_bind_int(stmt, 11, Int32(task.deferCount))
            bindText(stmt, index: 12, value: task.parentTaskId?.uuidString)
            bindText(stmt, index: 13, value: task.recurrenceRuleId?.uuidString)
            bindText(stmt, index: 14, value: tagsJSON)
            sqlite3_bind_double(stmt, 15, task.createdAt.timeIntervalSince1970)
            bindOptionalDouble(stmt, index: 16, value: task.completedAt?.timeIntervalSince1970)

            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw SQLiteStoreError.stepFailed(String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    public func fetchAllTasks() throws -> [TaskItem] {
        let sql = """
        SELECT id, title, notes, bucket, status, priority, due_at, scheduled_start,
               estimated_minutes, is_hard_deadline, defer_count, parent_task_id,
               recurrence_rule_id, tags_json, created_at, completed_at
        FROM tasks
        ORDER BY created_at DESC;
        """
        return try queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw SQLiteStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            var results: [TaskItem] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let idStr = columnString(stmt, index: 0) ?? UUID().uuidString
                let title = columnString(stmt, index: 1) ?? ""
                let notes = columnString(stmt, index: 2) ?? ""
                let bucket = TaskBucket(rawValue: columnString(stmt, index: 3) ?? "inbox") ?? .inbox
                let status = TaskStatus(rawValue: columnString(stmt, index: 4) ?? "todo") ?? .todo
                let priority = TaskPriority(rawValue: columnString(stmt, index: 5) ?? "medium") ?? .medium
                let dueAt = columnOptionalDate(stmt, index: 6)
                let scheduledStart = columnOptionalDate(stmt, index: 7)
                let est = Int(sqlite3_column_int(stmt, 8))
                let hard = sqlite3_column_int(stmt, 9) == 1
                let deferCount = Int(sqlite3_column_int(stmt, 10))
                let parentId = columnString(stmt, index: 11).flatMap { UUID(uuidString: $0) }
                let ruleId = columnString(stmt, index: 12).flatMap { UUID(uuidString: $0) }
                let tagsStr = columnString(stmt, index: 13) ?? "[]"
                let tags = (try? decoder.decode([String].self, from: Data(tagsStr.utf8))) ?? []
                let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 14))
                let completedAt = columnOptionalDate(stmt, index: 15)

                results.append(TaskItem(
                    id: UUID(uuidString: idStr) ?? UUID(),
                    title: title,
                    notes: notes,
                    bucket: bucket,
                    status: status,
                    priority: priority,
                    dueAt: dueAt,
                    scheduledStart: scheduledStart,
                    estimatedMinutes: est,
                    isHardDeadline: hard,
                    deferCount: deferCount,
                    parentTaskId: parentId,
                    recurrenceRuleId: ruleId,
                    tags: tags,
                    createdAt: createdAt,
                    completedAt: completedAt
                ))
            }
            return results
        }
    }

    public func deleteTask(id: UUID) throws {
        try queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM tasks WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK else {
                throw SQLiteStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: id.uuidString)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw SQLiteStoreError.stepFailed(String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    public func markTaskCompleted(_ task: TaskItem, source: String = "card", now: Date = Date()) throws {
        var updated = task
        updated.status = .done
        updated.completedAt = now
        try upsertTask(updated)

        let log = TaskCompletionLog(
            taskId: task.id,
            taskTitle: task.title,
            recurrenceRuleId: task.recurrenceRuleId,
            completedAt: now,
            actualDurationMin: task.estimatedMinutes,
            source: source
        )
        try insertCompletionLog(log)
    }

    /// Restore a just-completed task (「我点错了」). Best-effort removes matching completion logs.
    public func uncompleteTask(_ task: TaskItem) throws {
        var updated = task
        updated.status = .todo
        updated.completedAt = nil
        try upsertTask(updated)
        try deleteCompletionLogs(forTaskId: task.id)
    }

    public func deferTask(_ task: TaskItem, byMinutes minutes: Int? = nil, toDate: Date? = nil) throws -> TaskItem {
        var updated = task
        updated.deferCount += 1
        updated.status = .todo
        if let toDate {
            updated.scheduledStart = toDate
            updated.dueAt = toDate
            updated.bucket = Calendar.current.isDateInToday(toDate) ? .today : .scheduled
        } else if let minutes {
            let base = max(Date(), updated.scheduledStart ?? updated.dueAt ?? Date())
            let shifted = base.addingTimeInterval(TimeInterval(minutes * 60))
            updated.scheduledStart = shifted
            if updated.dueAt != nil {
                updated.dueAt = shifted
            }
            updated.bucket = Calendar.current.isDateInToday(shifted) ? .today : .scheduled
        }
        try upsertTask(updated)
        return updated
    }

    // MARK: - Recurrence Rules

    public func upsertRecurrenceRule(_ rule: RecurrenceRule) throws {
        let weekdaysJSON = (try? String(data: encoder.encode(rule.weekdays), encoding: .utf8)) ?? "[]"
        let sql = """
        INSERT INTO recurrence_rules (
            id, task_template_id, frequency, weekdays_json, target_count_per_week, preferred_time, is_active
        ) VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            task_template_id=excluded.task_template_id,
            frequency=excluded.frequency,
            weekdays_json=excluded.weekdays_json,
            target_count_per_week=excluded.target_count_per_week,
            preferred_time=excluded.preferred_time,
            is_active=excluded.is_active;
        """
        try queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw SQLiteStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: rule.id.uuidString)
            bindText(stmt, index: 2, value: rule.taskTemplateId.uuidString)
            bindText(stmt, index: 3, value: rule.frequency.rawValue)
            bindText(stmt, index: 4, value: weekdaysJSON)
            sqlite3_bind_int(stmt, 5, Int32(rule.targetCountPerWeek))
            bindText(stmt, index: 6, value: rule.preferredTimeOfDay)
            sqlite3_bind_int(stmt, 7, rule.isActive ? 1 : 0)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw SQLiteStoreError.stepFailed(String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    public func fetchRecurrenceRules() throws -> [RecurrenceRule] {
        let sql = "SELECT id, task_template_id, frequency, weekdays_json, target_count_per_week, preferred_time, is_active FROM recurrence_rules;"
        return try queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw SQLiteStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            var rules: [RecurrenceRule] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let id = UUID(uuidString: columnString(stmt, index: 0) ?? "") ?? UUID()
                let tplId = UUID(uuidString: columnString(stmt, index: 1) ?? "") ?? UUID()
                let freq = RecurrenceFrequency(rawValue: columnString(stmt, index: 2) ?? "weekly") ?? .weekly
                let wStr = columnString(stmt, index: 3) ?? "[]"
                let weekdays = (try? decoder.decode([Int].self, from: Data(wStr.utf8))) ?? []
                let target = Int(sqlite3_column_int(stmt, 4))
                let pref = columnString(stmt, index: 5)
                let active = sqlite3_column_int(stmt, 6) == 1
                rules.append(RecurrenceRule(
                    id: id,
                    taskTemplateId: tplId,
                    frequency: freq,
                    weekdays: weekdays,
                    targetCountPerWeek: target,
                    preferredTimeOfDay: pref,
                    isActive: active
                ))
            }
            return rules
        }
    }

    // MARK: - Completion Logs

    public func insertCompletionLog(_ log: TaskCompletionLog) throws {
        let sql = """
        INSERT INTO completion_logs (id, task_id, task_title, recurrence_rule_id, completed_at, actual_duration_min, source)
        VALUES (?, ?, ?, ?, ?, ?, ?);
        """
        try queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw SQLiteStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: log.id.uuidString)
            bindText(stmt, index: 2, value: log.taskId.uuidString)
            bindText(stmt, index: 3, value: log.taskTitle)
            bindText(stmt, index: 4, value: log.recurrenceRuleId?.uuidString)
            sqlite3_bind_double(stmt, 5, log.completedAt.timeIntervalSince1970)
            sqlite3_bind_int(stmt, 6, Int32(log.actualDurationMin))
            bindText(stmt, index: 7, value: log.source)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw SQLiteStoreError.stepFailed(String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    public func deleteCompletionLogs(forTaskId taskId: UUID) throws {
        let sql = "DELETE FROM completion_logs WHERE task_id = ?;"
        try queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw SQLiteStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: taskId.uuidString)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw SQLiteStoreError.stepFailed(String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    public func fetchCompletionLogs(since date: Date? = nil) throws -> [TaskCompletionLog] {
        let sql = date == nil
            ? "SELECT id, task_id, task_title, recurrence_rule_id, completed_at, actual_duration_min, source FROM completion_logs ORDER BY completed_at DESC;"
            : "SELECT id, task_id, task_title, recurrence_rule_id, completed_at, actual_duration_min, source FROM completion_logs WHERE completed_at >= ? ORDER BY completed_at DESC;"
        return try queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw SQLiteStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            if let date {
                sqlite3_bind_double(stmt, 1, date.timeIntervalSince1970)
            }
            var logs: [TaskCompletionLog] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                logs.append(TaskCompletionLog(
                    id: UUID(uuidString: columnString(stmt, index: 0) ?? "") ?? UUID(),
                    taskId: UUID(uuidString: columnString(stmt, index: 1) ?? "") ?? UUID(),
                    taskTitle: columnString(stmt, index: 2) ?? "",
                    recurrenceRuleId: columnString(stmt, index: 3).flatMap { UUID(uuidString: $0) },
                    completedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4)),
                    actualDurationMin: Int(sqlite3_column_int(stmt, 5)),
                    source: columnString(stmt, index: 6) ?? "card"
                ))
            }
            return logs
        }
    }

    // MARK: - Habit Memories

    public func upsertHabitMemory(_ item: HabitMemoryItem) throws {
        let sql = """
        INSERT INTO habit_memories (id, category, content, confidence, is_enabled, updated_at)
        VALUES (?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            category=excluded.category,
            content=excluded.content,
            confidence=excluded.confidence,
            is_enabled=excluded.is_enabled,
            updated_at=excluded.updated_at;
        """
        try queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw SQLiteStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: item.id.uuidString)
            bindText(stmt, index: 2, value: item.category.rawValue)
            bindText(stmt, index: 3, value: item.content)
            sqlite3_bind_double(stmt, 4, item.confidence)
            sqlite3_bind_int(stmt, 5, item.isEnabled ? 1 : 0)
            sqlite3_bind_double(stmt, 6, item.updatedAt.timeIntervalSince1970)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw SQLiteStoreError.stepFailed(String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    public func fetchHabitMemories() throws -> [HabitMemoryItem] {
        let sql = "SELECT id, category, content, confidence, is_enabled, updated_at FROM habit_memories ORDER BY updated_at DESC;"
        return try queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw SQLiteStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            var items: [HabitMemoryItem] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                items.append(HabitMemoryItem(
                    id: UUID(uuidString: columnString(stmt, index: 0) ?? "") ?? UUID(),
                    category: MemoryCategory(rawValue: columnString(stmt, index: 1) ?? "preference") ?? .preference,
                    content: columnString(stmt, index: 2) ?? "",
                    confidence: sqlite3_column_double(stmt, 3),
                    isEnabled: sqlite3_column_int(stmt, 4) == 1,
                    updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5))
                ))
            }
            return items
        }
    }

    public func deleteHabitMemory(id: UUID) throws {
        try queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM habit_memories WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK else {
                throw SQLiteStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: id.uuidString)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw SQLiteStoreError.stepFailed(String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    // MARK: - CoPilot Proposals

    public func upsertProposal(_ proposal: CoPilotProposal) throws {
        let subtasksJSON = (try? String(data: encoder.encode(proposal.suggestedSubtasks), encoding: .utf8)) ?? "[]"
        let sql = """
        INSERT INTO copilot_proposals (
            id, proposal_type, target_task_id, reason, suggested_subtasks_json,
            suggested_move_to_date, pet_mood, status, created_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            status=excluded.status,
            reason=excluded.reason,
            suggested_subtasks_json=excluded.suggested_subtasks_json;
        """
        try queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw SQLiteStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: proposal.id.uuidString)
            bindText(stmt, index: 2, value: proposal.proposalType.rawValue)
            bindText(stmt, index: 3, value: proposal.targetTaskId?.uuidString)
            bindText(stmt, index: 4, value: proposal.reason)
            bindText(stmt, index: 5, value: subtasksJSON)
            bindOptionalDouble(stmt, index: 6, value: proposal.suggestedMoveToDate?.timeIntervalSince1970)
            bindText(stmt, index: 7, value: proposal.petMood)
            bindText(stmt, index: 8, value: proposal.status.rawValue)
            sqlite3_bind_double(stmt, 9, proposal.createdAt.timeIntervalSince1970)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw SQLiteStoreError.stepFailed(String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    public func fetchProposals() throws -> [CoPilotProposal] {
        let sql = """
        SELECT id, proposal_type, target_task_id, reason, suggested_subtasks_json,
               suggested_move_to_date, pet_mood, status, created_at
        FROM copilot_proposals ORDER BY created_at DESC;
        """
        return try queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw SQLiteStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            var list: [CoPilotProposal] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let subtasksStr = columnString(stmt, index: 4) ?? "[]"
                let subtasks = (try? decoder.decode([String].self, from: Data(subtasksStr.utf8))) ?? []
                list.append(CoPilotProposal(
                    id: UUID(uuidString: columnString(stmt, index: 0) ?? "") ?? UUID(),
                    proposalType: ProposalType(rawValue: columnString(stmt, index: 1) ?? "") ?? .splitStalledTask,
                    targetTaskId: columnString(stmt, index: 2).flatMap { UUID(uuidString: $0) },
                    reason: columnString(stmt, index: 3) ?? "",
                    suggestedSubtasks: subtasks,
                    suggestedMoveToDate: columnOptionalDate(stmt, index: 5),
                    petMood: columnString(stmt, index: 6) ?? "encourage",
                    status: ProposalStatus(rawValue: columnString(stmt, index: 7) ?? "pending") ?? .pending,
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 8))
                ))
            }
            return list
        }
    }

    // MARK: - Personas & AppSettings

    public func savePersona(_ persona: PersonaConfig) throws {
        let sql = """
        INSERT INTO personas (id, name, preset_type, system_prompt, nudge_frequency, is_selected)
        VALUES (?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            name=excluded.name,
            preset_type=excluded.preset_type,
            system_prompt=excluded.system_prompt,
            nudge_frequency=excluded.nudge_frequency,
            is_selected=excluded.is_selected;
        """
        try queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw SQLiteStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: persona.id)
            bindText(stmt, index: 2, value: persona.name)
            bindText(stmt, index: 3, value: persona.presetType.rawValue)
            bindText(stmt, index: 4, value: persona.systemPrompt)
            bindText(stmt, index: 5, value: persona.nudgeFrequency)
            sqlite3_bind_int(stmt, 6, persona.isSelected ? 1 : 0)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw SQLiteStoreError.stepFailed(String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    public func fetchPersonas() throws -> [PersonaConfig] {
        let sql = "SELECT id, name, preset_type, system_prompt, nudge_frequency, is_selected FROM personas;"
        return try queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw SQLiteStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            var list: [PersonaConfig] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                list.append(PersonaConfig(
                    id: columnString(stmt, index: 0) ?? "gentle",
                    name: columnString(stmt, index: 1) ?? "温柔陪伴",
                    presetType: PersonaPresetType(rawValue: columnString(stmt, index: 2) ?? "gentle") ?? .gentle,
                    systemPrompt: columnString(stmt, index: 3) ?? "",
                    nudgeFrequency: columnString(stmt, index: 4) ?? "balanced",
                    isSelected: sqlite3_column_int(stmt, 5) == 1
                ))
            }
            return list
        }
    }

    public func saveSettings(_ settings: AppSettings) throws {
        let data = try encoder.encode(settings)
        guard let json = String(data: data, encoding: .utf8) else { return }
        try setKV(key: "app_settings", value: json)
    }

    public func loadSettings() throws -> AppSettings {
        guard let json = try getKV(key: "app_settings"),
              let data = json.data(using: .utf8),
              let decoded = try? decoder.decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return decoded
    }

    public func setKV(key: String, value: String) throws {
        let sql = "INSERT INTO kv_store (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value=excluded.value;"
        try queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw SQLiteStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: key)
            bindText(stmt, index: 2, value: value)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw SQLiteStoreError.stepFailed(String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    public func getKV(key: String) throws -> String? {
        let sql = "SELECT value FROM kv_store WHERE key = ?;"
        return try queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw SQLiteStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: key)
            if sqlite3_step(stmt) == SQLITE_ROW {
                return columnString(stmt, index: 0)
            }
            return nil
        }
    }
}
