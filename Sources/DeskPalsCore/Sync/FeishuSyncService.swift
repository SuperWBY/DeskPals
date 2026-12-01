import CryptoKit
import Foundation

public struct FeishuSyncedItem: Equatable, Sendable {
    public var id: UUID
    public var task: TaskItem
    public var meta: FeishuExternalMeta

    public init(id: UUID, task: TaskItem, meta: FeishuExternalMeta) {
        self.id = id
        self.task = task
        self.meta = meta
    }
}

public struct FeishuSyncResult: Sendable {
    public var isConnected: Bool
    public var calendarCount: Int
    public var taskCount: Int
    public var items: [FeishuSyncedItem]
    public var errorMessage: String?
    public var syncedAt: Date

    public init(
        isConnected: Bool,
        calendarCount: Int,
        taskCount: Int,
        items: [FeishuSyncedItem],
        errorMessage: String? = nil,
        syncedAt: Date = Date()
    ) {
        self.isConnected = isConnected
        self.calendarCount = calendarCount
        self.taskCount = taskCount
        self.items = items
        self.errorMessage = errorMessage
        self.syncedAt = syncedAt
    }
}

// MARK: - lark-cli JSON Wire Models

private struct LarkCLIEnvelopeError: Decodable {
    var message: String?
    var code: Int?
}

private struct LarkAgendaEnvelope: Decodable {
    struct EventTime: Decodable {
        var datetime: String?
        var date: String?
        var timestamp: String?
    }
    struct Organizer: Decodable {
        var display_name: String?
    }
    struct VChat: Decodable {
        var meeting_url: String?
    }
    struct EventItem: Decodable {
        var event_id: String?
        var summary: String?
        var description: String?
        var status: String?
        var self_rsvp_status: String?
        var app_link: String?
        var start_time: EventTime?
        var end_time: EventTime?
        var event_organizer: Organizer?
        var vchat: VChat?
    }

    var ok: Bool?
    var data: [EventItem]?
    var error: LarkCLIEnvelopeError?
}

private struct LarkTasksEnvelope: Decodable {
    struct TaskStart: Decodable {
        var is_all_day: Bool?
        var timestamp: String?
    }
    struct TaskEntry: Decodable {
        var guid: String?
        var summary: String?
        var description: String?
        var completed: Bool?
        var due_at: String?
        var start: TaskStart?
        var url: String?
    }
    struct DataBox: Decodable {
        var items: [TaskEntry]?
    }

    var ok: Bool?
    var data: DataBox?
    var error: LarkCLIEnvelopeError?
}

private struct LarkMutationEnvelope: Decodable {
    var ok: Bool?
    var error: LarkCLIEnvelopeError?
}

/// Bridges DeskPals with the user's authenticated local `lark-cli` for Feishu Calendar & Tasks.
public final class FeishuSyncService: @unchecked Sendable {
    public init() {}

