import AppKit
import Foundation
import ImageIO
import Testing
@testable import RemoteMic

@Suite("Build signing")
struct BuildSigningTests {
    @Test(arguments: ["published", "local", "mismatch", "invalid_local"])
    func localPackageChecksTheSelectedPrivateCommit(mode: String) throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("scripts/package-local-test-app.sh"), encoding: .utf8)
        let start = try #require(source.range(of: "platform_version="))
        let end = try #require(source.range(of: "\n    ;;\n  *)", range: start.upperBound..<source.endIndex))
        let preflight = source[start.lowerBound..<end.lowerBound]
        let harness = """
        set -euo pipefail
        ROOT=/fixture/host
        SAYALL_PRIVATE_SOURCE_ROOT=/fixture/private
        SAYALL_PRIVATE_ARTIFACT_PACKAGE_PATH=/fixture/artifacts
        SAYALL_LOCAL_PRIVATE_SOURCE_COMMIT='\(mode == "local" || mode == "invalid_local" ? "candidate" : "")'
        jq() {
          if [[ "$2" == '.sourceCommit' ]]; then
            print '\(mode == "local" ? "candidate" : mode == "mismatch" ? "other" : "published")'
          else
            print '2.9.0'
          fi
        }
        git() { print published; }
        python3() {
          [[ "$*" == *'--channel local --local-commit candidate' ]] || return 17
          print checked_local
          return \(mode == "invalid_local" ? 1 : 0)
        }
        \(preflight)
        print accepted
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-c", harness]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect((process.terminationStatus == 0) == (mode == "published" || mode == "local"))
        #expect(output.contains("accepted") == (process.terminationStatus == 0))
        #expect(output.contains("checked_local") == (mode == "local" || mode == "invalid_local"))
    }

    @Test(arguments: ["public", "default", "private_input", "required_missing", "public_private", "invalid"])
    func localPackageSelectsPublicOrRequiredBeforeBuilding(mode: String) throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("scripts/package-local-test-app.sh"), encoding: .utf8)
        let start = try #require(source.range(of: "private_inputs=false"))
        let end = try #require(source.range(of: "zmodload zsh/system"))
        let preflight = source[start.lowerBound..<end.lowerBound]
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-c", "set -euo pipefail\n" + preflight + "\nprint selected=$local_mode"]
        var environment = ProcessInfo.processInfo.environment.filter {
            !$0.key.hasPrefix("SAYALL_") && $0.key != "CODE_SIGN_IDENTITY"
        }
        switch mode {
        case "public", "public_private": environment["SAYALL_PRIVATE_PLATFORM_MODE"] = "public"
        case "required_missing": environment["SAYALL_PRIVATE_PLATFORM_MODE"] = "required"
        case "invalid": environment["SAYALL_PRIVATE_PLATFORM_MODE"] = "auto"
        default: break
        }
        if mode == "private_input" || mode == "public_private" {
            environment["SAYALL_PRIVATE_ARTIFACT_PACKAGE_PATH"] = "/fixture/artifacts"
        }
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        let isPublic = mode == "public" || mode == "default"
        #expect((process.terminationStatus == 0) == isPublic)
        #expect(output.contains("selected=public") == isPublic)
        if mode == "private_input" || mode == "required_missing" {
            #expect(output.contains("Set the private platform source root"))
        }
        if mode == "public_private" {
            #expect(output.contains("Public local builds exclude private inputs"))
        }
    }

    @Test func membershipServiceEnvironmentStaysBehindOptionalAdapter() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        for path in [
            "Package.swift", "scripts/build-app.sh", "scripts/verify-app.sh",
            "Sources/RemoteMic/MembershipFeatureIntegration.swift",
        ] {
            let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            #expect(!source.contains("SAYALL_MEMBERSHIP_API_BASE_URL"))
            #expect(!source.contains("SayAllMembershipAPIBaseURL"))
        }
    }

    @Test func appIconUsesThePlatformSourceAsset() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let iconURL = root.appendingPathComponent("Resources/AppIcon.png")
        let representation = try #require(
            NSBitmapImageRep(data: Data(contentsOf: iconURL))
        )
        let verifySource = try String(
            contentsOf: root.appendingPathComponent("scripts/verify-app.sh"),
            encoding: .utf8
        )
        let buildSource = try String(
            contentsOf: root.appendingPathComponent("scripts/build-app.sh"),
            encoding: .utf8
        )

        #expect(representation.pixelsWide == 1024)
        #expect(representation.pixelsHigh == 1024)
        #expect(representation.hasAlpha)
        #expect(representation.colorAt(x: 0, y: 0)?.alphaComponent ?? 0 >= 0.5)
        let centerAlpha = representation.colorAt(
            x: representation.pixelsWide / 2,
            y: representation.pixelsHigh / 2
        )?.alphaComponent ?? 0
        #expect(centerAlpha >= 0.5)

        let bundledSource = try #require(NSBitmapImageRep(data: Data(contentsOf:
            root.appendingPathComponent("Resources/AppIcons/faceted-duck.png")
        )))
        #expect(bundledSource.pixelsWide == 1024)
        #expect(bundledSource.pixelsHigh == 1024)
        #expect(bundledSource.hasAlpha)
        for (x, y) in [
            (0, 0),
            (bundledSource.pixelsWide - 1, 0),
            (0, bundledSource.pixelsHigh - 1),
            (bundledSource.pixelsWide - 1, bundledSource.pixelsHigh - 1),
        ] {
            #expect(bundledSource.colorAt(x: x, y: y)?.alphaComponent ?? 1 <= 1.0 / 255.0)
        }
        let intelSource = try #require(NSBitmapImageRep(data: Data(contentsOf:
            root.appendingPathComponent("Resources/AppIcon-intel.png")
        )))
        #expect(intelSource.pixelsWide == 1024)
        #expect(intelSource.pixelsHigh == 1024)
        #expect(intelSource.hasAlpha)
        #expect(intelSource.colorAt(x: 0, y: 0)?.alphaComponent ?? 1 <= 1.0 / 255.0)
        #expect(try Data(contentsOf: root.appendingPathComponent("Resources/AppIcon-intel.png")) ==
            Data(contentsOf: root.appendingPathComponent("Resources/AppIcons/faceted-duck.png")))
        let intelPackagedIcon = try Data(contentsOf: root.appendingPathComponent(
            "Resources/AppIcon-intel.icns"
        ))
        let applePackagedIcon = try Data(contentsOf: root.appendingPathComponent(
            "Resources/AppIcon.icns"
        ))
        #expect(intelPackagedIcon != applePackagedIcon)
        let intelIconSource = try #require(CGImageSourceCreateWithData(
            intelPackagedIcon as CFData, nil
        ))
        var iconSizes = Set<Int>()
        for index in 0..<CGImageSourceGetCount(intelIconSource) {
            let image = try #require(CGImageSourceCreateImageAtIndex(intelIconSource, index, nil))
            let layer = NSBitmapImageRep(cgImage: image)
            #expect(layer.pixelsWide == layer.pixelsHigh)
            iconSizes.insert(layer.pixelsWide)
            for (x, y) in [
                (0, 0), (layer.pixelsWide - 1, 0),
                (0, layer.pixelsHigh - 1), (layer.pixelsWide - 1, layer.pixelsHigh - 1),
            ] {
                #expect(layer.colorAt(x: x, y: y)?.alphaComponent ?? 1 <= 1.0 / 255.0)
            }
            #expect(layer.colorAt(x: layer.pixelsWide / 2, y: layer.pixelsHigh / 2)?.alphaComponent ?? 0 >= 0.5)
        }
        #expect(iconSizes == Set([16, 32, 64, 128, 256, 512, 1024]))
        #expect(verifySource.contains("/usr/bin/iconutil --convert iconset"))
        #expect(verifySource.contains("packaged app icon corner is not opaque"))
        #expect(verifySource.contains("CFBundleIconName"))
        #expect(verifySource.contains("Assets.car"))
        #expect(verifySource.contains("*.icon(N)"))
        #expect(buildSource.contains("\"$ROOT/Resources/AppIcons\""))
        #expect(!buildSource.contains("\"$ROOT/Resources/AppIcon-intel.png\""))
        #expect(!buildSource.contains("for app_icon_name in standard faceted-duck"))
    }

    @Test func buildDefaultsToStableAdHocSigning() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("scripts/build-app.sh"),
            encoding: .utf8
        )

        #expect(source.contains("CODE_SIGN_IDENTITY"))
        #expect(source.contains("SIGNING_IDENTITY=\"${CODE_SIGN_IDENTITY:--}\""))
        #expect(source.contains("if [[ \"$SIGNING_IDENTITY\" == \"-\" ]]; then"))
        #expect(source.contains("designated => identifier"))
        #expect(source.contains("XPCServices/Installer.xpc"))
        #expect(source.contains("XPCServices/Downloader.xpc"))
        #expect(source.contains("--preserve-metadata=entitlements"))
        #expect(source.contains("$SPARKLE_VERSION_DIR/Autoupdate"))
        #expect(source.contains("$SPARKLE_VERSION_DIR/Updater.app"))
        #expect(source.contains("Contents/Helpers/SayAllMCP"))
        #expect(source.contains("$MCP_HELPER_PATH"))
        #expect(!source.contains("security find-identity -p codesigning -v"))
        #expect(!source.contains("git config --get user.email"))
        let signingSource = try #require(source.components(separatedBy: "codesign --verify --deep").first)
        #expect(!signingSource.contains("--deep"))
        let adHocSigningSource = try #require(
            signingSource.components(
                separatedBy: "if [[ \"$SIGNING_IDENTITY\" == \"-\" ]]; then"
            ).last
        )
        #expect(!adHocSigningSource.contains("--options runtime"))
    }

    @Test func buildChannelIsInjectedIntoPackagedInfoPlist() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("scripts/build-app.sh"),
            encoding: .utf8
        )

        #expect(source.contains("SAYALL_BUILD_CHANNEL=\"${SAYALL_BUILD_CHANNEL:-}\""))
        #expect(source.contains("plutil -remove SayAllBuildChannel"))
        #expect(source.contains("plutil -insert SayAllBuildChannel -string \"$SAYALL_BUILD_CHANNEL\""))
    }

    @Test func publicSentryBuildPathsDoNotAllowLocalPathsOrTraversal() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("scripts/verify-app.sh"),
            encoding: .utf8
        )
        let scanPattern = #"/Users/[^[:space:]\x00]+|/tmp/remote-bridge|AA:BB:CC:DD:EE:FF"#
        let publicPathPattern = #"^/Users/runner/work/sentry-cocoa/sentry-cocoa/Sources/([A-Za-z0-9_-]+/)+[A-Za-z0-9_+-]+\.(m|mm|c|cpp|h|swift)$"#
        #expect(source.contains(scanPattern))
        #expect(source.contains(publicPathPattern))
        #expect(source.contains("rg -a -o --no-filename"))
        #expect(source.contains("| rg -v \"$PUBLIC_SENTRY_PATH_PATTERN\""))
        #expect(!source.contains("| rg -q -v"))
        let scan = try NSRegularExpression(pattern: scanPattern)
        let publicPath = try NSRegularExpression(pattern: publicPathPattern)
        let vendorPath = "/Users/runner/work/sentry-cocoa/sentry-cocoa/Sources/Sentry/SentryClient.m"
        for (input, shouldReject) in [
            (vendorPath + "\0", false),
            (vendorPath + "\n", false),
            ("/Users/runner/work/sentry-cocoa/sentry-cocoa/Sources/Swift/Core/Swizzling/SentryTypedSwizzle+URLSessionTask.swift", false),
            ("/Users/example/private/source.swift", true),
            ("/Users/runner/work/other/project/source.m", true),
            (vendorPath + "/../../private.m", true),
            (vendorPath.replacingOccurrences(of: "/Sentry/", with: "/../"), true),
            (vendorPath.replacingOccurrences(of: ".m", with: ".json"), true),
            (vendorPath + "\0/Users/example/private/source.swift", true),
            ("/tmp/remote-bridge/example", true),
            ("AA:BB:CC:DD:EE:FF", true),
        ] {
            let rejected = scan.matches(in: input, range: NSRange(input.startIndex..., in: input)).contains { match in
                let candidate = (input as NSString).substring(with: match.range)
                return publicPath.firstMatch(in: candidate, range: NSRange(candidate.startIndex..., in: candidate)) == nil
            }
            #expect(rejected == shouldReject)
        }
    }

    @Test func internalBuildsCanRequireUsableDiagnosticLogging() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let buildSource = try String(
            contentsOf: root.appendingPathComponent("scripts/build-app.sh"),
            encoding: .utf8
        )
        let verifySource = try String(
            contentsOf: root.appendingPathComponent("scripts/verify-app.sh"),
            encoding: .utf8
        )

        for source in [buildSource, verifySource] {
            #expect(source.contains("REQUIRE_DIAGNOSTIC_PUBLIC_KEY=\"${REQUIRE_DIAGNOSTIC_PUBLIC_KEY:-0}\""))
            #expect(source.contains("DIAGNOSTIC_PUBLIC_KEY_SIZE"))
            #expect(source.contains("32-byte Curve25519 public key"))
        }
        #expect(buildSource.contains("SAYALL_DIAGNOSTIC_PUBLIC_KEY_BASE64 is required for this build"))
        #expect(verifySource.contains("App is missing the required diagnostic public key"))
        #expect(buildSource.contains("REQUIRE_DIAGNOSTIC_SERVICE=\"${REQUIRE_DIAGNOSTIC_SERVICE:-0}\""))
        #expect(verifySource.contains("REQUIRE_DIAGNOSTIC_SERVICE=\"${REQUIRE_DIAGNOSTIC_SERVICE:-0}\""))
        #expect(buildSource.contains("REMOTE_MIC_SENTRY_DSN is required for internal diagnostic builds"))
        #expect(verifySource.contains("App is missing the required diagnostic service DSN"))
        #expect(buildSource.contains("SayAllSentryDSN"))
        #expect(verifySource.contains("SayAllSentryDSN"))

        // Execute the production verifier block. Missing-key plutil errors go to
        // stdout on macOS, so exit status, not output content, defines presence.
        let start = try #require(verifySource.range(of:
            "test -n \"$(plutil -extract SUPublicEDKey raw -o - \"$PLIST\")\"\n"
        )).upperBound
        let end = try #require(verifySource.range(of: "SAYALL_AI_INCLUDED=\"")).lowerBound
        let block = String(verifySource[start..<end])
        let validKey = Data(repeating: 7, count: 32).base64EncodedString()
        let cases: [(String, Any?, String, Int32)] = [
            ("missing optional", nil, "0", 0),
            ("missing required", nil, "1", 1),
            ("invalid optional", "invalid-base64", "0", 1),
            ("valid optional", validKey, "0", 0),
            ("valid required", validKey, "1", 0),
            ("invalid optional type", ["not-a-key"], "0", 1),
        ]
        // Reproduce macOS CI plutil's stdout error even on systems that use stderr.
        let plutilWrapper = """
        plutil() {
          if /usr/bin/plutil "$@"; then
            return 0
          else
            print -r -- "Could not extract value: unavailable key or type"
            return 1
          fi
        }

        """
        let fixtureDirectory = root.appendingPathComponent(
            ".build/diagnostic-key-verifier-\(UUID().uuidString)"
        )
        try FileManager.default.createDirectory(
            at: fixtureDirectory, withIntermediateDirectories: true
        )
        for (index, item) in cases.enumerated() {
            let (name, key, required, expectedStatus) = item
            let plist: [String: Any] = key.map { ["SayAllDiagnosticPublicKey": $0] } ?? [:]
            let input = try PropertyListSerialization.data(
                fromPropertyList: plist, format: .xml, options: 0
            )
            let plistURL = fixtureDirectory.appendingPathComponent("\(index).plist")
            try input.write(to: plistURL)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-c", "set -euo pipefail\n" + plutilWrapper + block]
            process.environment = ProcessInfo.processInfo.environment.merging(
                [
                    "REQUIRE_DIAGNOSTIC_PUBLIC_KEY": required,
                    "REQUIRE_DIAGNOSTIC_SERVICE": "0",
                    "REMOTE_MIC_SENTRY_DSN": "",
                    "PLIST": plistURL.path,
                ]
            ) { _, value in value }
            let errorPipe = Pipe()
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errorPipe
            try process.run()
            process.waitUntilExit()
            let error = String(
                data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8
            ) ?? ""
            #expect(process.terminationStatus == expectedStatus, "\(name): \(error)")
            if name == "missing required" {
                #expect(error.contains("App is missing the required diagnostic public key"))
            }
        }
    }

    @Test func siriRemoteIsOptInForCommunityBuilds() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let packageSource = try String(
            contentsOf: root.appendingPathComponent("Package.swift"),
            encoding: .utf8
        )
        let buildSource = try String(
            contentsOf: root.appendingPathComponent("scripts/build-app.sh"),
            encoding: .utf8
        )
        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )

        #expect(packageSource.contains("SAYALL_SIRI_REMOTE_PACKAGE_PATH"))
        #expect(packageSource.contains("SAYALL_SIRI_REMOTE_ENABLED"))
        #expect(packageSource.contains("requires SAYALL_SIRI_REMOTE_PACKAGE_PATH"))
        #expect(buildSource.contains("SAYALL_SIRI_REMOTE_INCLUDED=false"))
        #expect(buildSource.contains("SayAllSiriRemoteIncluded"))
        #expect(buildSource.contains("unset SAYALL_SIRI_REMOTE_UI_ONLY"))
        #expect(!buildSource.contains("export SAYALL_SIRI_REMOTE_UI_ONLY=1"))
        #expect(buildSource.contains("$SAYALL_SIRI_REMOTE_INCLUDED\" == \"true\""))
        #expect(modelSource.contains("#if SAYALL_SIRI_REMOTE_ENABLED"))
        #expect(modelSource.contains("siriRemoteFeature.start()"))
        #expect(modelSource.contains("SiriRemoteFeatureIntegration"))
    }

    @Test func siriRemoteVoiceBuildsRejectAdHocSigning() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let buildSource = try String(
            contentsOf: root.appendingPathComponent("scripts/build-app.sh"),
            encoding: .utf8
        )
        let verifySource = try String(
            contentsOf: root.appendingPathComponent("scripts/verify-app.sh"),
            encoding: .utf8
        )

        #expect(buildSource.contains("REQUIRE_SIRI_REMOTE_SIGNING=\"${REQUIRE_SIRI_REMOTE_SIGNING:-1}\""))
        #expect(buildSource.contains("Siri Remote voice builds require Developer ID Application signing"))
        #expect(buildSource.contains("SAYALL_SIRI_REMOTE_INCLUDED\" == \"true\""))
        #expect(verifySource.contains("Siri Remote voice app must use Developer ID Application signing"))
        #expect(verifySource.contains("TeamIdentifier=L3QHLDRPAY"))
    }

    @Test func macRemoteIsOptionalForPublicBuildsAndRequiredForRelease() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let packageSource = try String(
            contentsOf: root.appendingPathComponent("Package.swift"),
            encoding: .utf8
        )
        let resolvedSource = try String(
            contentsOf: root.appendingPathComponent("Package.resolved"),
            encoding: .utf8
        )
        let buildSource = try String(
            contentsOf: root.appendingPathComponent("scripts/build-app.sh"),
            encoding: .utf8
        )
        let workflowSource = try String(
            contentsOf: root.appendingPathComponent(
                ".github/workflows/mac-release-package.yml"
            ),
            encoding: .utf8
        )

        #expect(packageSource.contains("SAYALL_MAC_REMOTE_PACKAGE_PATH"))
        #expect(packageSource.contains("Sources/PublicRemoteCompatibility/Core"))
        #expect(packageSource.contains("Sources/PublicRemoteCompatibility/UI"))
        #expect(packageSource.contains(
            "SAYALL_ENABLE_PRIVATE_SWIFTPM requires SAYALL_PRIVATE_PLATFORM_PACKAGE_PATH"
        ))
        #expect(!packageSource.contains("ssh://git@github.com/GetSayAll/sayall-private-platform.git"))
        #expect(!packageSource.contains("ssh://git@github.com/GetSayAll/sayall-ai.git"))
        #expect(!packageSource.contains("https://github.com/GetSayAll/sayall-mac-remote.git"))
        #expect(!resolvedSource.contains("sayall-mac-remote"))
        #expect(buildSource.contains("REQUIRE_SAYALL_MAC_REMOTE_PACKAGE"))
        #expect(buildSource.contains("A SayAll Mac remote package is required for this build"))
        #expect(workflowSource.contains(
            "SAYALL_PRIVATE_ARTIFACT_PACKAGE_PATH=$PRIVATE_ARTIFACT_PACKAGE"
        ))
        #expect(!workflowSource.contains(".private-dependencies/sayall-private-platform"))
        #expect(workflowSource.contains("REQUIRE_SAYALL_MAC_REMOTE_PACKAGE=1"))
    }

    @Test func productionReleaseRequiresAndVerifiesWebRemoteConfiguration() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let buildSource = try String(
            contentsOf: root.appendingPathComponent("scripts/build-app.sh"),
            encoding: .utf8
        )
        let notarizeSource = try String(
            contentsOf: root.appendingPathComponent("scripts/notarize-release.sh"),
            encoding: .utf8
        )
        let verifySource = try String(
            contentsOf: root.appendingPathComponent("scripts/verify-app.sh"),
            encoding: .utf8
        )

        #expect(buildSource.contains("REQUIRE_WEB_REMOTE_CONFIGURATION"))
        #expect(buildSource.contains("A production wss:// relay URL ending in /ws is required"))
        #expect(notarizeSource.contains("Apps/MobileWeb/.private/production.env"))
        #expect(notarizeSource.contains("export REQUIRE_WEB_REMOTE_CONFIGURATION=1"))
        #expect(notarizeSource.contains("export REMOTE_WEB_RELAY_URL"))
        #expect(notarizeSource.contains("export SAYALL_BUILD_CHANNEL=release"))
        #expect(notarizeSource.contains("export REQUIRE_RELEASE_BUILD_CHANNEL=1"))
        #expect(notarizeSource.contains("export REQUIRE_DIAGNOSTIC_PUBLIC_KEY=1"))
        #expect(notarizeSource.contains("export REQUIRE_DIAGNOSTIC_SERVICE=1"))
        #expect(notarizeSource.contains("REMOTE_MIC_SENTRY_DSN is required for protected releases"))
        #expect(notarizeSource.contains("RELEASE_CODESIGN_TIMEOUT_SECONDS=\"${RELEASE_CODESIGN_TIMEOUT_SECONDS:-45}\""))
        #expect(!notarizeSource.contains("inject-private-diagnostics-config.sh"))
        #expect(!notarizeSource.contains("app-codesign-diagnostics"))
        #expect(notarizeSource.contains("run_release_stage app-verify-pre-notary"))
        #expect(verifySource.contains("Developer ID app is missing a production Web Remote relay URL"))
        #expect(verifySource.contains("Protected release App must declare SayAllBuildChannel=release"))
    }

    @Test func privateDraftDefaultsToBothArchitecturesAndPublishesInstallerOnly() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let notarizeSource = try String(
            contentsOf: root.appendingPathComponent("scripts/notarize-release.sh"),
            encoding: .utf8
        )
        let prepareSource = try String(
            contentsOf: root.appendingPathComponent("scripts/prepare-private-draft-assets.sh"),
            encoding: .utf8
        )
        let releasingSource = try String(
            contentsOf: root.appendingPathComponent("RELEASING.md"),
            encoding: .utf8
        )

        #expect(notarizeSource.contains("--private-draft"))
        #expect(notarizeSource.contains("--include-intel"))
        #expect(notarizeSource.contains("run_variants=(apple-silicon intel)"))
        #expect(notarizeSource.contains("PRIVATE_DRAFT_SKIP_UNINSTALLER_NOTARIZATION"))
        #expect(notarizeSource.contains("PRIVATE_DRAFT_SKIP_DMG"))
        #expect(notarizeSource.contains("PRIVATE DRAFT: skipped DMG build"))
        #expect(notarizeSource.contains("PRIVATE DRAFT: skipped uninstaller notarization and stapling"))
        #expect(notarizeSource.contains("Sparkle update generation requires both Apple Silicon and Intel variants"))
        #expect(prepareSource.contains("not publish DMGs"))
        #expect(prepareSource.contains("-Installer.pkg"))
        #expect(releasingSource.contains("--private-draft"))
        #expect(releasingSource.contains("默认同时构建 Apple Silicon 与 Intel"))
    }

    @Test func productionReleaseAIIsOptInAndVerifiedWhenRequired() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let buildSource = try String(
            contentsOf: root.appendingPathComponent("scripts/build-app.sh"),
            encoding: .utf8
        )
        let notarizeSource = try String(
            contentsOf: root.appendingPathComponent("scripts/notarize-release.sh"),
            encoding: .utf8
        )
        let verifySource = try String(
            contentsOf: root.appendingPathComponent("scripts/verify-app.sh"),
            encoding: .utf8
        )

        #expect(buildSource.contains("SAYALL_AI_PACKAGE_PATH"))
        #expect(buildSource.contains("SAYALL_AI_PACKAGE_PATH=\"${SAYALL_AI_PACKAGE_PATH:-}\""))
        #expect(!buildSource.contains("$ROOT/../sayall-ai/Package.swift"))
        #expect(buildSource.contains("A SayAllAI package is required for this build"))
        #expect(buildSource.contains("SayAllAI_SayAllAI.bundle"))
        #expect(buildSource.contains("SayAllAIIncluded"))
        #expect(buildSource.contains("DEFAULT_SCRATCH_PATH=\"/private/tmp/remote-mic-swiftpm/"))
        #expect(!buildSource.contains("DEFAULT_SCRATCH_PATH=\"$ROOT/.build-app-sayall-ai\""))
        #expect(notarizeSource.contains("export REQUIRE_SAYALL_AI_PACKAGE=\"${REQUIRE_SAYALL_AI_PACKAGE:-0}\""))
        #expect(!notarizeSource.contains("export REQUIRE_SAYALL_AI_PACKAGE=1"))
        #expect(notarizeSource.contains("export REQUIRE_SAYALL_COMBINATION_ACTIONS=1"))
        #expect(notarizeSource.contains("export REQUIRE_SAYALL_BUTTON_PROFILES="))
        #expect(verifySource.contains("App is missing the required SayAllAI package marker"))
        #expect(verifySource.contains("CFBundleDevelopmentRegion"))
    }

    @Test func freeAndPaidMacOSFeatureResourcesArePackagedAndVerifiedSeparately() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let buildSource = try String(
            contentsOf: root.appendingPathComponent("scripts/build-app.sh"),
            encoding: .utf8
        )
        let verifySource = try String(
            contentsOf: root.appendingPathComponent("scripts/verify-app.sh"),
            encoding: .utf8
        )

        #expect(buildSource.contains("SAYALL_COMBINATION_ACTIONS_PATH"))
        #expect(buildSource.contains("SAYALL_BUTTON_PROFILES_PACKAGE_PATH"))
        #expect(buildSource.contains("SayAllChromecast_SayAllChromecast.bundle"))
        #expect(buildSource.contains("SayAllCombinationActionsIncluded"))
        #expect(buildSource.contains("SayAllButtonProfilesIncluded"))
        #expect(buildSource.contains("SayAllCombinationActions_SayAllMacroRemoteMic.bundle"))
        #expect(buildSource.contains("SayAllButtonProfiles_SayAllButtonProfiles.bundle"))
        #expect(buildSource.contains("SayAllMembership_SayAllMembershipUI.bundle"))
        #expect(buildSource.contains("MembershipCenterCopy.json"))
        #expect(buildSource.contains("SayAll combination actions resource bundle is missing"))
        #expect(buildSource.contains("SayAll button profiles resource bundle is missing"))
        #expect(buildSource.contains("SayAll macro page bypasses the packaged resource resolver"))
        #expect(verifySource.contains("REQUIRE_SAYALL_COMBINATION_ACTIONS"))
        #expect(verifySource.contains("REQUIRE_SAYALL_BUTTON_PROFILES"))
        #expect(verifySource.contains("SayAllChromecast_SayAllChromecast.bundle"))
        #expect(verifySource.contains("SayAllCombinationActionsIncluded"))
        #expect(verifySource.contains("SayAllButtonProfilesIncluded"))
        #expect(verifySource.contains("SayAllMembership_SayAllMembershipUI.bundle"))
        #expect(verifySource.contains("MembershipCenterCopy.json"))
        #expect(verifySource.contains("App is missing the required SayAll combination actions marker"))
        #expect(verifySource.contains("App is missing the required SayAll button profiles marker"))
        #expect(verifySource.contains("en.lproj/Localizable.strings"))
        #expect(verifySource.contains("zh-Hans.lproj/Localizable.strings"))
        #expect(verifySource.contains("zh-hans.lproj/Localizable.strings"))
        #expect(verifySource.contains("CFBundleDevelopmentRegion"))
    }

    @Test func internalButtonProfileTestAccessIsExplicitAndExcludesMembershipArtifacts() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let packageSource = try String(
            contentsOf: root.appendingPathComponent("Package.swift"),
            encoding: .utf8
        )
        let integrationSource = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/RemoteMic/MacroFeatureIntegration.swift"
            ),
            encoding: .utf8
        )
        let buildSource = try String(
            contentsOf: root.appendingPathComponent("scripts/build-app.sh"),
            encoding: .utf8
        )
        let verifySource = try String(
            contentsOf: root.appendingPathComponent("scripts/verify-app.sh"),
            encoding: .utf8
        )

        #expect(packageSource.contains("SAYALL_TEST_BUTTON_PROFILES_FREE"))
        #expect(packageSource.contains(".define(\"SAYALL_TEST_BUTTON_PROFILES_FREE\")"))
        #expect(packageSource.contains("free button profile test access requires the source button profiles package"))
        #expect(integrationSource.contains("#if SAYALL_TEST_BUTTON_PROFILES_FREE"))
        #expect(integrationSource.contains(".allowed(validUntil: .distantFuture)"))
        #expect(buildSource.contains("SayAllButtonProfilesTestAccess"))
        #expect(buildSource.contains("free button profile test access excludes private membership artifacts"))
        #expect(verifySource.contains("REQUIRE_SAYALL_BUTTON_PROFILES_TEST_ACCESS"))
        #expect(verifySource.contains("SayAllButtonProfilesTestAccess"))
        #expect(verifySource.contains("button profile test access must not include private membership artifacts"))
    }

    @Test func binaryArtifactsEnableUnifiedButtonConfiguration() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        for includesArtifacts in [false, true] {
            var environment = ProcessInfo.processInfo.environment
            for key in environment.keys where
                (key.hasPrefix("SAYALL_") &&
                    (key.hasSuffix("_PATH") || key.hasSuffix("_ROOT") ||
                     key.hasPrefix("SAYALL_ENABLE") || key.hasPrefix("SAYALL_TEST"))) ||
                    key == "REMOTE_MIC_HARDWARE_SIMULATION_PATH" {
                environment.removeValue(forKey: key)
            }
            if includesArtifacts {
                // dump-package evaluates build settings without resolving this fixture dependency.
                environment["SAYALL_PRIVATE_ARTIFACT_PACKAGE_PATH"] =
                    "/sayall-private-artifact-manifest-fixture"
            }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [
                "swift", "package", "--disable-keychain", "--scratch-path",
                root.appendingPathComponent(".build/manifest-\(includesArtifacts ? "binary" : "public")").path,
                "dump-package",
            ]
            process.currentDirectoryURL = root
            process.environment = environment
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            try #require(process.terminationStatus == 0)
            let manifest = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let targets = try #require(manifest["targets"] as? [[String: Any]])
            for name in ["RemoteMic", "RemoteMicTests"] {
                let target = try #require(targets.first { $0["name"] as? String == name })
                let settings = target["settings"] as? [[String: Any]] ?? []
                let defines = settings.compactMap { setting -> String? in
                    guard setting["tool"] as? String == "swift",
                          let kind = setting["kind"] as? [String: Any],
                          let define = kind["define"] as? [String: Any] else { return nil }
                    return define["_0"] as? String
                }
                #expect(defines.contains("SAYALL_UNIFIED_BUTTON_CONFIGURATION") == includesArtifacts)
                for hardwareFlag in [
                    "SAYALL_SIRI_REMOTE_ENABLED",
                    "SAYALL_CHROMECAST_ENABLED",
                    "SAYALL_MAC_REMOTE_ENABLED",
                ] {
                    #expect(defines.contains(hardwareFlag) == includesArtifacts)
                }
            }
        }
    }

    @Test func preparedPrivateArtifactsAreOptionalAndFailClosed() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let packageSource = try String(
            contentsOf: root.appendingPathComponent("Package.swift"),
            encoding: .utf8
        )
        let buildSource = try String(
            contentsOf: root.appendingPathComponent("scripts/build-app.sh"),
            encoding: .utf8
        )
        let verifySource = try String(
            contentsOf: root.appendingPathComponent("scripts/verify-app.sh"),
            encoding: .utf8
        )
        let prepareSource = try String(
            contentsOf: root.appendingPathComponent("scripts/prepare-private-artifact-package.sh"),
            encoding: .utf8
        )

        #expect(packageSource.contains("SAYALL_PRIVATE_ARTIFACT_PACKAGE_PATH"))
        #expect(packageSource.contains("private artifacts cannot be combined with private source packages"))
        #expect(buildSource.contains("repositoryDirty == false"))
        #expect(buildSource.contains("SayAllPrivateArtifactsIncluded"))
        #expect(buildSource.contains("plutil -insert SayAllPrivatePlatformVersion -string \"$SAYALL_PRIVATE_PLATFORM_VERSION\""))
        #expect(buildSource.contains("print(json.load(sys.stdin).get(\"tag\") or \"\")"))
        #expect(buildSource.contains("PREVIOUS APP MOVED TO TRASH"))
        #expect(buildSource.contains("private artifact package contents do not match the prepared manifest"))
        let privateArtifactResolution = try #require(
            buildSource.range(of: "SAYALL_PRIVATE_ARTIFACT_INCLUDED=true")
        )
        let combinationActionsRequirement = try #require(
            buildSource.range(of: "A SayAll combination actions package is required for this build")
        )
        #expect(privateArtifactResolution.lowerBound < combinationActionsRequirement.lowerBound)
        #expect(verifySource.contains("App is missing the required private artifact package marker"))
        #expect(prepareSource.contains("checksum manifest digest does not match the trusted value"))
        #expect(prepareSource.contains("repository_state.dirty == false"))
        #expect(prepareSource.contains("PREPARED_SHA256SUMS"))
        for binary in ["$binary", "$transport_binary", "$sentry_framework/Sentry"] {
            #expect(prepareSource.contains("lipo \"\(binary)\" -verify_arch arm64\n"))
            #expect(prepareSource.contains("lipo \"\(binary)\" -verify_arch x86_64\n"))
            #expect(!prepareSource.contains("lipo \"\(binary)\" -verify_arch arm64 x86_64"))
        }
        #expect(prepareSource.contains("SayAllMembershipHostAdapter.xcframework.zip"))
        #expect(prepareSource.contains("name: \"SayAllMembershipHostAdapter\""))
        #expect(prepareSource.contains("SayAllMembership_SayAllMembershipUI.bundle.zip"))
        #expect(prepareSource.contains("MembershipCenterCopy.json"))
        #expect(prepareSource.contains("SayAllButtonProfiles.xcframework.zip"))
        #expect(prepareSource.contains("SayAllCombinationActions_SayAllMacroRemoteMic.bundle.zip"))
        #expect(prepareSource.contains("SayAllButtonProfiles_SayAllButtonProfiles.bundle.zip"))
        #expect(prepareSource.contains("MinimumOSVersion"))
        #expect(!prepareSource.contains("rm -rf"))
    }

    @Test func unavailablePreReleaseFeedDoesNotPresentACustomErrorAlert() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )

        #expect(source.contains("source=cloudflare_channel"))
        #expect(source.contains(#"source=\(testFeed == nil ? "cloudflare_channel" : "ui_test")"#))
        #expect(source.contains("user_alert=false"))
        #expect(!source.contains("api.github.com/repos/HD838A/remote-mic-app/releases"))
        #expect(!source.contains("showPreReleaseFeedUnavailableAlert"))
    }

    @Test func mainControlledPreviewFlowUsesSingleImmutableStagingArtifact() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let packageWorkflow = try String(
            contentsOf: root.appendingPathComponent(".github/workflows/mac-release-package.yml"),
            encoding: .utf8
        )
        let publicationWorkflow = try String(
            contentsOf: root.appendingPathComponent(".github/workflows/mac-preview-publication.yml"),
            encoding: .utf8
        )
        let stableWorkflow = try String(
            contentsOf: root.appendingPathComponent(".github/workflows/mac-stable-promote.yml"),
            encoding: .utf8
        )
        let stagingSource = try String(
            contentsOf: root.appendingPathComponent("scripts/stage-macos-preview.sh"),
            encoding: .utf8
        )
        let readinessSource = try String(
            contentsOf: root.appendingPathComponent("scripts/verify-release-readiness.sh"),
            encoding: .utf8
        )
        let publicationSource = try String(
            contentsOf: root.appendingPathComponent("scripts/publish-preview-release.sh"),
            encoding: .utf8
        )
        let promotionSource = try String(
            contentsOf: root.appendingPathComponent("scripts/promote-preview-release.sh"),
            encoding: .utf8
        )
        let sourceGuardSource = try String(
            contentsOf: root.appendingPathComponent("scripts/verify-public-release-source.sh"),
            encoding: .utf8
        )

        #expect(packageWorkflow.contains("mode:"))
        #expect(packageWorkflow.contains("expected_commit:"))
        #expect(packageWorkflow.contains("source_branch:"))
        #expect(packageWorkflow.contains("environment: mac-release"))
        #expect(packageWorkflow.contains("prepare-public-release-assets.sh"))
        #expect(packageWorkflow.contains("mac-preview-payload-v"))
        #expect(packageWorkflow.contains("mac-preview-stage-v"))
        #expect(packageWorkflow.contains("test \"$TRIGGER_REF_NAME\" = main"))
        #expect(packageWorkflow.contains("verify-public-release-source.sh"))
        #expect(packageWorkflow.contains("working-directory: release-source"))
        #expect(!packageWorkflow.contains("qualification"))
        #expect(!packageWorkflow.contains("release_mode"))
        #expect(!packageWorkflow.contains("gh release"))
        #expect(publicationWorkflow.contains("source_run_id:"))
        #expect(publicationWorkflow.contains("ui_attestation_b64:"))
        #expect(publicationWorkflow.contains("publish-preview-release.sh"))
        #expect(publicationWorkflow.contains("GH_TOKEN:"))
        #expect(publicationWorkflow.contains("ref: ${{ github.sha }}"))
        #expect(publicationWorkflow.contains("TRIGGER_REPOSITORY"))
        #expect(publicationWorkflow.contains("github.ref_name == 'main'"))
        let publicationWithoutFeedToken = publicationWorkflow.replacingOccurrences(
            of: "secrets.SAYALL_FEED_SYNC_TOKEN", with: "feed_sync_credential"
        )
        #expect(!publicationWithoutFeedToken.contains("secrets."))
        #expect(publicationWorkflow.contains("sync-update-feeds.mjs --preflight"))
        #expect(publicationWorkflow.contains("PUBLISH_PUBLIC_HOOK"))
        #expect(publicationWorkflow.contains("SAYALL_FEED_SYNC_GH_TOKEN"))
        #expect(!publicationWorkflow.contains("environment: mac-release"))
        #expect(stableWorkflow.contains("promote-preview-release.sh"))
        #expect(stableWorkflow.contains("environment: mac-stable-release"))
        #expect(stableWorkflow.contains("github.ref_name == 'main'"))
        #expect(!stableWorkflow.contains("workflow_run:"))
        #expect(!stableWorkflow.contains("package-macos-release"))
        #expect(!stableWorkflow.contains("upload-artifact"))
        #expect(stagingSource.contains("--raw-field \"mode=$MODE\""))
        #expect(stagingSource.contains("run_title=\"mac-release $MODE $source_branch $commit\""))
        #expect(stagingSource.contains("--include"))
        #expect(stagingSource.contains("verify-release-readiness.sh"))
        #expect(readinessSource.contains("mac-update-feed-preflight.yml"))
        #expect(readinessSource.contains("actions/runners"))
        #expect(readinessSource.contains("releases/latest"))
        #expect(readinessSource.contains("baseline.zip"))
        #expect(stagingSource.contains("verify-release-dependency-pins.sh\" tokens"))
        #expect(stagingSource.contains("--ref main"))
        #expect(stagingSource.contains("source_branch=$source_branch"))
        #expect(sourceGuardSource.contains("hotfix/vX.Y.Z"))
        #expect(sourceGuardSource.contains("SOURCE_BASE_COMMIT"))
        #expect(sourceGuardSource.contains("public releases accept only main or hotfix/vX.Y.Z"))
        #expect(publicationSource.contains("recover-preview-stage.sh"))
        #expect(publicationSource.contains("candidate-provenance.json"))
        #expect(publicationSource.contains("releases/latest"))
        #expect(publicationSource.contains("stagedAt"))
        #expect(publicationSource.contains("--arg stagedAt \"$staged_at\""))
        #expect(!publicationSource.contains("--arg publishedAt \"$(/bin/date"))
        #expect(publicationSource.contains("record-preview-ui-attestation.sh\" verify"))
        #expect(publicationSource.contains("Preview publication must run from exact origin/main"))
        #expect(publicationSource.contains("HD838A/remote-mic-app"))
        #expect(publicationSource.contains("/mac/channels/$channel/$appcast"))
        #expect(promotionSource.contains("--prerelease=false"))
        #expect(!promotionSource.contains("/mac/channels/stable/$appcast"))
        #expect(promotionSource.contains("releases/download/$TAG/$appcast"))
        #expect(promotionSource.contains("releases/latest/download/$appcast"))
        #expect(stableWorkflow.contains("verify-stable-update-feed.mjs"))
        if let sync = stableWorkflow.range(of: "node scripts/sync-update-feeds.mjs \""),
           let verify = stableWorkflow.range(of: "node scripts/verify-stable-update-feed.mjs") {
            #expect(sync.lowerBound < verify.lowerBound)
        } else {
            Issue.record("stable workflow must synchronize feeds before verifying them")
        }
        #expect(promotionSource.contains("candidate-provenance.json"))
        #expect(promotionSource.contains("needs_promotion=0"))
        #expect(promotionSource.contains("already Stable"))
        #expect(promotionSource.contains("GITHUB_WORKFLOW_REF"))
        #expect(promotionSource.contains("HD838A/remote-mic-app"))
        #expect(!promotionSource.contains("package-macos-release"))
        #expect(!promotionSource.contains("notary"))
    }

    @Test func previewPreparationBumpsOnlyForOccupiedPublicIdentity() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let preparationSource = try String(
            contentsOf: root.appendingPathComponent("scripts/prepare-preview-release.sh"),
            encoding: .utf8
        )
        let fixtureSource = try String(
            contentsOf: root.appendingPathComponent("scripts/test-macos-release-flow.sh"),
            encoding: .utf8
        )

        #expect(preparationSource.contains("git ls-remote --exit-code origin"))
        #expect(preparationSource.contains("increment_patch"))
        #expect(preparationSource.contains("SELECTED_VERSION"))
        #expect(preparationSource.contains("SELECTED_BUILD"))
        #expect(!preparationSource.contains("release/pre-v"))
        #expect(!preparationSource.contains("qualification"))
        #expect(fixtureSource.contains("PREVIEW RELEASE PREPARATION FIXTURE PASS"))
        #expect(fixtureSource.contains("1.9.11"))
    }

    @Test func releaseControlPlaneFixtureHasExecutableRegressionCoverage() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let fixture = root.appendingPathComponent("scripts/test-macos-release-flow.sh")
        let fixtureSource = try String(contentsOf: fixture, encoding: .utf8)
        #expect(fixtureSource.contains("-u SAYALL_SIRI_REMOTE_PACKAGE_PATH"))
        #expect(fixtureSource.contains("-u SAYALL_COMBINATION_ACTIONS_PATH"))
        #expect(fixtureSource.contains("-u SAYALL_BUTTON_PROFILES_PACKAGE_PATH"))
        #expect(fixtureSource.contains("-u SAYALL_TEST_BUTTON_PROFILES_FREE"))
        #expect(fixtureSource.contains("-u SAYALL_MEMBERSHIP_ADAPTER_PACKAGE_PATH"))
        #expect(fixtureSource.contains("-u SAYALL_MEMBERSHIP_PACKAGE_PATH"))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = [fixture.path]
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe
        try process.run()
        process.waitUntilExit()
        let output = String(
            data: outputPipe.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8
        ) ?? ""
        let error = String(
            data: errorPipe.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8
        ) ?? ""
        #expect(
            process.terminationStatus == 0,
            "Release control-plane fixture failed. stdout: \(output) stderr: \(error)"
        )
    }

    @Test func releaseCriticalWorkflowsPinActionsToFullCommits() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let workflowPaths = [
            ".github/workflows/mac-ci.yml",
            ".github/workflows/mac-private-ci.yml",
            ".github/workflows/mac-release-package.yml",
            ".github/workflows/mac-preview-publication.yml",
            ".github/workflows/mac-stable-promote.yml",
        ]
        let approvedActionReferences = [
            "actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09",
            "actions/download-artifact@634f93cb2916e3fdff6788551b99b062d0335ce0",
            "actions/upload-artifact@ea165f8d65b6e75b540449e92b4886f43607fa02",
        ]
        var combinedSource = ""

        for workflowPath in workflowPaths {
            let source = try String(
                contentsOf: root.appendingPathComponent(workflowPath),
                encoding: .utf8
            )
            combinedSource += source
            let actionUseLines = source.split(separator: "\n").filter {
                $0.contains("uses: actions/")
            }
            #expect(!actionUseLines.isEmpty)
            for actionUseLine in actionUseLines {
                #expect(
                    approvedActionReferences.contains {
                        actionUseLine.contains($0)
                    }
                )
                #expect(!actionUseLine.contains("@v"))
            }
        }

        #expect(combinedSource.contains(approvedActionReferences[0]))
        #expect(!combinedSource.contains("mac-preview-candidate.yml"))
        #expect(!combinedSource.contains("release-guard.yml"))
    }

    @Test func intelVenturaReleaseLineStaysIsolatedFromAppleSilicon() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let variantSource = try String(
            contentsOf: root.appendingPathComponent("scripts/release-variant.sh"),
            encoding: .utf8
        )
        let workflowSource = try String(
            contentsOf: root.appendingPathComponent(
                ".github/workflows/mac-ci.yml"
            ),
            encoding: .utf8
        )
        let preinstallSource = try String(
            contentsOf: root.appendingPathComponent(
                "packaging/virtual-mic-driver/install/preinstall"
            ),
            encoding: .utf8
        )
        let packageVerifierSource = try String(
            contentsOf: root.appendingPathComponent(
                "scripts/verify-virtual-mic-driver-pkg.sh"
            ),
            encoding: .utf8
        )
        let installerGuardScript = root.appendingPathComponent(
            "scripts/test-installer-architecture-guard.sh"
        )
        let installerGuardSource = try String(
            contentsOf: installerGuardScript,
            encoding: .utf8
        )
        let transcriptHistorySource = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/RemoteMic/TranscriptHistorySection.swift"
            ),
            encoding: .utf8
        )

        #expect(variantSource.contains("RELEASE_VARIANT=\"${RELEASE_VARIANT:-apple-silicon}\""))
        #expect(variantSource.contains("arm64-apple-macosx14.0"))
        #expect(variantSource.contains("x86_64-apple-macosx13.0"))
        #expect(variantSource.contains("RELEASE_OUTPUT_DIR=\"$ROOT/dist/intel\""))
        #expect(variantSource.contains("RELEASE_APPCAST_NAME=\"appcast-intel.xml\""))
        #expect(variantSource.contains("RELEASE_ASSET_SUFFIX=\"-Intel\""))
        #expect(variantSource.contains(
            "https://download.sayall.app/mac/channels/stable/appcast.xml"
        ))
        #expect(variantSource.contains(
            "https://download.sayall.app/mac/channels/stable/appcast-intel.xml"
        ))

        #expect(workflowSource.contains("RELEASE_VARIANT: apple-silicon"))
        #expect(workflowSource.contains("RELEASE_VARIANT: intel"))
        #expect(workflowSource.contains("x86_64-apple-macosx13.0"))
        #expect(workflowSource.contains("apple-silicon"))
        #expect(workflowSource.contains("intel"))
        #expect(transcriptHistorySource.contains(
            ".onChange(of: applications.map(\\.id)) { _ in"
        ))
        #expect(transcriptHistorySource.contains(
            ".onChange(of: activeApplicationKey) { applicationKey in"
        ))
        #expect(!transcriptHistorySource.contains(") { _, _ in"))

        #expect(preinstallSource.contains("CURRENT_ARCHITECTURE"))
        #expect(preinstallSource.contains("/usr/sbin/sysctl -in hw.optional.arm64"))
        #expect(!preinstallSource.contains("/usr/bin/uname -m"))
        #expect(preinstallSource.contains("Download the Intel version"))
        #expect(preinstallSource.contains("Download the Apple Silicon version"))
        #expect(!preinstallSource.contains("/bin/rm -rf -- \"$APP_DESTINATION\""))
        #expect(preinstallSource.contains("will be updated atomically"))
        #expect(packageVerifierSource.contains("preinstall must not delete an existing SayAll.app"))
        #expect(preinstallSource.contains("INSTALLED_BUILD="))
        #expect(preinstallSource.contains("The existing app was left intact. Use a newer installer."))
        #expect(packageVerifierSource.contains("PackageBuild raw"))
        #expect(packageVerifierSource.contains(
            "package scripts must not require Xcode or Command Line Tools"
        ))
        #expect(packageVerifierSource.contains("RemoteMicComponent.pkg"))
        #expect(packageVerifierSource.contains("Status: no signature"))
        #expect(packageVerifierSource.contains(
            "The deployable outer product archive is the Installer trust boundary."
        ))
        #expect(packageVerifierSource.contains("/usr/sbin/spctl -a -vv -t install \"$PACKAGE\""))
        #expect(packageVerifierSource.contains("my.result.type = 'Fatal'"))
        #expect(installerGuardSource.contains("INSTALLER ARCHITECTURE GUARD TEST PASS"))
        #expect(installerGuardSource.contains("assert_unsigned_stage_block"))
        #expect(installerGuardSource.contains("component-sign-mutation"))
        #expect(installerGuardSource.contains("product-sign-mutation"))
        #expect(installerGuardSource.contains("unexpectedly accepted --sign"))

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = [installerGuardScript.path]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    @Test func ordinaryDmgHasOneInstallerAndKeepsHealthyDriver() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let dmgSource = try String(
            contentsOf: root.appendingPathComponent("scripts/build-dmg.sh"),
            encoding: .utf8
        )
        let postinstallSource = try String(
            contentsOf: root.appendingPathComponent(
                "packaging/virtual-mic-driver/install/postinstall"
            ),
            encoding: .utf8
        )
        let verifierSource = try String(
            contentsOf: root.appendingPathComponent("scripts/verify-dmg.sh"),
            encoding: .utf8
        )

        #expect(dmgSource.contains("$STAGING/$INSTALL_PACKAGE"))
        #expect(!dmgSource.contains("$STAGING/$DISPLAY_NAME.app"))
        #expect(!dmgSource.contains("$STAGING/$UNINSTALL_PACKAGE"))
        #expect(!dmgSource.contains("ln -s /Applications"))
        #expect(verifierSource.contains("EXPECTED_ROOT_ENTRIES=\"$RELEASE_INSTALL_PACKAGE_NAME\""))
        #expect(postinstallSource.contains("driver_is_healthy_and_current()"))
        #expect(postinstallSource.contains("/usr/bin/file -b \"$1\""))
        #expect(postinstallSource.contains("CFBundleVersion"))
        #expect(postinstallSource.contains("/usr/bin/codesign --verify --deep --strict"))
        #expect(postinstallSource.contains("was kept in place"))
        #expect(!postinstallSource.contains("/usr/bin/lipo"))
        #expect(!postinstallSource.contains("xcrun"))
    }

    @Test func releaseBundleNameMatchesBrandingAndInstallerPaths() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        func source(_ path: String) throws -> String {
            try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        }

        let buildSource = try source("scripts/build-app.sh")
        let runSource = try source("script/build_and_run.sh")
        let notarizeSource = try source("scripts/notarize-release.sh")
        let dmgSource = try source("scripts/build-dmg.sh")
        let dmgVerifierSource = try source("scripts/verify-dmg.sh")
        let packageSource = try source("scripts/build-virtual-mic-driver-pkg.sh")
        let packageVerifierSource = try source("scripts/verify-virtual-mic-driver-pkg.sh")
        let releaseVariantSource = try source("scripts/release-variant.sh")
        let appleSiliconDistribution = try source(
            "packaging/virtual-mic-driver/distribution/apple-silicon.xml"
        )
        let intelDistribution = try source(
            "packaging/virtual-mic-driver/distribution/intel.xml"
        )
        let appVerifierSource = try source("scripts/verify-app.sh")
        let publishSource = try source("scripts/publish-preview-release.sh")
        let preinstallSource = try source("packaging/virtual-mic-driver/install/preinstall")
        let postinstallSource = try source("packaging/virtual-mic-driver/install/postinstall")
        let trashHelperSource = try source(
            "packaging/virtual-mic-driver/install/trash-legacy-app.zsh"
        )
        let trashMigrationTest = root.appendingPathComponent(
            "scripts/test-legacy-app-trash-migration.sh"
        )
        let infoPlist = try #require(
            NSDictionary(contentsOf: root.appendingPathComponent("Resources/Info.plist"))
        )
        let englishInfo = try source("Resources/en.lproj/InfoPlist.strings")
        let chineseInfo = try source("Resources/zh-Hans.lproj/InfoPlist.strings")

        #expect(buildSource.contains("DISPLAY_NAME=\"SayAll\""))
        #expect(runSource.contains("dist/SayAll.app"))
        #expect(notarizeSource.contains("DISPLAY_NAME=\"SayAll\""))
        #expect(notarizeSource.contains("ditto -c -k --keepParent \"$APP\" \"$UPDATE_ZIP\""))
        #expect(dmgSource.contains("DISPLAY_NAME=\"SayAll\""))
        #expect(dmgVerifierSource.contains("DISPLAY_NAME=\"SayAll\""))
        #expect(packageSource.contains("APP=\"$OUTPUT_DIR/SayAll.app\""))
        #expect(packageSource.contains("$PAYLOAD_ROOT/Applications/SayAll.app"))
        #expect(packageSource.contains("Set :$component_index:BundleIsRelocatable false"))
        #expect(packageSource.contains("Add :$component_index:BundleIsRelocatable bool false"))
        #expect(packageSource.contains("Install SayAll-unsigned.pkg"))
        #expect(packageSource.contains("Uninstall SayAll-unsigned.pkg"))
        #expect(releaseVariantSource.contains(
            "RELEASE_INSTALL_PACKAGE_NAME=\"Install SayAll.pkg\""
        ))
        #expect(releaseVariantSource.contains(
            "RELEASE_UNINSTALL_PACKAGE_NAME=\"Uninstall SayAll.pkg\""
        ))
        #expect(releaseVariantSource.contains(
            "RELEASE_INSTALL_PACKAGE_NAME=\"Install SayAll Intel.pkg\""
        ))
        #expect(releaseVariantSource.contains(
            "RELEASE_UNINSTALL_PACKAGE_NAME=\"Uninstall SayAll Intel.pkg\""
        ))
        #expect(appleSiliconDistribution.contains("<title>SayAll</title>"))
        #expect(intelDistribution.contains("<title>SayAll</title>"))
        #expect(packageVerifierSource.contains("./Applications/SayAll.app/Contents/Info.plist"))
        #expect(packageVerifierSource.contains("*/Applications/SayAll.app"))
        #expect(appVerifierSource.contains("test \"${APP:t}\" = \"SayAll.app\""))
        #expect(appVerifierSource.contains("CFBundleName raw"))
        #expect(publishSource.contains("candidate-provenance.json"))
        #expect(publishSource.contains("public_dir"))

        #expect(preinstallSource.contains("Applications/SayAll.app"))
        #expect(preinstallSource.contains("Applications/Remote Mic.app"))
        #expect(preinstallSource.contains("Applications/无线麦.app"))
        #expect(preinstallSource.contains("OWNED_APP_FOUND=1"))
        #expect(preinstallSource.contains("/usr/bin/pkill -x RemoteMic"))
        #expect(preinstallSource.contains("before updating the audio driver"))
        #expect(!preinstallSource.contains("/bin/rm -rf -- \"$legacy_path\""))
        #expect(postinstallSource.contains("move_legacy_app_to_trash_if_owned"))
        #expect(postinstallSource.contains("LEGACY_APP_TRASH_ROOT"))
        #expect(postinstallSource.contains("com.hd838a.RemoteMic"))
        #expect(trashHelperSource.contains("/bin/mv -n -- \"$legacy_path\""))
        #expect(trashHelperSource.contains("where it can be restored if needed"))
        #expect(!trashHelperSource.contains("/bin/rm"))
        let canonicalVerification = try #require(
            postinstallSource.range(
                of: "/usr/bin/codesign --verify --deep --strict \"$APP_DESTINATION\""
            )
        )
        let legacyCleanupDefinition = try #require(
            postinstallSource.range(of: "move_legacy_app_to_trash_if_owned")
        )
        #expect(canonicalVerification.lowerBound < legacyCleanupDefinition.lowerBound)

        #expect(infoPlist["CFBundleDisplayName"] as? String == "SayAll")
        #expect(infoPlist["CFBundleName"] as? String == "SayAll")
        #expect(infoPlist["CFBundleExecutable"] as? String == "RemoteMic")
        #expect(infoPlist["CFBundleIdentifier"] as? String == "com.hd838a.RemoteMic")
        #expect(englishInfo.contains("\"CFBundleDisplayName\" = \"SayAll\";"))
        #expect(englishInfo.contains("\"CFBundleName\" = \"SayAll\";"))
        #expect(chineseInfo.contains("\"CFBundleDisplayName\" = \"无线麦 SayAll\";"))
        #expect(chineseInfo.contains("\"CFBundleName\" = \"无线麦 SayAll\";"))

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = [trashMigrationTest.path]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    @Test func stablePromotionOnlyChangesExistingPreviewClassification() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let promotionWorkflow = try String(
            contentsOf: root.appendingPathComponent(".github/workflows/mac-stable-promote.yml"),
            encoding: .utf8
        )
        let promotionSource = try String(
            contentsOf: root.appendingPathComponent("scripts/promote-preview-release.sh"),
            encoding: .utf8
        )

        #expect(promotionWorkflow.contains("workflow_dispatch:"))
        #expect(promotionWorkflow.contains("tag:"))
        #expect(promotionWorkflow.contains("environment: mac-stable-release"))
        #expect(promotionWorkflow.contains("group: mac-stable-promotion"))
        #expect(promotionWorkflow.contains("ref: ${{ github.sha }}"))
        #expect(promotionWorkflow.contains("TRIGGER_REPOSITORY"))
        #expect(promotionWorkflow.contains("./scripts/promote-preview-release.sh"))
        #expect(!promotionWorkflow.contains("workflow_run:"))
        #expect(!promotionWorkflow.contains("request_id:"))
        #expect(!promotionWorkflow.contains("upload-artifact"))
        #expect(!promotionWorkflow.contains("notarize-release.sh"))
        #expect(!promotionWorkflow.contains("package-macos-release"))
        #expect(promotionSource.contains("case \"$is_prerelease\" in"))
        #expect(promotionSource.contains("--prerelease=false"))
        #expect(promotionSource.contains("git branch --show-current"))
        #expect(promotionSource.contains("origin/main"))
        #expect(promotionSource.contains("verify-public-release-source.sh"))
        #expect(promotionSource.contains("--arg commit \"$source_commit\""))
        #expect(promotionSource.contains("Candidate provenance is invalid"))
        #expect(promotionSource.contains("provenance_schema"))
        #expect(promotionSource.contains("Unsupported candidate provenance schema"))
        #expect(promotionSource.contains("legacy-release-main"))
        #expect(promotionSource.contains("expected_asset_count"))
        #expect(promotionSource.contains("asset set"))
        #expect(!promotionSource.contains("run-release-stage"))
        #expect(!promotionSource.contains("codesign"))
        #expect(!promotionSource.contains("notarytool"))
    }

    @Test func releaseAssetsKeepLocalizedNotesAndImmutableUrls() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let assetSource = try String(
            contentsOf: root.appendingPathComponent("scripts/prepare-public-release-assets.sh"),
            encoding: .utf8
        )
        let contract = try #require(JSONSerialization.jsonObject(
            with: Data(contentsOf: root.appendingPathComponent("config/release-assets.json"))
        ) as? [String: Any])
        let manifests = try #require(contract["manifests"] as? [String: [[String: String]]])
        let currentAssets = try #require(manifests["2"])
        #expect(Set(currentAssets.compactMap { $0["name"] }) == Set([
            "SayAll-{version}-{build}.zip", "SayAll-{version}-{build}-Intel.zip",
            "SayAll-{version}-{build}.zh.txt", "SayAll-{version}-{build}.en.txt",
            "SayAll-{version}-{build}-AppleSilicon-install.pkg",
            "SayAll-{version}-{build}-Intel-install.pkg",
            "SayAll-{version}-{build}-AppleSilicon-uninstall.pkg",
            "SayAll-{version}-{build}-Intel-uninstall.pkg",
            "appcast.xml", "appcast-intel.xml",
        ]))
        #expect(manifests["1"]?.count == 13)
        #expect(assetSource.contains("release-assets.py\" copies"))
        #expect(assetSource.contains("production_prefix"))
        #expect(assetSource.contains("staged-assets.json"))
        #expect(assetSource.contains("verify-staged-release-assets.sh"))
        #expect(assetSource.contains("ASSET_COUNT: $asset_count"))
        #expect(!assetSource.contains("candidate-provenance.json"))
    }

    @Test func protectedGitHubActionsReleasePackagesBothMacArchitectures() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let workflowSource = try String(
            contentsOf: root.appendingPathComponent(".github/workflows/mac-release-package.yml"),
            encoding: .utf8
        )
        let bootstrapSource = try String(
            contentsOf: root.appendingPathComponent(
                "scripts/package-macos-release-in-actions.sh"
            ),
            encoding: .utf8
        )

        #expect(workflowSource.contains("workflow_dispatch:"))
        #expect(workflowSource.contains("environment: mac-release"))
        #expect(workflowSource.contains("RELEASE_CREDENTIALS_DEPLOY_KEY"))
        #expect(workflowSource.contains("APPLE_SIGNING_MATCH_DEPLOY_KEY"))
        #expect(workflowSource.contains("RELEASE_AGE_IDENTITY"))
        #expect(workflowSource.contains("SAYALL_PRIVATE_RELEASE_READ_TOKEN"))
        #expect(workflowSource.contains(
            "steps.release-dependencies.outputs.sayall_private_platform_version"
        ))
        #expect(!workflowSource.contains("SAYALL_MAC_REMOTE_DEPLOY_KEY"))
        #expect(!workflowSource.contains("steps.release-dependencies.outputs.sayall_mac_remote_commit"))
        #expect(workflowSource.contains("REQUIRE_SAYALL_MAC_REMOTE_PACKAGE=1"))
        #expect(!workflowSource.contains("build-private-xcframeworks.sh"))
        #expect(workflowSource.contains("HD838A/remotemic-notary-secrets"))
        #expect(workflowSource.contains("HD838A/apple-signing-match"))
        #expect(workflowSource.contains("package-macos-release-in-actions.sh"))
        #expect(workflowSource.contains("REMOTE_MIC_SENTRY_DSN: ${{ secrets.REMOTE_MIC_SENTRY_DSN }}"))
        #expect(workflowSource.contains(
            "SAYALL_DIAGNOSTIC_PUBLIC_KEY_BASE64: ${{ secrets.SAYALL_DIAGNOSTIC_PUBLIC_KEY_BASE64 }}"
        ))
        #expect(workflowSource.contains("Validate protected diagnostics configuration"))
        #expect(workflowSource.contains("mode:"))
        #expect(workflowSource.contains("expected_commit:"))
        #expect(workflowSource.contains("prepare-public-release-assets.sh"))
        #expect(workflowSource.contains("mac-preview-payload-v"))
        #expect(workflowSource.contains("mac-preview-stage-v"))
        #expect(!workflowSource.contains("needs: validate-candidate"))
        #expect(workflowSource.contains("actions: read"))
        #expect(workflowSource.contains("pull-requests: read"))
        #expect(bootstrapSource.contains("GITHUB_ACTIONS"))
        #expect(bootstrapSource.contains("run-with-isolated-release-keychain.sh"))
        #expect(bootstrapSource.contains("validate-notary-secrets-repo.sh"))
        #expect(bootstrapSource.contains("validate-signing-repo.sh"))
        #expect(bootstrapSource.contains("MATCH_GIT_URL=\"file://$MATCH_REPO\""))
        #expect(bootstrapSource.contains("rev-parse refs/heads/main"))
        #expect(bootstrapSource.contains("readonly Match checkout must expose local main at its exact pinned HEAD"))
        #expect(bootstrapSource.contains("SPARKLE_PRIVATE_KEY_ENCRYPTED_FILE"))
        #expect(!workflowSource.contains("CERTIFICATE_BASE64"))
        #expect(!workflowSource.contains("NOTARY_API_KEY_BASE64"))
        #expect(!workflowSource.contains("SPARKLE_PRIVATE_KEY_BASE64"))
        #expect(!workflowSource.contains("pull_request:"))
        #expect(!workflowSource.contains("push:"))
    }

    @Test func audioServiceRestartNeverAbortsInstallerScripts() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let scriptPaths = [
            "scripts/install-virtual-mic-driver.sh",
            "scripts/uninstall-virtual-mic-driver.sh",
            "packaging/virtual-mic-driver/install/postinstall",
            "packaging/virtual-mic-driver/uninstall/postinstall",
        ]

        // Static gate: no script may invoke a process killer as a bare statement.
        // Under `set -euo pipefail` a non-matching killall exits non-zero and
        // aborts the script *after* the driver payload was already installed or
        // removed, so the installer reports failure for work that succeeded.
        // Allowed forms: the pgrep-guarded restart branch, or an explicit
        // best-effort `|| true` (e.g. stopping the app before trashing it).
        let bareKiller = try NSRegularExpression(
            pattern: #"(?m)^[[:space:]]*(?:/usr/bin/)?(?:killall|pkill)[^|\n]*$"#
        )
        for path in scriptPaths {
            let source = try String(
                contentsOf: root.appendingPathComponent(path),
                encoding: .utf8
            )
            #expect(source.contains("set -euo pipefail"))
            #expect(
                source.contains("restart_audio_service() {"),
                "\(path) must route the audio-service restart through the guarded function"
            )
            #expect(
                source.contains("pgrep -qx coreaudiod"),
                "\(path) must check whether the audio service runs before restarting it"
            )
            let range = NSRange(source.startIndex..., in: source)
            #expect(
                bareKiller.firstMatch(in: source, range: range) == nil,
                "\(path) calls a process killer as an unguarded bare statement"
            )
        }

        // Behavioral proof: run the shipped restart_audio_service function from
        // every script with pgrep/killall stubs that fail. The absolute paths in
        // the pkg scripts are rewritten to bare names in the extracted copy so
        // PATH stubs can intercept them; the shipped text itself is asserted
        // above. All three scenarios must exit 0 and report honestly.
        let scenarios: [(pgrep: Int32, killall: Int32, expectedMessage: String)] = [
            (1, 1, "not running"),
            (0, 1, "could not be restarted"),
            (0, 0, "Restarted"),
        ]
        for path in scriptPaths {
            for scenario in scenarios {
                let result = try runRestartAudioServiceScenario(
                    scriptAt: root.appendingPathComponent(path),
                    pgrepExitCode: scenario.pgrep,
                    killallExitCode: scenario.killall
                )
                #expect(
                    result.status == 0,
                    "\(path) aborted with status \(result.status) (pgrep=\(scenario.pgrep) killall=\(scenario.killall)): \(result.output)"
                )
                #expect(
                    result.output.contains(scenario.expectedMessage),
                    "\(path) reported \(result.output) instead of \(scenario.expectedMessage)"
                )
            }
        }
    }

    @Test func uninstallerCleanupFixturePasses() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = [
            root.appendingPathComponent("scripts/test-uninstaller-cleanup.sh").path,
        ]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(
            decoding: pipe.fileHandleForReading.readDataToEndOfFile(),
            as: UTF8.self
        )
        process.waitUntilExit()
        #expect(process.terminationStatus == 0, "\(output)")
        #expect(output.contains("UNINSTALLER CLEANUP TEST PASS"))
    }

    /// Extracts the shipped `restart_audio_service` function from a script and
    /// runs it under `set -euo pipefail` with PATH stubs for pgrep and killall
    /// whose exit codes are injected. Returns the exit status and combined output.
    private func runRestartAudioServiceScenario(
        scriptAt scriptURL: URL,
        pgrepExitCode: Int32,
        killallExitCode: Int32
    ) throws -> (status: Int32, output: String) {
        let work = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("remote-mic-audio-restart-\(UUID().uuidString)")
        let fakeBin = work.appendingPathComponent("bin")
        defer { try? FileManager.default.removeItem(at: work) }
        try FileManager.default.createDirectory(at: fakeBin, withIntermediateDirectories: true)
        for (tool, code) in [("pgrep", pgrepExitCode), ("killall", killallExitCode)] {
            let stub = fakeBin.appendingPathComponent(tool)
            try "#!/bin/sh\nexit \(code)\n".write(to: stub, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: stub.path
            )
        }

        let extracted = try extractRestartAudioServiceFunction(from: scriptURL)
        // Absolute paths bypass PATH stubs, so the harness copy rewrites them
        // to bare names; the shipped text itself is asserted by the static gate.
        let testableBody = extracted
            .replacingOccurrences(of: "/usr/bin/pgrep", with: "pgrep")
            .replacingOccurrences(of: "/usr/bin/killall", with: "killall")
        let harness = """
            set -euo pipefail
            installer_message() { print -- "$2"; }
            \(testableBody)
            restart_audio_service
            """

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-c", harness]
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "\(fakeBin.path):\(environment["PATH"] ?? "/usr/bin:/bin")"
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        let output = String(
            decoding: pipe.fileHandleForReading.readDataToEndOfFile(),
            as: UTF8.self
        )
        return (process.terminationStatus, output)
    }

    /// Returns the text of the shipped `restart_audio_service` zsh function.
    /// Failing the extraction must fail the test, so a renamed or removed
    /// function cannot silently disable the behavioral coverage.
    private func extractRestartAudioServiceFunction(from scriptURL: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/awk")
        process.arguments = [
            "/^restart_audio_service\\(\\) \\{/,/^\\}/",
            scriptURL.path,
        ]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        let output = String(
            decoding: pipe.fileHandleForReading.readDataToEndOfFile(),
            as: UTF8.self
        )
        try #require(
            process.terminationStatus == 0 && output.contains("restart_audio_service() {"),
            "could not extract restart_audio_service from \(scriptURL.path)"
        )
        return output
    }
}
