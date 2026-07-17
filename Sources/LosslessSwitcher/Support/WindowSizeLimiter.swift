import AppKit
import SwiftUI

struct WindowSizeLimiter: NSViewRepresentable {
    let minimumContentWidth: CGFloat
    let maximumContentWidth: CGFloat
    let layoutBreakpoint: CGFloat
    let regularContentHeight: CGFloat
    let compactContentHeight: CGFloat

    func makeNSView(context: Context) -> ResponsiveWindowSizingView {
        let view = ResponsiveWindowSizingView()
        update(view)
        return view
    }

    func updateNSView(_ view: ResponsiveWindowSizingView, context: Context) {
        update(view)
    }

    private func update(_ view: ResponsiveWindowSizingView) {
        view.minimumContentWidth = minimumContentWidth
        view.maximumContentWidth = maximumContentWidth
        view.layoutBreakpoint = layoutBreakpoint
        view.regularContentHeight = regularContentHeight
        view.compactContentHeight = compactContentHeight
        view.configureWindow()
    }
}

final class ResponsiveWindowSizingView: NSView {
    var minimumContentWidth: CGFloat = 920 {
        didSet { syncDelegateConfiguration() }
    }
    var maximumContentWidth: CGFloat = 1100 {
        didSet { syncDelegateConfiguration() }
    }
    var layoutBreakpoint: CGFloat = 1000 {
        didSet { syncDelegateConfiguration() }
    }
    var regularContentHeight: CGFloat = 520 {
        didSet { syncDelegateConfiguration() }
    }
    var compactContentHeight: CGFloat = 660 {
        didSet { syncDelegateConfiguration() }
    }

    private let resizeDelegate = WindowResizeDelegate()
    private weak var configuredWindow: NSWindow?
    private var isApplyingWindowConstraints = false
    private var didScheduleInitialConstraintPasses = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        configureWindow()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== configuredWindow {
            restoreOriginalDelegate()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    func configureWindow() {
        guard let window else {
            return
        }

        syncDelegateConfiguration()

        if configuredWindow !== window {
            restoreOriginalDelegate()
            resizeDelegate.originalDelegate = window.delegate
            configuredWindow = window
            window.delegate = resizeDelegate
            didScheduleInitialConstraintPasses = false
        }

        window.identifier = MainWindowPresenter.mainWindowIdentifier
        window.isRestorable = false

        resizeDelegate.rememberFrameHeightInset(from: window)
        resizeDelegate.applyContentSizeLimits(to: window)

        applyCurrentWindowConstraints(window)
        resizeDelegate.applyContentSizeLimits(to: window)
        scheduleInitialConstraintPasses(for: window)
    }

    private func scheduleInitialConstraintPasses(for window: NSWindow) {
        guard !didScheduleInitialConstraintPasses else {
            return
        }

        didScheduleInitialConstraintPasses = true

        Task { @MainActor [weak self, weak window] in
            guard let self,
                  let window,
                  self.configuredWindow === window else {
                return
            }

            self.applyCurrentWindowConstraints(window)
            self.resizeDelegate.applyContentSizeLimits(to: window)
            try? await Task.sleep(for: .milliseconds(80))
            self.applyCurrentWindowConstraints(window)
            self.resizeDelegate.applyContentSizeLimits(to: window)
            try? await Task.sleep(for: .milliseconds(220))
            self.applyCurrentWindowConstraints(window)
            self.resizeDelegate.applyContentSizeLimits(to: window)
        }
    }

    private func syncDelegateConfiguration() {
        resizeDelegate.minimumContentWidth = minimumContentWidth
        resizeDelegate.maximumContentWidth = maximumContentWidth
        resizeDelegate.layoutBreakpoint = layoutBreakpoint
        resizeDelegate.regularContentHeight = regularContentHeight
        resizeDelegate.compactContentHeight = compactContentHeight
    }

    private func restoreOriginalDelegate() {
        guard let configuredWindow,
              configuredWindow.delegate === resizeDelegate else {
            return
        }

        configuredWindow.delegate = resizeDelegate.originalDelegate
        self.configuredWindow = nil
        resizeDelegate.originalDelegate = nil
        didScheduleInitialConstraintPasses = false
    }

    private func applyCurrentWindowConstraints(_ window: NSWindow) {
        guard !isApplyingWindowConstraints else {
            return
        }

        let constrainedSize = resizeDelegate.constrainedFrameSize(
            for: window,
            proposedFrameSize: window.frame.size
        )
        guard abs(constrainedSize.width - window.frame.width) > 0.5
                || abs(constrainedSize.height - window.frame.height) > 0.5 else {
            return
        }

        var frame = window.frame
        frame.origin.y = frame.maxY - constrainedSize.height
        frame.size = constrainedSize

        if let visibleFrame = window.screen?.visibleFrame {
            if frame.maxX > visibleFrame.maxX {
                frame.origin.x = visibleFrame.maxX - frame.width
            }
            if frame.minX < visibleFrame.minX {
                frame.origin.x = visibleFrame.minX
            }
            if frame.maxY > visibleFrame.maxY {
                frame.origin.y = visibleFrame.maxY - frame.height
            }
            if frame.minY < visibleFrame.minY {
                frame.origin.y = visibleFrame.minY
            }
        }

        isApplyingWindowConstraints = true
        window.setFrame(frame, display: true, animate: false)
        isApplyingWindowConstraints = false
    }
}

@MainActor
private final class WindowResizeDelegate: NSObject, NSWindowDelegate {
    nonisolated(unsafe) weak var originalDelegate: NSWindowDelegate?

