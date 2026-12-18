//
//  iTermSessionPreviewPanel.swift
//  iTerm2
//
//  A reusable floating preview panel that shows a snapshot of a PTYSession or
//  a PTYTab plus a title and detail line. Open Quickly, the AI chat session
//  @-mention picker and the Control-Tab Switcher share it. The panel is a
//  borderless, non-activating child window that positions itself beside a
//  parent rect, flipping to the other side when it would run off-screen, and
//  sizes its height to the snapshot's aspect ratio.
//

import AppKit

// A view whose origin is at its top left, so that the preview's labels and
// picture are laid out from the top.
@objc(iTermSessionPreviewContentView)
class iTermSessionPreviewContentView: NSView {
    override var isFlipped: Bool {
        return true
    }
}

@objc(iTermSessionPreviewPanel)
class iTermSessionPreviewPanel: NSObject {
    // Width of the preview panel.
    private static let width: CGFloat = 400
    // Gap between the parent frame and the preview.
    private static let gap: CGFloat = 8
    // Inset around the preview's contents inside the panel.
    private static let inset: CGFloat = 12
    // Layout metrics for the labels block above the picture. The panel's
    // height and the placement of its subviews both use them, so the two
    // cannot drift apart.
    private static let titleHeight: CGFloat = 18
    private static let detailHeight: CGFloat = 14
    private static let labelGap: CGFloat = 2
    private static let gapBelowLabels: CGFloat = 8
    private static let labelsBlockHeight = titleHeight + labelGap + detailHeight + gapBelowLabels

    // The panel and the views in it. They exist from the first show until
    // teardown.
    private struct Views {
        let panel: NSPanel
        let imageView: NSImageView
        let titleLabel: NSTextField
        let detailLabel: NSTextField
    }

    private var views: Views?
    private var attached = false
    private var isShown = false
    // Identifies what was most recently snapshotted (a session or a tab), so
    // that the picture is not made again on every update while the same one
    // stays selected.
    private var cachedKey: String?
    // Identifies the session or tab whose picture has been asked for and has
    // not arrived yet. A browser's picture arrives after it is asked for.
    private var pendingKey: String?
    // The parent frame the panel was last positioned beside, for placing it
    // again when a picture that arrives late changes its height.
    private var parentFrame = NSRect.zero
    private weak var parentWindow: NSWindow?

    // Horizontal space the panel takes beside its parent frame, including the
    // gap between them. Lets a caller leave room for it when positioning the
    // parent.
    @objc static var horizontalSpaceBesideParent: CGFloat {
        return gap + width
    }

    // True while the preview is on screen.
    @objc var visible: Bool {
        return isShown
    }

