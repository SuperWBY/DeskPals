import Foundation
import ImageIO

public enum PetPackError: Error, LocalizedError {
    case manifestNotFound(URL)
    case invalidManifest(String)
    case missingRequiredState(String)
    case missingSpriteSheet(URL)

    public var errorDescription: String? {
        switch self {
        case .manifestNotFound(let url):
            return "未找到 manifest.json 或 pet.json：\(url.path)"
        case .invalidManifest(let msg):
            return "宠物包清单解析失败：\(msg)"
        case .missingRequiredState(let state):
            return "宠物包缺少核心必选动作：\(state)"
        case .missingSpriteSheet(let url):
            return "缺少精灵表图片：\(url.path)"
        }
    }
}

public struct ResolvedSpriteState: Equatable, Sendable {
    public var requestedState: PetAnimationState
    public var resolvedState: PetAnimationState
    public var spec: PetSpriteStateSpec
    public var sheetURL: URL
    public var atlasRow: Int?
    public var suggestedBadge: String?

    public init(
        requestedState: PetAnimationState,
        resolvedState: PetAnimationState,
        spec: PetSpriteStateSpec,
        sheetURL: URL,
        atlasRow: Int? = nil,
        suggestedBadge: String? = nil
    ) {
        self.requestedState = requestedState
        self.resolvedState = resolvedState
        self.spec = spec
        self.sheetURL = sheetURL
        self.atlasRow = atlasRow
        self.suggestedBadge = suggestedBadge
    }
}

/// Official Petdex / Hermes / Codex Pets atlas layout helper.
/// Grid: 8 columns × 9 rows (V1, 1536×1872) or 8 columns × 11 rows (V2, 1536×2288), cell 192×208.
public enum PetdexAtlasLayout {
    public static let columns = 8
    public static let defaultCellWidth = 192
    public static let defaultCellHeight = 208

    public static func inferRowCount(width: Int, height: Int, manifestVersion: Int?) -> Int {
        guard width > 0, height > 0 else {
            return (manifestVersion ?? 1) >= 2 ? 11 : 9
        }
        let ratio = Double(height) / Double(width)
        // V2 is 2288 / 1536 = 1.4896; V1 is 1872 / 1536 = 1.21875
        if ratio > 1.35 {
            return 11
        }
        return 9
    }

    /// Maps DeskPals animation states onto the 9 core Petdex sprite rows (0..8),
    /// tuned for calm, situation-aware companion behavior (no frantic running or crying on normal tasks).
    public static func rowAndFPS(for state: PetAnimationState) -> (row: Int, fps: Double, loop: Bool) {
        switch state {
        case .idle, .peekSide:
            return (0, 4.5, true)   // calm breathing / gentle blink
        case .sitEdge:
            return (0, 4.0, true)   // relaxed edge perch
        case .walkRight, .walk:
            return (1, 10.0, true)  // stroll right
        case .walkLeft:
            return (2, 10.0, true)  // stroll left
        case .hover:
            return (3, 6.5, false)  // warm single wave on hover
        case .remind:
            return (3, 5.5, true)   // friendly waving to get attention (never crying!)
        case .happy, .jump:
            return (4, 8.5, false)  // joyful hop
        case .drag:
            return (4, 4.5, false)  // playful lifted pose
        case .poke:
            return (5, 6.0, false)  // brief cute pout only when rapidly poked
        case .sleep, .media:
            return (6, 3.2, true)   // peaceful resting / sleepy
        case .writing:
            return (6, 4.0, true)   // quiet peaceful company while writing
        case .coding, .browser:
            return (8, 4.5, true)   // thoughtful / curious companion
        }
    }

    /// Natural stillness hold between loop cycles so the pet breathes and rests like a real pet
    /// instead of looping non-stop like a hyperactive GIF.
    public static func restHoldRange(for state: PetAnimationState) -> ClosedRange<TimeInterval>? {
        switch state {
        case .idle, .peekSide:
            return 2.8...5.2
        case .sitEdge:
            return 3.8...6.5
        case .coding:
            return 3.5...6.0
        case .writing:
            return 4.0...6.5
        case .browser:
            return 3.2...5.5
        case .media, .sleep:
            return 5.0...8.5
        case .remind:
            return 2.4...3.6
        case .walk, .walkLeft, .walkRight, .jump, .happy, .hover, .drag, .poke:
            return nil
        }
    }

