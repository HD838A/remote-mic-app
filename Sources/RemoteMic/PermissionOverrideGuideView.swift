import AppKit
import Foundation

struct PermissionOverrideGuideCopy {
    let product: String
    let permissionName: String
    let steps: [String]
    let scopeTitle: String
    let scopeBody: String
    let idleStatus: String
    let addedStatus: String
    let reopen: String
    let close: String
    let accessibilityLabel: String

    init(localization: LocalizationStore) {
        product = localization.text("permission.helper.product")
        permissionName = localization.text("permission.guide.title")
        steps = [
            localization.text("permission.guide.step.add"),
            localization.text("permission.guide.step.choose_app"),
            localization.text("permission.guide.step.override"),
            localization.text("permission.guide.step.confirm"),
            localization.text("permission.guide.step.authenticate"),
        ]
        scopeTitle = localization.text("permission.guide.scope.title")
        scopeBody = localization.text("permission.guide.scope.body")
        idleStatus = localization.text("permission.guide.status.idle")
        addedStatus = localization.text("permission.guide.status.added")
        reopen = localization.text("permission.helper.reopen")
        close = localization.text("common.action.close")
        accessibilityLabel = localization.text("permission.guide.accessibility_label")
    }
}

enum PermissionOverrideGuideMetrics {
    static let width: CGFloat = 330
    static let horizontalPadding: CGFloat = 12
    static let highlightInset: CGFloat = 6
    static let iconSize: CGFloat = 40
    static let iconGap: CGFloat = 10
    static let headerTop: CGFloat = 12
    static let stepsTopGap: CGFloat = 10
    static let badgeSize: CGFloat = 20
    static let badgeTextGap: CGFloat = 8
    static let rowGap: CGFloat = 8
    static let highlightVerticalInset: CGFloat = 4
    static let scopeGap: CGFloat = 10
    static let scopePadding: CGFloat = 8
    static let scopeTitleBodyGap: CGFloat = 3
    static let footerGap: CGFloat = 10
    static let footerHeight: CGFloat = 22
    static let bottomPadding: CGFloat = 12
    static let stepFontSize: CGFloat = 12
    static let stepFont = NSFont.systemFont(ofSize: stepFontSize, weight: .regular)
    static let highlightedStepFont = NSFont.systemFont(ofSize: stepFontSize, weight: .semibold)
    static let scopeTitleFont = NSFont.systemFont(ofSize: stepFontSize, weight: .semibold)
    static let scopeBodyFont = NSFont.systemFont(ofSize: stepFontSize, weight: .regular)
    static let lineSpacing: CGFloat = 2

    static func textHeight(_ text: String, width: CGFloat, font: NSFont) -> CGFloat {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.lineBreakMode = .byWordWrapping
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .paragraphStyle: style,
        ]
        let rect = (text as NSString).boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes
        )
        return ceil(rect.height)
    }

    static func stepTextWidth(forWidth width: CGFloat) -> CGFloat {
        max(0, width - highlightInset * 2 - badgeSize - badgeTextGap)
    }

    static func scopeTextWidth(forWidth width: CGFloat) -> CGFloat {
        max(0, width - scopePadding * 2)
    }
}

final class PermissionGuideScopeView: NSView {
    let title: String
    let body: String

    override var isFlipped: Bool { true }

    init(title: String, body: String) {
        self.title = title
        self.body = body
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static func height(forWidth width: CGFloat, title: String, body: String) -> CGFloat {
        let metrics = PermissionOverrideGuideMetrics.self
        let textWidth = metrics.scopeTextWidth(forWidth: width)
        let titleHeight = metrics.textHeight(title, width: textWidth, font: metrics.scopeTitleFont)
        let bodyHeight = metrics.textHeight(body, width: textWidth, font: metrics.scopeBodyFont)
        return metrics.scopePadding * 2 + titleHeight + metrics.scopeTitleBodyGap + bodyHeight
    }

    override func draw(_ dirtyRect: NSRect) {
        let metrics = PermissionOverrideGuideMetrics.self
        NSColor.labelColor.withAlphaComponent(0.045).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()

        let textWidth = bounds.width - metrics.scopePadding * 2
        var y = metrics.scopePadding
        let titleHeight = metrics.textHeight(title, width: textWidth, font: metrics.scopeTitleFont)
        let titleStyle = NSMutableParagraphStyle()
        titleStyle.lineSpacing = metrics.lineSpacing
        titleStyle.lineBreakMode = .byWordWrapping
        (title as NSString).draw(
            with: NSRect(
                x: metrics.scopePadding,
                y: y,
                width: textWidth,
                height: titleHeight
            ),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [
                .font: metrics.scopeTitleFont,
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: titleStyle,
            ]
        )
        y += titleHeight + metrics.scopeTitleBodyGap

        let bodyHeight = metrics.textHeight(body, width: textWidth, font: metrics.scopeBodyFont)
        let bodyStyle = NSMutableParagraphStyle()
        bodyStyle.lineSpacing = metrics.lineSpacing
        bodyStyle.lineBreakMode = .byWordWrapping
        (body as NSString).draw(
            with: NSRect(
                x: metrics.scopePadding,
                y: y,
                width: textWidth,
                height: bodyHeight
            ),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [
                .font: metrics.scopeBodyFont,
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: bodyStyle,
            ]
        )
    }
}

final class PermissionGuideStepRow: NSView {
    let number: Int
    let text: String
    let isHighlighted: Bool

