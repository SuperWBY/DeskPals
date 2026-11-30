import DeskPalsCore
import Foundation

private struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

private func assertEqual<T: Equatable>(_ lhs: T, _ rhs: T, _ msg: String = "") throws {
    if lhs != rhs {
        throw TestFailure(description: "Assertion failed (\(msg)): \(lhs) != \(rhs)")
    }
}

private func assertTrue(_ cond: Bool, _ msg: String = "") throws {
    if !cond {
        throw TestFailure(description: "Assertion failed (\(msg)): expected true")
    }
}

@main
struct DeskPalsSelfTest {
    static func main() throws {
        let tests: [(String, () throws -> Void)] = [
            ("testSQLiteStoreCRUDAndLogsAndMemories", testSQLiteStoreCRUDAndLogsAndMemories),
            ("testLocalFallbackParserChineseDatesAndRecurrence", testLocalFallbackParserChineseDatesAndRecurrence),
            ("testPetPackLoaderLoadsAll4PetsAndFallbackMatrix", testPetPackLoaderLoadsAll4PetsAndFallbackMatrix),
            ("testPetStateMachinePriorityArbitration", testPetStateMachinePriorityArbitration),
            ("testSmartNudgeGateDecisions", testSmartNudgeGateDecisions),
            ("testOpenCodeGoJSONDecoderHandlesFencedOutput", testOpenCodeGoJSONDecoderHandlesFencedOutput),
            ("testExportServiceJSONAndMarkdown", testExportServiceJSONAndMarkdown)
        ]

        var passed = 0
        for (name, fn) in tests {
            try fn()
            passed += 1
            print("PASS: \(name)")
        }
        print("All \(passed)/\(tests.count) DeskPalsCore self-tests passed.")
    }

    static func testSQLiteStoreCRUDAndLogsAndMemories() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("deskpals-selftest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SQLiteStore(databaseURL: dir.appendingPathComponent("test.sqlite"))

        let task = TaskItem(title: "写周报", bucket: .today, priority: .high, estimatedMinutes: 30, isHardDeadline: true, tags: ["工作"])
        try store.upsertTask(task)

        var fetched = try store.fetchAllTasks()
        try assertEqual(fetched.count, 1, "task count")
        try assertEqual(fetched.first?.title, "写周报", "task title")
        try assertTrue(fetched.first?.isHardDeadline == true, "hard deadline")

        let deferred = try store.deferTask(task, byMinutes: 15)
        try assertEqual(deferred.deferCount, 1, "deferCount")

        try store.markTaskCompleted(deferred, source: "bubble")
        fetched = try store.fetchAllTasks()
        try assertEqual(fetched.first?.status, .done, "status done")

        let logs = try store.fetchCompletionLogs()
        try assertEqual(logs.count, 1, "log count")
        try assertEqual(logs.first?.source, "bubble", "log source")

        let mem = HabitMemoryItem(category: .peakHours, content: "上午10点效率最高")
        try store.upsertHabitMemory(mem)
        let mems = try store.fetchHabitMemories()
        try assertEqual(mems.count, 1, "memory count")
    }