    /// Computes clockwise 16-direction sector starting from North (+Y in AppKit coordinates).
    /// Row 9 cols 0..7 = N, NNE, NE, ENE, E, ESE, SE, SSE
    /// Row 10 cols 0..7 = S, SSW, SW, WSW, W, WNW, NW, NNW
    public static func lookSector(dx: Double, dy: Double) -> (row: Int, col: Int, sector: Int) {
        var rad = atan2(dx, dy)
        if rad < 0 { rad += 2.0 * .pi }
        let sector = Int((rad / (.pi / 8.0)).rounded()) % 16
        let row = 9 + (sector / 8)
        let col = sector % 8
        return (row, col, sector)
    }
}

/// Discovers, validates, imports, and resolves both `.petpack` and Hermes/Codex/Petdex (`pet.json`) packages.
public final class PetPackLoader: @unchecked Sendable {
    public let userPetPacksDirectory: URL
    public let sharedHermesPetsDirectory: URL
    private let decoder = JSONDecoder()

    public init(userPetPacksDirectory: URL? = nil, sharedHermesPetsDirectory: URL? = nil) {
        if let userPetPacksDirectory {
            self.userPetPacksDirectory = userPetPacksDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.userPetPacksDirectory = appSupport
                .appendingPathComponent("DeskPals", isDirectory: true)
                .appendingPathComponent("PetPacks", isDirectory: true)
        }
        if let sharedHermesPetsDirectory {
            self.sharedHermesPetsDirectory = sharedHermesPetsDirectory
        } else {
            self.sharedHermesPetsDirectory = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".hermes/pets", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.userPetPacksDirectory, withIntermediateDirectories: true)
    }

