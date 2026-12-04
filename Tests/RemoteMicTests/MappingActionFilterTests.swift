import Foundation
import Testing
@testable import RemoteMic

@Suite("Mapping action filters")
struct MappingActionFilterTests {
    @Test func touchSurfaceReplacesTheMouseFilter() {
        let touch = MappingActionFilter.visibleCases(
            macroFeatureVisible: false,
            touchSurfaceVisible: true
        )
        let mouse = MappingActionFilter.visibleCases(
            macroFeatureVisible: false,
            touchSurfaceVisible: false
        )

        #expect(touch == [
            .all, .basicKeys, .customShortcuts, .systemAndMedia, .custom,
            .commonPhrases, .applications, .touch, .hold, .buttonSpeed,
        ])
        #expect(!touch.contains(.mouse))
        #expect(mouse.contains(.mouse))
        #expect(!mouse.contains(.touch))
    }

    @Test func touchFilterNeverExposesActionCategories() {
        for category in ButtonActionCategory.allCases {
            #expect(!MappingActionFilter.touch.includes(category))
        }
    }

    @Test func touchFilterHasLocalizedCopy() throws {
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
            #expect(contents.contains("\"button_mapping.action_filter.touch\" ="))
        }
    }
}
