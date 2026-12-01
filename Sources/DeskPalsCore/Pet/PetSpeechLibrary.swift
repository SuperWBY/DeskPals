import Foundation

/// Built-in first-person lines for 噜噜 — used when AI is offline / times out.
public enum PetSpeechLibrary {
    public enum Moment: String, Sendable {
        case pokeInteract
        case popoverGreeting
        case morning
        case afternoon
        case evening
        case idleCheckIn
        case taskComplete
        case pinned
        case undatedNudge
        case inboxNudge
    }

    public static func line(
        for moment: Moment,
        persona: PersonaPresetType,
        context: SpeechContext = SpeechContext(),
        recentLines: [String] = []
    ) -> String {
        let candidates = lines(for: moment, persona: persona, context: context)
        let fresh = candidates.filter { candidate in
            !recentLines.contains(where: { recent in
                recent == candidate || (recent.count > 6 && candidate.contains(String(recent.prefix(6))))
            })
        }
        let pool = fresh.isEmpty ? candidates : fresh
        guard !pool.isEmpty else { return fallback(for: moment, persona: persona) }
        let idx = abs(stableHash("\(moment.rawValue)|\(context.seed)|\(recentLines.count)")) % pool.count
        return pool[idx]
    }

    public struct SpeechContext: Equatable, Sendable {
        public var openTodayCount: Int
        public var doneTodayCount: Int
        public var nextTaskTitle: String?
        public var completedTitle: String?
        public var hour: Int
        public var seed: String

        public init(
            openTodayCount: Int = 0,
            doneTodayCount: Int = 0,
            nextTaskTitle: String? = nil,
            completedTitle: String? = nil,
            hour: Int = 12,
            seed: String = UUID().uuidString
        ) {
            self.openTodayCount = openTodayCount
            self.doneTodayCount = doneTodayCount
            self.nextTaskTitle = nextTaskTitle
            self.completedTitle = completedTitle
            self.hour = hour
            self.seed = seed
        }
    }

    private static func lines(for moment: Moment, persona: PersonaPresetType, context: SpeechContext) -> [String] {
        switch moment {
        case .pokeInteract:
            switch persona {
            case .gentle, .custom:
                return ["蹭蹭～我在这儿陪你。", "嘿嘿，被你发现啦。", "嗯嗯，我听着呢～", "摸摸头，今天也慢慢来。"]
            case .energetic:
                return ["呀！被戳到开心按钮～", "嗨嗨！一起来加油吧！", "蹭蹭蹭，元气满满！"]
            case .sharp:
                return ["别戳啦，怪痒的～", "行啦行啦，我看着呢。", "嗯，人还在，活的。"]
            case .minimal:
                return ["在。", "嗯。", "收到。"]
            }
        case .popoverGreeting:
            let next = context.nextTaskTitle.map { "「\($0)」" } ?? "手头小事"
            if context.openTodayCount == 0 {
                return [
                    "今天好清静呀，想到什么跟我说一声～",
                    "桌面空空的，我陪你发会儿呆也好。",
                    "忙完啦？那我守着你歇一会儿。"
                ]
            }
            if context.doneTodayCount > 0 {
                return [
                    "你已经做完 \(context.doneTodayCount) 件啦，真棒。接下来要不要看看\(next)？",
                    "我帮你收好了今日进度～想先动\(next)的话，点一下就好。",
                    "慢慢来就好。\(next)我帮你记着。"
                ]
            }
            return [
                "我在这儿陪你。今天想先看看\(next)吗？",
                "轻声问一句：\(next)要不要现在动动手？",
                "今日还有几件小事，我帮你看着，不催你。"
            ]
        case .morning:
            if let t = context.nextTaskTitle {
                return ["早呀～我蹲好啦。待会儿要不要先看看「\(t)」？", "早安。阳光刚好，我们慢慢开始就好。"]
            }
            return ["早呀～今天桌面好清净，想到什么随时跟我说～", "早上好。我在这儿，不急。"]
        case .afternoon:
            let focus = context.nextTaskTitle.map { "「\($0)」" } ?? "手头那件小事"
            return ["忙了一阵子记得喝口水～顺便看看\(focus)？", "下午好。歇口气，我还陪着你。"]
        case .evening:
            if context.openTodayCount > 0 {
                return ["天色暗下来啦～还有 \(context.openTodayCount) 件没收尾，做不完我帮你挪到明天～", "晚上啦，剩下的我帮你看着，安心休息。"]
            }
            return ["今晚收工啦，辛苦了。", "天黑了，陪你收个尾就好。"]
        case .idleCheckIn:
            return ["我在呢，不打扰，就是看你一眼。", "停一会儿也好，肩膀放松一下～", "嗯嗯，节奏刚刚好。"]
        case .taskComplete:
            if let title = context.completedTitle {
                if context.openTodayCount == 0 {
                    return ["「\(title)」搞定！今日安排都清完啦，好好歇会儿～"]
                }
                return ["搞定「\(title)」！还剩 \(context.openTodayCount) 件，不急～", "「\(title)」收好啦，我给你点个赞。"]
            }
            return ["又前进一小步，真棒。", "搞定一件！我记下啦。"]
        case .pinned:
            return ["我先待在这儿。", "好，我就守在这个位置。", "钉好啦，不乱跑～"]
        case .undatedNudge:
            if let t = context.nextTaskTitle {
                return ["「\(t)」还没定时间，想到的时候跟我说一声就好。", "有空的话，要不要给「\(t)」找个小空档？"]
            }
            return ["有几件没标时间的小事，我帮你记着，不催。"]
        case .inboxNudge:
            if let t = context.nextTaskTitle {
                return ["随手记里还有「\(t)」，哪天顺手排一下也行～", "「\(t)」我帮你收在口袋里了。"]
            }
            return ["随手记里有几件小事，想起来再排也完全没问题。"]
        }
    }

    private static func fallback(for moment: Moment, persona: PersonaPresetType) -> String {
        switch moment {
        case .pokeInteract: return persona == .sharp ? "别戳啦～" : "蹭蹭你～"
        case .popoverGreeting: return "我在这儿陪你。"
        case .morning: return "早呀～"
        case .afternoon: return "下午好～"
        case .evening: return "晚上好～"
        case .idleCheckIn: return "我在呢。"
        case .taskComplete: return "搞定啦！"
        case .pinned: return "我先待在这儿。"
        case .undatedNudge, .inboxNudge: return "有空再看也没关系～"
        }
    }

    private static func stableHash(_ s: String) -> Int {
        var h = 0
        for scalar in s.unicodeScalars {
            h = (h &* 31) &+ Int(scalar.value)
        }
        return h
    }
}
