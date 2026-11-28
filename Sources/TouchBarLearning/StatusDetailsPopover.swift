import AppKit

private enum StatusDetailsLayout {
    static let panelWidth: CGFloat = 416
    static let horizontalMargin: CGFloat = 16
    static let bodyWidth: CGFloat = panelWidth - horizontalMargin * 2
    static let topInset: CGFloat = 14
    static let documentBottomInset: CGFloat = 8
    static let scrollToFooterGap: CGFloat = 8
    static let footerHeight: CGFloat = 30
    static let footerBottomInset: CGFloat = 12
    static let cardInnerWidth: CGFloat = bodyWidth - cardHorizontalPadding * 2
    static let quotaCardInnerWidth: CGFloat = (bodyWidth - cardSpacing) / 2 - cardHorizontalPadding * 2
    static let controlSpacing: CGFloat = 8
    static let cardSpacing: CGFloat = 6
    static let headingSpacing: CGFloat = 6
    static let sectionSpacing: CGFloat = 12
    static let cardHorizontalPadding: CGFloat = 12
    static let cardVerticalPadding: CGFloat = 9
    static let cardCornerRadius: CGFloat = 10
    static let iconButtonWidth: CGFloat = 44
}

struct StatusDetailsQuotaWindow: Equatable {
    let title: String
    let remainingPercent: Int?
    let resetText: String
}

struct StatusDetailsMetric: Equatable {
    let symbol: String
    let title: String
    let value: String
    let accessibilityLabel: String
}

struct StatusDetailsSpeedRow: Equatable {
    let name: String
    let value: String
    let detail: String
}

/// 按需测速的状态：未测、测速中，或带时间戳的上一次结果。
struct StatusDetailsSpeed: Equatable {
    var isMeasuring = false
    var rows: [StatusDetailsSpeedRow] = []
    var measuredAtText: String? = nil

    static let unmeasured = StatusDetailsSpeed()

    var hasResult: Bool { measuredAtText != nil }
}

struct StatusDetailsSnapshot: Equatable {
    let modeLabel: String
    let quotaWindows: [StatusDetailsQuotaWindow]
    let quotaIsStale: Bool
    let quotaAwaitingReset: Bool
    let quotaUpdatedText: String
    let tokenShortText: String
    let tokenExactText: String
    let tokenUpdatedText: String
    let tokenIsStale: Bool
    let metrics: [StatusDetailsMetric]
    let fanNote: String
    var speed: StatusDetailsSpeed = .unmeasured
}

enum StatusDetailsPresentation {
    static func quotaPercent(_ value: Int?) -> Int? {
        value.map { min(100, max(0, $0)) }
    }

    static func quotaText(_ value: Int?, stale: Bool, awaitingReset: Bool = false) -> String {
        guard let value = quotaPercent(value) else { return awaitingReset ? "额度待更新" : "暂无数据" }
        return stale ? "历史剩余 \(value)%，已过期" : "剩余 \(value)%"
    }

    static func quotaPrimaryText(_ value: Int?, stale: Bool) -> String {
        guard let value = quotaPercent(value) else { return "--" }
        return stale ? "\(value)%" : "剩余 \(value)%"
    }

    static func quotaSecondaryText(_ value: Int?, stale: Bool, awaitingReset: Bool) -> String {
        guard quotaPercent(value) != nil else { return awaitingReset ? "额度待更新" : "暂无数据" }
        return stale ? "历史额度，已过期" : ""
    }

    static func quotaResetDisplayText(_ text: String) -> String {
        var countdown = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !countdown.isEmpty else { return "重置时间未知" }
        guard !countdown.contains("未知"), !countdown.contains("待更新") else { return countdown }
        if countdown.hasPrefix("重置于") {
            countdown = String(countdown.dropFirst("重置于".count)).trimmingCharacters(in: .whitespaces)
        }
        if countdown.contains("后重置") { return countdown }
        if countdown.hasSuffix("后") { return "\(countdown)重置" }
        if countdown.contains("重置") { return countdown }
        return "\(countdown)后重置"
    }

    static func tokenCopyText(from exactText: String) -> String? {
        let digits = exactText.filter(\.isNumber)
        return digits.isEmpty ? nil : digits
    }

    static func tokenFreshnessText(updatedText: String, stale: Bool, hasValue: Bool) -> String? {
        if stale { return "数据已过期 · \(updatedText)" }
        if updatedText.contains("未知") { return updatedText }
        if !hasValue { return updatedText == "暂未采集" ? "尚未采集" : updatedText }
        return nil
    }

    static func speedMeasuredText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return "测于 \(formatter.string(from: date))"
    }

    static func shortTokenText(_ value: Int64?) -> String {
        guard let value else { return "--" }
        let tokens = max(0, value)
        if tokens >= 100_000_000 { return String(format: "%.1f亿", Double(tokens) / 100_000_000) }
        if tokens >= 10_000 { return "\(Int((Double(tokens) / 10_000).rounded()))万" }
        if tokens >= 1_000 { return "\(Int((Double(tokens) / 1_000).rounded()))k" }
        return String(tokens)
    }

    static func exactTokenText(_ value: Int64?) -> String {
        guard let value else { return "暂无数据" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: max(0, value))) ?? String(max(0, value))
    }
}