    // The panel's height when it shows a picture of `imageSize` on `screen`,
    // or on the main screen when `screen` is nil.
    @objc(heightForImageSize:screen:)
    static func height(forImageSize imageSize: NSSize, screen: NSScreen?) -> CGFloat {
        let innerWidth = width - 2 * inset

        // The picture's area follows the snapshot's aspect ratio, so a tall
        // session gets a tall preview and a short session a short one.
        var imageHeight: CGFloat = 240
        if imageSize.width > 0 {
            imageHeight = innerWidth * (imageSize.height / imageSize.width)
        }
        let windowHeight = inset + labelsBlockHeight + imageHeight + inset
        let visibleFrame = (screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let maxHeight = max(visibleFrame.size.height - 24, 300)
        return min(max(windowHeight, 200), maxHeight)
    }

    // Shows the preview for `session`, building the panel the first time, or
    // updates it, positioned beside `parentFrame` and attached as a child of
    // `parentWindow`. The picture is remembered by the session's guid, so
    // showing the same session again does not make it again. A browser
    // session's picture of its web page appears when it arrives, shortly
    // after.
    @objc(showForSession:title:detail:parentFrame:parentWindow:)
    func show(for session: PTYSession,
              title: String?,
              detail: String?,
              parentFrame: NSRect,
              parentWindow: NSWindow?) {
        it_betaAssert(Thread.isMainThread, "The session preview panel is a window, which AppKit allows only on the main thread")
        show(cacheKey: session.guid,
             imageRequest: { completion in session.requestPreviewSnapshot(completion) },
             title: title,
             detail: detail,
             parentFrame: parentFrame,
             parentWindow: parentWindow)
    }

    // Like show(for:) with a session, but shows the whole tab: all of its
    // split panes as they are laid out.
    @objc(showForTab:title:detail:parentFrame:parentWindow:)
    func show(for tab: PTYTab,
              title: String?,
              detail: String?,
              parentFrame: NSRect,
              parentWindow: NSWindow?) {
        it_betaAssert(Thread.isMainThread, "The session preview panel is a window, which AppKit allows only on the main thread")
        show(cacheKey: "tab:\(tab.uniqueId)",
             imageRequest: { completion in tab.requestContentSnapshot(completion) },
             title: title,
             detail: detail,
             parentFrame: parentFrame,
             parentWindow: parentWindow)
    }

    // Moves the panel, if it exists, beside a new parent frame without
    // touching its contents. Used while the parent window animates its own
    // resize, since a borderless child panel does not animate reliably
    // alongside it.
    @objc(repositionForParentFrame:)
    func reposition(forParentFrame parentFrame: NSRect) {
        it_betaAssert(Thread.isMainThread, "The session preview panel is a window, which AppKit allows only on the main thread")
        self.parentFrame = parentFrame
        guard let views else {
            return
        }
        views.panel.setFrame(windowFrame(forParentFrame: parentFrame), display: true)
        layoutContent()
    }

    // Orders the panel out but keeps it for reuse.
    @objc
    func hide() {
        it_betaAssert(Thread.isMainThread, "The session preview panel is a window, which AppKit allows only on the main thread")
        if isShown {
            views?.panel.orderOut(nil)
            isShown = false
        }
    }

    // Detaches the panel from its parent, destroys it, and forgets the
    // pictures. The panel is built again on the next show. Every dismissal
    // path calls this.
    @objc
    func teardown() {
        it_betaAssert(Thread.isMainThread, "The session preview panel is a window, which AppKit allows only on the main thread")
        if attached {
            if let panel = views?.panel {
                parentWindow?.removeChildWindow(panel)
            }
            attached = false
        }
        // The panel is destroyed and built again on the next presentation,
        // because ordering a borderless panel out has proven unreliable: stale
        // window state can leave ghost panels on screen across opens.
        views?.panel.close()
        views = nil
        isShown = false
        cachedKey = nil
        pendingKey = nil
        parentWindow = nil
    }

    // MARK: - Private

    private func buildWindowIfNeeded() {
        if views != nil {
            return
        }
        let frame = NSRect(x: 0, y: 0, width: Self.width, height: 400)
        let panel = NSPanel(contentRect: frame,
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered,
                            defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = true
        panel.isMovableByWindowBackground = false
        panel.becomesKeyOnlyIfNeeded = true

        let contentView = iTermSessionPreviewContentView(frame: frame)
        contentView.wantsLayer = true
        contentView.layer?.cornerRadius = 10
        contentView.layer?.masksToBounds = true
        panel.contentView = contentView

        let visual = NSVisualEffectView(frame: contentView.bounds)
        visual.blendingMode = .behindWindow
        visual.material = .menu
        visual.state = .active
        visual.autoresizingMask = [.width, .height]
        contentView.addSubview(visual)

        let titleLabel = NSTextField(labelWithString: "")
        titleLabel.translatesAutoresizingMaskIntoConstraints = true
        titleLabel.font = .boldSystemFont(ofSize: 13)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.backgroundColor = .clear
        titleLabel.drawsBackground = false
        contentView.addSubview(titleLabel)

        let detailLabel = NSTextField(labelWithString: "")
        detailLabel.translatesAutoresizingMaskIntoConstraints = true
        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingTail
        detailLabel.backgroundColor = .clear
        detailLabel.drawsBackground = false
        contentView.addSubview(detailLabel)

        let imageView = NSImageView(frame: .zero)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        // The picture is aligned to the top so that it sits flush with the
        // labels above it and any vertical slack lands at the bottom of the
        // preview.
        imageView.imageAlignment = .alignTop
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 4
        imageView.layer?.masksToBounds = true
        imageView.layer?.borderColor = NSColor.separatorColor.cgColor
        imageView.layer?.borderWidth = 0.5
        contentView.addSubview(imageView)

        views = Views(panel: panel, imageView: imageView, titleLabel: titleLabel, detailLabel: detailLabel)
    }

    // `imageRequest` asks for the picture and passes a closure to call with it
    // on the main thread, either before `imageRequest` returns or later.
    private func show(cacheKey: String,
                      imageRequest: (_ completion: @escaping (NSImage?) -> Void) -> Void,
                      title: String?,
                      detail: String?,
                      parentFrame: NSRect,
                      parentWindow: NSWindow?) {
        buildWindowIfNeeded()
        self.parentWindow = parentWindow
        self.parentFrame = parentFrame

        if cacheKey != cachedKey && cacheKey != pendingKey {
            // The picture is made again only when the highlighted item
            // actually changes, since making it is not cheap and callers show
            // the preview on every keystroke. The previous item's picture is
            // cleared so that it is not shown beside this item's labels while
            // this item's picture is pending, and so is its key, so that going
            // back to it asks for it again.
            pendingKey = cacheKey
            cachedKey = nil
            views?.imageView.image = nil
            imageRequest { [weak self] image in
                self?.setImage(image, forCacheKey: cacheKey)
            }
        }
        views?.titleLabel.stringValue = title ?? ""
        views?.detailLabel.stringValue = detail ?? ""

        let wasShown = isShown
        isShown = true
        attachIfNeeded()
        reposition(forParentFrame: parentFrame)
        if !wasShown {
            views?.panel.orderFront(nil)
        }
    }

    // Shows a picture that was asked for under `cacheKey`, unless a picture
    // for a different item has been asked for since. Only a picture that was
    // made remembers the key, so that a transient failure (for example a
    // text view not yet laid out) does not lock in a blank preview.
    private func setImage(_ image: NSImage?, forCacheKey cacheKey: String) {
        it_betaAssert(Thread.isMainThread, "A preview picture must arrive on the main thread, because it is put in an image view")
        guard cacheKey == pendingKey else {
            return
        }
        pendingKey = nil
        views?.imageView.image = image
        cachedKey = image == nil ? nil : cacheKey
        if isShown {
            // The panel's height follows the picture's aspect ratio.
            reposition(forParentFrame: parentFrame)
        }
    }

    private func attachIfNeeded() {
        guard !attached, let panel = views?.panel, let parentWindow else {
            return
        }
        parentWindow.addChildWindow(panel, ordered: .above)
        attached = true
    }

    private func windowFrame(forParentFrame parentFrame: NSRect) -> NSRect {
        let gap = Self.gap
        let width = Self.width
        let screen = parentWindow?.screen ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? .zero
        let windowHeight = Self.height(forImageSize: views?.imageView.image?.size ?? .zero,
                                       screen: screen)

        // The right side of the parent is preferred. The panel flips to the
        // left when the right side would extend off-screen, and is kept
        // within the visible frame horizontally.
        var originX = parentFrame.maxX + gap
        if originX + width > visibleFrame.maxX {
            let leftOriginX = parentFrame.minX - gap - width
            if leftOriginX >= visibleFrame.minX {
                originX = leftOriginX
            } else {
                originX = visibleFrame.maxX - width
            }
        }
        originX = max(originX, visibleFrame.minX)

        var originY = parentFrame.maxY - windowHeight
        originY = min(max(originY, visibleFrame.minY), visibleFrame.maxY - windowHeight)

        return NSRect(x: originX, y: originY, width: width, height: windowHeight)
    }

    private func layoutContent() {
        guard let views, let contentView = views.panel.contentView else {
            return
        }
        let inset = Self.inset
        let innerWidth = contentView.bounds.size.width - 2 * inset
        views.titleLabel.frame = NSRect(x: inset, y: inset, width: innerWidth, height: Self.titleHeight)
        views.detailLabel.frame = NSRect(x: inset,
                                         y: inset + Self.titleHeight + Self.labelGap,
                                         width: innerWidth,
                                         height: Self.detailHeight)
        let imageY = inset + Self.labelsBlockHeight
        let imageHeight = max(contentView.bounds.size.height - imageY - inset, 0)
        views.imageView.frame = NSRect(x: inset, y: imageY, width: innerWidth, height: imageHeight)
    }
}
