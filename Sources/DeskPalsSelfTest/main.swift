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
            ("testExportServiceJSONAndMarkdown", testExportServiceJSONAndMarkdown),
            ("testPetdexV216DirectionCompass", testPetdexV216DirectionCompass),
            ("testPetdexAtlasVersionInference", testPetdexAtlasVersionInference),
            ("testPetdexLocalHermesDiscovery", testPetdexLocalHermesDiscovery),
            ("testPetdexCatalogDecodingAndSettingsBackCompat", testPetdexCatalogDecodingAndSettingsBackCompat),
            ("testOpenCodeGoRequestHeadersAndSession", testOpenCodeGoRequestHeadersAndSession),
            ("testOpenCodeGoPlanPayloadReadyAndClarification", testOpenCodeGoPlanPayloadReadyAndClarification),
            ("testAppSettingsDefaultOpenCodeGoEndpoint", testAppSettingsDefaultOpenCodeGoEndpoint),
            ("testOpenCodeGoLowestReasoningEffortDefault", testOpenCodeGoLowestReasoningEffortDefault),
            ("testPetdexCalmAnimationRowSemanticsAndHold", testPetdexCalmAnimationRowSemanticsAndHold),
            ("testQuickCaptureDraftSessionPersistenceAndSnippet", testQuickCaptureDraftSessionPersistenceAndSnippet),
            ("testFeishuAgendaAndTasksJSONParsing", testFeishuAgendaAndTasksJSONParsing),
            ("testReminderEngineLivingPetCopyAndGentleToggle", testReminderEngineLivingPetCopyAndGentleToggle),
            ("testFeishuEndedMeetingAutoCompletes", testFeishuEndedMeetingAutoCompletes),
            ("testClickDebouncerAndPetSpeechLibrary", testClickDebouncerAndPetSpeechLibrary),
            ("testReminderQueueDeliveryAndCatchUp", testReminderQueueDeliveryAndCatchUp),
            ("testUncompleteTaskUndo", testUncompleteTaskUndo)
        ]

        var passed = 0
        var failures: [(String, String)] = []
        for (name, fn) in tests {
            do {
                try fn()
                passed += 1
                print("PASS: \(name)")
            } catch {
                let detail = (error as? TestFailure)?.description ?? error.localizedDescription
                failures.append((name, detail))
                print("FAIL: \(name) — \(detail)")
            }
        }
        if failures.isEmpty {
            print("All \(passed)/\(tests.count) DeskPalsCore self-tests passed.")
        } else {
            print("\(passed)/\(tests.count) passed, \(failures.count) failed:")
            for (name, detail) in failures {
                print("  • \(name): \(detail)")
            }
            throw TestFailure(description: "\(failures.count) self-test(s) failed")
        }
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
        // Must stay .scheduled relative to injected `base` (2026-11-30), even if the real clock is already Dec 1.
        try assertEqual(d1.bucket, .scheduled, "urgent bucket")
        if let dt = d1.scheduledStart {
            try assertEqual(cal.component(.day, from: dt), 1, "tomorrow day")
            try assertEqual(cal.component(.hour, from: dt), 15, "3pm hour")
            try assertTrue(!cal.isDate(dt, inSameDayAs: base), "tomorrow not same day as base")
        } else {
            throw TestFailure(description: "Missing scheduledStart")
        }

        let todayItem = LocalFallbackParser.parse("今天下午4点开会", now: base, calendar: cal)
        try assertEqual(todayItem.drafts.first?.bucket, .today, "today bucket vs injected now")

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
        let packs = loader.loadAllPacks(
            additionalSearchDirectories: [petPacksDir],
            scanSystemAgentDirectories: false,
            includeBuiltInFallbackOnlyWhenEmpty: false
        )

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
        try assertEqual(gate.evaluate(event: gentleEvent, env: NudgeEnvironment(isFullscreenVideoOrPresentation: true), now: now), .deferForPause, "fullscreen defers")
        try assertEqual(gate.evaluate(event: gentleEvent, env: NudgeEnvironment(isInMeeting: true), now: now), .deferForPause, "meeting defers")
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

    static func testPetdexV216DirectionCompass() throws {
        // Clockwise from North (+Y in AppKit)
        let n = PetdexAtlasLayout.lookSector(dx: 0, dy: 100)
        try assertEqual(n.row, 9, "north row")
        try assertEqual(n.col, 0, "north col")

        let ne = PetdexAtlasLayout.lookSector(dx: 100, dy: 100)
        try assertEqual(ne.row, 9, "ne row")
        try assertEqual(ne.col, 2, "ne col")

        let e = PetdexAtlasLayout.lookSector(dx: 100, dy: 0)
        try assertEqual(e.row, 9, "east row")
        try assertEqual(e.col, 4, "east col")

        let s = PetdexAtlasLayout.lookSector(dx: 0, dy: -100)
        try assertEqual(s.row, 10, "south row")
        try assertEqual(s.col, 0, "south col")

        let w = PetdexAtlasLayout.lookSector(dx: -100, dy: 0)
        try assertEqual(w.row, 10, "west row")
        try assertEqual(w.col, 4, "west col")
    }

    static func testPetdexAtlasVersionInference() throws {
        try assertEqual(PetdexAtlasLayout.inferRowCount(width: 1536, height: 1872, manifestVersion: 1), 9, "v1 rows")
        // Even if manifestVersion says 1, a 1536x2288 spritesheet is V2 (11 rows)
        try assertEqual(PetdexAtlasLayout.inferRowCount(width: 1536, height: 2288, manifestVersion: 1), 11, "v2 rows override")
    }

    static func testPetdexLocalHermesDiscovery() throws {
        let hermesNukey = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".hermes/pets/nukey")
        guard FileManager.default.fileExists(atPath: hermesNukey.path) else {
            print("  (skipped local ~/.hermes/pets/nukey check: directory not present)")
            return
        }
        let tempUserDir = FileManager.default.temporaryDirectory.appendingPathComponent("userpacks-hermes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempUserDir) }

        let loader = PetPackLoader(userPetPacksDirectory: tempUserDir)
        let packs = loader.loadAllPacks(
            additionalSearchDirectories: [],
            scanSystemAgentDirectories: true,
            includeBuiltInFallbackOnlyWhenEmpty: true
        )
        guard let nukey = packs.first(where: { $0.id == "nukey" }) else {
            throw TestFailure(description: "Expected ~/.hermes/pets/nukey to be discovered")
        }
        try assertEqual(nukey.sourceLabel, "Hermes", "nukey sourceLabel")
        try assertTrue(nukey.format.supports16DirLook, "nukey supports 16-dir look")
        try assertEqual(nukey.manifest.frameSize.width, 192, "nukey cell width")
        try assertEqual(nukey.manifest.frameSize.height, 208, "nukey cell height")

        // When Hermes pets are present, legacy static fallback packs are hidden
        try assertTrue(!packs.contains(where: { $0.id == "lulu-capybara" }), "static fallback hidden")
        try assertTrue(packs.contains(where: { $0.id == "lulu-capybara-2" }), "hermes lulu loaded")
        try assertTrue(packs.contains(where: { $0.id == "roubao" }), "hermes roubao loaded")
        try assertTrue(packs.contains(where: { $0.id == "pet-package-zhizhi3-0" }), "hermes zhizhi loaded")
        try assertTrue(packs.contains(where: { $0.id == "cache-capy" }), "hermes cache-capy loaded")
    }

    static func testPetdexCatalogDecodingAndSettingsBackCompat() throws {
        let json = """
        {
          "generatedAt": "2026-11-30T05:28:19.898Z",
          "total": 1,
          "pets": [
            {
              "slug": "lulu-capybara-2",
              "displayName": "噜噜",
              "kind": "creature",
              "submittedBy": "gitcjp",
              "spritesheetUrl": "https://assets.petdex.dev/pets/lulu-capybara-9f9107636ecc/sprite.webp",
              "spriteVersionNumber": 1
            }
          ]
        }
        """
        let resp = try JSONDecoder().decode(PetdexCatalogResponse.self, from: Data(json.utf8))
        try assertEqual(resp.total, 1, "catalog total")
        try assertEqual(resp.pets.first?.slug, "lulu-capybara-2", "catalog slug")

        // Old settings JSON missing autonomousRoamingEnabled and gaze16DirectionEnabled
        let legacySettingsJSON = """
        {"selectedPetId":"lulu-capybara","petScale":1.0,"isPinned":false,"pinnedNormalizedX":0.8,"pinnedNormalizedY":0.2,"themeMode":"warmPaper","doubleClickAction":"petHead","hoverSummaryEnabled":true,"morningBriefHour":9,"morningBriefMinute":30,"afternoonNudgeHour":14,"afternoonNudgeMinute":30,"eveningReviewHour":21,"eveningReviewMinute":0,"maxNudgeDelayMinutes":10,"openCodeBaseURL":"https://opencode.ai/zen/v1","openCodeFastModel":"glm-5","openCodeReviewModel":"kimi-k2.5","openCodeAPIStyle":"openAICompatible","hotkeyKeyCode":49,"hotkeyModifiers":2048,"unlockedMilestoneBadges":[]}
        """
        let decodedSettings = try JSONDecoder().decode(AppSettings.self, from: Data(legacySettingsJSON.utf8))
        try assertTrue(decodedSettings.autonomousRoamingEnabled, "default roam true on backcompat")
        try assertTrue(decodedSettings.gaze16DirectionEnabled, "default gaze16 true on backcompat")
    }

    static func testOpenCodeGoRequestHeadersAndSession() throws {
        let openAISettings = AppSettings(
            openCodeBaseURL: "https://opencode.ai/inference/go/openai/v1/",
            openCodeFastModel: "glm-5.3-flash",
            openCodeAPIStyle: .openAICompatible
        )
        let req1 = try OpenCodeGoClient.buildURLRequest(
            settings: openAISettings,
            apiKey: "sk-test-123",
            model: "glm-5.3-flash",
            systemPrompt: "sys",
            messages: [AIChatMessage(role: "user", content: "hi")],
            sessionId: "sess-abc"
        )
        try assertEqual(req1.url?.absoluteString, "https://opencode.ai/inference/go/openai/v1/chat/completions", "openai go url")
        try assertEqual(req1.value(forHTTPHeaderField: "User-Agent"), "DeskPals/1.0", "openai user-agent")
        try assertEqual(req1.value(forHTTPHeaderField: "x-opencode-session"), "sess-abc", "openai session header")
        try assertEqual(req1.value(forHTTPHeaderField: "Authorization"), "Bearer sk-test-123", "openai auth")

        let anthropicSettings = AppSettings(
            openCodeBaseURL: "https://opencode.ai/inference/go/anthropic/v1",
            openCodeFastModel: "qwen3.8-flash",
            openCodeAPIStyle: .anthropicCompatible
        )
        let req2 = try OpenCodeGoClient.buildURLRequest(
            settings: anthropicSettings,
            apiKey: "sk-ant-456",
            model: "qwen3.8-flash",
            systemPrompt: "sys",
            messages: [AIChatMessage(role: "user", content: "hi")],
            sessionId: "sess-xyz"
        )
        try assertEqual(req2.url?.absoluteString, "https://opencode.ai/inference/go/anthropic/v1/messages", "anthropic go url")
        try assertEqual(req2.value(forHTTPHeaderField: "User-Agent"), "DeskPals/1.0", "anthropic user-agent")
        try assertEqual(req2.value(forHTTPHeaderField: "x-opencode-session"), "sess-xyz", "anthropic session header")
        try assertEqual(req2.value(forHTTPHeaderField: "x-api-key"), "sk-ant-456", "anthropic key")
    }

    static func testOpenCodeGoPlanPayloadReadyAndClarification() throws {
        let clarifyJSON = """
        {
          "status": "needs_clarification",
          "summary": "识别出 2 件事，其中约牙医时间未定",
          "tasks": [
            {"title": "交设计稿", "bucket": "scheduled", "scheduledStart": "2026-12-01T15:00:00+08:00", "priority": "high", "estimatedMinutes": 45},
            {"title": "预约牙医", "bucket": "inbox", "priority": "medium"}
          ],
          "clarificationQuestions": [
            {"question": "牙医想约在这周哪天什么时段？", "options": ["周三下午", "周五上午", "先放随手记"]}
          ],
          "petAck": "收到 2 件事！牙医想什么时候去呀？"
        }
        """
        let clarifyPayload = try OpenCodeGoClient.decodeJSON(AITaskPlanPayload.self, from: clarifyJSON)
        try assertEqual(clarifyPayload.status, "needs_clarification", "clarify status")
        try assertEqual(clarifyPayload.clarificationQuestions?.count, 1, "clarify q count")
        try assertEqual(clarifyPayload.clarificationQuestions?.first?.id, "牙医想约在这周哪天什么时段？", "fallback q id")
        let partialDrafts = OpenCodeGoClient.mapTaskItems(clarifyPayload.tasks ?? [])
        try assertEqual(partialDrafts.count, 2, "partial drafts count")
        try assertTrue(partialDrafts[0].scheduledStart != nil, "parsed +08:00 timestamp")

        let readyJSON = """
        ```json
        {
          "status": "ready",
          "summary": "已排好 2 项任务",
          "tasks": [
            {"title": "周三写周报", "bucket": "scheduled", "scheduledStart": "2026-12-02 10:00", "priority": "high", "note": "先整理关键指标"},
            {"title": "每周三健身", "bucket": "today", "frequency": "weekly", "weekdays": [4], "priority": "medium"}
          ],
          "clarificationQuestions": [],
          "petAck": "安排好啦！"
        }
        ```
        """
        let readyPayload = try OpenCodeGoClient.decodeJSON(AITaskPlanPayload.self, from: readyJSON)
        let readyDrafts = OpenCodeGoClient.mapTaskItems(readyPayload.tasks ?? [])
        try assertEqual(readyDrafts.count, 2, "ready drafts count")
        try assertEqual(readyDrafts[0].note, "先整理关键指标", "draft note preserved")
        try assertTrue(OpenCodeGoClient.parseFlexibleDate("2026-12-01T15:00:00+08:00") != nil, "iso +08:00")
        try assertTrue(OpenCodeGoClient.parseFlexibleDate("2026-12-01T07:00:00Z") != nil, "iso Z")
        try assertTrue(OpenCodeGoClient.parseFlexibleDate("2026-12-01 15:00") != nil, "local yyyy-MM-dd HH:mm")
    }

    static func testAppSettingsDefaultOpenCodeGoEndpoint() throws {
        let d = AppSettings()
        try assertEqual(d.openCodeBaseURL, "https://opencode.ai/inference/go/openai/v1", "default go base url")
        try assertEqual(d.openCodeFastModel, "glm-5.3-flash", "default go fast model")
        try assertEqual(d.openCodeReviewModel, "glm-5.3", "default go review model")
        try assertTrue(!OpenCodeEndpointPreset.all.isEmpty, "presets non-empty")
    }

    static func testOpenCodeGoLowestReasoningEffortDefault() throws {
        let d = AppSettings()
        try assertEqual(d.openCodeReasoningEffort, .low, "default reasoning effort is low")
        try assertEqual(d.themeMode, .system, "default theme mode is system")
        try assertTrue(d.gentleCheckInsEnabled, "gentle check-ins enabled by default")
        try assertTrue(d.feishuSyncEnabled, "feishu sync enabled by default")

        let reqWithEffort = try OpenCodeGoClient.buildURLRequest(
            settings: d,
            apiKey: "sk-test",
            model: "glm-5.3-flash",
            systemPrompt: "sys",
            messages: [AIChatMessage(role: "user", content: "hello")],
            sessionId: "sess-low",
            includeReasoningEffort: true
        )
        let json1 = try JSONSerialization.jsonObject(with: reqWithEffort.httpBody!) as! [String: Any]
        try assertEqual(json1["reasoning_effort"] as? String, "low", "body includes reasoning_effort=low")

        let reqWithoutEffort = try OpenCodeGoClient.buildURLRequest(
            settings: d,
            apiKey: "sk-test",
            model: "kimi-k3",
            systemPrompt: "sys",
            messages: [AIChatMessage(role: "user", content: "hello")],
            sessionId: "sess-no",
            includeReasoningEffort: false
        )
        let json2 = try JSONSerialization.jsonObject(with: reqWithoutEffort.httpBody!) as! [String: Any]
        try assertTrue(json2["reasoning_effort"] == nil, "fallback omits reasoning_effort")
    }

    static func testPetdexCalmAnimationRowSemanticsAndHold() throws {
        // Remind must use friendly wave (Row 3), never crying Row 5
        try assertEqual(PetdexAtlasLayout.rowAndFPS(for: .remind).row, 3, "remind row is friendly wave")
        // Coding must use thoughtful companion (Row 8), never frantic running Row 7
        try assertEqual(PetdexAtlasLayout.rowAndFPS(for: .coding).row, 8, "coding row is calm thoughtful")
        // Dragging uses playful lifted pose (Row 4), never crying Row 5
        try assertEqual(PetdexAtlasLayout.rowAndFPS(for: .drag).row, 4, "drag row is lifted pose")

        try assertTrue(PetdexAtlasLayout.restHoldRange(for: .idle) != nil, "idle has calm rest hold")
        try assertTrue(PetdexAtlasLayout.restHoldRange(for: .coding) != nil, "coding has calm rest hold")
        try assertTrue(PetdexAtlasLayout.restHoldRange(for: .sleep) != nil, "sleep has calm rest hold")
        try assertTrue(PetdexAtlasLayout.restHoldRange(for: .walkRight) == nil, "walkRight has no rest hold")
    }

    static func testQuickCaptureDraftSessionPersistenceAndSnippet() throws {
        let empty = QuickCaptureDraftSession.empty()
        try assertTrue(!empty.hasUnfinishedContent, "empty session has no unfinished content")

        let draft = QuickCaptureDraftSession(
            sessionId: "sess-draft-1",
            draftInputText: "明天下午两点和设计评审一下首页改版，顺便买咖啡",
            conversation: [AIChatMessage(role: "user", content: "明天下午两点和设计评审一下首页改版")],
            stageRaw: "clarifying",
            planSummary: "有 1 个细节想确认",
            planPetAck: "评审后还需要补充什么吗？",
            clarificationQuestions: [AIClarificationQuestion(question: "想加进明天日程吗？", options: ["好呀", "先不用"])],
            selectedOptions: [0: "好呀"],
            drafts: [ParsedTaskDraft(title: "首页改版设计评审", bucket: .scheduled)],
            excludedDraftIndices: []
        )
        try assertTrue(draft.hasUnfinishedContent, "draft session has unfinished content")
        try assertTrue(draft.shortPreviewSnippet.hasSuffix("…"), "long draft snippet truncates cleanly")

        let data = try JSONEncoder().encode(draft)
        let decoded = try JSONDecoder().decode(QuickCaptureDraftSession.self, from: data)
        try assertEqual(decoded, draft, "draft session Codable round-trip")
    }

    static func testFeishuAgendaAndTasksJSONParsing() throws {
        let cal = Calendar(identifier: .gregorian)
        let now = OpenCodeGoClient.parseFlexibleDate("2026-11-30T10:00:00+08:00")!

        let agendaJSON = """
        {
          "ok": true,
          "identity": "user",
          "data": [
            {
              "event_id": "evt_1",
              "summary": "投放、商品&效率周会",
              "description": "会议室：35楼-洞庭湖",
              "self_rsvp_status": "accept",
              "app_link": "https://applink.feishu.cn/client/calendar/event/detail?key=1",
              "start_time": {"datetime": "2026-12-03T14:00:00+08:00"},
              "end_time": {"datetime": "2026-12-03T15:00:00+08:00"},
              "event_organizer": {"display_name": "青霞"},
              "vchat": {"meeting_url": "https://vc.feishu.cn/j/383611537"}
            },
            {
              "event_id": "evt_declined",
              "summary": "已拒绝的会",
              "self_rsvp_status": "decline",
              "start_time": {"datetime": "2026-12-03T16:00:00+08:00"},
              "end_time": {"datetime": "2026-12-03T17:00:00+08:00"}
            }
          ]
        }
        """
        let agendaItems = try FeishuSyncService.parseAgendaJSON(Data(agendaJSON.utf8), now: now, calendar: cal)
        try assertEqual(agendaItems.count, 1, "declined meeting skipped")
        try assertEqual(agendaItems[0].task.title, "投放、商品&效率周会", "event summary")
        try assertEqual(agendaItems[0].task.estimatedMinutes, 60, "event duration 60m")
        try assertTrue(agendaItems[0].task.isHardDeadline, "meeting is hard deadline")
        try assertEqual(agendaItems[0].meta.kind, .calendarEvent, "meta kind calendarEvent")
        try assertEqual(
            agendaItems[0].id,
            FeishuSyncService.deterministicUUID(for: "feishu-cal:evt_1"),
            "deterministic calendar UUID"
        )

        let tasksJSON = """
        {
          "ok": true,
          "identity": "user",
          "data": {
            "items": [
              {
                "guid": "task_1",
                "summary": "更新产研周会内容 https://qingmutec.feishu.cn/wiki/KpJiwqF7",
                "completed": false,
                "due_at": "2026-12-03T08:00:00+08:00",
                "url": "https://applink.feishu.cn/client/todo/detail?guid=task_1"
              },
              {
                "guid": "task_done",
                "summary": "已完成任务",
                "completed": true
              }
            ]
          }
        }
        """
        let taskItems = try FeishuSyncService.parseMyTasksJSON(Data(tasksJSON.utf8), now: now, calendar: cal)
        try assertEqual(taskItems.count, 1, "completed feishu task skipped")
        try assertEqual(taskItems[0].task.title, "更新产研周会内容", "inline URL cleaned from display title")
        try assertEqual(taskItems[0].meta.kind, .task, "meta kind task")
        try assertTrue(taskItems[0].meta.meetingURL == "https://qingmutec.feishu.cn/wiki/KpJiwqF7", "inline URL kept in meta")
    }

    static func testReminderEngineLivingPetCopyAndGentleToggle() throws {
        let cal = Calendar(identifier: .gregorian)
        let morning = cal.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 9, minute: 35))!
        var settings = AppSettings()
        settings.gentleCheckInsEnabled = false
        let engine = ReminderEngine()
        let res = engine.poll(
            tasks: [TaskItem(title: "测试任务", bucket: .today)],
            settings: settings,
            persona: PersonaConfig.defaults[0],
            env: NudgeEnvironment(secondsSinceLastInput: 10),
            appContext: .coding,
            now: morning,
            calendar: cal
        )
        try assertTrue(res.toDeliver.isEmpty, "casual check-ins suppressed when gentleCheckInsEnabled=false")

        let copy = LocalFallbackParser.offlineReminderCopy(
            for: "更新周报",
            minutesLeft: 10,
            persona: .gentle,
            appContext: .coding
        )
        try assertTrue(!copy.contains("提醒（"), "no robotic reminder prefix")
        try assertTrue(copy.contains("更新周报"), "includes task title naturally")
    }

    static func testFeishuEndedMeetingAutoCompletes() throws {
        let cal = Calendar(identifier: .gregorian)
        let now = OpenCodeGoClient.parseFlexibleDate("2026-11-30T15:00:00+08:00")!
        let agendaJSON = """
        {
          "ok": true,
          "identity": "user",
          "data": [
            {
              "event_id": "evt_ended",
              "summary": "上午已结束会议",
              "self_rsvp_status": "accept",
              "start_time": {"datetime": "2026-11-30T10:00:00+08:00"},
              "end_time": {"datetime": "2026-11-30T12:00:00+08:00"}
            },
            {
              "event_id": "evt_future",
              "summary": "下午未开始会议",
              "self_rsvp_status": "accept",
              "start_time": {"datetime": "2026-11-30T16:00:00+08:00"},
              "end_time": {"datetime": "2026-11-30T17:00:00+08:00"}
            }
          ]
        }
        """
        let items = try FeishuSyncService.parseAgendaJSON(Data(agendaJSON.utf8), now: now, calendar: cal)
        try assertEqual(items.count, 2, "parsed both meetings")
        try assertEqual(items[0].task.status, .done, "ended meeting defaults to done")
        try assertTrue(items[0].task.completedAt != nil, "ended meeting has completedAt")
        try assertEqual(items[1].task.status, .todo, "upcoming meeting stays todo")
        try assertTrue(items[1].task.completedAt == nil, "upcoming meeting has nil completedAt")
    }

    static func testClickDebouncerAndPetSpeechLibrary() throws {
        var clock = Date(timeIntervalSince1970: 5_000)
        let debouncer = ClickDebouncer(interval: 0.4, now: { clock })
        try assertEqual(debouncer.handleMouseUp(clickCount: 1), .waitForSingleConfirm, "arm single")
        try assertTrue(debouncer.pendingSingleClick, "pending after first click")
        try assertEqual(debouncer.handleMouseUp(clickCount: 2), .fireDoubleClick, "double cancels single")
        try assertTrue(!debouncer.pendingSingleClick, "pending cleared on double")
        try assertTrue(!debouncer.confirmSingleClickIfDue(at: clock.addingTimeInterval(1)), "no late single fire")

        clock = Date(timeIntervalSince1970: 6_000)
        let single = ClickDebouncer(interval: 0.5, now: { clock })
        _ = single.handleMouseUp(clickCount: 1)
        clock = clock.addingTimeInterval(0.5)
        try assertTrue(single.confirmSingleClickIfDue(at: clock), "confirm after interval")

        let line = PetSpeechLibrary.line(
            for: .popoverGreeting,
            persona: .gentle,
            context: PetSpeechLibrary.SpeechContext(openTodayCount: 1, nextTaskTitle: "散步", seed: "x")
        )
        try assertTrue(!line.isEmpty, "greeting non-empty")
        try assertTrue(line.count <= 40, "greeting short")
        try assertTrue(DoubleClickAction.petHead.settingsHint.contains("单击"), "settings hint mentions single click")
    }

    static func testReminderQueueDeliveryAndCatchUp() throws {
        let cal = Calendar(identifier: .gregorian)
        let due = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 10, minute: 0))!
        let now = due.addingTimeInterval(20)
        let a = TaskItem(title: "A", bucket: .today, dueAt: due)
        let b = TaskItem(title: "B", bucket: .today, dueAt: due.addingTimeInterval(-30))
        var settings = AppSettings()
        settings.gentleCheckInsEnabled = false
        settings.companionChatterFrequency = .quiet
        let engine = ReminderEngine()

        let first = engine.poll(
            tasks: [a, b],
            settings: settings,
            persona: PersonaConfig.defaults[0],
            env: NudgeEnvironment(secondsSinceLastInput: 8),
            now: now,
            calendar: cal
        )
        try assertEqual(first.toDeliver.count, 1, "one delivery per poll")
        try assertTrue(engine.queuedCount >= 1, "remainder queued")
        let key = first.toDeliver[0].deliveryKey
        engine.markDelivered(deliveryKey: key, at: now)
        try assertTrue(engine.isDelivered(key), "marked only after deliver")

        let late = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 11, minute: 5))!
        settings.gentleCheckInsEnabled = true
        settings.companionChatterFrequency = .occasional
        let engine2 = ReminderEngine()
        let suppressed = engine2.poll(
            tasks: [],
            settings: settings,
            persona: PersonaConfig.defaults[0],
            env: NudgeEnvironment(isFullscreenVideoOrPresentation: true, secondsSinceLastInput: 10),
            now: late,
            calendar: cal
        )
        try assertTrue(suppressed.toDeliver.isEmpty, "no bubble while fullscreen")
        try assertTrue(engine2.queuedCount > 0, "catch-up stays queued")
        let free = engine2.poll(
            tasks: [],
            settings: settings,
            persona: PersonaConfig.defaults[0],
            env: NudgeEnvironment(secondsSinceLastInput: 10),
            now: late.addingTimeInterval(2),
            calendar: cal
        )
        try assertEqual(free.toDeliver.count, 1, "speaks when free")
        try assertEqual(AppSettings().companionChatterFrequency, .occasional, "default occasional")
    }

    static func testUncompleteTaskUndo() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("deskpals-undo-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SQLiteStore(databaseURL: dir.appendingPathComponent("test.sqlite"))
        let task = TaskItem(title: "误点完成", bucket: .today)
        try store.upsertTask(task)
        try store.markTaskCompleted(task, source: "card")
        var fetched = try store.fetchAllTasks()
        try assertEqual(fetched.first?.status, .done, "completed")
        try store.uncompleteTask(task)
        fetched = try store.fetchAllTasks()
        try assertEqual(fetched.first?.status, .todo, "restored todo")
        try assertTrue(fetched.first?.completedAt == nil, "cleared completedAt")
        let logs = try store.fetchCompletionLogs()
        try assertEqual(logs.count, 0, "completion logs removed")
    }
}