@MainActor
final class StatusDetailsPopoverController: NSObject, NSPopoverDelegate {
    private let popover = NSPopover()
    private let contentController: StatusDetailsViewController
    private var escapeMonitor: Any?
    private var outsideClickMonitor: Any?
    private var dismissalObservers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    var onMore: (() -> Void)?
    var onPerformanceDetails: (() -> Void)?
    var onDisplaySettings: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onMeasureSpeed: (() -> Void)?
    private var maximumContentHeight: CGFloat = 640

    init(snapshot: StatusDetailsSnapshot) {
        contentController = StatusDetailsViewController(snapshot: snapshot)
        super.init()
        popover.contentViewController = contentController
        popover.contentSize = NSSize(width: StatusDetailsLayout.panelWidth, height: 560)
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        contentController.onMore = { [weak self] in
            self?.close()
            self?.onMore?()
        }
        contentController.onPerformanceDetails = { [weak self] in
            self?.close()
            self?.onPerformanceDetails?()
        }
        contentController.onDisplaySettings = { [weak self] in
            self?.close()
            self?.onDisplaySettings?()
        }
        contentController.onRefresh = { [weak self] in self?.onRefresh?() }
        contentController.onMeasureSpeed = { [weak self] in self?.onMeasureSpeed?() }
    }

    var isShown: Bool { popover.isShown }

    nonisolated static func isEscapeKeyCode(_ keyCode: UInt16) -> Bool {
        keyCode == 53
    }

    nonisolated static let outsideClickEventMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]

    nonisolated static func shouldCloseForOutsideEvent(_ type: NSEvent.EventType) -> Bool {
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: return true
        default: return false
        }
    }

    nonisolated static let dismissalNotificationNames: [Notification.Name] = [
        NSWorkspace.activeSpaceDidChangeNotification,
        NSApplication.didResignActiveNotification,
    ]

    nonisolated static func shouldCloseForNotification(_ name: Notification.Name) -> Bool {
        dismissalNotificationNames.contains(name)
    }

    var hasActiveDismissalObservers: Bool {
        outsideClickMonitor != nil || !dismissalObservers.isEmpty
    }

    var hasActiveEscapeMonitor: Bool { escapeMonitor != nil }

    func update(_ snapshot: StatusDetailsSnapshot) {
        contentController.update(snapshot)
        guard popover.isShown else { return }
        let height = contentController.preferredContentHeight(maxHeight: maximumContentHeight)
        if abs(popover.contentSize.height - height) > 0.5 {
            popover.contentSize = NSSize(width: StatusDetailsLayout.panelWidth, height: height)
        }
    }

    func toggle(relativeTo button: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            show(relativeTo: button)
        }
    }

    func show(relativeTo button: NSView) {
        guard !popover.isShown else { return }
        let visibleHeight = button.window?.screen?.visibleFrame.height ?? NSScreen.main?.visibleFrame.height ?? 720
        let maxHeight = min(640, max(360, visibleHeight - 80))
        maximumContentHeight = maxHeight
        popover.contentSize = NSSize(
            width: StatusDetailsLayout.panelWidth,
            height: contentController.preferredContentHeight(maxHeight: maxHeight)
        )
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        contentController.scrollToTop()
        installEscapeMonitor()
        installDismissalObservers()
    }

    func close() {
        removeDismissalObservers()
        guard popover.isShown else { return }
        popover.performClose(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        removeEscapeMonitor()
        removeDismissalObservers()
    }

    private func installEscapeMonitor() {
        removeEscapeMonitor()
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard Self.isEscapeKeyCode(event.keyCode), self?.popover.isShown == true else { return event }
            self?.close()
            return nil
        }
    }

    private func removeEscapeMonitor() {
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
    }

    private func installDismissalObservers() {
        removeDismissalObservers()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: Self.outsideClickEventMask) { [weak self] event in
            guard Self.shouldCloseForOutsideEvent(event.type) else { return }
            Task { @MainActor [weak self] in self?.closeFromDismissalSignal() }
        }
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let defaultCenter = NotificationCenter.default
        for name in Self.dismissalNotificationNames {
            let center = name == NSWorkspace.activeSpaceDidChangeNotification ? workspaceCenter : defaultCenter
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard Self.shouldCloseForNotification(notification.name) else { return }
                Task { @MainActor [weak self] in self?.closeFromDismissalSignal() }
            }
            dismissalObservers.append((center: center, token: token))
        }
    }

    private func removeDismissalObservers() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
        for observer in dismissalObservers {
            observer.center.removeObserver(observer.token)
        }
        dismissalObservers.removeAll()
    }

    private func closeFromDismissalSignal() {
        guard popover.isShown else {
            removeDismissalObservers()
            return
        }
        close()
    }
}

@MainActor
final class StatusDetailsViewController: NSViewController {
    private let brandLabel = NSTextField(labelWithString: "GoodBar")
    private let modeLabel = NSTextField(labelWithString: "")
    private let quotaCards = [StatusDetailsQuotaCard(title: "5 小时"), StatusDetailsQuotaCard(title: "7 天")]
    private let quotaFreshness = NSTextField(labelWithString: "")
    private let quotaFiveHourUnavailable = NSTextField(labelWithString: "")
    private let tokenValue = NSButton(title: "--", target: nil, action: nil)
    private let tokenFreshness = NSTextField(wrappingLabelWithString: "")
    private let tokenCopyFeedback = NSTextField(labelWithString: "")
    private let speedCard = StatusDetailsSpeedCard()
    private let fanNoteLabel = NSTextField(wrappingLabelWithString: "")
    private let contentStack = StatusDetailsDocumentStackView()
    private let metricsStack = NSStackView()
    private var metricsHeading: NSTextField?
    private var metricsCard: StatusDetailsCardView?
    private let scrollView = NSScrollView()
    private let footerStack = NSStackView()
    private let moreButton = NSButton(title: "更多", target: nil, action: nil)
    private let detailsButton = NSButton(title: "性能详情", target: nil, action: nil)
    private let settingsButton = NSButton(title: "显示设置", target: nil, action: nil)
    private let refreshButton = NSButton(title: "刷新", target: nil, action: nil)
    private let opaquePreviewBackground: Bool
    private var documentWidthConstraint: NSLayoutConstraint?
    private var snapshot: StatusDetailsSnapshot
    private var renderedSnapshot: StatusDetailsSnapshot?
    private var tokenCopyFeedbackGeneration = 0
    var onMore: (() -> Void)?
    var onPerformanceDetails: (() -> Void)?
    var onDisplaySettings: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onMeasureSpeed: (() -> Void)?
    var onCopyToken: ((String) -> Void)?

