import AppKit
import SwiftUI

enum RemoteMappingSide: Equatable {
    case left
    case right
}

/// 画布按键卡的共享视觉规格。
///
/// 三种遥控器的画布由三份代码绘制：宿主的小米画布、私有包的 Siri 与 Chromecast 画布。
/// 按住胶囊以前各自写死样式——2026-10-31 只把宿主侧改成与三个动作格子一致的灰底，
/// 另外两处仍是浅橙底，于是同一页面切到不同遥控器，「按住」长得不一样。
/// 规格集中在这里，私有画布必须按 `Testing/HardwareCompatibilityContract.md`
/// 的「按键设置页共享合同」给出同样的数值，不得各自另写一套。
enum RemoteMappingCardChrome {
    enum HoldChip {
        static let fontSize: CGFloat = 12
        static let fontWeight = Font.Weight.semibold
        static let horizontalPadding: CGFloat = 6
        static let verticalPadding: CGFloat = 2
        static let cornerRadius: CGFloat = 5
        /// 与单击/双击/长按三个动作格子同底：中性灰，不用强调色。
        static let background = AnyShapeStyle(.quaternary)
    }
}

struct RemoteMappingPlacement: Identifiable {
    let button: RemoteButton
    let side: RemoteMappingSide
    let anchor: UnitPoint
    let targetY: CGFloat

    var id: RemoteButton { button }
}

enum RemoteMappingLayout {
    static let canvasHeight: CGFloat = 570
    static let remoteSize = CGSize(width: 251, height: 510)
    static let arrowCardGap: CGFloat = 7

    static let buttonPlacements: [RemoteMappingPlacement] = [
        RemoteMappingPlacement(button: .power, side: .left, anchor: UnitPoint(x: 0.386, y: 0.099), targetY: 0.08),
        RemoteMappingPlacement(button: .up, side: .left, anchor: UnitPoint(x: 0.502, y: 0.179), targetY: 0.23),
        RemoteMappingPlacement(button: .left, side: .left, anchor: UnitPoint(x: 0.362, y: 0.246), targetY: 0.38),
        RemoteMappingPlacement(button: .back, side: .left, anchor: UnitPoint(x: 0.406, y: 0.389), targetY: 0.53),
        RemoteMappingPlacement(button: .home, side: .left, anchor: UnitPoint(x: 0.406, y: 0.479), targetY: 0.68),
        RemoteMappingPlacement(button: .menu, side: .left, anchor: UnitPoint(x: 0.406, y: 0.569), targetY: 0.83),
        RemoteMappingPlacement(button: .right, side: .right, anchor: UnitPoint(x: 0.638, y: 0.246), targetY: 0.215),
        RemoteMappingPlacement(button: .ok, side: .right, anchor: UnitPoint(x: 0.502, y: 0.246), targetY: 0.36),
        RemoteMappingPlacement(button: .down, side: .right, anchor: UnitPoint(x: 0.502, y: 0.317), targetY: 0.505),
        RemoteMappingPlacement(button: .volumeUp, side: .right, anchor: UnitPoint(x: 0.604, y: 0.390), targetY: 0.65),
        RemoteMappingPlacement(button: .volumeDown, side: .right, anchor: UnitPoint(x: 0.604, y: 0.480), targetY: 0.795),
        RemoteMappingPlacement(button: .tv, side: .right, anchor: UnitPoint(x: 0.604, y: 0.569), targetY: 0.94),
    ]

    static let voiceAnchor = UnitPoint(x: 0.630, y: 0.099)
    static let voiceTargetY: CGFloat = 0.07

    static func remotePoint(for anchor: UnitPoint, canvasWidth: CGFloat) -> CGPoint {
        let remoteOrigin = CGPoint(
            x: canvasWidth / 2 - remoteSize.width / 2,
            y: (canvasHeight - remoteSize.height) / 2
        )
        return CGPoint(
            x: remoteOrigin.x + remoteSize.width * anchor.x,
            y: remoteOrigin.y + remoteSize.height * anchor.y
        )
    }

    static func cardEdgePoint(
        side: RemoteMappingSide,
        targetY: CGFloat,
        canvasWidth: CGFloat,
        cardWidth: CGFloat
    ) -> CGPoint {
        CGPoint(
            x: side == .left ? cardWidth : canvasWidth - cardWidth,
            y: canvasHeight * targetY
        )
    }

    static func cardWidth(for canvasWidth: CGFloat) -> CGFloat {
        min(300, max(270, (canvasWidth - 260) / 2))
    }

