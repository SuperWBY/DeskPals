import Foundation

public enum PetdexCatalogError: Error, LocalizedError {
    case invalidURL
    case downloadFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Petdex 下载链接无效。"
        case .downloadFailed(let msg):
            return "下载失败：\(msg)"
        }
    }
}

/// Fetches, caches, searches, and installs animated pets from the public Petdex registry (https://petdex.dev/api/manifest).
public final class PetdexCatalogClient: @unchecked Sendable {
    public static let manifestURL = URL(string: "https://petdex.dev/api/manifest")!
    public let cacheFileURL: URL
    private let session: URLSession
    private let cacheTTLSeconds: TimeInterval = 24 * 60 * 60

    public init(cacheFileURL: URL? = nil, timeoutSeconds: TimeInterval = 30) {
        if let cacheFileURL {
            self.cacheFileURL = cacheFileURL
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            self.cacheFileURL = caches
                .appendingPathComponent("DeskPals", isDirectory: true)
                .appendingPathComponent("petdex-manifest.json")
        }
        try? FileManager.default.createDirectory(at: self.cacheFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = timeoutSeconds
        config.timeoutIntervalForResource = timeoutSeconds + 15
        self.session = URLSession(configuration: config)
    }

    public func fetchCatalog(forceRefresh: Bool = false) async throws -> PetdexCatalogResponse {
        if !forceRefresh,
           let attrs = try? FileManager.default.attributesOfItem(atPath: cacheFileURL.path),
           let modified = attrs[.modificationDate] as? Date,
           Date().timeIntervalSince(modified) < cacheTTLSeconds,
           let data = try? Data(contentsOf: cacheFileURL),
           let cached = try? JSONDecoder().decode(PetdexCatalogResponse.self, from: data) {
            return cached
        }

        let (data, resp) = try await session.data(from: Self.manifestURL)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw PetdexCatalogError.downloadFailed("HTTP \(http.statusCode)")
        }
        let decoded = try JSONDecoder().decode(PetdexCatalogResponse.self, from: data)
        try? data.write(to: cacheFileURL, options: .atomic)
        return decoded
    }

    public func search(query: String, in pets: [PetdexCatalogEntry], limit: Int = 60) -> [PetdexCatalogEntry] {
        let featuredSlugs = [
            "lulu-capybara-2", "roubao", "pet-package-zhizhi3-0",
            "cache-capy", "nukey", "boxcat", "byte-bunny", "daemon-dumpling", "cosmo"
        ]

        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty {
            var ordered: [PetdexCatalogEntry] = []
            var seen = Set<String>()
            for slug in featuredSlugs {
                if let match = pets.first(where: { $0.slug == slug }) {
                    ordered.append(match)
                    seen.insert(match.slug)
                }
            }
            for item in pets where !seen.contains(item.slug) {
                ordered.append(item)
                if ordered.count >= limit { break }
            }
            return Array(ordered.prefix(limit))
        }

        let filtered = pets.filter {
            $0.slug.lowercased().contains(q)
                || $0.displayName.lowercased().contains(q)
                || ($0.submittedBy?.lowercased().contains(q) ?? false)
                || ($0.kind?.lowercased().contains(q) ?? false)
        }
        return Array(filtered.prefix(limit))
    }

    public func install(entry: PetdexCatalogEntry, into userPetsDirectory: URL) async throws -> URL {
        guard let sheetURL = URL(string: entry.spritesheetUrl) else {
            throw PetdexCatalogError.invalidURL
        }
        let (sheetData, resp) = try await session.data(from: sheetURL)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw PetdexCatalogError.downloadFailed("HTTP \(http.statusCode)")
        }

        let ext = sheetURL.pathExtension.isEmpty ? "webp" : sheetURL.pathExtension.lowercased()
        let sheetFileName = "spritesheet.\(ext)"
        let destDir = userPetsDirectory.appendingPathComponent(entry.slug, isDirectory: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)

        let destSheetURL = destDir.appendingPathComponent(sheetFileName)
        try sheetData.write(to: destSheetURL, options: .atomic)

        let dims = PetPackLoader.readImagePixelDimensions(at: destSheetURL)
        let actualRows = PetdexAtlasLayout.inferRowCount(
            width: dims?.width ?? 1536,
            height: dims?.height ?? 1872,
            manifestVersion: entry.spriteVersionNumber
        )

        let petJSON = PetdexPetJSON(
            id: entry.slug,
            displayName: entry.displayName,
            description: "来自 Petdex（作者：\(entry.submittedBy ?? "Community") · \(actualRows >= 11 ? "V2 16向追视" : "V1 9态逐帧")）",
            spriteVersionNumber: actualRows >= 11 ? 2 : 1,
            spritesheetPath: sheetFileName
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let jsonData = try enc.encode(petJSON)
        try jsonData.write(to: destDir.appendingPathComponent("pet.json"), options: .atomic)

        return destDir
    }
}
