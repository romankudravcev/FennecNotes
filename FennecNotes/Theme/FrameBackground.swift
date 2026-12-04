import AppKit
import SwiftUI

/// The window frame behind the sidebar and the tab bar: a soft gradient in the theme's colors
/// with a fine film grain on top. The open note floats on it as a card.
struct FrameBackground: View {
    let theme: Theme
    /// 0 (no grain) to 1.
    var grain: Double = 0.5

    var body: some View {
        let c = theme.frameHex
        // 3 × 3 mesh: the three colors sit in the top-leading, top-trailing and bottom-leading
        // corners and fade into the base color towards the bottom trailing corner.
        let colors: [Color] = [
            c.topLeading, mix(c.topLeading, c.topTrailing, 0.45), c.topTrailing,
            mix(c.topLeading, c.bottomLeading, 0.5), c.base, mix(c.topTrailing, c.base, 0.5),
            c.bottomLeading, mix(c.bottomLeading, c.base, 0.45), c.base,
        ].map { Color(hex: $0) }
        let points: [SIMD2<Float>] = [
            [0, 0], [0.5, 0], [1, 0],
            [0, 0.5], [0.55, 0.45], [1, 0.5],
            [0, 1], [0.5, 1], [1, 1],
        ]
        ZStack {
            MeshGradient(width: 3, height: 3, points: points, colors: colors, smoothsColors: true)
            if grain > 0 {
                Image(nsImage: GrainTexture.image)
                    .resizable(resizingMode: .tile)
                    .interpolation(.none)
                    .blendMode(theme.isDark ? .overlay : .softLight)
                    .opacity(grain * (theme.isDark ? 0.5 : 0.6))
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Grey noise, made once and tiled. One pixel per half point, so the grain stays fine on Retina screens.
enum GrainTexture {
    static let image: NSImage = {
        let side = 512
        var generator = SplitMix64(seed: 0xF3_EC_00)
        var pixels = [UInt8](repeating: 0, count: side * side)
        for i in pixels.indices {
            // Average of two values: softer, more film-like than plain white noise.
            let a = Int(generator.next() & 0xff), b = Int(generator.next() & 0xff)
            pixels[i] = UInt8((a + b) / 2)
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cgImage = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
                                    space: CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                    provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return NSImage() }
        return NSImage(cgImage: cgImage, size: NSSize(width: side / 2, height: side / 2))
    }()
}

/// Small seeded random generator, so the grain looks the same on every launch.
private struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476C_E5B9_D5E5
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