    static func connectionControlPoints(
        start: CGPoint,
        end: CGPoint,
        side: RemoteMappingSide
    ) -> (start: CGPoint, end: CGPoint) {
        let direction: CGFloat = side == .left ? -1 : 1
        let distance = min(70, max(34, abs(end.x - start.x) * 0.58))
        let endpointDistance = min(42, max(24, distance * 0.6))
        return (
            CGPoint(x: start.x + direction * distance, y: start.y),
            CGPoint(x: end.x - direction * endpointDistance, y: end.y)
        )
    }

    static func arrowTip(cardEdge: CGPoint, side: RemoteMappingSide) -> CGPoint {
        let direction: CGFloat = side == .left ? -1 : 1
        return CGPoint(
            x: cardEdge.x - direction * arrowCardGap,
            y: cardEdge.y
        )
    }
}

/// 卡片动作的来源。只有继承项在窄卡片上加链接图标；显式动作的来源
/// 在编辑区和悬停帮助里完整呈现，避免图标占用动作名宽度。
enum RemoteMappingActionSource {
    case base
    case inherited
    case explicit
    case unavailable
}

/// Compact hardware selection column. Editing and persistence stay in SettingsView.
struct RemoteMappingCanvas: View {
    @EnvironmentObject private var localization: LocalizationStore

