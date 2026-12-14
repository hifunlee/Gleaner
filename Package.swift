// swift-tools-version: 5.10
import PackageDescription

// Two Mach-O binaries end up in one bundle: the reader app and the
// `com.apple.share-services` extension that puts 「微信转发文章阅读器」 into WeChat's
// 合并转发 → 其他应用 list. SwiftPM has no notion of an `.appex`, so both are plain
// executables here and `scripts/build_app.sh` assembles and signs the bundle.
let package = Package(
    name: "WeChatZipReader",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "WeChatZipReader", targets: ["ForwardReader"]),
        .executable(name: "ForwardShare", targets: ["ForwardShare"]),
    ],
    targets: [
        // Shared by the app and the extension: where handed-over files are dropped.
        // Built with `-application-extension` so the compiler rejects APIs an
        // extension may not use.
        .target(
            name: "SharedInbox",
            swiftSettings: [.unsafeFlags(["-application-extension"])]
        ),
        // Transcript / ZIP parsing, link classification, HTML parsing, exporters.
        .target(name: "ForwardCore"),
        .executableTarget(
            name: "ForwardReader",
            dependencies: ["ForwardCore", "SharedInbox"]
        ),
        // An app extension is entered at `NSExtensionMain`, not `main`; the linker
        // flag redirects the entry point (Xcode does the same with `-e _NSExtensionMain`).
        .executableTarget(
            name: "ForwardShare",
            dependencies: ["SharedInbox"],
            swiftSettings: [.unsafeFlags(["-application-extension"])],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-e", "-Xlinker", "_NSExtensionMain",
                    "-Xlinker", "-application_extension",
                ])
            ]
        ),
    ],
    swiftLanguageVersions: [.v5]
)
