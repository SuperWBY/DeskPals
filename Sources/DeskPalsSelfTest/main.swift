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
            ("testAppSettingsDefaultOpenCodeGoEndpoint", testAppSettingsDefaultOpenCodeGoEndpoint)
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
}