    init(snapshot: StatusDetailsSnapshot, opaquePreviewBackground: Bool = false) {
        self.snapshot = snapshot
        self.opaquePreviewBackground = opaquePreviewBackground
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let root = StatusDetailsPopoverRootView(opaquePreviewBackground: opaquePreviewBackground)
        if opaquePreviewBackground {
            root.material = .contentBackground
            root.blendingMode = .withinWindow
            root.state = .inactive
            root.wantsLayer = true
            root.layer?.isOpaque = true
            root.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        } else {
            root.material = .popover
            root.blendingMode = .behindWindow
            root.state = .active
        }
        root.setAccessibilityLabel("GoodBar 状态详情")
        root.onLayout = { [weak self] in self?.updateDocumentFrame() }
        view = root

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.scrollerStyle = .overlay
        scrollView.autohidesScrollers = true
        scrollView.identifier = NSUserInterfaceItemIdentifier("details.scrollView")
        root.addSubview(scrollView)
        footerStack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(footerStack)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: footerStack.topAnchor, constant: -StatusDetailsLayout.scrollToFooterGap),
            footerStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: StatusDetailsLayout.horizontalMargin),
            footerStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -StatusDetailsLayout.horizontalMargin),
            footerStack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -StatusDetailsLayout.footerBottomInset),
            footerStack.heightAnchor.constraint(equalToConstant: StatusDetailsLayout.footerHeight),
        ])

        let content = contentStack
        content.orientation = .vertical
        content.alignment = .leading
        content.distribution = .fill
        content.spacing = StatusDetailsLayout.headingSpacing
        content.edgeInsets = NSEdgeInsets(
            top: StatusDetailsLayout.topInset,
            left: StatusDetailsLayout.horizontalMargin,
            bottom: StatusDetailsLayout.documentBottomInset,
            right: StatusDetailsLayout.horizontalMargin
        )
        content.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = content
        scrollView.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(clipViewFrameChanged),
            name: NSView.frameDidChangeNotification,
            object: scrollView.contentView
        )
        let widthConstraint = content.widthAnchor.constraint(equalToConstant: StatusDetailsLayout.panelWidth)
        widthConstraint.isActive = true
        documentWidthConstraint = widthConstraint

        brandLabel.font = .systemFont(ofSize: 17, weight: .bold)
        brandLabel.identifier = NSUserInterfaceItemIdentifier("details.brand")
        brandLabel.setAccessibilityLabel("GoodBar")
        modeLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        modeLabel.textColor = .labelColor
        modeLabel.identifier = NSUserInterfaceItemIdentifier("details.mode")
        modeLabel.alignment = .center
        modeLabel.setContentHuggingPriority(.required, for: .horizontal)
        let modeBadge = StatusDetailsBadgeBackground()
        modeBadge.addSubview(modeLabel)
        modeLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            modeLabel.leadingAnchor.constraint(equalTo: modeBadge.leadingAnchor, constant: 8),
            modeLabel.trailingAnchor.constraint(equalTo: modeBadge.trailingAnchor, constant: -8),
            modeLabel.topAnchor.constraint(equalTo: modeBadge.topAnchor, constant: 3),
            modeLabel.bottomAnchor.constraint(equalTo: modeBadge.bottomAnchor, constant: -3),
        ])
        modeBadge.heightAnchor.constraint(equalToConstant: 24).isActive = true
        let header = NSStackView(views: [brandLabel, flexibleSpacer(), modeBadge])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 8
        header.heightAnchor.constraint(equalToConstant: 26).isActive = true
        addBodyRow(header, spacingAfter: StatusDetailsLayout.sectionSpacing - 4)

        quotaFreshness.font = .systemFont(ofSize: 11)
        quotaFreshness.textColor = .labelColor
        quotaFreshness.alignment = .right
        quotaFreshness.lineBreakMode = .byTruncatingTail
        quotaFreshness.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        quotaFreshness.identifier = NSUserInterfaceItemIdentifier("details.quotaFreshness")
        let quotaHeading = NSStackView(views: [sectionHeading("账户额度"), flexibleSpacer(), quotaFreshness])
        quotaHeading.orientation = .horizontal
        quotaHeading.alignment = .lastBaseline
        quotaHeading.spacing = 8
        addBodyRow(quotaHeading)
        quotaFiveHourUnavailable.font = .systemFont(ofSize: 12)
        quotaFiveHourUnavailable.textColor = .labelColor
        quotaFiveHourUnavailable.identifier = NSUserInterfaceItemIdentifier("quota.missing.5 小时")
        addBodyRow(quotaFiveHourUnavailable)
        let quotaRow = NSStackView(views: quotaCards)
        quotaRow.orientation = .horizontal
        quotaRow.distribution = .fillEqually
        quotaRow.alignment = .top
        quotaRow.spacing = StatusDetailsLayout.cardSpacing
        quotaCards[0].heightAnchor.constraint(equalTo: quotaCards[1].heightAnchor).isActive = true
        addBodyRow(quotaRow, spacingAfter: StatusDetailsLayout.sectionSpacing)

        addBodyRow(sectionHeading("今日 Token"))
        let tokenDetails = NSStackView(views: [tokenFreshness, tokenCopyFeedback])
        tokenDetails.orientation = .vertical
        tokenDetails.alignment = .leading
        tokenDetails.spacing = 3
        let tokenStack = NSStackView(views: [tokenValue, tokenDetails])
        tokenStack.orientation = .horizontal
        tokenStack.alignment = .centerY
        tokenStack.spacing = 12
        tokenDetails.identifier = NSUserInterfaceItemIdentifier("details.tokenDetails")
        tokenValue.font = .systemFont(ofSize: 24, weight: .semibold)
        tokenValue.isBordered = false
        tokenValue.bezelStyle = .recessed
        tokenValue.focusRingType = .default
        tokenValue.alignment = .left
        tokenValue.target = self
        tokenValue.action = #selector(copyExactToken)
        tokenValue.setContentHuggingPriority(.required, for: .horizontal)
        tokenValue.setContentCompressionResistancePriority(.required, for: .horizontal)
        tokenValue.widthAnchor.constraint(greaterThanOrEqualToConstant: 96).isActive = true
        tokenValue.widthAnchor.constraint(lessThanOrEqualToConstant: 224).isActive = true
        tokenValue.identifier = NSUserInterfaceItemIdentifier("details.tokenValue")
        tokenValue.toolTip = "点击复制完整 Token 数"
        tokenFreshness.font = .systemFont(ofSize: 11)
        tokenFreshness.textColor = .labelColor
        tokenFreshness.maximumNumberOfLines = 2
        tokenFreshness.lineBreakMode = .byWordWrapping
        tokenFreshness.identifier = NSUserInterfaceItemIdentifier("details.tokenFreshness")
        tokenCopyFeedback.font = .systemFont(ofSize: 11)
        tokenCopyFeedback.textColor = .labelColor
        tokenCopyFeedback.identifier = NSUserInterfaceItemIdentifier("details.tokenCopyFeedback")
        tokenCopyFeedback.setAccessibilityLabel("已复制完整 Token 数")
        tokenDetails.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let minimumDetailsWidth = tokenDetails.widthAnchor.constraint(greaterThanOrEqualToConstant: 112)
        minimumDetailsWidth.priority = .defaultHigh
        minimumDetailsWidth.isActive = true
        tokenFreshness.widthAnchor.constraint(equalTo: tokenDetails.widthAnchor).isActive = true
        tokenCopyFeedback.widthAnchor.constraint(equalTo: tokenDetails.widthAnchor).isActive = true
        tokenStack.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        let tokenCard = StatusDetailsCardView(content: tokenStack)
        addBodyRow(tokenCard, spacingAfter: StatusDetailsLayout.sectionSpacing)
        tokenDetails.widthAnchor.constraint(lessThanOrEqualTo: tokenStack.widthAnchor, constant: -108).isActive = true

        speedCard.onMeasure = { [weak self] in self?.onMeasureSpeed?() }
        addBodyRow(speedCard, spacingAfter: StatusDetailsLayout.sectionSpacing)

        let systemHeading = sectionHeading("系统概览")
        metricsHeading = systemHeading
        addBodyRow(systemHeading)
        metricsStack.orientation = .vertical
        metricsStack.alignment = .leading
        metricsStack.spacing = 8
        metricsStack.identifier = NSUserInterfaceItemIdentifier("details.metrics")
        fanNoteLabel.font = .systemFont(ofSize: 11)
        fanNoteLabel.textColor = .labelColor
        fanNoteLabel.lineBreakMode = .byWordWrapping
        fanNoteLabel.cell?.truncatesLastVisibleLine = true
        fanNoteLabel.maximumNumberOfLines = 2
        fanNoteLabel.preferredMaxLayoutWidth = StatusDetailsLayout.cardInnerWidth
        fanNoteLabel.identifier = NSUserInterfaceItemIdentifier("details.fanNote")
        let overviewStack = NSStackView(views: [metricsStack, fanNoteLabel])
        overviewStack.orientation = .vertical
        overviewStack.alignment = .leading
        overviewStack.spacing = 8
        let systemCard = StatusDetailsCardView(content: overviewStack)
        metricsCard = systemCard
        addBodyRow(systemCard)
        metricsStack.widthAnchor.constraint(equalTo: overviewStack.widthAnchor).isActive = true
        fanNoteLabel.widthAnchor.constraint(equalTo: overviewStack.widthAnchor).isActive = true

        footerStack.orientation = .horizontal
        footerStack.distribution = .fill
        footerStack.alignment = .centerY
        footerStack.spacing = StatusDetailsLayout.controlSpacing
        for (button, identifier, symbol, accessibility, action, iconOnly) in [
            (detailsButton, "details.performance", "chart.xyaxis.line", "打开性能详情", #selector(openPerformanceDetails), false),
            (settingsButton, "details.displaySettings", "slider.horizontal.3", "打开显示设置", #selector(openDisplaySettings), false),
            (refreshButton, "details.refresh", "arrow.clockwise", "刷新状态", #selector(refreshData), true),
            (moreButton, "details.more", "ellipsis", "打开完整菜单和诊断选项", #selector(showMore), true),
        ] {
            button.identifier = NSUserInterfaceItemIdentifier(identifier)
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: accessibility)
            button.imagePosition = iconOnly ? .imageOnly : .imageLeading
            if iconOnly { button.title = "" }
            button.bezelStyle = .rounded
            button.controlSize = .regular
            button.imageHugsTitle = true
            button.target = self
            button.action = action
            button.focusRingType = .default
            button.toolTip = accessibility
            button.setAccessibilityLabel(accessibility)
            if iconOnly {
                button.widthAnchor.constraint(equalToConstant: StatusDetailsLayout.iconButtonWidth).isActive = true
            }
        }
        [detailsButton, settingsButton, refreshButton, moreButton].forEach(footerStack.addArrangedSubview)
        detailsButton.widthAnchor.constraint(equalTo: settingsButton.widthAnchor).isActive = true

        update(snapshot)
    }

    func update(_ snapshot: StatusDetailsSnapshot) {
        self.snapshot = snapshot
        guard isViewLoaded else { return }
        guard renderedSnapshot != snapshot else { return }
        renderedSnapshot = snapshot
        modeLabel.stringValue = snapshot.modeLabel
        if snapshot.quotaAwaitingReset {
            quotaFreshness.stringValue = "额度待更新，窗口已结束，等待新数据"
        } else if snapshot.quotaIsStale {
            quotaFreshness.stringValue = "历史额度数据，\(snapshot.quotaUpdatedText)"
        } else if snapshot.quotaWindows.allSatisfy({ $0.remainingPercent == nil }) {
            quotaFreshness.stringValue = snapshot.quotaUpdatedText == "暂未获取数据"
                ? "尚未获取额度数据"
                : snapshot.quotaUpdatedText
        } else {
            quotaFreshness.stringValue = snapshot.quotaUpdatedText
        }
        quotaFreshness.toolTip = quotaFreshness.stringValue
        for (index, card) in quotaCards.enumerated() {
            let title = index < 2 ? ["5 小时", "7 天"][index] : "额度"
            let window = snapshot.quotaWindows.first(where: { $0.title == title })
            card.update(
                title: title,
                percent: window?.remainingPercent,
                resetText: window?.resetText ?? "重置时间未知",
                stale: snapshot.quotaIsStale && window?.remainingPercent != nil,
                awaitingReset: snapshot.quotaAwaitingReset && window?.remainingPercent == nil
            )
        }
        let fiveHour = snapshot.quotaWindows.first(where: { $0.title == "5 小时" })
        let hasFiveHourValue = fiveHour?.remainingPercent != nil
        quotaCards[0].isHidden = !hasFiveHourValue
        quotaFiveHourUnavailable.stringValue = snapshot.quotaAwaitingReset
            ? "5 小时额度待更新"
            : "5 小时额度暂无数据"
        quotaFiveHourUnavailable.isHidden = hasFiveHourValue
        tokenValue.title = snapshot.tokenShortText
        let copyText = StatusDetailsPresentation.tokenCopyText(from: snapshot.tokenExactText)
        tokenValue.isEnabled = copyText != nil
        tokenValue.setAccessibilityLabel(copyText == nil
            ? "今日 Token 暂无可复制数据"
            : "复制完整 Token 数，当前显示 \(snapshot.tokenShortText)")
        tokenValue.setAccessibilityHelp(copyText == nil ? "Token 数据尚未获取" : "按下以复制完整十进制 Token 数")
        tokenFreshness.stringValue = StatusDetailsPresentation.tokenFreshnessText(
            updatedText: snapshot.tokenUpdatedText,
            stale: snapshot.tokenIsStale,
            hasValue: copyText != nil
        ) ?? ""
        tokenFreshness.isHidden = tokenFreshness.stringValue.isEmpty
        tokenCopyFeedback.stringValue = ""
        tokenCopyFeedback.isHidden = true
        tokenValue.contentTintColor = .labelColor
        speedCard.update(snapshot.speed)
        for view in metricsStack.arrangedSubviews { metricsStack.removeArrangedSubview(view); view.removeFromSuperview() }
        if !snapshot.metrics.isEmpty {
            let metrics = Array(snapshot.metrics.prefix(4))
            for start in stride(from: 0, to: metrics.count, by: 2) {
                let row = NSStackView()
                row.orientation = .horizontal
                row.alignment = .top
                row.distribution = .fillEqually
                row.spacing = 12
                for metric in metrics[start..<min(start + 2, metrics.count)] {
                    let symbol = NSImageView(image: NSImage(
                        systemSymbolName: metric.symbol,
                        accessibilityDescription: metric.accessibilityLabel
                    ) ?? NSImage())
                    symbol.contentTintColor = .secondaryLabelColor
                    symbol.widthAnchor.constraint(equalToConstant: 14).isActive = true
                    symbol.heightAnchor.constraint(equalToConstant: 14).isActive = true
                    let title = NSTextField(labelWithString: metric.title)
                    title.font = .systemFont(ofSize: 11, weight: .medium)
                    title.textColor = .labelColor
                    let titleRow = NSStackView(views: [symbol, title])
                    titleRow.orientation = .horizontal
                    titleRow.alignment = .centerY
                    titleRow.spacing = 5
                    let value = NSTextField(wrappingLabelWithString: metric.value)
                    value.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
                    value.textColor = .labelColor
                    value.lineBreakMode = .byCharWrapping
                    value.maximumNumberOfLines = 3
                    value.preferredMaxLayoutWidth = (StatusDetailsLayout.cardInnerWidth - 12) / 2
                    value.toolTip = metric.accessibilityLabel
                    let item = NSStackView(views: [titleRow, value])
                    item.orientation = .vertical
                    item.alignment = .leading
                    item.spacing = 3
                    item.setContentHuggingPriority(.defaultLow, for: .horizontal)
                    item.setAccessibilityElement(true)
                    item.setAccessibilityLabel(metric.accessibilityLabel)
                    item.toolTip = metric.accessibilityLabel
                    row.addArrangedSubview(item)
                }
                metricsStack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: metricsStack.widthAnchor).isActive = true
            }
        }
        metricsHeading?.isHidden = snapshot.metrics.isEmpty
        metricsCard?.isHidden = snapshot.metrics.isEmpty
        fanNoteLabel.stringValue = snapshot.fanNote
        fanNoteLabel.toolTip = snapshot.fanNote
        updateDocumentFrame()
    }

    func preferredContentHeight(maxHeight: CGFloat) -> CGFloat {
        _ = view
        contentStack.layoutSubtreeIfNeeded()
        footerStack.layoutSubtreeIfNeeded()
        let naturalHeight = contentStack.fittingSize.height
            + StatusDetailsLayout.scrollToFooterGap
            + StatusDetailsLayout.footerHeight
            + StatusDetailsLayout.footerBottomInset
        return min(max(360, naturalHeight), maxHeight)
    }

    func scrollToTop() {
        guard isViewLoaded else { return }
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    var hasVerticalScroller: Bool { scrollView.hasVerticalScroller }

    @objc private func clipViewFrameChanged() { updateDocumentFrame() }
    @objc private func showMore() { onMore?() }
    @objc private func openPerformanceDetails() { onPerformanceDetails?() }
    @objc private func openDisplaySettings() { onDisplaySettings?() }
    @objc private func refreshData() { onRefresh?() }

    @objc private func copyExactToken() {
        guard let text = StatusDetailsPresentation.tokenCopyText(from: snapshot.tokenExactText) else { return }
        if let onCopyToken {
            onCopyToken(text)
        } else {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        }
        tokenCopyFeedbackGeneration += 1
        let generation = tokenCopyFeedbackGeneration
        let copiedSnapshot = snapshot
        tokenCopyFeedback.stringValue = "已复制"
        tokenCopyFeedback.isHidden = false
        updateDocumentFrame()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            guard let self, self.snapshot == copiedSnapshot,
                  self.tokenCopyFeedbackGeneration == generation else { return }
            self.tokenCopyFeedback.stringValue = ""
            self.tokenCopyFeedback.isHidden = true
            self.updateDocumentFrame()
        }
    }

    private func sectionHeading(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .labelColor
        label.identifier = NSUserInterfaceItemIdentifier("details.sectionHeading")
        return label
    }

    private func flexibleSpacer() -> NSView {
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        return spacer
    }

    private func addBodyRow(_ row: NSView, spacingAfter: CGFloat? = nil) {
        contentStack.addArrangedSubview(row)
        row.widthAnchor.constraint(
            equalTo: contentStack.widthAnchor,
            constant: -StatusDetailsLayout.horizontalMargin * 2
        ).isActive = true
        if let spacingAfter { contentStack.setCustomSpacing(spacingAfter, after: row) }
    }

    private func updateDocumentFrame() {
        let clipWidth = scrollView.contentView.bounds.width
        let width = clipWidth > 100 ? clipWidth : StatusDetailsLayout.panelWidth
        if documentWidthConstraint?.constant != width { documentWidthConstraint?.constant = width }
        contentStack.layoutSubtreeIfNeeded()
        let height = max(1, contentStack.fittingSize.height)
        contentStack.setFrameSize(NSSize(width: width, height: height))
        contentStack.layoutSubtreeIfNeeded()
    }
}

