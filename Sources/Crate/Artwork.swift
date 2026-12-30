import AppKit
import ImageIO
import SwiftUI

enum Ink {
    private static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
                return NSColor(
                    srgbRed: CGFloat(hex >> 16) / 255,
                    green: CGFloat((hex >> 8) & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: 1)
            })
    }
    static let appIcon = Bundle.main.url(forResource: "Crate", withExtension: "icns").flatMap {
        NSImage(contentsOf: $0)
    }
    static let accent = adaptive(0x006159, 0x5CDBCA)
    static let action = adaptive(0x00665C, 0x00786B)
    static let subtle = adaptive(0x606067, 0xB9B9C1)
    static let warning = adaptive(0xAC242D, 0xFF9F9B)
    static let paper = Color(nsColor: .textBackgroundColor)
    static let sidebar = adaptive(0xF3F3F6, 0x252528)
    static let soft = Color.primary.opacity(0.055)
    static let rule = Color.primary.opacity(0.11)
    static let shade = Color(nsColor: .shadowColor).opacity(0.15)
    static let title = Font.system(size: 35, weight: .bold)
    static let track = Font.system(size: 14, weight: .medium)
    static let detail = Font.system(size: 12)
    static let column = Font.system(size: 12, weight: .semibold)
    static let rowArt: CGFloat = 38
    static let inset: CGFloat = 26
    static let corner: CGFloat = 10
}

struct PrimaryAction: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var size
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .padding(.horizontal, size == .large ? 16 : 13)
            .frame(height: size == .large ? 32 : 27)
            .foregroundStyle(enabled ? Color.white : Ink.subtle)
            .background(enabled ? Ink.action : Ink.soft, in: Capsule())
            .overlay(Capsule().fill(Color.black.opacity(configuration.isPressed ? 0.16 : 0)))
            .contentShape(Capsule())
    }
}

struct ArtworkIndex: Sendable {
    let folder: URL

    init() {
        folder = Storage.folder.appendingPathComponent("Artwork", isDirectory: true)
    }

    init(root: URL) {
        folder = root.appendingPathComponent("Artwork", isDirectory: true)
    }

    func cover(_ track: Track) -> URL? {
        if track.stamp.hasPrefix("demo-"), let n = Int(track.stamp.dropFirst(5)), (0..<6).contains(n) {
            return URL(string: "crate-example://sleeve/\(n)")
        }
        guard let key = track.artworkKey,
            key.utf8.count == 64, key.allSatisfy(\.isHexDigit)
        else { return nil }
        return folder.appendingPathComponent(key)
    }

    func sleeve(_ tracks: [Track]) -> [URL] {
        var albums = Set<[String]>()
        var images: [URL] = []
        for item in tracks {
            guard let url = cover(item), !images.contains(url),
                albums.insert([item.artist, item.album]).inserted
            else { continue }
            images.append(url)
            if images.count == 4 { break }
        }
        return images
    }
}

// Decode at display resolution off the main thread. Full-size files stay untouched.
private actor ArtLoader {
    static let shared = ArtLoader()
    private let cache = NSCache<NSString, CGImage>()
    init() {
        cache.countLimit = 140
        cache.totalCostLimit = 24 * 1024 * 1024
    }

    func thumbnail(_ url: URL, pixels: Int) -> CGImage? {
        guard url.isFileURL, !Task.isCancelled else { return nil }
        let key = "\(pixels):\(url.path)" as NSString
        if let existing = cache.object(forKey: key) { return existing }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary)
        else { return nil }
        cache.setObject(image, forKey: key, cost: image.height * image.bytesPerRow)
        return image
    }
}

struct Cover: View {
    let url: URL?
    let edge: CGFloat
    var corner: CGFloat = 5
    @ViewState private var picture: CGImage?
    @ViewState private var loaded: URL?
    var body: some View {
        ZStack {
            Rectangle().fill(Ink.soft)
            if let url, url.scheme == "crate-example", let index = Int(url.lastPathComponent) {
                SampleSleeve(index: index)
            } else if let url, let picture, loaded == url {
                Image(decorative: picture, scale: 1).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").font(.system(size: edge * 0.36, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: edge, height: edge)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: corner).strokeBorder(Ink.rule, lineWidth: 0.5))
        .accessibilityHidden(true)
        .task(id: url) {
            guard let url, url.isFileURL else {
                picture = nil
                loaded = nil
                return
            }
            let value = await ArtLoader.shared.thumbnail(url, pixels: edge > 48 ? 360 : 100)
            guard !Task.isCancelled else { return }
            picture = value
            loaded = url
        }
    }
}

struct Sleeve: View {
    let images: [URL]
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        ZStack {
            artwork
                .id(images)
                .transition(.opacity)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: Ink.shade, radius: 10, y: 4)
        .animation(reduced ? nil : .easeOut(duration: 0.18), value: images)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var artwork: some View {
        if images.count >= 4 {
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(0..<2, id: \.self) { row in
                    GridRow {
                        ForEach(0..<2, id: \.self) { column in
                            Cover(url: images[row * 2 + column], edge: size / 2, corner: 0)
                        }
                    }
                }
            }
        } else if images.count >= 2 {
            ZStack {
                ForEach(Array(images.reversed()), id: \.self) { url in
                    let index = CGFloat(images.firstIndex(of: url) ?? 0)
                    let shift = (index / CGFloat(images.count - 1) - 0.5) * size * 0.19
                    Cover(url: url, edge: size * 0.81, corner: 9)
                        .shadow(color: Ink.shade, radius: 4, y: 2)
                        .offset(x: shift, y: -shift)
                }
            }
        } else {
            Cover(url: images.first, edge: size, corner: 12)
        }
    }
}

/// Graphic placeholders for the opt-in fictional library, with no copied album artwork.
struct SampleSleeve: View {
    let index: Int
    private static let colors: [(UInt32, UInt32)] = [
        (0x1C3451, 0xF3B16E), (0xF2B5AA, 0x7B2037), (0x254C49, 0xB3D997),
        (0xF0CC6A, 0x315088), (0xC2C4EC, 0x422B67), (0x913222, 0xF5D0B2),
    ]
    var body: some View {
        let pair = Self.colors[index % Self.colors.count]
        Canvas { ctx, size in
            func ink(_ h: UInt32) -> Color {
                Color(
                    red: Double(h >> 16) / 255, green: Double((h >> 8) & 255) / 255, blue: Double(h & 255) / 255
                )
            }
            let s = size.width
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(ink(pair.0)))
            ctx.translateBy(x: s / 2, y: s / 2)
            ctx.rotate(by: .degrees(Double(index) * 22.5 - 35))
            for n in 0..<6 {
                let i = CGFloat(n)
                let rect = CGRect(
                    x: s * (-0.52 + i * 0.095), y: s * (-0.41 + i * 0.053), width: s * 0.65, height: s * 0.65)
                let path =
                    index % 2 == 0 ? Path(ellipseIn: rect) : Path(roundedRect: rect, cornerRadius: s * 0.07)
                ctx.stroke(path, with: .color(ink(pair.1)), lineWidth: s * 0.029)
            }
        }
    }
}
