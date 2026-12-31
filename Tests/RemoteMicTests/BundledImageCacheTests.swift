import AppKit
import Foundation
import Testing
@testable import RemoteMic

@Suite("Bundled image cache")
struct BundledImageCacheTests {
    @Test func resourceLookupReturnsSameDecodedImageOnRepeatCalls() throws {
        let bundle = RemoteMicResourceBundle.mainOrDevelopment
        let first = try #require(
            BundledImageCache.image(
                in: bundle,
                resource: "community-help-douyin-qr",
                withExtension: "png"
            )
        )
        let second = try #require(
            BundledImageCache.image(
                in: bundle,
                resource: "community-help-douyin-qr",
                withExtension: "png"
            )
        )
        #expect(first === second)
        #expect(first.size.width == 512)
        #expect(first.size.height == 512)
    }

    @Test func subdirectoryLookupIsCachedByFileURL() throws {
        let bundle = RemoteMicResourceBundle.mainOrDevelopment
        let first = try #require(
            BundledImageCache.image(
                in: bundle,
                resource: "appstore-badge-en-light",
                withExtension: "png",
                subdirectory: "Onboarding"
            )
        )
        let second = try #require(
            BundledImageCache.image(
                in: bundle,
                resource: "appstore-badge-en-light",
                withExtension: "png",
                subdirectory: "Onboarding"
            )
        )
        #expect(first === second)
    }

    @Test func missingResourceReturnsNil() {
        #expect(
            BundledImageCache.image(
                in: RemoteMicResourceBundle.mainOrDevelopment,
                resource: "missing-resource-\(UUID().uuidString)",
                withExtension: "png"
            ) == nil
        )
    }

    @Test func fileURLLookupCachesSeparateFilesIndependently() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BundledImageCacheTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let source = try #require(
            RemoteMicResourceBundle.mainOrDevelopment.url(
                forResource: "standard",
                withExtension: "png",
                subdirectory: "AppIcons"
            )
        )
        let copy = directory.appendingPathComponent("copy.png")
        try FileManager.default.copyItem(at: source, to: copy)

        let original = try #require(BundledImageCache.image(at: source))
        let copied = try #require(BundledImageCache.image(at: copy))
        #expect(original !== copied)
        #expect(BundledImageCache.image(at: copy) === copied)
        #expect(BundledImageCache.image(at: source) === original)
    }
}
