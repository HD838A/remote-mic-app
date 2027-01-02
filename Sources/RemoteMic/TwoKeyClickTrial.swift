import Foundation

/// One demo target used by the Two-key Click guide and onboarding trial.
struct TwoKeyClickTrialTarget: Equatable {
    let code: String
    let titleKey: String
}

/// State of the interactive two-key trial. The same state machine drives the
/// guide's step 2 and the onboarding right-pane demo.
enum TwoKeyClickTrialState: Equatable {
    case idle
    case first(String)
    case noPrefix(String)
    case noMatch(String)
    case success(Int)

    var highlightedPrefix: String? {
        if case let .first(symbol) = self { return symbol }
        return nil
    }

    var clickedIndex: Int? {
        if case let .success(index) = self { return index }
        return nil
    }

    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }
}

enum TwoKeyClickTrial {
    static let targets: [TwoKeyClickTrialTarget] = [
        TwoKeyClickTrialTarget(code: "↑↑", titleKey: "onboarding.two_key_click.demo.back"),
        TwoKeyClickTrialTarget(code: "↑↓", titleKey: "onboarding.two_key_click.demo.share"),
        TwoKeyClickTrialTarget(code: "↑←", titleKey: "onboarding.two_key_click.demo.save"),
        TwoKeyClickTrialTarget(code: "↑⏻", titleKey: "onboarding.two_key_click.demo.close"),
    ]

    static let keySymbols: [(button: RemoteButton, symbol: String)] = [
        (.up, "↑"),
        (.down, "↓"),
        (.left, "←"),
        (.right, "→"),
        (.ok, "●"),
        (.volumeUp, "+"),
        (.volumeDown, "−"),
        (.power, "⏻"),
    ]

    static func symbol(for button: RemoteButton) -> String? {
        keySymbols.first { $0.button == button }?.symbol
    }

    static func symbol(forButtonRawValue rawValue: String) -> String? {
        guard let button = RemoteButton(rawValue: rawValue) else { return nil }
        return symbol(for: button)
    }

    static func apply(symbol: String, to state: TwoKeyClickTrialState) -> TwoKeyClickTrialState {
        switch state {
        case .success:
            return state
        case let .first(first):
            let code = first + symbol
            if let index = targets.firstIndex(where: { $0.code == code }) {
                return .success(index)
            }
            return .noMatch(code)
        case .idle, .noPrefix, .noMatch:
            if targets.contains(where: { $0.code.hasPrefix(symbol) }) {
                return .first(symbol)
            }
            return .noPrefix(symbol)
        }
    }

    static func titleKey(forClickedIndex index: Int?) -> String? {
        guard let index, targets.indices.contains(index) else { return nil }
        return targets[index].titleKey
    }
}
