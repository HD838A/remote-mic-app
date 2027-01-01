import AppKit
import Combine
import SwiftUI

/// Hosts the 3-step Two-key Click guide in a non-activating panel so the
/// frontmost target app stays unchanged while the guide is visible.
@MainActor
final class TwoKeyClickGuideController: ObservableObject {
    static let stepCount = 3

    @Published private(set) var stepIndex = 0
    private(set) var isPresented = false

    private let settings: AppSettings
    private var panel: NSPanel?
    private var onFinished: (() -> Void)?
    private var pressedButtons: Set<String> = []

    init(settings: AppSettings) {
        self.settings = settings
    }

    func present(onFinished: (() -> Void)? = nil) {
        guard !isPresented else { return }
        self.onFinished = onFinished
        stepIndex = 0
        pressedButtons.removeAll()
        isPresented = true
        showPanel()
        AppLogger.shared.write(
            "TWO KEY CLICK GUIDE phase=started step=1/\(Self.stepCount)"
        )
    }

    func next() {
        guard isPresented else { return }
        guard stepIndex + 1 < Self.stepCount else {
            finish(skipped: false)
            return
        }
        stepIndex += 1
        AppLogger.shared.write(
            "TWO KEY CLICK GUIDE phase=step step=\(stepIndex + 1)/\(Self.stepCount)"
        )
    }

    func skip() {
        finish(skipped: true)
    }

    func claims(button: String) -> Bool {
        isPresented
    }

    /// Returns true while the guide owns remote input. OK advances; Back,
    /// Menu, Home, TV and Power dismiss the guide without triggering the app
    /// behind it.
    func handle(button: String, phase: String) -> Bool {
        guard isPresented else { return false }
        if phase == "release" {
            pressedButtons.remove(button)
            return true
        }
        guard !pressedButtons.contains(button) else { return true }
        pressedButtons.insert(button)
        switch button {
        case "ok":
            next()
        case "back", "menu", "home", "tv", "power":
            skip()
        default:
            break
        }
        return true
    }

    private func finish(skipped: Bool) {
        guard isPresented else { return }
        isPresented = false
        pressedButtons.removeAll()
        panel?.orderOut(nil)
        let callback = onFinished
        onFinished = nil
        settings.markTwoKeyClickGuideSeen()
        AppLogger.shared.write(
            "TWO KEY CLICK GUIDE phase=completed result=\(skipped ? "skipped" : "completed")"
        )
        callback?()
    }

    private func showPanel() {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let frame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let panel = self.panel ?? makePanel()
        let hostingView = TwoKeyClickGuideHostingView(
            rootView: TwoKeyClickGuideView(
                controller: self,
                localization: LocalizationStore(settings: settings)
            )
        )
        hostingView.frame = NSRect(origin: .zero, size: frame.size)
        hostingView.autoresizingMask = [.width, .height]
        hostingView.sizingOptions = []
        panel.contentView = hostingView
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let panel = TwoKeyClickGuidePanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [
            .canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle,
        ]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.isExcludedFromWindowsMenu = true
        panel.ignoresMouseEvents = false
        panel.becomesKeyOnlyIfNeeded = true
        self.panel = panel
        return panel
    }
}

private final class TwoKeyClickGuidePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class TwoKeyClickGuideHostingView: NSHostingView<TwoKeyClickGuideView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct TwoKeyClickGuideView: View {
    @ObservedObject var controller: TwoKeyClickGuideController
    let localization: LocalizationStore

    private var step: Int { controller.stepIndex }

