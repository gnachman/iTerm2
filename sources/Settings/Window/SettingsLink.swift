//
//  SettingsLink.swift
//  iTerm2SharedARC
//
//  A web-style link in a Settings page (underlined, in the link color, with a pointing hand) that
//  does something in the window, such as showing a related setting on another page.
//

import AppKit

final class SettingsLink: NSButton, SettingsFormCustomView {
    private let perform: () -> Void

    init(title: String, perform: @escaping () -> Void) {
        self.perform = perform
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        bezelStyle = .inline
        setButtonType(.momentaryPushIn)
        (cell as? NSButtonCell)?.highlightsBy = []
        self.linkTitle = title
        updateTitle()
        setContentHuggingPriority(.required, for: .horizontal)
        setAccessibilityRole(.link)
        setAccessibilityLabel(title)
        target = self
        action = #selector(clicked(_:))
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    private var linkTitle = ""

    /// In the link color, or dimmed while disabled.
    private func updateTitle() {
        attributedTitle = NSAttributedString(string: linkTitle, attributes: [
            .foregroundColor: isEnabled ? NSColor.linkColor : NSColor.disabledControlTextColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
        ])
    }

    override var isEnabled: Bool {
        didSet {
            updateTitle()
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    @objc private func clicked(_ sender: Any?) {
        DLog("Follow link \(linkTitle)")
        perform()
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        isEnabled = enabled
    }
}
