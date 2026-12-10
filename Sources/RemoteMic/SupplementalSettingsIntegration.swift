import AppKit
import SwiftUI

struct SupplementalSettingsPage: Identifiable, Equatable {
    let id: String
    let title: String
    let systemImage: String
    let showsBadge: Bool

    init(id: String, title: String, systemImage: String, showsBadge: Bool = false) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.showsBadge = showsBadge
    }
}

/// A private row that the host can place in a settings page.
/// The host only owns the placement; the private view owns its copy and state.
struct SupplementalSettingsRow: Identifiable, Equatable {
    let id: String
}

extension Notification.Name {
    static let sayAllSupplementalSettingsPagesDidChange = Notification.Name("SayAllSupplementalSettingsPagesDidChange")
}

/// Optional private pages use a stable metadata/view registration contract.
/// No page URLs, copy or business implementation are part of the public host.
@MainActor
final class SupplementalSettingsIntegration {
    private let provider: NSObject?

    init(provider: NSObject? = nil) {
        if let provider { self.provider = provider }
        else { self.provider = (NSClassFromString("SayAllSupplementalSettingsProvider") as? NSObject.Type)?.init() }
    }
    func pages(localeIdentifier: String) -> [SupplementalSettingsPage] {
        let selector = NSSelectorFromString("pagesForLocaleIdentifier:")
        guard let provider, provider.responds(to: selector),
              let values = provider.perform(selector, with: localeIdentifier)?.takeUnretainedValue() as? [[String: String]] else { return [] }
        return Self.validPages(values)
    }
    static func validPages(_ values: [[String: String]]) -> [SupplementalSettingsPage] {
        var seen = Set<String>()
        return values.compactMap {
            guard let id = $0["id"], !id.isEmpty, id.count <= 80,
                  id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }),
                  let title = $0["title"], !title.isEmpty,
                  let image = $0["systemImage"], !image.isEmpty, seen.insert(id).inserted else { return nil }
            return SupplementalSettingsPage(id: id, title: title, systemImage: image, showsBadge: $0["badge"] == "1")
        }
    }
    func view(pageID: String, localeIdentifier: String) -> AnyView? {
        let selector = NSSelectorFromString("viewForPageID:localeIdentifier:")
        guard let provider, provider.responds(to: selector) else { return nil }
        return AnyView(SupplementalSettingsHostView(provider: provider, pageID: pageID, localeIdentifier: localeIdentifier)
            .id(pageID + ":" + localeIdentifier)
            .ignoresSafeArea(.container, edges: .top))
    }
    func generalSettingsRows(localeIdentifier: String) -> [SupplementalSettingsRow] {
        let selector = NSSelectorFromString("generalSettingsRowsForLocaleIdentifier:")
        guard let provider, provider.responds(to: selector),
              let values = provider.perform(selector, with: localeIdentifier)?.takeUnretainedValue() as? [[String: String]] else { return [] }
        var seen = Set<String>()
        return values.compactMap {
            guard let id = $0["id"], Self.validID(id), seen.insert(id).inserted else { return nil }
            return SupplementalSettingsRow(id: id)
        }
    }
    func generalSettingsView(rowID: String, localeIdentifier: String) -> AnyView? {
        let selector = NSSelectorFromString("viewForGeneralSettingsRowID:localeIdentifier:")
        guard let provider, provider.responds(to: selector) else { return nil }
        return AnyView(SupplementalSettingsRowHostView(provider: provider, rowID: rowID, localeIdentifier: localeIdentifier)
            .id(rowID + ":" + localeIdentifier))
    }
    func feedbackSettingsRows(localeIdentifier: String) -> [SupplementalSettingsRow] {
        let selector = NSSelectorFromString("feedbackSettingsRowsForLocaleIdentifier:")
        guard let provider, provider.responds(to: selector),
              let values = provider.perform(selector, with: localeIdentifier)?.takeUnretainedValue() as? [[String: String]] else { return [] }
        var seen = Set<String>()
        return values.compactMap {
            guard let id = $0["id"], Self.validID(id), seen.insert(id).inserted else { return nil }
            return SupplementalSettingsRow(id: id)
        }
    }
    func feedbackSettingsView(rowID: String, localeIdentifier: String) -> AnyView? {
        let selector = NSSelectorFromString("viewForFeedbackSettingsRowID:localeIdentifier:")
        guard let provider, provider.responds(to: selector) else { return nil }
        return AnyView(SupplementalFeedbackSettingsRowHostView(provider: provider, rowID: rowID, localeIdentifier: localeIdentifier)
            .id(rowID + ":" + localeIdentifier))
    }
    private static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 80
            && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }
}

private struct SupplementalSettingsHostView: NSViewRepresentable {
    let provider: NSObject
    let pageID: String
    let localeIdentifier: String
    func makeNSView(context: Context) -> NSView {
        provider.perform(NSSelectorFromString("viewForPageID:localeIdentifier:"), with: pageID, with: localeIdentifier)?.takeUnretainedValue() as? NSView ?? NSView()
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

private struct SupplementalSettingsRowHostView: NSViewRepresentable {
    let provider: NSObject
    let rowID: String
    let localeIdentifier: String
    func makeNSView(context: Context) -> NSView {
        provider.perform(NSSelectorFromString("viewForGeneralSettingsRowID:localeIdentifier:"), with: rowID, with: localeIdentifier)?.takeUnretainedValue() as? NSView ?? NSView()
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

private struct SupplementalFeedbackSettingsRowHostView: NSViewRepresentable {
    let provider: NSObject
    let rowID: String
    let localeIdentifier: String
    func makeNSView(context: Context) -> NSView {
        provider.perform(NSSelectorFromString("viewForFeedbackSettingsRowID:localeIdentifier:"), with: rowID, with: localeIdentifier)?.takeUnretainedValue() as? NSView ?? NSView()
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
