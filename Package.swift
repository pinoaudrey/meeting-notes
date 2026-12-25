// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "NextMeeting",
    platforms: [.macOS("14.2")],
    dependencies: [
        // Speech to text, VAD, and speaker separation only. The default traits
        // add TTS and a prebuilt text-normalization binary this app never calls.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.7", traits: ["Diarizer"]),
    ],
    targets: [
        .target(name: "NextMeetingCore"),
        .target(
            name: "MeetingAudio",
            dependencies: ["NextMeetingCore", .product(name: "FluidAudio", package: "FluidAudio")]
        ),
        .executableTarget(name: "NextMeeting", dependencies: ["NextMeetingCore", "MeetingAudio"]),
        .testTarget(name: "NextMeetingCoreTests", dependencies: ["NextMeetingCore"]),
        .testTarget(name: "MeetingAudioTests", dependencies: ["MeetingAudio", "NextMeetingCore"]),
    ],
    swiftLanguageModes: [.v5]
)