    public func loadAllPacks(
        additionalSearchDirectories: [URL] = [],
        scanSystemAgentDirectories: Bool = true,
        includeBuiltInFallbackOnlyWhenEmpty: Bool = true
    ) -> [LoadedPetPack] {
        var agentSearchDirs: [(URL, Bool, String)] = []

        // 1. Local Hermes / Codex / Petdex agent directories & user packs (true animated spritesheets)
        if scanSystemAgentDirectories {
            let home = FileManager.default.homeDirectoryForCurrentUser
            agentSearchDirs.append((sharedHermesPetsDirectory, false, "Hermes"))
            agentSearchDirs.append((home.appendingPathComponent(".codex/pets", isDirectory: true), false, "Codex"))
            agentSearchDirs.append((home.appendingPathComponent(".petdex/pets", isDirectory: true), false, "Petdex"))
        }
        agentSearchDirs.append((userPetPacksDirectory, false, "已安装"))

        var builtInSearchDirs: [(URL, Bool, String)] = []
        for dir in additionalSearchDirectories {
            builtInSearchDirs.append((dir, true, "内置"))
        }
        if let resURL = Bundle.main.resourceURL {
            builtInSearchDirs.append((resURL.appendingPathComponent("PetPacks", isDirectory: true), true, "内置"))
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        builtInSearchDirs.append((cwd.appendingPathComponent("Resources/PetPacks", isDirectory: true), true, "内置"))

        var seenIds = Set<String>()
        var packs: [LoadedPetPack] = []

        func scan(_ dirs: [(URL, Bool, String)]) {
            for (dir, isBuiltIn, sourceLabel) in dirs {
                guard let children = try? FileManager.default.contentsOfDirectory(
                    at: dir,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }

                for item in children {
                    let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    guard isDir else { continue }
                    if let loaded = try? loadPack(at: item, isBuiltIn: isBuiltIn, sourceLabel: sourceLabel),
                       !seenIds.contains(loaded.id) {
                        seenIds.insert(loaded.id)
                        packs.append(loaded)
                    }
                }
            }
        }

        scan(agentSearchDirs)
        if !includeBuiltInFallbackOnlyWhenEmpty || packs.isEmpty {
            scan(builtInSearchDirs)
        }

        // Sort: V2/Petdex true animated packs & preferred characters near the top
        let preferredOrder = [
            "lulu-capybara-2", "roubao", "pet-package-zhizhi3-0", "cache-capy", "nukey",
            "lulu-capybara", "zhizhi"
        ]
        return packs.sorted { lhs, rhs in
            if lhs.format.isPetdexAtlas != rhs.format.isPetdexAtlas {
                return lhs.format.isPetdexAtlas && !rhs.format.isPetdexAtlas
            }
            let li = preferredOrder.firstIndex(of: lhs.id) ?? Int.max
            let ri = preferredOrder.firstIndex(of: rhs.id) ?? Int.max
            if li != ri { return li < ri }
            return lhs.manifest.name.localizedCompare(rhs.manifest.name) == .orderedAscending
        }
    }

    public func loadPack(at directoryURL: URL, isBuiltIn: Bool = false, sourceLabel: String = "已安装") throws -> LoadedPetPack {
        let petJsonURL = directoryURL.appendingPathComponent("pet.json")
        if FileManager.default.fileExists(atPath: petJsonURL.path) {
            return try loadPetdexPack(at: directoryURL, petJsonURL: petJsonURL, isBuiltIn: isBuiltIn, sourceLabel: sourceLabel)
        }

        let manifestURL = directoryURL.appendingPathComponent("manifest.json")
        if FileManager.default.fileExists(atPath: manifestURL.path) {
            return try loadDeskPalsPack(at: directoryURL, manifestURL: manifestURL, isBuiltIn: isBuiltIn, sourceLabel: sourceLabel)
        }

        throw PetPackError.manifestNotFound(directoryURL)
    }

    private func loadDeskPalsPack(at directoryURL: URL, manifestURL: URL, isBuiltIn: Bool, sourceLabel: String) throws -> LoadedPetPack {
        let data = try Data(contentsOf: manifestURL)
        let manifest: PetPackManifest
        do {
            manifest = try decoder.decode(PetPackManifest.self, from: data)
        } catch {
            throw PetPackError.invalidManifest(error.localizedDescription)
        }

        for required in [PetAnimationState.idle, .drag, .happy, .remind] {
            guard let spec = manifest.states[required.rawValue] else {
                throw PetPackError.missingRequiredState(required.rawValue)
            }
            let sheetURL = directoryURL.appendingPathComponent(spec.sheet)
            guard FileManager.default.fileExists(atPath: sheetURL.path) else {
                throw PetPackError.missingSpriteSheet(sheetURL)
            }
        }

        let previewURL = directoryURL.appendingPathComponent("preview.png")
        return LoadedPetPack(
            manifest: manifest,
            rootURL: directoryURL,
            previewURL: previewURL,
            isBuiltIn: isBuiltIn,
            format: .deskPalsMultiSheet,
            sourceLabel: sourceLabel,
            atlasURL: nil
        )
    }

    private func loadPetdexPack(at directoryURL: URL, petJsonURL: URL, isBuiltIn: Bool, sourceLabel: String) throws -> LoadedPetPack {
        let data = try Data(contentsOf: petJsonURL)
        let petJSON: PetdexPetJSON
        do {
            petJSON = try decoder.decode(PetdexPetJSON.self, from: data)
        } catch {
            throw PetPackError.invalidManifest(error.localizedDescription)
        }

        let sheetURL = try resolvePetdexSpritesheetURL(in: directoryURL, preferredPath: petJSON.spritesheetPath)
        let dims = Self.readImagePixelDimensions(at: sheetURL)
        let rows = PetdexAtlasLayout.inferRowCount(
            width: dims?.width ?? 1536,
            height: dims?.height ?? ((petJSON.spriteVersionNumber ?? 1) >= 2 ? 2288 : 1872),
            manifestVersion: petJSON.spriteVersionNumber
        )
        let cols = PetdexAtlasLayout.columns
        let cellW = max(1, (dims?.width ?? (cols * PetdexAtlasLayout.defaultCellWidth)) / cols)
        let cellH = max(1, (dims?.height ?? (rows * PetdexAtlasLayout.defaultCellHeight)) / rows)
        let supportsLook = rows >= 11

        let manifest = PetPackManifest(
            schemaVersion: rows >= 11 ? 2 : 1,
            id: petJSON.id,
            name: petJSON.displayName,
            author: sourceLabel,
            version: rows >= 11 ? "V2" : "V1",
            description: petJSON.description ?? "\(sourceLabel) 逐帧动态宠物（\(rows) 组动作\(supportsLook ? " + 16 方向鼠标追视" : "")）",
            renderMode: "smooth",
            frameSize: PetFrameSize(width: cellW, height: cellH),
            defaultScale: 112.0 / Double(max(cellW, cellH)),
            anchor: PetAnchorConfig(),
            states: [:]
        )

        let previewCandidate = directoryURL.appendingPathComponent("preview.png")
        let previewURL = FileManager.default.fileExists(atPath: previewCandidate.path) ? previewCandidate : sheetURL

        return LoadedPetPack(
            manifest: manifest,
            rootURL: directoryURL,
            previewURL: previewURL,
            isBuiltIn: isBuiltIn,
            format: .petdexAtlas(
                columns: cols,
                rows: rows,
                cellWidth: cellW,
                cellHeight: cellH,
                supports16DirLook: supportsLook
            ),
            sourceLabel: sourceLabel,
            atlasURL: sheetURL
        )
    }

    private func resolvePetdexSpritesheetURL(in directoryURL: URL, preferredPath: String?) throws -> URL {
        var candidates: [String] = []
        if let preferredPath, !preferredPath.isEmpty {
            candidates.append(preferredPath)
        }
        candidates.append(contentsOf: ["spritesheet.webp", "spritesheet.png", "sprite.webp", "sprite.png", "sprite-v2.webp"])
        for rel in candidates {
            let url = directoryURL.appendingPathComponent(rel)
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        throw PetPackError.missingSpriteSheet(directoryURL.appendingPathComponent(preferredPath ?? "spritesheet.webp"))
    }

    public static func readImagePixelDimensions(at url: URL) -> (width: Int, height: Int)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else {
            return nil
        }
        return (w, h)
    }

    public func importPack(from sourceURL: URL) throws -> LoadedPetPack {
        let validated = try loadPack(at: sourceURL, isBuiltIn: false, sourceLabel: "已安装")
        let ext = validated.format.isPetdexAtlas ? "" : ".petpack"
        let folderName = validated.id.hasSuffix(".petpack") || ext.isEmpty ? validated.id : "\(validated.id)\(ext)"
        let destURL = userPetPacksDirectory.appendingPathComponent(folderName, isDirectory: true)
        if FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destURL)
        return try loadPack(at: destURL, isBuiltIn: false, sourceLabel: "已安装")
    }

