import Foundation

public struct ParsedTaskDraft: Codable, Equatable, Sendable {
    public var title: String
    public var bucket: TaskBucket
    public var dueAt: Date?
    public var scheduledStart: Date?
    public var recurrence: RecurrenceRule?
    public var priority: TaskPriority
    public var estimatedMinutes: Int
    public var isHardDeadline: Bool
    public var tags: [String]
    public var note: String?

    public init(
        title: String,
        bucket: TaskBucket = .inbox,
        dueAt: Date? = nil,
        scheduledStart: Date? = nil,
        recurrence: RecurrenceRule? = nil,
        priority: TaskPriority = .medium,
        estimatedMinutes: Int = 25,
        isHardDeadline: Bool = false,
        tags: [String] = [],
        note: String? = nil
    ) {
        self.title = title
        self.bucket = bucket
        self.dueAt = dueAt
        self.scheduledStart = scheduledStart
        self.recurrence = recurrence
        self.priority = priority
        self.estimatedMinutes = estimatedMinutes
        self.isHardDeadline = isHardDeadline
        self.tags = tags
        self.note = note
    }

    public var effectiveTargetDate: Date? {
        scheduledStart ?? dueAt
    }
}

public struct TaskParseResult: Codable, Equatable, Sendable {
    public var action: String
    public var drafts: [ParsedTaskDraft]
    public var petAck: String
}

/// Zero-dependency offline Chinese natural-language parser & persona fallback template bank.
public enum LocalFallbackParser {
    public static func parse(_ rawInput: String, now: Date = Date(), calendar: Calendar = .current) -> TaskParseResult {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return TaskParseResult(action: "noop", drafts: [], petAck: "想记点什么呀？")
        }

