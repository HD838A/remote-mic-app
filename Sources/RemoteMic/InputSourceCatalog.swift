import AppKit
import Carbon

/// 系统输入源的最小公开描述。只保存系统 ID，不读取第三方输入法的私有设置。
struct SystemInputSource: Identifiable, Equatable {
    let id: String
    let name: String
}

struct AutomaticInputSourceTarget: Equatable {
    let inputSourceID: String
    let restoresPrevious: Bool
}

/// 通过公开 Text Input Source Services 枚举和选择输入源。
enum SystemInputSourceCatalog {
    /// Posted by the system when keyboard input sources are enabled or disabled.
    static let enabledInputSourcesDidChangeNotification = Notification.Name(
        kTISNotifyEnabledKeyboardInputSourcesChanged as String
    )

    /// Posted by the system when the active keyboard input source changes.
    static let selectedInputSourceDidChangeNotification = Notification.Name(
        kTISNotifySelectedKeyboardInputSourceChanged as String
    )

    static func selectableKeyboardSources() -> [SystemInputSource] {
        let sources = TISCreateInputSourceList(nil, false).takeRetainedValue() as NSArray
        var seen = Set<String>()
        return sources.compactMap { object -> SystemInputSource? in
            let source = object as! TISInputSource
            guard stringProperty(kTISPropertyInputSourceCategory, from: source)
                    == (kTISCategoryKeyboardInputSource as String),
                  boolProperty(kTISPropertyInputSourceIsEnabled, from: source) != false,
                  boolProperty(kTISPropertyInputSourceIsSelectCapable, from: source) != false,
                  let id = stringProperty(kTISPropertyInputSourceID, from: source),
                  !id.isEmpty,
                  seen.insert(id).inserted
            else { return nil }
            let name = stringProperty(kTISPropertyLocalizedName, from: source)
                ?? stringProperty(kTISPropertyInputSourceID, from: source)
                ?? id
            return SystemInputSource(id: id, name: name)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func source(withID id: String) -> SystemInputSource? {
        selectableKeyboardSources().first { $0.id == id }
    }

    static func isSelectable(_ id: String) -> Bool {
        source(withID: id) != nil
    }

    static func currentSelectableInputSourceID() -> String? {
        let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        guard let id = stringProperty(kTISPropertyInputSourceID, from: current),
              !id.isEmpty,
              isSelectable(id) else { return nil }
        return id
    }

    private static func stringProperty(
        _ key: CFString,
        from source: TISInputSource
    ) -> String? {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFTypeRef>
            .fromOpaque(pointer)
            .takeUnretainedValue() as? String
    }

    private static func boolProperty(
        _ key: CFString,
        from source: TISInputSource
    ) -> Bool? {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
        return (Unmanaged<CFTypeRef>
            .fromOpaque(pointer)
            .takeUnretainedValue() as? NSNumber)?.boolValue
    }
}