    override var isFlipped: Bool { true }

    init(number: Int, text: String, isHighlighted: Bool) {
        self.number = number
        self.text = text
        self.isHighlighted = isHighlighted
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        let font = isHighlighted
            ? PermissionOverrideGuideMetrics.highlightedStepFont
            : PermissionOverrideGuideMetrics.stepFont
        let contentHeight = max(
            PermissionOverrideGuideMetrics.badgeSize,
            PermissionOverrideGuideMetrics.textHeight(
                text,
                width: PermissionOverrideGuideMetrics.stepTextWidth(forWidth: width),
                font: font
            )
        )
        return contentHeight + (isHighlighted
            ? PermissionOverrideGuideMetrics.highlightVerticalInset * 2
            : 0)
    }

    override func draw(_ dirtyRect: NSRect) {
        let metrics = PermissionOverrideGuideMetrics.self
        let verticalInset = isHighlighted ? metrics.highlightVerticalInset : 0
        if isHighlighted {
            NSColor.controlAccentColor.withAlphaComponent(0.12).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        }
        let contentRect = bounds.insetBy(dx: metrics.highlightInset, dy: verticalInset)
        let badgeRect = NSRect(
            x: contentRect.minX,
            y: contentRect.midY - metrics.badgeSize / 2,
            width: metrics.badgeSize,
            height: metrics.badgeSize
        )
        let badgePath = NSBezierPath(ovalIn: badgeRect)
        if isHighlighted {
            NSColor.controlAccentColor.setFill()
        } else {
            NSColor.secondaryLabelColor.withAlphaComponent(0.18).setFill()
        }
        badgePath.fill()

        let numberString = "\(number)" as NSString
        let numberAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: isHighlighted ? NSColor.white : NSColor.secondaryLabelColor,
        ]
        let numberSize = numberString.size(withAttributes: numberAttributes)
        numberString.draw(
            at: NSPoint(
                x: badgeRect.midX - numberSize.width / 2,
                y: badgeRect.midY - numberSize.height / 2
            ),
            withAttributes: numberAttributes
        )

        let textX = badgeRect.maxX + metrics.badgeTextGap
        let textRect = NSRect(
            x: textX,
            y: contentRect.minY,
            width: max(0, contentRect.maxX - textX),
            height: contentRect.height
        )
        let style = NSMutableParagraphStyle()
        style.lineSpacing = metrics.lineSpacing
        style.lineBreakMode = .byWordWrapping
        let textAttributes: [NSAttributedString.Key: Any] = [
            .font: isHighlighted ? metrics.highlightedStepFont : metrics.stepFont,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style,
        ]
        (text as NSString).draw(
            with: textRect,
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: textAttributes
        )
    }
}

/// macOS 27.3 及以后“系统与 App 保护覆盖”的分步引导面板。
/// 不再提供拖入列表手势，因为系统面板改为 + 菜单、警告确认和认证流程。
final class PermissionOverrideGuideView: NSVisualEffectView {
    private let copy: PermissionOverrideGuideCopy
    private let onClose: () -> Void
    private let onReopen: () -> Void

    private let iconView = NSImageView()
    private let productLabel = NSTextField(labelWithString: "")
    private let permissionLabel = NSTextField(labelWithString: "")
    private let closeButton = FirstMouseButton()
    private let statusLabel = NSTextField(labelWithString: "")
    private let reopenButton = FirstMouseButton()
    private var stepRows: [PermissionGuideStepRow] = []
    private var scopeView: PermissionGuideScopeView?

