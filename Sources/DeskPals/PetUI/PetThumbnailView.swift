import AppKit
import DeskPalsCore
import ImageIO
import SwiftUI

/// Renders a clean cropped thumbnail for any LoadedPetPack (either standalone preview.png
/// or Row 0 Col 0 of a Petdex spritesheet atlas), cached in memory.
struct PetThumbnailView: View {
    let pack: LoadedPetPack
    let size: CGFloat

    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(pack.manifest.prefersSmoothRendering ? .high : .none)
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "pawprint")
                    .foregroundColor(.secondary)
            }
        }
        .frame(width: size, height: size)
        .onAppear(perform: load)
        .onChange(of: pack.id) { _, _ in load() }
    }

    private func load() {
        image = PetThumbnailCache.shared.thumbnail(for: pack)
    }
}

final class PetThumbnailCache {
    static let shared = PetThumbnailCache()
    private var cache: [String: NSImage] = [:]

    func thumbnail(for pack: LoadedPetPack) -> NSImage? {
        if let existing = cache[pack.id] {
            return existing
        }

        switch pack.format {
        case .deskPalsMultiSheet:
            if let img = NSImage(contentsOf: pack.previewURL) {
                cache[pack.id] = img
                return img
            }
            return nil

        case .petdexAtlas(_, _, let cw, let ch, _):
            guard let atlasURL = pack.atlasURL,
                  let src = CGImageSourceCreateWithURL(atlasURL as CFURL, nil),
                  let cg = CGImageSourceCreateImageAtIndex(src, 0, nil),
                  let cropped = cg.cropping(to: CGRect(x: 0, y: 0, width: cw, height: ch)) else {
                return nil
            }
            let img = NSImage(cgImage: cropped, size: NSSize(width: cw, height: ch))
            cache[pack.id] = img
            return img
        }
    }
}
