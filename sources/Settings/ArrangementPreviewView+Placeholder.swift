//
//  ArrangementPreviewView+Placeholder.swift
//  iTerm2SharedARC
//
//  With no arrangement chosen, the preview's screens fade and a note says what to do.
//

import AppKit

extension ArrangementPreviewView {
    /// `hasSavedArrangements` says which note to show.
    @objc(it_drawPlaceholderWithSavedArrangements:)
    func drawPlaceholder(hasSavedArrangements: Bool) {
        // Dynamic colors, so it reads in light and dark mode.
        NSColor.windowBackgroundColor.withAlphaComponent(0.65).setFill()
        bounds.fill(using: .sourceOver)
        let text = if hasSavedArrangements {
            String(localized: "Settings.Arrangements.SelectToPreview",
                   defaultValue: "Select an arrangement to preview it",
                   comment: "Shown over the window arrangement preview when no arrangement is selected")
        } else {
            String(localized: "Settings.Arrangements.NoneSaved",
                   defaultValue: "No arrangements are saved. Use Window › Arrangements › Save Window Arrangement to save one.",
                   comment: "Shown over the window arrangement preview when no window arrangement has been saved. “Window › Arrangements › Save Window Arrangement” is a menu path and should match its translation.")
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ]
        let area = bounds.insetBy(dx: 12, dy: 0)
        let height = ceil((text as NSString).boundingRect(with: NSSize(width: area.width, height: .greatestFiniteMagnitude),
                                                          options: [.usesLineFragmentOrigin],
                                                          attributes: attributes).height)
        let rect = NSRect(x: area.minX, y: (bounds.midY - height / 2).rounded(), width: area.width, height: height)
        (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin], attributes: attributes)
    }
}