    private(set) var phase: PermissionHelperPhase = .idle

    override var isFlipped: Bool { true }

    static func preferredSize(
        for copy: PermissionOverrideGuideCopy,
        width: CGFloat = PermissionOverrideGuideMetrics.width
    ) -> CGSize {
        let metrics = PermissionOverrideGuideMetrics.self
        let rowWidth = width - 2 * (metrics.horizontalPadding - metrics.highlightInset)
        var height = metrics.headerTop + metrics.iconSize + metrics.stepsTopGap
        for (index, step) in copy.steps.enumerated() {
            let highlighted = index == 0
            let font = highlighted ? metrics.highlightedStepFont : metrics.stepFont
            let contentHeight = max(
                metrics.badgeSize,
                metrics.textHeight(
                    step,
                    width: metrics.stepTextWidth(forWidth: rowWidth),
                    font: font
                )
            )
            height += contentHeight + (highlighted ? metrics.highlightVerticalInset * 2 : 0)
            if index < copy.steps.count - 1 {
                height += metrics.rowGap
            }
        }
        let scopeWidth = width - 2 * metrics.horizontalPadding
        height += metrics.scopeGap
            + PermissionGuideScopeView.height(
                forWidth: scopeWidth,
                title: copy.scopeTitle,
                body: copy.scopeBody
            )
        height += metrics.footerGap + metrics.footerHeight + metrics.bottomPadding
        return CGSize(width: width, height: ceil(height))
    }

    init(
        copy: PermissionOverrideGuideCopy,
        onClose: @escaping () -> Void,
        onReopen: @escaping () -> Void
    ) {
        self.copy = copy
        self.onClose = onClose
        self.onReopen = onReopen
        let size = Self.preferredSize(for: copy)
        super.init(frame: NSRect(origin: .zero, size: size))
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if !closeButton.isHidden, closeButton.frame.contains(point) {
            return closeButton
        }
        if !reopenButton.isHidden, reopenButton.frame.contains(point) {
            return reopenButton
        }
        return self
    }

    func setState(_ newState: PermissionHelperPhase) {
        guard phase != newState else { return }
        phase = newState
        reopenButton.isHidden = newState != .fallback
        statusLabel.isHidden = newState == .fallback
        switch newState {
        case .added:
            statusLabel.stringValue = copy.addedStatus
        case .idle, .checking, .waiting, .dragFailed:
            statusLabel.stringValue = copy.idleStatus
        case .fallback:
            break
        }
        updateStatusColor()
        needsLayout = true
    }

    private func setup() {
        material = .popover
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.clear.cgColor

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(copy.accessibilityLabel)

        iconView.image = NSWorkspace.shared.icon(forFile: Bundle.main.bundleURL.path)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.wantsLayer = true
        iconView.layer?.cornerRadius = 9
        iconView.layer?.masksToBounds = true
        iconView.setAccessibilityElement(false)

        productLabel.stringValue = copy.product
        productLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        productLabel.textColor = .labelColor
        productLabel.lineBreakMode = .byTruncatingTail
        productLabel.maximumNumberOfLines = 1
        productLabel.setAccessibilityElement(false)

        permissionLabel.stringValue = copy.permissionName
        permissionLabel.font = .systemFont(ofSize: 12)
        permissionLabel.textColor = .secondaryLabelColor
        permissionLabel.lineBreakMode = .byTruncatingTail
        permissionLabel.maximumNumberOfLines = 1
        permissionLabel.setAccessibilityElement(false)

        statusLabel.stringValue = copy.idleStatus
        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.alignment = .right
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.maximumNumberOfLines = 1
        statusLabel.setAccessibilityElement(false)

        configureCloseButton()
        configureReopenButton()
        stepRows = copy.steps.enumerated().map { index, step in
            PermissionGuideStepRow(number: index + 1, text: step, isHighlighted: index == 0)
        }
        let scope = PermissionGuideScopeView(
            title: copy.scopeTitle,
            body: copy.scopeBody
        )
        scopeView = scope

        for view in [iconView, productLabel, permissionLabel, closeButton, statusLabel, reopenButton, scope] {
            addSubview(view)
        }
        for row in stepRows {
            addSubview(row)
        }
        reopenButton.isHidden = true
    }