@MainActor
private final class StatusDetailsDocumentStackView: NSStackView {
    override var isFlipped: Bool { true }
}

@MainActor
private class StatusDetailsCardView: NSView {
    init(content: NSView? = nil, horizontalPadding: CGFloat = StatusDetailsLayout.cardHorizontalPadding, verticalPadding: CGFloat = StatusDetailsLayout.cardVerticalPadding) {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("details.card")
        if let content { pin(content, horizontalPadding: horizontalPadding, verticalPadding: verticalPadding) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func pin(
        _ content: NSView,
        horizontalPadding: CGFloat = StatusDetailsLayout.cardHorizontalPadding,
        verticalPadding: CGFloat = StatusDetailsLayout.cardVerticalPadding
    ) {
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontalPadding),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontalPadding),
            content.topAnchor.constraint(equalTo: topAnchor, constant: verticalPadding),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -verticalPadding),
        ])
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let path = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
            xRadius: StatusDetailsLayout.cardCornerRadius,
            yRadius: StatusDetailsLayout.cardCornerRadius
        )
        NSColor.labelColor.withAlphaComponent(0.05).setFill()
        path.fill()
        NSColor.labelColor.withAlphaComponent(0.08).setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

@MainActor
private final class StatusDetailsQuotaCard: StatusDetailsCardView {
    private let titleLabel: NSTextField
    private let percentLabel = NSTextField(labelWithString: "--")
    private let warningIcon = NSImageView(image: NSImage(
        systemSymbolName: "exclamationmark.triangle.fill",
        accessibilityDescription: "额度偏低"
    ) ?? NSImage())
    private let secondaryLabel = NSTextField(labelWithString: "暂无数据")
    private let progress = StatusDetailsQuotaProgressView()
    private let resetLabel = NSTextField(wrappingLabelWithString: "重置时间未知")