    @Binding var selectedButton: RemoteButton
    let activeButtons: Set<RemoteButton>
    let voiceActive: Bool
    var remoteModel: XiaomiRemoteModel? = nil
    var remotePhotoView: AnyView? = nil
    var buttons: [RemoteButton] = RemoteButton.xiaomiCases
    var showsRemotePhoto = true
    var voiceTitleKey = "button_mapping.voice_button.title"
    var voiceDetailKey = "button_mapping.voice_button.detail"
    let actionSummary: (RemoteButton, ButtonTrigger) -> String
    let holdSummary: (RemoteButton) -> String
    var actionDetail: ((RemoteButton, ButtonTrigger) -> String)? = nil
    var actionSource: ((RemoteButton, ButtonTrigger) -> RemoteMappingActionSource)? = nil
    var actionConfigured: ((RemoteButton, ButtonTrigger) -> Bool)? = nil
    let onEdit: (RemoteButton, ButtonTrigger) -> Void
    let onEditHold: (RemoteButton) -> Void
    var onVoiceSettings: () -> Void = {}
    var reservedButtons: Set<RemoteButton> = []

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if showsRemotePhoto {
                remotePhoto
                    .frame(width: 108, height: 510)
                    .padding(.top, 4)
            }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(buttons) { button in
                    mappingRow(button)
                }
                if buttons.contains(selectedButton) {
                    holdEntry
                        .padding(.top, 10)
                }
                Divider().padding(.vertical, 10)
                voiceCard
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var remotePhoto: some View {
        if let remotePhotoView {
            remotePhotoView
                .frame(width: 108, height: 510)
                .clipped()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
            GeometryReader { geometry in
                ZStack(alignment: .topLeading) {
                    MappingRemotePhoto(model: remoteModel)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                    ForEach(RemoteMappingLayout.buttonPlacements) { placement in
                        photoButton(placement.button)
                            .position(photoPoint(placement.anchor, size: geometry.size))
                    }
                    Button(action: onVoiceSettings) {
                        Circle()
                            .fill(voiceActive ? Color.orange.opacity(0.3) : Color.clear)
                            .overlay(Circle().stroke(voiceActive ? Color.orange : Color.clear, lineWidth: 1.5))
                            .frame(width: 24, height: 24)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(localization.text(voiceTitleKey)))
                    .help(localization.text(voiceDetailKey))
                    .position(photoPoint(RemoteMappingLayout.voiceAnchor, size: geometry.size))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    /// Preserve the original photo's aspect ratio while cropping its empty side margins.
    private func photoPoint(_ anchor: UnitPoint, size: CGSize) -> CGPoint {
        let photoWidth = RemoteMappingLayout.remoteSize.width * size.height / RemoteMappingLayout.remoteSize.height
        return CGPoint(x: size.width / 2 + (anchor.x - 0.5) * photoWidth, y: anchor.y * size.height)
    }

    private func photoButton(_ button: RemoteButton) -> some View {
        let active = activeButtons.contains(button)
        let selected = selectedButton == button
        return Button {
            selectedButton = button
            onEdit(button, .singleClick)
        } label: {
            Circle()
                .fill(active ? Color.orange.opacity(0.3) : selected ? Color.accentColor.opacity(0.16) : Color.clear)
                .overlay(Circle().stroke(active ? Color.orange : selected ? Color.accentColor : Color.clear, lineWidth: 1.5))
                .frame(width: 24, height: 24)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(reservedButtons.contains(button))
        .accessibilityLabel(Text(button.displayName(using: localization)))
        .help(actionHelp(button: button, trigger: .singleClick))
    }

    private func actionHelp(button: RemoteButton, trigger: ButtonTrigger) -> String {
        let prefix = "\(button.displayName(using: localization)) · \(trigger.displayName(using: localization))"
        let detail = actionDetail?(button, trigger) ?? actionSummary(button, trigger)
        return "\(prefix) — \(detail)"
    }

    private func mappingRow(_ button: RemoteButton) -> some View {
        let selected = selectedButton == button
        let active = activeButtons.contains(button)
        let source = actionSource?(button, .singleClick)
        return Button {
            selectedButton = button
            onEdit(button, .singleClick)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: button.systemImage)
                    .font(.system(size: 13))
                    .frame(width: 16)
                Text(button.displayName(using: localization))
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 3)
                if source == .inherited {
                    Image(systemName: "link")
                        .font(.system(size: 12))
                        .accessibilityLabel(Text("button_mapping.binding.inherited"))
                } else if source == .unavailable {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .accessibilityLabel(Text("button_mapping.binding.unavailable_short"))
                }
                Text(actionSummary(button, .singleClick))
                    .font(.system(size: 12))
                    .foregroundStyle(actionConfigured?(button, .singleClick) == true
                        ? Color.accentColor : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 78, alignment: .trailing)
            }
            .foregroundStyle(selected ? Color.accentColor : Color.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .background(active ? Color.orange.opacity(0.12) : selected ? Color.accentColor.opacity(0.09) : Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(reservedButtons.contains(button))
        .help(actionHelp(button: button, trigger: .singleClick))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var holdEntry: some View {
        let button = selectedButton
        return Button { onEditHold(button) } label: {
            HStack(spacing: 6) {
                Image(systemName: "hand.point.up.left")
                Text(holdSummary(button))
                    .font(.system(size: RemoteMappingCardChrome.HoldChip.fontSize,
                        weight: RemoteMappingCardChrome.HoldChip.fontWeight))
                    .lineLimit(2)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: RemoteMappingCardChrome.HoldChip.fontSize))
            }
            .padding(.horizontal, RemoteMappingCardChrome.HoldChip.horizontalPadding)
            .padding(.vertical, RemoteMappingCardChrome.HoldChip.verticalPadding)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .background(RemoteMappingCardChrome.HoldChip.background,
                in: RoundedRectangle(cornerRadius: RemoteMappingCardChrome.HoldChip.cornerRadius))
            .contentShape(RoundedRectangle(cornerRadius: RemoteMappingCardChrome.HoldChip.cornerRadius))
        }
        .buttonStyle(.plain)
        .disabled(reservedButtons.contains(button))
        .accessibilityLabel("\(button.displayName(using: localization)) · \(holdSummary(button))")
    }

    private var voiceCard: some View {
        Button(action: onVoiceSettings) {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "mic.fill").frame(width: 16)
                VStack(alignment: .leading, spacing: 4) {
                    Text(localization.text(voiceTitleKey))
                        .font(.system(size: 12.5, weight: .medium))
                    Text(localization.text("settings.section.voice_input"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 12))
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(voiceActive ? Color.orange.opacity(0.12) : Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(localization.text(voiceDetailKey))
        .accessibilityHint(localization.text(voiceDetailKey))
    }
}

private enum MappingRemoteImageResource {
    private static let images: [String: NSImage] = {
        var images: [String: NSImage] = [:]
        for entry in VoiceRemoteCatalog.entries {
            guard let url = RemoteMicResourceBundle.mainOrDevelopment.url(
                forResource: entry.photoResource,
                withExtension: "png"
            ), let image = NSImage(contentsOf: url) else { continue }
            images[entry.photoResource] = image
        }
        return images
    }()

    static func image(for model: XiaomiRemoteModel?) -> NSImage? {
        guard let resourceName = VoiceRemoteCatalog.photoResource(for: model ?? .rc003) else { return nil }
        return images[resourceName]
    }
}

private struct MappingRemotePhoto: View {
    let model: XiaomiRemoteModel?

    var body: some View {
        Group {
            if let photo = MappingRemoteImageResource.image(for: model) {
                Image(nsImage: photo)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.quaternary)
                    .overlay {
                        Text("remote.photo.missing")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
            }
        }
    }
}