    static func testLocalFallbackParserChineseDatesAndRecurrence() throws {
        let cal = Calendar(identifier: .gregorian)
        let base = cal.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 10, minute: 0))!

        let urgent = LocalFallbackParser.parse("明天下午3点前发周报，很急", now: base, calendar: cal)
        try assertEqual(urgent.drafts.count, 1, "urgent draft count")
        let d1 = urgent.drafts[0]
        try assertEqual(d1.priority, .high, "urgent priority")
        try assertTrue(d1.isHardDeadline, "urgent hard deadline")
        try assertEqual(d1.bucket, .scheduled, "urgent bucket")
        if let dt = d1.scheduledStart {
            try assertEqual(cal.component(.day, from: dt), 1, "tomorrow day")
            try assertEqual(cal.component(.hour, from: dt), 15, "3pm hour")
        } else {
            throw TestFailure(description: "Missing scheduledStart")
        }

        let weekly = LocalFallbackParser.parse("每周三晚上8点健身", now: base, calendar: cal)
        try assertEqual(weekly.drafts.first?.recurrence?.frequency, .weekly, "weekly frequency")
        try assertEqual(weekly.drafts.first?.recurrence?.weekdays, [4], "wednesday weekday")

        let inbox = LocalFallbackParser.parse("买一卷垃圾袋", now: base, calendar: cal)
        try assertEqual(inbox.drafts.first?.bucket, .inbox, "inbox bucket")
        try assertTrue(inbox.drafts.first?.scheduledStart == nil, "inbox has no time")
    }

    static func testPetPackLoaderLoadsAll4PetsAndFallbackMatrix() throws {
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let petPacksDir = cwd.appendingPathComponent("Resources/PetPacks", isDirectory: true)
        let tempUserDir = FileManager.default.temporaryDirectory.appendingPathComponent("userpacks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempUserDir) }

        let loader = PetPackLoader(userPetPacksDirectory: tempUserDir)
        let packs = loader.loadAllPacks(additionalSearchDirectories: [petPacksDir])

        let ids = Set(packs.map(\.id))
        try assertTrue(ids.contains("lulu-capybara"), "has lulu")
        try assertTrue(ids.contains("roubao"), "has roubao")
        try assertTrue(ids.contains("zhizhi"), "has zhizhi")
        try assertTrue(ids.contains("cache-capy"), "has cache-capy")

        let lulu = packs.first(where: { $0.id == "lulu-capybara" })!
        let capy = packs.first(where: { $0.id == "cache-capy" })!
        try assertTrue(lulu.manifest.prefersSmoothRendering, "lulu smooth")
        try assertTrue(!capy.manifest.prefersSmoothRendering, "cache-capy pixelated")

        for pet in packs {
            for state in PetAnimationState.allCases {
                let resolved = loader.resolveState(state, in: pet)
                try assertTrue(FileManager.default.fileExists(atPath: resolved.sheetURL.path), "\(pet.id) \(state.rawValue)")
            }
        }
    }

    static func testPetStateMachinePriorityArbitration() throws {
        let sm = PetStateMachine()
        sm.setContext(appCategory: .coding, anchor: .windowTopEdge)
        try assertEqual(sm.resolve().state, .coding, "coding context")

        sm.setFocusing(true)
        try assertEqual(sm.resolve().priorityTier, 4, "focus tier")

        let now = Date()
        sm.triggerOneShot(.happy, badge: "❤️", duration: 2.0, now: now)
        try assertEqual(sm.resolve(now: now).state, .happy, "happy one-shot")
        try assertEqual(sm.resolve(now: now).priorityTier, 3, "tier 3")

        sm.setDragging(true)
        try assertEqual(sm.resolve(now: now).state, .drag, "drag tier 2")

        sm.setUrgentReminding(true)
        try assertEqual(sm.resolve(now: now).state, .remind, "urgent tier 1")

        sm.setUrgentReminding(false)
        sm.setDragging(false)
        try assertEqual(sm.resolve(now: now.addingTimeInterval(3.0)).priorityTier, 4, "back to focus tier 4")
    }

    static func testSmartNudgeGateDecisions() throws {
        let gate = SmartNudgeGate(typingPauseThresholdSeconds: 3.0, maxDelaySeconds: 600.0)
        let now = Date()
        let gentleEvent = ReminderEvent(type: .preReminder, message: "快到点了", isHardDeadline: false, scheduledAt: now)
        let hardEvent = ReminderEvent(type: .due, message: "死线到", isHardDeadline: true, scheduledAt: now)

        try assertEqual(gate.evaluate(event: gentleEvent, env: NudgeEnvironment(secondsSinceLastInput: 0.8), now: now), .deferForPause, "typing")
        try assertEqual(gate.evaluate(event: gentleEvent, env: NudgeEnvironment(secondsSinceLastInput: 4.0), now: now), .showBubble, "paused")
        try assertEqual(gate.evaluate(event: gentleEvent, env: NudgeEnvironment(secondsSinceLastInput: 0.5, appJustSwitched: true), now: now), .showBubble, "switched")
        try assertEqual(gate.evaluate(event: gentleEvent, env: NudgeEnvironment(isFullscreenVideoOrPresentation: true), now: now), .silentBadgeOnly, "fullscreen")
        try assertEqual(gate.evaluate(event: gentleEvent, env: NudgeEnvironment(secondsSinceLastInput: 0.5), now: now.addingTimeInterval(601)), .silentMotionDowngrade, "timeout")
        try assertEqual(gate.evaluate(event: hardEvent, env: NudgeEnvironment(secondsSinceLastInput: 0.2), now: now), .showBubble, "hard deadline")
    }

    static func testOpenCodeGoJSONDecoderHandlesFencedOutput() throws {
        let raw = """
        ```json
        {"message":"写完这段记得喝水哦","petMood":"remind_gentle","suggestedAction":"start_now"}
        ```
        """
        let decoded = try OpenCodeGoClient.decodeJSON(AIReminderCopyResult.self, from: raw)
        try assertEqual(decoded.message, "写完这段记得喝水哦", "decoded message")
        try assertEqual(decoded.petMood, "remind_gentle", "decoded mood")
    }

    static func testExportServiceJSONAndMarkdown() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("deskpals-export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try SQLiteStore(databaseURL: dir.appendingPathComponent("test.sqlite"))
        try store.upsertTask(TaskItem(title: "测试导出任务", bucket: .today))

        let jsonURL = dir.appendingPathComponent("backup.json")
        let mdURL = dir.appendingPathComponent("report.md")
        try ExportService.exportJSON(from: store, to: jsonURL)
        try ExportService.exportMarkdownReport(from: store, to: mdURL)

        let mdText = try String(contentsOf: mdURL, encoding: .utf8)
        try assertTrue(mdText.contains("测试导出任务"), "markdown contains task")
        try assertTrue(FileManager.default.fileExists(atPath: jsonURL.path), "json exists")
    }
}