    init(title: String) {
        titleLabel = NSTextField(labelWithString: title)
        super.init(content: nil)
        titleLabel.textColor = .labelColor
        percentLabel.identifier = NSUserInterfaceItemIdentifier("quota.value.\(title)")
        warningIcon.identifier = NSUserInterfaceItemIdentifier("quota.warning.\(title)")
        secondaryLabel.identifier = NSUserInterfaceItemIdentifier("quota.secondary.\(title)")
        resetLabel.identifier = NSUserInterfaceItemIdentifier("quota.reset.\(title)")
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        percentLabel.font = .systemFont(ofSize: 22, weight: .semibold)
        warningIcon.contentTintColor = .systemOrange
        warningIcon.setAccessibilityElement(false)
        warningIcon.widthAnchor.constraint(equalToConstant: 13).isActive = true
        warningIcon.heightAnchor.constraint(equalToConstant: 13).isActive = true
        let valueRow = NSStackView(views: [warningIcon, percentLabel])
        valueRow.orientation = .horizontal
        valueRow.alignment = .centerY
        valueRow.spacing = 5
        valueRow.heightAnchor.constraint(equalToConstant: 26).isActive = true
        secondaryLabel.font = .systemFont(ofSize: 11)
        secondaryLabel.textColor = .labelColor
        secondaryLabel.alignment = .right
        secondaryLabel.lineBreakMode = .byTruncatingTail
        secondaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        let titleRow = NSStackView(views: [titleLabel, spacer, secondaryLabel])
        titleRow.orientation = .horizontal
        titleRow.alignment = .lastBaseline
        titleRow.spacing = 6
        resetLabel.font = .systemFont(ofSize: 11)
        resetLabel.textColor = .labelColor
        resetLabel.maximumNumberOfLines = 2
        resetLabel.preferredMaxLayoutWidth = StatusDetailsLayout.quotaCardInnerWidth
        resetLabel.lineBreakMode = .byWordWrapping
        resetLabel.cell?.truncatesLastVisibleLine = true
        let stack = NSStackView(views: [titleRow, valueRow, progress, resetLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.setCustomSpacing(8, after: valueRow)
        stack.setCustomSpacing(6, after: progress)
        pin(stack)
        NSLayoutConstraint.activate([
            titleRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            valueRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            progress.widthAnchor.constraint(equalTo: stack.widthAnchor),
            resetLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(title: String, percent: Int?, resetText: String, stale: Bool, awaitingReset: Bool) {
        titleLabel.stringValue = title
        let value = StatusDetailsPresentation.quotaPercent(percent)
        percentLabel.stringValue = StatusDetailsPresentation.quotaPrimaryText(value, stale: stale)
        secondaryLabel.stringValue = StatusDetailsPresentation.quotaSecondaryText(
            value, stale: stale, awaitingReset: awaitingReset
        )
        secondaryLabel.isHidden = secondaryLabel.stringValue.isEmpty
        progress.value = value.map(Double.init)
        let statusColor: NSColor
        let isLow = value.map { $0 < 50 } ?? false
        if stale || value == nil {
            statusColor = .secondaryLabelColor
        } else if let value, value < 20 {
            statusColor = .systemRed
        } else if let value, value < 50 {
            statusColor = .systemOrange
        } else {
            statusColor = .labelColor
        }
        warningIcon.isHidden = stale || !isLow
        warningIcon.contentTintColor = value.map { $0 < 20 ? .systemRed : .systemOrange }
        warningIcon.toolTip = warningIcon.isHidden ? nil : "额度偏低"
        progress.fillColor = stale || value == nil ? .tertiaryLabelColor : statusColor
        percentLabel.textColor = .labelColor
        secondaryLabel.textColor = .labelColor
        resetLabel.stringValue = StatusDetailsPresentation.quotaResetDisplayText(resetText)
        resetLabel.toolTip = resetLabel.stringValue
        setAccessibilityElement(true)
        let lowText = warningIcon.isHidden ? "" : "，额度偏低"
        setAccessibilityLabel("\(title)，\(StatusDetailsPresentation.quotaText(value, stale: stale, awaitingReset: awaitingReset))\(lowText)，\(resetLabel.stringValue)")
    }
}

@MainActor
private final class StatusDetailsQuotaProgressView: NSView {
    var value: Double? { didSet { needsDisplay = true } }
    var fillColor: NSColor = .labelColor { didSet { needsDisplay = true } }

    override var intrinsicContentSize: NSSize { NSSize(width: 120, height: 5) }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let track = bounds.insetBy(dx: 0, dy: 0.5)
        NSColor.quaternaryLabelColor.setFill()
        NSBezierPath(roundedRect: track, xRadius: track.height / 2, yRadius: track.height / 2).fill()
        guard let value, value > 0 else { return }
        var fill = track
        fill.size.width *= min(100, max(0, value)) / 100
        fillColor.setFill()
        NSBezierPath(roundedRect: fill, xRadius: track.height / 2, yRadius: track.height / 2).fill()
    }
}

@MainActor
private final class StatusDetailsSpeedCard: StatusDetailsCardView {
    private let icon = NSImageView(image: NSImage(
        systemSymbolName: "speedometer",
        accessibilityDescription: "AI 速度"
    ) ?? NSImage())
    private let titleLabel = NSTextField(labelWithString: "AI 速度")
    private let measureButton = NSButton(title: "测速", target: nil, action: nil)
    private let detailLabel = NSTextField(wrappingLabelWithString: "")
    private let rowsStack = NSStackView()
    private let footnoteLabel = NSTextField(labelWithString: "")
    var onMeasure: (() -> Void)?

    init() {
        super.init(content: nil)
        icon.contentTintColor = .secondaryLabelColor
        icon.widthAnchor.constraint(equalToConstant: 16).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 16).isActive = true
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = .labelColor
        titleLabel.identifier = NSUserInterfaceItemIdentifier("speed.title")
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        measureButton.identifier = NSUserInterfaceItemIdentifier("speed.measure")
        measureButton.image = NSImage(systemSymbolName: "speedometer", accessibilityDescription: "测速")
        measureButton.imagePosition = .imageLeading
        measureButton.imageHugsTitle = true
        measureButton.bezelStyle = .rounded
        measureButton.controlSize = .regular
        measureButton.focusRingType = .default
        measureButton.target = self
        measureButton.action = #selector(measure)
        measureButton.widthAnchor.constraint(equalToConstant: 96).isActive = true
        measureButton.setContentHuggingPriority(.required, for: .horizontal)

        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let heading = NSStackView(views: [icon, titleLabel, spacer, measureButton])
        heading.orientation = .horizontal
        heading.alignment = .centerY
        heading.spacing = 6

        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.textColor = .labelColor
        detailLabel.maximumNumberOfLines = 2
        detailLabel.preferredMaxLayoutWidth = StatusDetailsLayout.cardInnerWidth
        detailLabel.lineBreakMode = .byWordWrapping
        detailLabel.cell?.truncatesLastVisibleLine = true
        detailLabel.identifier = NSUserInterfaceItemIdentifier("speed.detail")

        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 4
        rowsStack.identifier = NSUserInterfaceItemIdentifier("speed.rows")

        footnoteLabel.font = .systemFont(ofSize: 11)
        footnoteLabel.textColor = .labelColor
        footnoteLabel.identifier = NSUserInterfaceItemIdentifier("speed.footnote")

        let stack = NSStackView(views: [heading, detailLabel, rowsStack, footnoteLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        pin(stack, verticalPadding: 9)
        NSLayoutConstraint.activate([
            heading.widthAnchor.constraint(equalTo: stack.widthAnchor),
            detailLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            rowsStack.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func measure() { onMeasure?() }

    func update(_ speed: StatusDetailsSpeed) {
        titleLabel.stringValue = "AI 速度"
        measureButton.title = speed.isMeasuring ? "测速中…" : "测速"
        measureButton.isEnabled = !speed.isMeasuring
        let helpText = speed.isMeasuring ? "正在读取最近的 AI 输出记录" : "读取最近一次 AI 输出速度，不会常驻监测"
        measureButton.toolTip = helpText
        measureButton.setAccessibilityLabel(speed.isMeasuring ? "测速中" : "测速")
        measureButton.setAccessibilityHelp(helpText)

        let detail: String?
        if speed.hasResult && speed.rows.isEmpty {
            detail = "未找到可用速度，请检查近期会话记录是否可读"
        } else {
            detail = nil
        }
        detailLabel.stringValue = detail ?? ""
        detailLabel.isHidden = detail == nil
        detailLabel.toolTip = detail

        for view in rowsStack.arrangedSubviews { rowsStack.removeArrangedSubview(view); view.removeFromSuperview() }
        for row in speed.rows {
            let name = NSTextField(labelWithString: row.name)
            name.font = .systemFont(ofSize: 13, weight: .medium)
            name.textColor = .labelColor
            name.lineBreakMode = .byTruncatingTail
            name.identifier = NSUserInterfaceItemIdentifier("speed.row.name")
            name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let value = NSTextField(labelWithString: row.value)
            value.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
            value.textColor = .labelColor
            value.alignment = .right
            value.identifier = NSUserInterfaceItemIdentifier("speed.row.value")
            value.setContentCompressionResistancePriority(.required, for: .horizontal)
            value.setContentHuggingPriority(.required, for: .horizontal)
            let spacer = NSView()
            spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
            spacer.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
            let line = NSStackView(views: [name, spacer, value])
            line.orientation = .horizontal
            line.alignment = .centerY
            line.spacing = 6
            line.toolTip = row.detail.isEmpty ? nil : row.detail
            line.setAccessibilityElement(true)
            line.setAccessibilityLabel("\(row.name)，\(row.value)")
            rowsStack.addArrangedSubview(line)
            line.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
        }
        rowsStack.isHidden = speed.rows.isEmpty

        footnoteLabel.stringValue = speed.measuredAtText ?? ""
        footnoteLabel.isHidden = speed.measuredAtText == nil
    }
}

@MainActor
private final class StatusDetailsBadgeBackground: NSView {
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    }
}

@MainActor
private final class StatusDetailsPopoverRootView: NSVisualEffectView {
    private let opaquePreviewBackground: Bool
    var onLayout: (() -> Void)?

    init(opaquePreviewBackground: Bool = false) {
        self.opaquePreviewBackground = opaquePreviewBackground
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        guard opaquePreviewBackground else {
            super.draw(dirtyRect)
            return
        }
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }

    override func layout() {
        super.layout()
        onLayout?()
    }
}
