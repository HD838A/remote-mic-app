import AppKit
import Foundation
import Testing
@testable import RemoteMic

@Suite("Mouse cursor indicator")
struct MouseCursorIndicatorTests {
    @Test func layoutCentersTheRingOnTheVisibleCursorBody() {
        let cursor = CGPoint(x: 400, y: 300)
        let layout = MouseCursorIndicatorLayout.frame(
            for: cursor,
            screenFrame: CGRect(x: 0, y: 0, width: 1_000, height: 800)
        )
        let center = CGPoint(
            x: cursor.x + MouseCursorIndicatorLayout.cursorBodySize.width / 2,
            y: cursor.y - MouseCursorIndicatorLayout.cursorBodySize.height / 2
        )

        #expect(layout.midX == center.x)
        #expect(layout.midY == center.y)
        #expect(layout.contains(cursor))
    }

    @Test func layoutStaysInsideTheDisplayAtScreenEdges() {
        let screenFrame = CGRect(x: 0, y: 0, width: 1_000, height: 800)
        for cursor in [
            CGPoint(x: 999, y: 1),
            CGPoint(x: 1, y: 799),
            CGPoint(x: 1, y: 1),
        ] {
            let layout = MouseCursorIndicatorLayout.frame(
                for: cursor,
                screenFrame: screenFrame
            )
            #expect(layout.minX >= screenFrame.minX)
            #expect(layout.minY >= screenFrame.minY)
            #expect(layout.maxX <= screenFrame.maxX)
            #expect(layout.maxY <= screenFrame.maxY)
            #expect(layout.contains(cursor))
        }
    }

    @Test func layoutCanCoverTheDockArea() {
        let screenFrame = CGRect(x: 0, y: 0, width: 1_000, height: 800)
        let cursorInDock = CGPoint(x: 500, y: 12)
        let layout = MouseCursorIndicatorLayout.frame(
            for: cursorInDock,
            screenFrame: screenFrame
        )
        #expect(layout.contains(cursorInDock))
        #expect(layout.minY == 0)
    }

    @Test func indicatorVisibilityDefaultsToOnAndPersists() throws {
        let suiteName = "RemoteMicTests.MouseCursorIndicator.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.mouseCursorIndicatorEnabled)
        settings.mouseCursorIndicatorEnabled = false
        #expect(!AppSettings(defaults: defaults).mouseCursorIndicatorEnabled)
    }

    @Test func indicatorVisibilitySurvivesExportedConfiguration() throws {
        let sourceName = "RemoteMicTests.MouseCursorIndicatorSource.\(UUID().uuidString)"
        let targetName = "RemoteMicTests.MouseCursorIndicatorTarget.\(UUID().uuidString)"
        let sourceDefaults = try #require(TestUserDefaults(suiteName: sourceName))
        let targetDefaults = try #require(TestUserDefaults(suiteName: targetName))
        defer {
            sourceDefaults.removePersistentDomain(forName: sourceName)
            targetDefaults.removePersistentDomain(forName: targetName)
        }

        let source = AppSettings(defaults: sourceDefaults)
        source.mouseCursorIndicatorEnabled = false
        let target = AppSettings(defaults: targetDefaults)
        try target.importConfiguration(from: source.exportedConfigurationData())
        #expect(!target.mouseCursorIndicatorEnabled)
    }

    @MainActor
    @Test func disabledIndicatorNeverShowsTheOverlay() {
        let controller = MouseCursorIndicatorController(isEnabled: { false })
        defer { controller.stop() }

        controller.show()
        #expect(!controller.isVisibleForTesting)
    }

    @MainActor
    @Test func enabledIndicatorShowsAndStopsImmediately() {
        let controller = MouseCursorIndicatorController(isEnabled: { true })
        defer { controller.stop() }

        controller.show()
        #expect(controller.isVisibleForTesting)
        controller.setEnabled(false)
        #expect(!controller.isVisibleForTesting)
    }

    @MainActor
    @Test func productionViewRendersReviewArtifactsWhenRequested() throws {
        guard let outputDirectory = ProcessInfo.processInfo.environment[
            "SAYALL_MOUSE_CURSOR_INDICATOR_SCREENSHOT_DIR"
        ], !outputDirectory.isEmpty else { return }
        let directory = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        for (name, appearance) in [
            ("light", NSAppearance.Name.aqua),
            ("dark", NSAppearance.Name.darkAqua),
        ] {
            let view = MouseCursorIndicatorView(
                frame: NSRect(
                    x: 0,
                    y: 0,
                    width: MouseCursorIndicatorLayout.windowSize,
                    height: MouseCursorIndicatorLayout.windowSize
                )
            )
            view.appearance = NSAppearance(named: appearance)
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                Issue.record("Unable to allocate mouse cursor indicator bitmap")
                return
            }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let data = bitmap.representation(using: .png, properties: [:]) else {
                Issue.record("Unable to encode mouse cursor indicator PNG")
                return
            }
            try data.write(to: directory.appendingPathComponent(
                "mouse-cursor-indicator-\(name).png"
            ))
        }
    }

    @Test func indicatorSettingHasCompleteLocalizedCopy() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        for localization in ["zh-Hans", "en"] {
            let contents = try String(
                contentsOf: root.appendingPathComponent(
                    "Resources/\(localization).lproj/Localizable.strings"
                ),
                encoding: .utf8
            )
            #expect(contents.contains("\"button_mapping.mouse_cursor_indicator.label\" ="))
            #expect(contents.contains("\"button_mapping.mouse_cursor_indicator.hint\" ="))
            #expect(contents.contains("\"button_mapping.mouse_distance.acceleration_hint\" ="))
        }
    }
}