    var body: some View {
        ZStack {
            Color.black.opacity(0.42)
                .ignoresSafeArea()
            card
                .frame(maxWidth: 520)
                .padding(32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.12))
                        .frame(width: 38, height: 38)
                    Image(systemName: stepIcon)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
                Text(String(
                    format: localization.text("two_key_click.guide.step_label"),
                    step + 1,
                    TwoKeyClickGuideController.stepCount
                ))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    ForEach(0..<TwoKeyClickGuideController.stepCount, id: \.self) { index in
                        Capsule()
                            .fill(index == step ? Color.accentColor : Color.secondary.opacity(0.25))
                            .frame(width: index == step ? 18 : 7, height: 7)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(localization.text(stepTitleKey))
                    .font(.system(size: 22, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(localization.text(stepDetailKey))
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            stepVisual
                .frame(maxWidth: .infinity)

            HStack(spacing: 12) {
                Button {
                    controller.next()
                } label: {
                    Text(localization.text(
                        step + 1 == TwoKeyClickGuideController.stepCount
                            ? "two_key_click.guide.start"
                            : "two_key_click.guide.next"
                    ))
                    .font(.system(size: 14, weight: .semibold))
                    .frame(minWidth: 132)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("two-key-click-guide-primary")

                Button {
                    controller.skip()
                } label: {
                    Text(localization.text("two_key_click.guide.skip"))
                        .font(.system(size: 13))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("two-key-click-guide-skip")

                Spacer(minLength: 0)
            }
        }
        .padding(26)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.24), radius: 30, y: 14)
    }

    private var stepIcon: String {
        switch step {
        case 0: return "rectangle.dashed"
        case 1: return "keyboard"
        default: return "checkmark.circle.fill"
        }
    }

    private var stepTitleKey: String {
        "two_key_click.guide.step\(step + 1).title"
    }

    private var stepDetailKey: String {
        "two_key_click.guide.step\(step + 1).detail"
    }

    @ViewBuilder
    private var stepVisual: some View {
        switch step {
        case 0:
            guideDemoWindow(highlightedIndex: nil)
        case 1:
            VStack(spacing: 12) {
                guideDemoWindow(highlightedIndex: 0)
                HStack(spacing: 8) {
                    keycap("↑")
                    Text(localization.text("onboarding.two_key_click.illustration.key_hint"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    keycap("↑")
                    Text(localization.text("onboarding.two_key_click.illustration.key_target"))
                        .font(.system(size: 12, weight: .semibold))
                }
            }
        default:
            VStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(Color.green.opacity(0.12))
                        .frame(width: 86, height: 86)
                    Image(systemName: "checkmark")
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(Color.green)
                }
                Text(localization.text("two_key_click.guide.step3.visual"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
    }

    private func guideDemoWindow(highlightedIndex: Int?) -> some View {
        let items: [(hint: String, titleKey: String)] = [
            ("↑↑", "onboarding.two_key_click.demo.back"),
            ("↑↓", "onboarding.two_key_click.demo.share"),
            ("↑←", "onboarding.two_key_click.demo.save"),
        ]
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Circle().fill(Color.red.opacity(0.8)).frame(width: 7, height: 7)
                Circle().fill(Color.yellow.opacity(0.9)).frame(width: 7, height: 7)
                Circle().fill(Color.green.opacity(0.8)).frame(width: 7, height: 7)
                Spacer()
                Text(localization.text("onboarding.two_key_click.illustration.window"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Color.clear.frame(width: 33, height: 7)
            }
            .padding(.horizontal, 14)
            .frame(height: 30)

            Divider().opacity(0.5)

            VStack(alignment: .leading, spacing: 8) {
                Text(localization.text("onboarding.two_key_click.illustration.note_title"))
                    .font(.system(size: 14, weight: .semibold))
                Text(localization.text("onboarding.two_key_click.illustration.note"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .bottom, spacing: 12) {
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                        VStack(spacing: 4) {
                            guideHintPill(
                                item.hint,
                                highlighted: highlightedIndex == index,
                                dimmed: highlightedIndex != nil && highlightedIndex != index
                            )
                            Text(localization.text(item.titleKey))
                                .font(.system(size: 12, weight: highlightedIndex == index ? .semibold : .regular))
                                .padding(.horizontal, 12)
                                .frame(height: 30)
                                .background(
                                    highlightedIndex == index
                                        ? Color.accentColor.opacity(0.16)
                                        : Color.primary.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 7)
                                )
                                .overlay {
                                    RoundedRectangle(cornerRadius: 7)
                                        .stroke(
                                            highlightedIndex == index
                                                ? Color.accentColor.opacity(0.55)
                                                : Color.primary.opacity(0.12)
                                        )
                                }
                        }
                        .opacity(highlightedIndex == nil || highlightedIndex == index ? 1 : 0.5)
                    }
                }
                .padding(.top, 8)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
    }

    private func guideHintPill(
        _ text: String,
        highlighted: Bool,
        dimmed: Bool
    ) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .bold, design: .monospaced))
            .foregroundStyle(Color.black.opacity(0.8))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                Color(red: 0.96, green: 0.85, blue: 0.35)
                    .opacity(dimmed ? 0.35 : 1),
                in: RoundedRectangle(cornerRadius: 5)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 5)
                    .stroke(
                        highlighted ? Color.accentColor : Color.black.opacity(0.25),
                        lineWidth: highlighted ? 2 : 1
                    )
            }
            .opacity(dimmed ? 0.65 : 1)
    }

    private func keycap(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .bold, design: .monospaced))
            .foregroundStyle(Color.accentColor)
            .frame(width: 26, height: 26)
            .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
    }
}