    var minimumContentWidth: CGFloat = 920
    var maximumContentWidth: CGFloat = 1100
    var layoutBreakpoint: CGFloat = 1000
    var regularContentHeight: CGFloat = 520
    var compactContentHeight: CGFloat = 660
    private var isApplyingConstrainedFrame = false
    private var frameHeightInset: CGFloat = 32
    private var liveResizeTopEdge: CGFloat?

    func windowWillStartLiveResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else {
            return
        }

        liveResizeTopEdge = window.frame.maxY
    }

    func windowWillResize(
        _ sender: NSWindow,
        to proposedFrameSize: NSSize
    ) -> NSSize {
        let constrainedSize = constrainedFrameSize(
            for: sender,
            proposedFrameSize: proposedFrameSize
        )
        let proposedContentWidth = constrainedSize.width - chromeSize(for: sender).width
        applyContentSizeLimits(
            to: sender,
            proposedContentWidth: proposedContentWidth
        )
        return constrainedSize
    }

    func windowDidResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              !isApplyingConstrainedFrame else {
            return
        }

        applyContentSizeLimits(to: window)
        restoreLiveResizeTopEdgeIfNeeded(for: window)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else {
            return
        }

        applyConstrainedFrame(
            to: window,
            anchoredTopEdge: liveResizeTopEdge ?? window.frame.maxY
        )
        applyContentSizeLimits(to: window)
        liveResizeTopEdge = nil
    }

    func applyContentSizeLimits(
        to window: NSWindow,
        proposedContentWidth: CGFloat? = nil
    ) {
        let width = min(
            max(
                proposedContentWidth ?? window.contentRect(forFrameRect: window.frame).width,
                minimumContentWidth
            ),
            maximumContentWidth
        )
        let height = targetContentHeight(forContentWidth: width)

        window.contentMinSize = NSSize(
            width: minimumContentWidth,
            height: height
        )
        window.contentMaxSize = NSSize(
            width: maximumContentWidth,
            height: height
        )
    }

    func rememberFrameHeightInset(from window: NSWindow) {
        let width = min(
            max(window.frame.width, minimumContentWidth),
            maximumContentWidth
        )
        let targetHeight = targetContentHeight(forContentWidth: width)
        frameHeightInset = max(
            frameHeightInset,
            window.frame.height - targetHeight
        )
    }

    func constrainedFrameSize(
        for window: NSWindow,
        proposedFrameSize: NSSize
    ) -> NSSize {
        let chromeSize = chromeSize(for: window)
        let proposedContentWidth = proposedFrameSize.width - chromeSize.width
        let contentWidth = min(
            max(proposedContentWidth, minimumContentWidth),
            maximumContentWidth
        )
        let requestedHeight = targetContentHeight(forContentWidth: contentWidth)
        let availableHeight = window.screen.map {
            max($0.visibleFrame.height - chromeSize.height, requestedHeight)
        } ?? requestedHeight
        let maximumContentHeight = min(requestedHeight, availableHeight)

        return NSSize(
            width: contentWidth + chromeSize.width,
            height: maximumContentHeight + chromeSize.height
        )
    }

    private func chromeSize(for window: NSWindow) -> NSSize {
        let contentSize = window.contentView?.bounds.size
            ?? window.contentRect(forFrameRect: window.frame).size
        return NSSize(
            width: max(window.frame.width - contentSize.width, 0),
            height: frameHeightInset
        )
    }

    private func targetContentHeight(forContentWidth width: CGFloat) -> CGFloat {
        width < layoutBreakpoint ? compactContentHeight : regularContentHeight
    }

    private func applyConstrainedFrame(
        to window: NSWindow,
        anchoredTopEdge: CGFloat? = nil
    ) {
        let constrainedSize = constrainedFrameSize(
            for: window,
            proposedFrameSize: window.frame.size
        )
        guard abs(constrainedSize.width - window.frame.width) > 0.5
                || abs(constrainedSize.height - window.frame.height) > 0.5 else {
            return
        }

        var frame = window.frame
        frame.origin.y = (anchoredTopEdge ?? frame.maxY) - constrainedSize.height
        frame.size = constrainedSize

        isApplyingConstrainedFrame = true
        window.setFrame(frame, display: true, animate: false)
        isApplyingConstrainedFrame = false
    }

    private func restoreLiveResizeTopEdgeIfNeeded(for window: NSWindow) {
        guard let liveResizeTopEdge,
              abs(window.frame.maxY - liveResizeTopEdge) > 0.5 else {
            return
        }

        var frame = window.frame
        frame.origin.y = liveResizeTopEdge - frame.height

        isApplyingConstrainedFrame = true
        window.setFrameOrigin(frame.origin)
        isApplyingConstrainedFrame = false
    }

    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector)
            || (originalDelegate?.responds(to: selector) ?? false)
    }

    override func forwardingTarget(for selector: Selector!) -> Any? {
        if let originalDelegate,
           originalDelegate.responds(to: selector) {
            return originalDelegate
        }
        return super.forwardingTarget(for: selector)
    }
}
