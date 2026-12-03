import CoreText
import SwiftUI

/// The design system's typefaces (bundled, SIL Open Font License): Inter for text,
/// Space Grotesk for titles, JetBrains Mono for timestamps and code.
enum Typography {
    /// Registers the bundled fonts for this process. Call once at launch.
    static func registerFonts() {
        let urls = (Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [])
            + (Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? [])
        for url in urls {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}

extension Font {
    /// Inter, the text face. Weights map to the bundled static fonts.
    static func inter(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let name: String
        switch weight {
        case .medium: name = "Inter-Medium"
        case .semibold: name = "Inter-SemiBold"
        case .bold, .heavy, .black: name = "Inter-Bold"
        default: name = "Inter-Regular"
        }
        return .custom(name, size: size)
    }

    /// Space Grotesk, for titles and headings.
    static func display(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        let name: String
        switch weight {
        case .bold, .heavy, .black: name = "SpaceGrotesk-Bold"
        case .medium, .regular, .light: name = "SpaceGrotesk-Medium"
        default: name = "SpaceGrotesk-SemiBold"
        }
        return .custom(name, size: size)
    }

    /// JetBrains Mono, for timestamps, timers and code.
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom(weight == .regular ? "JetBrainsMonoRoman-Regular" : "JetBrainsMonoRoman-Medium", size: size)
    }

    /// Uppercase group labels ("ORDNER", "THEMES").
    static let label = Font.inter(11, .semibold)
}

extension View {
    /// Small uppercase label as used for groups in the sidebar and settings.
    func groupLabel(_ color: Color) -> some View {
        self.font(.label).textCase(.uppercase).tracking(0.66).foregroundStyle(color)
    }
}