    /// Resolves any PetAnimationState for both Petdex Atlas and legacy multi-sheet `.petpack`.
    public func resolveState(_ state: PetAnimationState, in pack: LoadedPetPack) -> ResolvedSpriteState {
        if case .petdexAtlas = pack.format, let atlasURL = pack.atlasURL {
            let mapping = PetdexAtlasLayout.rowAndFPS(for: state)
            let spec = PetSpriteStateSpec(
                sheet: atlasURL.lastPathComponent,
                frames: PetdexAtlasLayout.columns,
                fps: mapping.fps,
                loop: mapping.loop
            )
            return ResolvedSpriteState(
                requestedState: state,
                resolvedState: state,
                spec: spec,
                sheetURL: atlasURL,
                atlasRow: mapping.row,
                suggestedBadge: defaultBadge(for: state)
            )
        }

        if let spec = pack.manifest.states[state.rawValue] {
            let url = pack.rootURL.appendingPathComponent(spec.sheet)
            if FileManager.default.fileExists(atPath: url.path) {
                return ResolvedSpriteState(
                    requestedState: state,
                    resolvedState: state,
                    spec: spec,
                    sheetURL: url,
                    atlasRow: nil,
                    suggestedBadge: defaultBadge(for: state)
                )
            }
        }

        // Legacy `.petpack` Fallback Matrix
        let candidates: [(PetAnimationState, String?)]
        switch state {
        case .coding, .writing:
            candidates = [(.coding, "⌨️"), (.idle, "💡")]
        case .browser, .hover:
            candidates = [(.hover, "✨"), (.idle, nil)]
        case .media, .sleep:
            candidates = [(.sleep, "💤"), (.idle, "💤")]
        case .sitEdge, .peekSide, .walk, .walkLeft, .walkRight:
            candidates = [(.walk, nil), (.idle, nil)]
        case .jump, .happy:
            candidates = [(.happy, "🎉"), (.idle, "❤️")]
        case .poke:
            candidates = [(.happy, "❗"), (.idle, "❗")]
        case .drag, .remind, .idle:
            candidates = [(.idle, nil)]
        }

        for (candidate, badge) in candidates {
            if let spec = pack.manifest.states[candidate.rawValue] {
                let url = pack.rootURL.appendingPathComponent(spec.sheet)
                if FileManager.default.fileExists(atPath: url.path) {
                    return ResolvedSpriteState(
                        requestedState: state,
                        resolvedState: candidate,
                        spec: spec,
                        sheetURL: url,
                        atlasRow: nil,
                        suggestedBadge: badge
                    )
                }
            }
        }

        let idleSpec = pack.manifest.states[PetAnimationState.idle.rawValue]!
        return ResolvedSpriteState(
            requestedState: state,
            resolvedState: .idle,
            spec: idleSpec,
            sheetURL: pack.rootURL.appendingPathComponent(idleSpec.sheet),
            atlasRow: nil,
            suggestedBadge: nil
        )
    }

    private func defaultBadge(for state: PetAnimationState) -> String? {
        switch state {
        case .happy: return "❤️"
        case .sleep: return "💤"
        case .remind: return "🔔"
        case .poke: return "❗"
        default: return nil
        }
    }
}
