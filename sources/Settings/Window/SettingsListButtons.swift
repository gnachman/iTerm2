//
//  SettingsListButtons.swift
//  iTerm2SharedARC
//
//  The + and − under a list in the new Settings window: one segmented control, as in the profile
//  list, rather than a pair of square buttons. A classic editor shown in the new window gets one
//  in place of its own square buttons (replaceSquareButtons(in:)); the classic window keeps them.
//

import AppKit

final class SettingsListButtons: NSSegmentedControl {
    enum Segment: Int {
        case add = 0
        case remove = 1
    }

    var onAdd: (() -> Void)?
    var onRemove: (() -> Void)?
    /// For a stand-in: what keeps it in step with the buttons it replaces.
    private var observations = [NSKeyValueObservation]()

    init(addName: String? = nil, removeName: String? = nil) {
        super.init(frame: .zero)
        segmentCount = 2
        trackingMode = .momentary
        let add = addName ?? String(localized: "Settings.ListButtons.Add",
                                    defaultValue: "Add",
                                    comment: "VoiceOver name of the + button under a list in Settings")
        let remove = removeName ?? String(localized: "Settings.ListButtons.Remove",
                                          defaultValue: "Remove",
                                          comment: "VoiceOver name of the − button under a list in Settings")
        setImage(NSImage(systemSymbolName: SFSymbol.plus.rawValue, accessibilityDescription: add),
                 forSegment: Segment.add.rawValue)
        setImage(NSImage(systemSymbolName: SFSymbol.minus.rawValue, accessibilityDescription: remove),
                 forSegment: Segment.remove.rawValue)
        setToolTip(add, forSegment: Segment.add.rawValue)
        setToolTip(remove, forSegment: Segment.remove.rawValue)
        target = self
        action = #selector(segmentClicked(_:))
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    func setEnabled(_ enabled: Bool, for segment: Segment) {
        setEnabled(enabled, forSegment: segment.rawValue)
    }

    func isEnabled(_ segment: Segment) -> Bool {
        isEnabled(forSegment: segment.rawValue)
    }

    @objc private func segmentClicked(_ sender: NSSegmentedControl) {
        guard let segment = Segment(rawValue: sender.selectedSegment) else {
            return
        }
        perform(segment)
    }

    /// Does what clicking the segment does.
    func perform(_ segment: Segment) {
        switch segment {
        case .add:
            DLog("Add")
            onAdd?()
        case .remove:
            DLog("Remove")
            onRemove?()
        }
    }

    // MARK: - Standing in for a classic editor's buttons

    /// Replaces each pair of square + and − buttons under `root` with a segmented control that
    /// clicks them, and is enabled when they are. What was to their right in the same row moves
    /// over to make room. Other square buttons become ordinary push buttons as wide as their
    /// titles or images, and square segmented controls lose the square style. Returns the
    /// stand-ins.
    @discardableResult
    static func replaceSquareButtons(in root: NSView) -> [SettingsListButtons] {
        var result = [SettingsListButtons]()
        for view in root.subviews {
            result += replaceSquareButtons(in: view)
        }
        if let stand = replacePair(in: root) {
            result.append(stand)
        }
        restyleSquareButtons(in: root)
        for case let segmented as NSSegmentedControl in root.subviews where segmented.segmentStyle == .smallSquare {
            segmented.segmentStyle = .automatic
        }
        return result
    }

    /// Makes the remaining square buttons in `root` push buttons. Square buttons that touched
    /// (Arrangements' − and Set Default) stay together, a little apart, held to the edge the last
    /// of them was.
    private static func restyleSquareButtons(in root: NSView) {
        let squares = root.subviews.compactMap { $0 as? NSButton }.filter { !$0.isHidden && isSquare($0) }
            .sorted { $0.frame.minX < $1.frame.minX }
        var chains = [[NSButton]]()
        for button in squares {
            if let index = chains.firstIndex(where: { chain in
                let last = chain[chain.count - 1]
                return abs(last.frame.midY - button.frame.midY) < 3 && abs(button.frame.minX - last.frame.maxX) < 3
            }) {
                chains[index].append(button)
            } else {
                chains.append([button])
            }
        }
        for chain in chains {
            let minX = chain[0].frame.minX
            let maxX = chain[chain.count - 1].frame.maxX
            let heldRight = isHeldToTheRight(chain[chain.count - 1])
            for button in chain {
                restyle(button)
            }
            if heldRight {
                var x = maxX
                for button in chain.reversed() {
                    button.frame.origin.x = x - button.frame.width
                    x = button.frame.minX - 8
                }
            } else {
                var x = minX
                for button in chain {
                    button.frame.origin.x = x
                    x = button.frame.maxX + 8
                }
            }
        }
    }

    private static func replacePair(in root: NSView) -> SettingsListButtons? {
        let buttons = root.subviews.compactMap { $0 as? NSButton }.filter { !$0.isHidden && isSquare($0) }
        guard let add = buttons.first(where: { $0.image?.name() == NSImage.addTemplateName }),
              let remove = buttons.first(where: { $0.image?.name() == NSImage.removeTemplateName }),
              abs(add.frame.midY - remove.frame.midY) < 2,
              abs(remove.frame.minX - add.frame.maxX) < 3 else {
            return nil
        }
        // Not their accessibility labels: AppKit names the template images in lowercase.
        let stand = SettingsListButtons(addName: add.toolTip, removeName: remove.toolTip)
        // Hidden, they'd ignore performClick(_:).
        stand.onAdd = { [weak add] in
            add?.sendActionIfEnabled()
        }
        stand.onRemove = { [weak remove] in
            remove?.sendActionIfEnabled()
        }
        stand.setEnabled(add.isEnabled, for: .add)
        stand.setEnabled(remove.isEnabled, for: .remove)
        stand.observations = [
            add.observe(\.isEnabled) { [weak stand] button, _ in
                stand?.setEnabled(button.isEnabled, for: .add)
            },
            remove.observe(\.isEnabled) { [weak stand] button, _ in
                stand?.setEnabled(button.isEnabled, for: .remove)
            },
        ]
        let pair = add.frame.union(remove.frame)
        stand.sizeToFit()
        stand.frame = NSRect(x: pair.minX,
                             y: (pair.midY - stand.frame.height / 2).rounded(),
                             width: stand.frame.width,
                             height: stand.frame.height)
        stand.autoresizingMask = add.autoresizingMask
        add.isHidden = true
        remove.isHidden = true
        root.addSubview(stand, positioned: .above, relativeTo: add)
        DLog("Replaced square buttons at \(pair) in \(root) with \(stand)")

        // What followed the pair in its row follows the stand-in, as far apart as before, or
        // a little apart if they touched. A view held to the right edge stays put unless it
        // would overlap.
        let followers = root.subviews.filter { view in
            view !== add && view !== remove && view !== stand && !view.isHidden &&
                view.frame.minX >= pair.maxX - 3 && view.frame.maxY > pair.minY && view.frame.minY < pair.maxY
        }.sorted { $0.frame.minX < $1.frame.minX }
        var previousMaxX = pair.maxX
        var cursor = stand.frame.maxX
        for view in followers {
            let gap = view.frame.minX - previousMaxX
            previousMaxX = view.frame.maxX
            if let button = view as? NSButton, isSquare(button) {
                restyle(button)
            }
            if isHeldToTheRight(view) {
                // Moved only as far as it takes to clear what's before it.
                let least = cursor + (gap < 3 ? 8 : min(gap, 8))
                if least > view.frame.minX {
                    view.frame.origin.x = least
                }
                cursor = view.frame.maxX
                continue
            }
            view.frame.origin.x = cursor + (gap < 3 ? 8 : gap)
            cursor = view.frame.maxX
        }
        return stand
    }

    /// A square button as an ordinary push button as wide as its title or image, centered where
    /// it was and held to the same edge.
    private static func restyle(_ button: NSButton) {
        let old = button.frame
        // A hyphen standing for minus, as some XIBs have, is the minus sign.
        if button.title == "-" {
            button.title = "−"
        }
        button.bezelStyle = .push
        button.sizeToFit()
        let size = button.frame.size
        button.autoresizingMask.remove(.width)
        button.frame = NSRect(x: isHeldToTheRight(button) ? old.maxX - size.width : old.minX,
                              y: (old.midY - size.height / 2).rounded(),
                              width: size.width,
                              height: size.height)
    }

    private static func isHeldToTheRight(_ view: NSView) -> Bool {
        view.autoresizingMask.contains(.minXMargin) && !view.autoresizingMask.contains(.maxXMargin)
    }

    private static func isSquare(_ button: NSButton) -> Bool {
        [.smallSquare, .shadowlessSquare].contains(button.bezelStyle) && button.isBordered
    }
}

private extension NSButton {
    func sendActionIfEnabled() {
        guard isEnabled else {
            return
        }
        sendAction(action, to: target)
    }
}