    public static func deterministicUUID(for externalKey: String) -> UUID {
        let digest = SHA256.hash(data: Data(externalKey.utf8))
        var bytes = Array(digest.prefix(16))
        // Set RFC 4122 version 4 & variant bits
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    public static func resolveLarkCLIPath() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.npm-global/bin/lark-cli",
            "/opt/homebrew/bin/lark-cli",
            "/usr/local/bin/lark-cli",
            "\(home)/.local/bin/lark-cli"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = "\(dir)/lark-cli"
                if FileManager.default.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    public func syncAll(daysAhead: Int = 7, now: Date = Date()) async -> FeishuSyncResult {
        guard let cliPath = Self.resolveLarkCLIPath() else {
            return FeishuSyncResult(
                isConnected: false,
                calendarCount: 0,
                taskCount: 0,
                items: [],
                errorMessage: "未检测到 lark-cli，请先安装并登录飞书"
            )
        }

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = .current
        df.dateFormat = "yyyy-MM-dd"

        let cal = Calendar.current
        let startStr = df.string(from: now)
        let endDate = cal.date(byAdding: .day, value: max(1, daysAhead), to: now) ?? now
        let endStr = df.string(from: endDate)

        async let agendaOutput = runCLI(
            executablePath: cliPath,
            arguments: ["calendar", "+agenda", "--as", "user", "--start", startStr, "--end", endStr, "--format", "json"]
        )
        async let tasksOutput = runCLI(
            executablePath: cliPath,
            arguments: ["task", "+get-my-tasks", "--as", "user", "--complete=false", "--format", "json"]
        )

        let (agendaData, agendaErr) = await agendaOutput
        let (tasksData, tasksErr) = await tasksOutput

        var merged: [FeishuSyncedItem] = []
        var calCount = 0
        var taskCount = 0
        var errors: [String] = []

        if let agendaData {
            do {
                let parsed = try Self.parseAgendaJSON(agendaData, now: now, calendar: cal)
                calCount = parsed.count
                merged.append(contentsOf: parsed)
            } catch {
                errors.append(error.localizedDescription)
            }
        } else if let agendaErr {
            errors.append(agendaErr)
        }

        if let tasksData {
            do {
                let parsed = try Self.parseMyTasksJSON(tasksData, now: now, calendar: cal)
                taskCount = parsed.count
                merged.append(contentsOf: parsed)
            } catch {
                errors.append(error.localizedDescription)
            }
        } else if let tasksErr {
            errors.append(tasksErr)
        }

        let connected = (agendaData != nil || tasksData != nil) && !(merged.isEmpty && !errors.isEmpty)
        return FeishuSyncResult(
            isConnected: connected,
            calendarCount: calCount,
            taskCount: taskCount,
            items: merged,
            errorMessage: errors.first,
            syncedAt: Date()
        )
    }

    public func completeFeishuTask(guid: String) async -> Bool {
        guard !guid.isEmpty, let cliPath = Self.resolveLarkCLIPath() else { return false }
        let (data, _) = await runCLI(
            executablePath: cliPath,
            arguments: ["task", "+complete", "--as", "user", "--task-id", guid, "--format", "json"]
        )
        guard let data,
              let decoded = try? JSONDecoder().decode(LarkMutationEnvelope.self, from: data) else {
            return false
        }
        return decoded.ok == true
    }

    // MARK: - JSON Parsers (tested directly in DeskPalsSelfTest)

    public static func parseAgendaJSON(
        _ data: Data,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> [FeishuSyncedItem] {
        let envelope = try JSONDecoder().decode(LarkAgendaEnvelope.self, from: data)
        guard envelope.ok == true else {
            let msg = envelope.error?.message ?? "飞书日程查询失败"
            throw NSError(domain: "FeishuSyncService", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
        }

        var items: [FeishuSyncedItem] = []
        for ev in envelope.data ?? [] {
            if ev.status?.lowercased() == "cancelled" { continue }
            if ev.self_rsvp_status?.lowercased() == "decline" { continue }
            guard let eventId = ev.event_id, !eventId.isEmpty else { continue }

            let startDate = parseEventTime(ev.start_time)
            let endDate = parseEventTime(ev.end_time)
            let estimatedMins: Int
            if let s = startDate, let e = endDate {
                estimatedMins = max(15, min(240, Int(e.timeIntervalSince(s) / 60.0)))
            } else {
                estimatedMins = 30
            }
            let effectiveEnd = endDate ?? startDate?.addingTimeInterval(TimeInterval(estimatedMins * 60))
            let isEnded = effectiveEnd.map { $0 <= now } ?? false

            let rawTitle = (ev.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let title = rawTitle.isEmpty ? "飞书日程" : rawTitle

            var noteParts: [String] = []
            if let organizer = ev.event_organizer?.display_name?.trimmingCharacters(in: .whitespacesAndNewlines),
               !organizer.isEmpty {
                noteParts.append("发起人：\(organizer)")
            }
            if let desc = ev.description?.trimmingCharacters(in: .whitespacesAndNewlines),
               !desc.isEmpty,
               !desc.contains("本日程由 AI 辅助创建") {
                let compactDesc = desc.replacingOccurrences(of: "\n", with: " ")
                noteParts.append(String(compactDesc.prefix(90)))
            }

            let bucket: TaskBucket
            if let startDate {
                // Relative to injected `now` so offline/self-tests with fixed clocks stay deterministic.
                bucket = calendar.isDate(startDate, inSameDayAs: now) ? .today : .scheduled
            } else {
                bucket = .today
            }

            let deterministicId = deterministicUUID(for: "feishu-cal:\(eventId)")
            let task = TaskItem(
                id: deterministicId,
                title: title,
                notes: noteParts.joined(separator: " · "),
                bucket: bucket,
                status: isEnded ? .done : .todo,
                priority: .high,
                dueAt: startDate,
                scheduledStart: startDate,
                estimatedMinutes: estimatedMins,
                isHardDeadline: true,
                tags: ["飞书日程"],
                createdAt: now,
                completedAt: isEnded ? effectiveEnd : nil
            )
            let meta = FeishuExternalMeta(
                kind: .calendarEvent,
                externalId: eventId,
                appLink: ev.app_link,
                meetingURL: ev.vchat?.meeting_url,
                organizerName: ev.event_organizer?.display_name,
                endAt: effectiveEnd
            )
            items.append(FeishuSyncedItem(id: deterministicId, task: task, meta: meta))
        }
        return items
    }

    public static func parseMyTasksJSON(
        _ data: Data,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> [FeishuSyncedItem] {
        let envelope = try JSONDecoder().decode(LarkTasksEnvelope.self, from: data)
        guard envelope.ok == true else {
            let msg = envelope.error?.message ?? "飞书任务查询失败"
            throw NSError(domain: "FeishuSyncService", code: 2, userInfo: [NSLocalizedDescriptionKey: msg])
        }

        var items: [FeishuSyncedItem] = []
        for entry in envelope.data?.items ?? [] {
            if entry.completed == true { continue }
            guard let guid = entry.guid, !guid.isEmpty else { continue }

            let rawSummary = (entry.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let (cleanTitle, inlineURL) = extractURL(from: rawSummary)

            let dueDate = OpenCodeGoClient.parseFlexibleDate(entry.due_at)
            var startDate: Date? = nil
            if let tsStr = entry.start?.timestamp?.trimmingCharacters(in: .whitespacesAndNewlines),
               let ms = Double(tsStr), ms > 0 {
                startDate = Date(timeIntervalSince1970: ms / 1000.0)
            }
            let effectiveStart = startDate ?? dueDate

            let bucket: TaskBucket
            if let dt = effectiveStart ?? dueDate {
                bucket = calendar.isDate(dt, inSameDayAs: now) ? .today : .scheduled
            } else {
                bucket = .inbox
            }

            var notesList: [String] = []
            if let desc = entry.description?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
                notesList.append(String(desc.prefix(100)))
            }
            if let inlineURL, !inlineURL.isEmpty {
                notesList.append(inlineURL)
            }

            let deterministicId = deterministicUUID(for: "feishu-task:\(guid)")
            let task = TaskItem(
                id: deterministicId,
                title: cleanTitle.isEmpty ? "飞书任务" : cleanTitle,
                notes: notesList.joined(separator: " · "),
                bucket: bucket,
                status: .todo,
                priority: .medium,
                dueAt: dueDate,
                scheduledStart: effectiveStart,
                estimatedMinutes: 25,
                isHardDeadline: false,
                tags: ["飞书任务"],
                createdAt: now
            )
            let meta = FeishuExternalMeta(
                kind: .task,
                externalId: guid,
                appLink: entry.url,
                meetingURL: inlineURL,
                organizerName: nil,
                endAt: nil
            )
            items.append(FeishuSyncedItem(id: deterministicId, task: task, meta: meta))
        }
        return items
    }

    // MARK: - Helpers

    private static func parseEventTime(_ time: LarkAgendaEnvelope.EventTime?) -> Date? {
        guard let time else { return nil }
        if let dt = time.datetime, let parsed = OpenCodeGoClient.parseFlexibleDate(dt) {
            return parsed
        }
        if let d = time.date, let parsed = OpenCodeGoClient.parseFlexibleDate(d) {
            return parsed
        }
        if let ts = time.timestamp, let secs = Double(ts), secs > 0 {
            return Date(timeIntervalSince1970: secs > 9_999_999_999 ? secs / 1000.0 : secs)
        }
        return nil
    }

    private static func extractURL(from text: String) -> (cleanTitle: String, url: String?) {
        guard let regex = try? NSRegularExpression(pattern: #"https?://\S+"#),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else {
            return (text, nil)
        }
        let url = String(text[range])
        var cleaned = text
        cleaned.removeSubrange(range)
        cleaned = cleaned.replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleaned, url)
    }

    private func runCLI(executablePath: String, arguments: [String]) async -> (Data?, String?) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executablePath)
                proc.arguments = arguments

                var env = ProcessInfo.processInfo.environment
                let home = FileManager.default.homeDirectoryForCurrentUser.path
                let extraPaths = "/opt/homebrew/bin:/usr/local/bin:\(home)/.npm-global/bin:\(home)/.local/bin:/usr/bin:/bin"
                if let existing = env["PATH"], !existing.isEmpty {
                    env["PATH"] = "\(extraPaths):\(existing)"
                } else {
                    env["PATH"] = extraPaths
                }
                proc.environment = env

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                proc.standardOutput = stdoutPipe
                proc.standardError = stderrPipe

                let lock = NSLock()
                var resumed = false
                let finish: (Data?, String?) -> Void = { data, err in
                    lock.lock()
                    defer { lock.unlock() }
                    guard !resumed else { return }
                    resumed = true
                    continuation.resume(returning: (data, err))
                }

                let timeoutItem = DispatchWorkItem {
                    if proc.isRunning {
                        proc.terminate()
                    }
                    finish(nil, "读取飞书数据超时")
                }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 14.0, execute: timeoutItem)

                do {
                    try proc.run()
                    let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    timeoutItem.cancel()

                    if !outData.isEmpty {
                        finish(outData, nil)
                    } else {
                        let errStr = String(data: errData, encoding: .utf8)?
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        finish(nil, (errStr?.isEmpty == false) ? errStr : "飞书同步失败 (exit \(proc.terminationStatus))")
                    }
                } catch {
                    timeoutItem.cancel()
                    finish(nil, error.localizedDescription)
                }
            }
        }
    }
}
