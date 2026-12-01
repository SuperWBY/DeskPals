import Foundation
#if canImport(XCTest)
import XCTest
@testable import DeskPalsCore

final class DeskPalsCoreTests: XCTestCase {
    private func tempDBURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("deskpals-test-\(UUID().uuidString)")
            .appendingPathComponent("test.sqlite")
    }

    func testSQLiteStoreCRUDAndLogsAndMemories() throws {
        let dbURL = tempDBURL()
        defer { try? FileManager.default.removeItem(at: dbURL.deletingLastPathComponent()) }
        let store = try SQLiteStore(databaseURL: dbURL)

        let task = TaskItem(
            title: "写周报",
            bucket: .today,
            priority: .high,
            estimatedMinutes: 30,
            isHardDeadline: true,
            tags: ["工作"]
        )
        try store.upsertTask(task)

        var fetched = try store.fetchAllTasks()
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched.first?.title, "写周报")
        XCTAssertTrue(fetched.first?.isHardDeadline ?? false)

        let deferred = try store.deferTask(task, byMinutes: 15)
        XCTAssertEqual(deferred.deferCount, 1)

        try store.markTaskCompleted(deferred, source: "bubble")
        fetched = try store.fetchAllTasks()
        XCTAssertEqual(fetched.first?.status, .done)

        let logs = try store.fetchCompletionLogs()
        XCTAssertEqual(logs.count, 1)
        XCTAssertEqual(logs.first?.source, "bubble")

        let mem = HabitMemoryItem(category: .peakHours, content: "上午10点效率最高")
        try store.upsertHabitMemory(mem)
        let mems = try store.fetchHabitMemories()
        XCTAssertEqual(mems.count, 1)
        XCTAssertEqual(mems.first?.content, "上午10点效率最高")
    }

    func testLocalFallbackParserChineseDatesAndRecurrence() {
        let cal = Calendar(identifier: .gregorian)
        let base = cal.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 10, minute: 0))!

        let urgent = LocalFallbackParser.parse("明天下午3点前发周报，很急", now: base, calendar: cal)
        XCTAssertEqual(urgent.drafts.count, 1)
        let d1 = urgent.drafts[0]
        XCTAssertEqual(d1.priority, .high)
        XCTAssertTrue(d1.isHardDeadline)
        XCTAssertEqual(d1.bucket, .scheduled)
        if let dt = d1.scheduledStart {
            XCTAssertEqual(cal.component(.day, from: dt), 1)
            XCTAssertEqual(cal.component(.hour, from: dt), 15)
        } else {
            XCTFail("Expected scheduledStart")
        }

        let weekly = LocalFallbackParser.parse("每周三晚上8点健身", now: base, calendar: cal)
        XCTAssertEqual(weekly.drafts.first?.recurrence?.frequency, .weekly)
        XCTAssertEqual(weekly.drafts.first?.recurrence?.weekdays, [4])

        let inbox = LocalFallbackParser.parse("买一卷垃圾袋", now: base, calendar: cal)
        XCTAssertEqual(inbox.drafts.first?.bucket, .inbox)
        XCTAssertNil(inbox.drafts.first?.scheduledStart)
    }

    func testPetPackLoaderLoadsAll4PetsAndFallbackMatrix() throws {
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let petPacksDir = cwd.appendingPathComponent("Resources/PetPacks", isDirectory: true)
        let tempUserDir = FileManager.default.temporaryDirectory.appendingPathComponent("userpacks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempUserDir) }

        let loader = PetPackLoader(userPetPacksDirectory: tempUserDir)
        let packs = loader.loadAllPacks(additionalSearchDirectories: [petPacksDir])

        let ids = Set(packs.map(\.id))
        XCTAssertTrue(ids.contains("lulu-capybara"))
        XCTAssertTrue(ids.contains("roubao"))
        XCTAssertTrue(ids.contains("zhizhi"))
        XCTAssertTrue(ids.contains("cache-capy"))

        let lulu = packs.first(where: { $0.id == "lulu-capybara" })!
        let capy = packs.first(where: { $0.id == "cache-capy" })!
        XCTAssertTrue(lulu.manifest.prefersSmoothRendering)
        XCTAssertFalse(capy.manifest.prefersSmoothRendering)

        for state in PetAnimationState.allCases {
            let resolved = loader.resolveState(state, in: lulu)
            XCTAssertTrue(FileManager.default.fileExists(atPath: resolved.sheetURL.path))
        }
    }

    func testPetStateMachinePriorityArbitration() {
        let sm = PetStateMachine()
        sm.setContext(appCategory: .coding, anchor: .windowTopEdge)
        XCTAssertEqual(sm.resolve().state, .coding)

        sm.setFocusing(true)
        XCTAssertEqual(sm.resolve().priorityTier, 4)

        let now = Date()
        sm.triggerOneShot(.happy, badge: "❤️", duration: 2.0, now: now)
        XCTAssertEqual(sm.resolve(now: now).state, .happy)
        XCTAssertEqual(sm.resolve(now: now).priorityTier, 3)

        sm.setDragging(true)
        XCTAssertEqual(sm.resolve(now: now).state, .drag)
        XCTAssertEqual(sm.resolve(now: now).priorityTier, 2)

        sm.setUrgentReminding(true)
        XCTAssertEqual(sm.resolve(now: now).state, .remind)
        XCTAssertEqual(sm.resolve(now: now).priorityTier, 1)

        sm.setUrgentReminding(false)
        sm.setDragging(false)
        XCTAssertEqual(sm.resolve(now: now.addingTimeInterval(3.0)).priorityTier, 4)
    }

    func testSmartNudgeGateDecisions() {
        let gate = SmartNudgeGate(typingPauseThresholdSeconds: 3.0, maxDelaySeconds: 600.0)
        let now = Date()
        let gentleEvent = ReminderEvent(type: .preReminder, message: "快到点了", isHardDeadline: false, scheduledAt: now)
        let hardEvent = ReminderEvent(type: .due, message: "死线到", isHardDeadline: true, scheduledAt: now)

        XCTAssertEqual(gate.evaluate(event: gentleEvent, env: NudgeEnvironment(secondsSinceLastInput: 0.8), now: now), .deferForPause)
        XCTAssertEqual(gate.evaluate(event: gentleEvent, env: NudgeEnvironment(secondsSinceLastInput: 4.0), now: now), .showBubble)
        XCTAssertEqual(gate.evaluate(event: gentleEvent, env: NudgeEnvironment(secondsSinceLastInput: 0.5, appJustSwitched: true), now: now), .showBubble)
        // Busy contexts defer soft reminders so they can be spoken when the user is free.
        XCTAssertEqual(gate.evaluate(event: gentleEvent, env: NudgeEnvironment(isFullscreenVideoOrPresentation: true), now: now), .deferForPause)
        XCTAssertEqual(gate.evaluate(event: gentleEvent, env: NudgeEnvironment(isInMeeting: true), now: now), .deferForPause)
        XCTAssertEqual(gate.evaluate(event: gentleEvent, env: NudgeEnvironment(isDND: true), now: now), .deferForPause)
        XCTAssertEqual(gate.evaluate(event: gentleEvent, env: NudgeEnvironment(secondsSinceLastInput: 0.5), now: now.addingTimeInterval(601)), .silentMotionDowngrade)
        XCTAssertEqual(gate.evaluate(event: hardEvent, env: NudgeEnvironment(secondsSinceLastInput: 0.2), now: now), .showBubble)
    }

    func testReminderEngineQueuesUntilBubbleMarkedDelivered() {
        let cal = Calendar(identifier: .gregorian)
        let dueTime = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 10, minute: 0))!
        let now = dueTime.addingTimeInterval(30)
        let t1 = TaskItem(title: "任务A", bucket: .today, dueAt: dueTime, isHardDeadline: false)
        let t2 = TaskItem(title: "任务B", bucket: .today, dueAt: dueTime.addingTimeInterval(-60), isHardDeadline: false)
        let engine = ReminderEngine()
        var settings = AppSettings()
        settings.companionChatterFrequency = .quiet
        settings.gentleCheckInsEnabled = false

        let first = engine.poll(
            tasks: [t1, t2],
            settings: settings,
            persona: PersonaConfig.defaults[0],
            env: NudgeEnvironment(secondsSinceLastInput: 10),
            now: now,
            calendar: cal
        )
        XCTAssertEqual(first.toDeliver.count, 1, "deliver one at a time")
        XCTAssertGreaterThanOrEqual(engine.queuedCount, 1, "others remain queued")

        // Without markDelivered, same key stays in-flight / queued and is not re-delivered as a second new item
        let again = engine.poll(
            tasks: [t1, t2],
            settings: settings,
            persona: PersonaConfig.defaults[0],
            env: NudgeEnvironment(secondsSinceLastInput: 10),
            now: now.addingTimeInterval(1),
            calendar: cal
        )
        // First still in-flight → may deliver the second due instead
        XCTAssertLessThanOrEqual(again.toDeliver.count, 1)

        if let payload = first.toDeliver.first {
            engine.markDelivered(deliveryKey: payload.deliveryKey, at: now)
            XCTAssertTrue(engine.isDelivered(payload.deliveryKey))
        }
    }

    func testReminderEngineMorningCatchUpWhenMissedWindow() {
        let cal = Calendar(identifier: .gregorian)
        // Morning brief default 9:30; at 11:00 same day should catch up when idle.
        let lateMorning = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 11, minute: 0))!
        var settings = AppSettings()
        settings.gentleCheckInsEnabled = true
        settings.companionChatterFrequency = .occasional
        let engine = ReminderEngine()
        let busy = engine.poll(
            tasks: [],
            settings: settings,
            persona: PersonaConfig.defaults[0],
            env: NudgeEnvironment(isInMeeting: true, secondsSinceLastInput: 10),
            now: lateMorning,
            calendar: cal
        )
        XCTAssertTrue(busy.toDeliver.isEmpty, "suppressed while in meeting")
        XCTAssertGreaterThan(engine.queuedCount, 0, "morning catch-up stays queued")

        let free = engine.poll(
            tasks: [],
            settings: settings,
            persona: PersonaConfig.defaults[0],
            env: NudgeEnvironment(secondsSinceLastInput: 10),
            now: lateMorning.addingTimeInterval(5),
            calendar: cal
        )
        XCTAssertEqual(free.toDeliver.count, 1)
        XCTAssertEqual(free.toDeliver.first?.event.type, .morning)
        if let key = free.toDeliver.first?.deliveryKey {
            engine.markDelivered(deliveryKey: key)
        }
    }

    func testOpenCodeGoJSONDecoderHandlesFencedOutput() throws {
        let raw = """
        ```json
        {"message":"写完这段记得喝水哦","petMood":"remind_gentle","suggestedAction":"start_now"}
        ```
        """
        let decoded = try OpenCodeGoClient.decodeJSON(AIReminderCopyResult.self, from: raw)
        XCTAssertEqual(decoded.message, "写完这段记得喝水哦")
        XCTAssertEqual(decoded.petMood, "remind_gentle")
    }

    func testClickDebouncerSingleDoesNotFireWhenDoubleFollows() {
        var clock = Date(timeIntervalSince1970: 1_000)
        let debouncer = ClickDebouncer(interval: 0.4, now: { clock })

        XCTAssertEqual(debouncer.handleMouseUp(clickCount: 1), .waitForSingleConfirm)
        XCTAssertTrue(debouncer.pendingSingleClick)
        XCTAssertFalse(debouncer.confirmSingleClickIfDue(at: clock.addingTimeInterval(0.2)))

        XCTAssertEqual(debouncer.handleMouseUp(clickCount: 2), .fireDoubleClick)
        XCTAssertFalse(debouncer.pendingSingleClick)
        XCTAssertFalse(debouncer.confirmSingleClickIfDue(at: clock.addingTimeInterval(0.5)))
    }

    func testClickDebouncerConfirmsSingleAfterInterval() {
        var clock = Date(timeIntervalSince1970: 2_000)
        let debouncer = ClickDebouncer(interval: 0.5, now: { clock })

        XCTAssertEqual(debouncer.handleMouseUp(clickCount: 1), .waitForSingleConfirm)
        clock = clock.addingTimeInterval(0.49)
        XCTAssertFalse(debouncer.confirmSingleClickIfDue(at: clock))
        clock = clock.addingTimeInterval(0.02)
        XCTAssertTrue(debouncer.confirmSingleClickIfDue(at: clock))
        // Confirmed only once
        XCTAssertFalse(debouncer.confirmSingleClickIfDue(at: clock.addingTimeInterval(1)))
    }

    func testPetSpeechLibraryAvoidsRecentRepeats() {
        let ctx = PetSpeechLibrary.SpeechContext(openTodayCount: 2, nextTaskTitle: "写周报", seed: "a")
        let first = PetSpeechLibrary.line(for: .popoverGreeting, persona: .gentle, context: ctx, recentLines: [])
        XCTAssertFalse(first.isEmpty)
        XCTAssertLessThanOrEqual(first.count, 40)

        let poked = PetSpeechLibrary.line(
            for: .pokeInteract,
            persona: .gentle,
            context: PetSpeechLibrary.SpeechContext(seed: "b"),
            recentLines: ["蹭蹭～我在这儿陪你。", "嘿嘿，被你发现啦。", "嗯嗯，我听着呢～"]
        )
        XCTAssertEqual(poked, "摸摸头，今天也慢慢来。")

        XCTAssertEqual(DoubleClickAction.petHead.settingsHint.contains("单击"), true)
        XCTAssertEqual(DoubleClickAction.petHead.settingsHint.contains("双击"), true)
    }

    func testUncompleteTaskClearsDoneStateAndLogs() throws {
        let dbURL = tempDBURL()
        defer { try? FileManager.default.removeItem(at: dbURL.deletingLastPathComponent()) }
        let store = try SQLiteStore(databaseURL: dbURL)
        let task = TaskItem(title: "误点", bucket: .today)
        try store.upsertTask(task)
        try store.markTaskCompleted(task, source: "bubble")
        XCTAssertEqual(try store.fetchAllTasks().first?.status, .done)
        try store.uncompleteTask(task)
        let restored = try store.fetchAllTasks().first
        XCTAssertEqual(restored?.status, .todo)
        XCTAssertNil(restored?.completedAt)
        XCTAssertEqual(try store.fetchCompletionLogs().count, 0)
    }
}
#endif
