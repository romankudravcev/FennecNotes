// swift-tools-version: 6.2
import PackageDescription

// FluidAudio without its text-to-speech part. FennecNotes needs speech recognition and
// speaker diarization only. The default "TTS" trait would also bundle the LuxTTS G2P lexicon,
// which is generated from espeak-ng (GPL-3) and does not belong in an App Store app.
// Xcode projects cannot pick package traits, so this local package does it for the app.
// The version is pinned: Resources/ThirdPartyNotices.txt was checked against 0.18.5.
let package = Package(
    name: "FluidAudioKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "FluidAudioKit", targets: ["FluidAudioKit"]),
    ],
    dependencies: [
        .package(
            url: "https://github.com/FluidInference/FluidAudio.git",
            exact: "0.18.5",
            traits: ["NemoTextProcessing", "Diarizer"]
        ),
    ],
    targets: [
        .target(
            name: "FluidAudioKit",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")]
        ),
    ]
)
