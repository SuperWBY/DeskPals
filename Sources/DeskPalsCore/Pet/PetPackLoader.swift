import Foundation

public enum PetPackError: Error, LocalizedError {
    case manifestNotFound(URL)
    case invalidManifest(String)
    case missingRequiredState(String)
    case missingSpriteSheet(URL)

    public var errorDescription: String? {
        switch self {
        case .manifestNotFound(let url):
            return "未找到 manifest.json：\(url.path)"
        case .invalidManifest(let msg):
            return "manifest.json 解析失败：\(msg)"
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
    public var suggestedBadge: String?
}

/// Discovers, validates, imports, and resolves `.petpack` bundles with fallback support.
public final class PetPackLoader: @unchecked Sendable {
    public let userPetPacksDirectory: URL
    private let decoder = JSONDecoder()

    public init(userPetPacksDirectory: URL? = nil) {
        if let userPetPacksDirectory {
            self.userPetPacksDirectory = userPetPacksDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.userPetPacksDirectory = appSupport
                .appendingPathComponent("DeskPals", isDirectory: true)
                .appendingPathComponent("PetPacks", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.userPetPacksDirectory, withIntermediateDirectories: true)
    }

    /// Discovers built-in packs from Bundle.main/Contents/Resources/PetPacks (or dev fallback paths)
    /// plus user-imported packs from Application Support.
    public func loadAllPacks(additionalSearchDirectories: [URL] = []) -> [LoadedPetPack] {
        var searchDirs: [(URL, Bool)] = []

        if let resURL = Bundle.main.resourceURL {
            searchDirs.append((resURL.appendingPathComponent("PetPacks", isDirectory: true), true))
        }
        for dir in additionalSearchDirectories {
            searchDirs.append((dir, true))
        }

        // Dev fallback when running via `swift run` or `swift test`
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        searchDirs.append((cwd.appendingPathComponent("Resources/PetPacks", isDirectory: true), true))

        searchDirs.append((userPetPacksDirectory, false))

        var seenIds = Set<String>()
        var packs: [LoadedPetPack] = []

        for (dir, isBuiltIn) in searchDirs {
            guard let children = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }

            for item in children where item.pathExtension == "petpack" {
                if let loaded = try? loadPack(at: item, isBuiltIn: isBuiltIn), !seenIds.contains(loaded.id) {
                    seenIds.insert(loaded.id)
                    packs.append(loaded)
                }
            }
        }

        // Keep preferred order for built-ins
        let preferredOrder = ["lulu-capybara", "roubao", "zhizhi", "cache-capy"]
        return packs.sorted { lhs, rhs in
            let li = preferredOrder.firstIndex(of: lhs.id) ?? Int.max
            let ri = preferredOrder.firstIndex(of: rhs.id) ?? Int.max
            if li != ri { return li < ri }
            return lhs.manifest.name.localizedCompare(rhs.manifest.name) == .orderedAscending
        }
    }

    public func loadPack(at directoryURL: URL, isBuiltIn: Bool = false) throws -> LoadedPetPack {
        let manifestURL = directoryURL.appendingPathComponent("manifest.json")
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw PetPackError.manifestNotFound(manifestURL)
        }
        let data = try Data(contentsOf: manifestURL)
        let manifest: PetPackManifest
        do {
            manifest = try decoder.decode(PetPackManifest.self, from: data)
        } catch {
            throw PetPackError.invalidManifest(error.localizedDescription)
        }

        // Minimum required states: idle, drag, happy, remind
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
        return LoadedPetPack(manifest: manifest, rootURL: directoryURL, previewURL: previewURL, isBuiltIn: isBuiltIn)
    }

    public func importPack(from sourceURL: URL) throws -> LoadedPetPack {
        let validated = try loadPack(at: sourceURL, isBuiltIn: false)
        let destURL = userPetPacksDirectory.appendingPathComponent("\(validated.id).petpack", isDirectory: true)
        if FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destURL)
        return try loadPack(at: destURL, isBuiltIn: false)
    }

    /// Resolves any PetAnimationState using the Fallback Matrix defined in DESIGN.md.
    public func resolveState(_ state: PetAnimationState, in pack: LoadedPetPack) -> ResolvedSpriteState {
        if let spec = pack.manifest.states[state.rawValue] {
            let url = pack.rootURL.appendingPathComponent(spec.sheet)
            if FileManager.default.fileExists(atPath: url.path) {
                return ResolvedSpriteState(
                    requestedState: state,
                    resolvedState: state,
                    spec: spec,
                    sheetURL: url,
                    suggestedBadge: defaultBadge(for: state)
                )
            }
        }

        // Fallback Matrix
        let candidates: [(PetAnimationState, String?)]
        switch state {
        case .coding, .writing:
            candidates = [(.coding, "⌨️"), (.idle, "💡")]
        case .browser, .hover:
            candidates = [(.hover, "✨"), (.idle, nil)]
        case .media, .sleep:
            candidates = [(.sleep, "💤"), (.idle, "💤")]
        case .sitEdge, .peekSide, .walk:
            candidates = [(.idle, nil)]
        case .poke:
            candidates = [(.happy, "❗"), (.idle, "❗")]
        case .happy:
            candidates = [(.happy, "🎉"), (.idle, "❤️")]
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
