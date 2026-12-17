import SwiftUI
import UIKit
import ImageIO
import YumeDomain

struct GameGridItem: View {
    let game: ImportedGame
    var artworkURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            GameArtworkView(game: game, artworkURL: artworkURL)
                .aspectRatio(16 / 10, contentMode: .fit)
                .frame(minHeight: 96)

            Text(game.title)
                .font(.headline)
                .lineLimit(2)

            HStack(spacing: 6) {
                Text(game.engine.displayName)
                    .font(.caption)
                    .lineLimit(1)
                Spacer(minLength: 4)
                CompatibilityBadge(status: game.compatibilityStatus, compact: true)
            }
            .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(.background, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(.primary.opacity(0.06), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
        .accessibilityElement(children: .combine)
    }
}

struct GameListItem: View {
    let game: ImportedGame
    var artworkURL: URL?

    var body: some View {
        HStack(spacing: 14) {
            GameArtworkView(game: game, artworkURL: artworkURL)
                .frame(width: 88, height: 55)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 6) {
                Text(game.title)
                    .font(.headline)
                    .lineLimit(2)
                Text(game.engine.displayName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                CompatibilityBadge(status: game.compatibilityStatus, compact: false)
            }

            Spacer(minLength: 8)

            Text(game.installedByteCount, format: .byteCount(style: .file))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

// A layered night landscape also serves as a deterministic cover for
// projects distributed without artwork.
struct NightSky: View {
    var seed: Int = 0

    var body: some View {
        let hue: Double = [0.66, 0.55, 0.75, 0.92, 0.60][seed % 5]
        LinearGradient(colors: [
            Color(hue: hue, saturation: 0.68, brightness: 0.26),
            Color(hue: hue, saturation: 0.55, brightness: 0.72),
            Color(hue: hue + 0.06, saturation: 0.26, brightness: 0.99)
        ], startPoint: .top, endPoint: .bottom)
        .overlay {
            Canvas { context, size in
                let w = size.width
                let h = size.height
                for i in 1...44 {
                    let x = CGFloat((i * 79 + seed) % 101) / 101 * w
                    let y = CGFloat((i * i * 17 + seed) % 97) / 160 * h
                    let d: CGFloat = i % 7 == 0 ? 2.4 : 1.1
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: d, height: d)), with: .color(.white.opacity(0.8)))
                }
                let moon = min(h * 0.36, w * 0.28)
                for i in (0...3).reversed() {
                    let d = moon * (1 + CGFloat(i) * 0.25)
                    let rect = CGRect(x: w * 0.73 - d / 2, y: h * 0.37 - d / 2, width: d, height: d)
                    context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(i == 0 ? 0.94 : 0.065)))
                }
                for layer in 0..<3 {
                    var ridge = Path()
                    ridge.move(to: CGPoint(x: 0, y: h))
                    for step in 0...48 {
                        let u = CGFloat(step) / 48
                        let phase = u * 8 + CGFloat(layer * 3 + seed)
                        let mainWave: CGFloat = sin(phase) * 0.105
                        let wave: CGFloat = mainWave + cos(phase * 2.4) * 0.04 + sin(phase * 7) * 0.015
                        ridge.addLine(to: CGPoint(x: w * u, y: h * (0.61 + CGFloat(layer) * 0.12 + wave)))
                    }
                    ridge.addLine(to: CGPoint(x: w, y: h))
                    ridge.closeSubpath()
                    context.fill(ridge, with: .color(Color(hue: hue, saturation: 0.63, brightness: 0.54 - Double(layer) * 0.17)))
                }
            }
        }
    }
}

struct GameArtworkView: View {
    let game: ImportedGame
    var artworkURL: URL?
    @State private var thumbnail: UIImage?

    var body: some View {
        NightSky(seed: Int(game.id.rawValue.uuid.0))
            .overlay {
                if let thumbnail {
                    GeometryReader { proxy in
                        Image(uiImage: thumbnail).resizable().scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .accessibilityHidden(true)
            .task(id: artworkURL) {
                thumbnail = nil
                guard let artworkURL else { return }
                let result = await Task.detached(priority: .utility) { () -> CGImage? in
                    guard let source = CGImageSourceCreateWithURL(artworkURL as CFURL, nil) else { return nil }
                    let options: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceShouldCacheImmediately: true,
                        kCGImageSourceThumbnailMaxPixelSize: 960
                    ]
                    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                }.value
                if !Task.isCancelled, let result { thumbnail = UIImage(cgImage: result) }
            }
    }
}

private struct CompatibilityBadge: View {
    let status: CompatibilityStatus
    let compact: Bool

    @ViewBuilder
    var body: some View {
        if compact {
            badgeLabel
                .labelStyle(.iconOnly)
        } else {
            badgeLabel
        }
    }

    private var badgeLabel: some View {
        Label(status.localizedKey, systemImage: status.symbolName)
            .font(.caption)
            .foregroundStyle(status.tint)
            .accessibilityLabel(Text(status.localizedKey))
    }
}

private extension CompatibilityStatus {
    var localizedKey: LocalizedStringKey {
        switch self {
        case .runnable: "compatibility.runnable"
        case .conversionRequired: "compatibility.conversionRequired"
        case .partiallyCompatible: "compatibility.partiallyCompatible"
        case .unsupported: "compatibility.unsupported"
        case .notEvaluated: "compatibility.notEvaluated"
        }
    }

    var symbolName: String {
        switch self {
        case .runnable: "checkmark.circle.fill"
        case .conversionRequired: "arrow.triangle.2.circlepath.circle.fill"
        case .partiallyCompatible: "exclamationmark.circle.fill"
        case .unsupported: "xmark.circle.fill"
        case .notEvaluated: "questionmark.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .runnable: .green
        case .conversionRequired: .blue
        case .partiallyCompatible: .orange
        case .unsupported: .red
        case .notEvaluated: .gray
        }
    }
}