        // Split multi-line or semicolon-separated quick dumps
        let segments = trimmed
            .components(separatedBy: CharacterSet(charactersIn: "\n；;"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let drafts = segments.map { parseSingle($0, now: now, calendar: calendar) }
        let ack: String
        if drafts.count > 1 {
            ack = "已记下 \(drafts.count) 件事情，先放进本地清单啦！"
        } else if let first = drafts.first {
            if let dt = first.effectiveTargetDate {
                let df = DateFormatter()
                df.locale = Locale(identifier: "zh_CN")
                df.dateFormat = "M月d日 HH:mm"
                ack = "记好啦：\(first.title)（\(df.string(from: dt))）"
            } else if first.recurrence != nil {
                ack = "已设为循环提醒：\(first.title)"
            } else {
                ack = "收到！已放进随手记：\(first.title)"
            }
        } else {
            ack = "记好啦！"
        }
        return TaskParseResult(action: "create_tasks", drafts: drafts, petAck: ack)
    }

    public static func parseSingle(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> ParsedTaskDraft {
        var priority: TaskPriority = .medium
        var isHard = false
        if text.contains("很急") || text.contains("紧急") || text.contains("务必") || text.contains("死线") || text.contains("ddl") || text.contains("DDL") || text.contains("前发") || text.contains("前交") {
            priority = .high
            isHard = text.contains("死线") || text.contains("ddl") || text.contains("DDL") || text.contains("务必") || text.contains("前发") || text.contains("前交")
        } else if text.contains("不急") || text.contains("有空") || text.contains("顺便") {
            priority = .low
        }

        // Recurrence detection
        var recurrence: RecurrenceRule?
        if text.contains("每天") || text.contains("每日") {
            recurrence = RecurrenceRule(frequency: .daily, weekdays: [1, 2, 3, 4, 5, 6, 7], targetCountPerWeek: 7)
        } else if let weekdays = detectWeeklyWeekdays(in: text) {
            recurrence = RecurrenceRule(frequency: .weekly, weekdays: weekdays, targetCountPerWeek: max(1, weekdays.count))
        } else if let weeklyCount = detectWeeklyCount(in: text) {
            recurrence = RecurrenceRule(frequency: .weekly, weekdays: [], targetCountPerWeek: weeklyCount)
        }

        // Date & time detection
        var targetDate = detectDateAndTime(in: text, now: now, calendar: calendar)
        if targetDate == nil, let rec = recurrence {
            targetDate = nextDate(for: rec, timeHint: detectHourMinute(in: text), now: now, calendar: calendar)
        }

        let bucket: TaskBucket
        if let dt = targetDate {
            // Compare against the injected `now`, not the system clock (tests pass a fixed reference date).
            bucket = calendar.isDate(dt, inSameDayAs: now) ? .today : .scheduled
        } else if recurrence != nil || text.contains("今天") || text.contains("今日") {
            bucket = .today
        } else {
            bucket = .inbox
        }

        let est = detectEstimatedMinutes(in: text) ?? 25
        let tags = detectTags(in: text)
        let cleanTitle = cleanupTitle(text)

        return ParsedTaskDraft(
            title: cleanTitle.isEmpty ? text : cleanTitle,
            bucket: bucket,
            dueAt: targetDate,
            scheduledStart: targetDate,
            recurrence: recurrence,
            priority: priority,
            estimatedMinutes: est,
            isHardDeadline: isHard,
            tags: tags
        )
    }

    public static func offlineReminderCopy(
        for taskTitle: String,
        minutesLeft: Int?,
        persona: PersonaPresetType,
        appContext: AppContextCategory = .idle
    ) -> String {
        let soonText: String
        if let m = minutesLeft {
            if m <= 0 {
                soonText = "差不多就是现在啦"
            } else if m <= 5 {
                soonText = "还有 \(m) 分钟就到点了"
            } else {
                soonText = "过一会儿（约 \(m) 分钟后）"
            }
        } else {
            soonText = "看你忙完这一段的时候"
        }

        let contextLead: String
        switch appContext {
        case .coding:
            contextLead = "写代码好专注呀～"
        case .writing:
            contextLead = "写东西辛苦啦，"
        case .browser:
            contextLead = "逛完这一会儿，"
        case .media:
            contextLead = "歇完这一小会儿，"
        case .chat:
            contextLead = "聊完手头这句，"
        case .meeting, .idle:
            contextLead = "轻声戳戳你，"
        }

        switch persona {
        case .gentle:
            if minutesLeft == nil || (minutesLeft ?? 0) > 5 {
                return "\(contextLead)记着还有「\(taskTitle)」这件小事，\(soonText)再动手也不迟～"
            }
            return "\(contextLead)「\(taskTitle)」\(soonText)，我陪你慢慢开始吧。"
        case .energetic:
            return "\(contextLead)「\(taskTitle)」\(soonText)！我们一起把它拿下～"
        case .sharp:
            return "\(contextLead)「\(taskTitle)」\(soonText)，别等拖着难受哦。"
        case .minimal, .custom:
            return "\(contextLead)顺手提一下「\(taskTitle)」（\(soonText)）。"
        }
    }

    // MARK: - Helpers

    private static func detectWeeklyWeekdays(in text: String) -> [Int]? {
        guard text.contains("每周") || text.contains("每星期") || text.contains("每个周") else { return nil }
        let mapping: [(String, Int)] = [
            ("日", 1), ("天", 1),
            ("一", 2), ("1", 2),
            ("二", 3), ("2", 3),
            ("三", 4), ("3", 4),
            ("四", 5), ("4", 5),
            ("五", 6), ("5", 6),
            ("六", 7), ("6", 7)
        ]
        var found: [Int] = []
        for (token, wd) in mapping {
            if text.contains("周\(token)") || text.contains("星期\(token)") {
                if !found.contains(wd) { found.append(wd) }
            }
        }
        if found.isEmpty && text.contains("工作日") {
            return [2, 3, 4, 5, 6]
        }
        return found.isEmpty ? [Calendar.current.component(.weekday, from: Date())] : found
    }

    private static func detectWeeklyCount(in text: String) -> Int? {
        let pattern = #"每周.*?(\d+)\s*次"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return Int(text[range])
    }

    private static func detectHourMinute(in text: String) -> (hour: Int, minute: Int)? {
        // Match HH:mm or X点(半/XX分)
        if let regex = try? NSRegularExpression(pattern: #"(\d{1,2})[:：](\d{2})"#),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let hRange = Range(match.range(at: 1), in: text),
           let mRange = Range(match.range(at: 2), in: text),
           var h = Int(text[hRange]),
           let m = Int(text[mRange]) {
            if (text.contains("下午") || text.contains("晚上") || text.contains("今晚")) && h < 12 {
                h += 12
            }
            if h >= 0 && h <= 23 && m >= 0 && m <= 59 {
                return (h, m)
            }
        }

        if let regex = try? NSRegularExpression(pattern: #"([0-9]{1,2}|[一二三四五六七八九十两]+)\s*点(?:(半)|(\d{1,2})\s*分?)?"#),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let hRange = Range(match.range(at: 1), in: text),
           var h = parseChineseOrArabicInt(String(text[hRange])) {
            var m = 0
            if match.range(at: 2).location != NSNotFound {
                m = 30
            } else if match.range(at: 3).location != NSNotFound, let mRange = Range(match.range(at: 3), in: text) {
                m = Int(text[mRange]) ?? 0
            }
            if (text.contains("下午") || text.contains("晚上") || text.contains("今晚") || text.contains("傍晚")) && h < 12 {
                h += 12
            }
            if h >= 0 && h <= 23 && m >= 0 && m <= 59 {
                return (h, m)
            }
        }

        if text.contains("中午") { return (12, 0) }
        if text.contains("上午") || text.contains("早上") { return (9, 30) }
        if text.contains("下午") { return (14, 30) }
        if text.contains("晚上") || text.contains("今晚") { return (20, 0) }
        return nil
    }

    private static func detectDateAndTime(in text: String, now: Date, calendar: Calendar) -> Date? {
        var dayOffset: Int?
        if text.contains("明天") || text.contains("明晚") || text.contains("明早") {
            dayOffset = 1
        } else if text.contains("后天") {
            dayOffset = 2
        } else if text.contains("今天") || text.contains("今晚") || text.contains("今日") {
            dayOffset = 0
        }

        let timePair = detectHourMinute(in: text)

        if dayOffset == nil {
            // Check explicit weekday like "下周三" or "周五"
            if let explicitDay = detectExplicitWeekdayDate(in: text, now: now, calendar: calendar) {
                let hm = timePair ?? (10, 0)
                return calendar.date(bySettingHour: hm.hour, minute: hm.minute, second: 0, of: explicitDay)
            }
            // If only a time like "3点" / "15:00" is given without day keyword
            if let hm = timePair {
                var candidate = calendar.date(bySettingHour: hm.hour, minute: hm.minute, second: 0, of: now) ?? now
                if candidate <= now && !text.contains("每天") && !text.contains("每周") {
                    candidate = calendar.date(byAdding: .day, value: 1, to: candidate) ?? candidate
                }
                return candidate
            }
            return nil
        }

        let baseDay = calendar.date(byAdding: .day, value: dayOffset!, to: now) ?? now
        let hm = timePair ?? (dayOffset == 0 ? (max(calendar.component(.hour, from: now) + 1, 10), 0) : (10, 0))
        return calendar.date(bySettingHour: min(23, hm.hour), minute: hm.minute, second: 0, of: baseDay)
    }

    private static func detectExplicitWeekdayDate(in text: String, now: Date, calendar: Calendar) -> Date? {
        guard !text.contains("每周") && !text.contains("每星期") else { return nil }
        let mapping: [(String, Int)] = [
            ("日", 1), ("天", 1), ("一", 2), ("二", 3), ("三", 4), ("四", 5), ("五", 6), ("六", 7)
        ]
        let isNextWeek = text.contains("下周") || text.contains("下星期")
        for (token, targetWeekday) in mapping {
            if text.contains("周\(token)") || text.contains("星期\(token)") {
                let currentWeekday = calendar.component(.weekday, from: now)
                var delta = targetWeekday - currentWeekday
                if delta < 0 { delta += 7 }
                if isNextWeek && delta < 7 {
                    // Jump to next week's weekday
                    let daysToNextSunday = (8 - currentWeekday) % 7
                    let offsetToNextMonday = currentWeekday == 1 ? 1 : (9 - currentWeekday)
                    let mondayOffset = targetWeekday == 1 ? (offsetToNextMonday + 6) : (offsetToNextMonday + (targetWeekday - 2))
                    delta = max(mondayOffset, daysToNextSunday)
                } else if delta == 0 {
                    delta = isNextWeek ? 7 : 0
                }
                return calendar.date(byAdding: .day, value: delta, to: now)
            }
        }
        return nil
    }

    private static func nextDate(for rule: RecurrenceRule, timeHint: (hour: Int, minute: Int)?, now: Date, calendar: Calendar) -> Date {
        let hm = timeHint ?? (9, 30)
        if rule.frequency == .daily || rule.weekdays.isEmpty {
            return calendar.date(bySettingHour: hm.hour, minute: hm.minute, second: 0, of: now) ?? now
        }
        let todayWd = calendar.component(.weekday, from: now)
        for offset in 0..<7 {
            if let d = calendar.date(byAdding: .day, value: offset, to: now) {
                let wd = calendar.component(.weekday, from: d)
                if rule.weekdays.contains(wd) {
                    if wd == todayWd, let cand = calendar.date(bySettingHour: hm.hour, minute: hm.minute, second: 0, of: d), cand > now {
                        return cand
                    }
                    if offset > 0 {
                        return calendar.date(bySettingHour: hm.hour, minute: hm.minute, second: 0, of: d) ?? d
                    }
                }
            }
        }
        return calendar.date(bySettingHour: hm.hour, minute: hm.minute, second: 0, of: now) ?? now
    }

    private static func detectEstimatedMinutes(in text: String) -> Int? {
        if let regex = try? NSRegularExpression(pattern: #"(\d+)\s*(?:分钟|min|m)"#),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let r = Range(match.range(at: 1), in: text) {
            return Int(text[r])
        }
        if let regex = try? NSRegularExpression(pattern: #"(\d+)\s*(?:小时|h)"#),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let r = Range(match.range(at: 1), in: text),
           let h = Int(text[r]) {
            return h * 60
        }
        return nil
    }

    private static func detectTags(in text: String) -> [String] {
        var tags: [String] = []
        if text.contains("健身") || text.contains("跑步") || text.contains("运动") || text.contains("喝水") {
            tags.append("健康")
        }
        if text.contains("周报") || text.contains("会议") || text.contains("代码") || text.contains("PR") || text.contains("汇报") {
            tags.append("工作")
        }
        if text.contains("买") || text.contains("快递") || text.contains("垃圾") || text.contains("缴费") {
            tags.append("生活")
        }
        return tags
    }

    private static func cleanupTitle(_ text: String) -> String {
        var s = text
        let noise = ["很急", "紧急", "，", ","]
        for token in noise {
            if s.hasSuffix(token) {
                s = String(s.dropLast(token.count))
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseChineseOrArabicInt(_ s: String) -> Int? {
        if let num = Int(s) { return num }
        let map: [String: Int] = [
            "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5,
            "六": 6, "七": 7, "八": 8, "九": 9, "十": 10, "十一": 11, "十二": 12
        ]
        return map[s]
    }
}