    private func configureCloseButton() {
        closeButton.isBordered = false
        closeButton.bezelStyle = .regularSquare
        closeButton.imagePosition = .imageOnly
        closeButton.image = NSImage(
            systemSymbolName: "xmark",
            accessibilityDescription: copy.close
        )
        closeButton.symbolConfiguration = NSImage.SymbolConfiguration(
            pointSize: 11,
            weight: .semibold
        )
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.toolTip = copy.close
        closeButton.setAccessibilityLabel(copy.close)
    }

    private func configureReopenButton() {
        reopenButton.isBordered = false
        reopenButton.bezelStyle = .regularSquare
        reopenButton.title = copy.reopen
        reopenButton.font = .systemFont(ofSize: 12, weight: .medium)
        reopenButton.contentTintColor = .controlAccentColor
        reopenButton.target = self
        reopenButton.action = #selector(reopenTapped)
        reopenButton.toolTip = copy.reopen
        reopenButton.setAccessibilityLabel(copy.reopen)
    }

    private func updateStatusColor() {
        switch phase {
        case .added:
            statusLabel.textColor = .systemGreen
        case .idle, .checking, .waiting, .dragFailed, .fallback:
            statusLabel.textColor = .secondaryLabelColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        closeButton.contentTintColor = .secondaryLabelColor
        reopenButton.contentTintColor = .controlAccentColor
        productLabel.textColor = .labelColor
        permissionLabel.textColor = .secondaryLabelColor
        updateStatusColor()
        for row in stepRows {
            row.needsDisplay = true
        }
        scopeView?.needsDisplay = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let metrics = PermissionOverrideGuideMetrics.self
        let width = bounds.width
        let closeSize: CGFloat = 22
        let closeX = width - metrics.horizontalPadding - closeSize
        iconView.frame = NSRect(
            x: metrics.horizontalPadding,
            y: metrics.headerTop,
            width: metrics.iconSize,
            height: metrics.iconSize
        )
        let textX = metrics.horizontalPadding + metrics.iconSize + metrics.iconGap
        let textWidth = max(0, closeX - 8 - textX)
        productLabel.frame = NSRect(
            x: textX,
            y: metrics.headerTop + 1,
            width: textWidth,
            height: 18
        )
        permissionLabel.frame = NSRect(
            x: textX,
            y: metrics.headerTop + 20,
            width: textWidth,
            height: 16
        )
        closeButton.frame = NSRect(
            x: closeX,
            y: metrics.headerTop - 2,
            width: closeSize,
            height: closeSize
        )

        let rowWidth = width - 2 * (metrics.horizontalPadding - metrics.highlightInset)
        var y = metrics.headerTop + metrics.iconSize + metrics.stepsTopGap
        for (index, row) in stepRows.enumerated() {
            let rowHeight = row.height(forWidth: rowWidth)
            row.frame = NSRect(
                x: metrics.horizontalPadding - metrics.highlightInset,
                y: y,
                width: rowWidth,
                height: rowHeight
            )
            y += rowHeight
            if index < stepRows.count - 1 {
                y += metrics.rowGap
            }
        }
        let scopeWidth = width - 2 * metrics.horizontalPadding
        let scopeHeight = PermissionGuideScopeView.height(
            forWidth: scopeWidth,
            title: copy.scopeTitle,
            body: copy.scopeBody
        )
        y += metrics.scopeGap
        scopeView?.frame = NSRect(
            x: metrics.horizontalPadding,
            y: y,
            width: scopeWidth,
            height: scopeHeight
        )
        y += scopeHeight

        let footerY = bounds.height - metrics.bottomPadding - metrics.footerHeight
        statusLabel.frame = NSRect(
            x: metrics.horizontalPadding,
            y: footerY + 2,
            width: max(0, width - 2 * metrics.horizontalPadding),
            height: 16
        )
        let availableWidth = max(0, width - 2 * metrics.horizontalPadding)
        let reopenWidth = min(availableWidth, ceil(reopenButton.intrinsicContentSize.width))
        reopenButton.frame = NSRect(
            x: width - metrics.horizontalPadding - reopenWidth,
            y: footerY,
            width: reopenWidth,
            height: metrics.footerHeight
        )
    }

    @objc private func closeTapped() {
        onClose()
    }

    @objc private func reopenTapped() {
        onReopen()
    }
}
