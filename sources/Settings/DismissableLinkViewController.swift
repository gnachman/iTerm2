//
//  DismissableLinkViewController.swift
//  iTerm2
//
//  Created by George Nachman on 3/27/22.
//

import Foundation
import AppKit

class ButtonWithCustomCursor: NSButton {
    var cursor: NSCursor? {
        didSet {
            window?.invalidateCursorRects(for: self)
        }
    }

    override func resetCursorRects() {
        if let cursor = cursor {
            addCursorRect(self.bounds, cursor: cursor)
        } else {
            super.resetCursorRects()
        }
    }
}

@objc(iTermDismissableLinkViewController)
class DismissableLinkViewController: NSViewController {
    private let userDefaultsKey: String
    private let text: String
    private let url: URL
    private var button: ButtonWithCustomCursor?
    private var close: NSButton?
    private let rightMargin = 8.0
    private let innerMargin = 0.0
    private let clickToHide: Bool

    private static var font: NSFont {
        return NSFont.systemFont(ofSize: NSFont.systemFontSize - 2)
    }

    // The width of `text` drawn as the link's title.
    static func width(of text: String) -> CGFloat {
        return (text as NSString).size(withAttributes: [.font: font]).width
    }

    @objc public func disabled() -> Bool {
        return iTermUserDefaults.userDefaults().bool(forKey: userDefaultsKey)
    }

    @objc
    init(userDefaultsKey: String,
         text: String,
         url: URL,
         clickToHide: Bool) {
        self.userDefaultsKey = userDefaultsKey
        self.text = text
        self.url = url
        self.clickToHide = clickToHide
        super.init(nibName: nil, bundle: nil)
        observeHiding()
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let button = ButtonWithCustomCursor()
        button.cursor = NSCursor.pointingHand
        let hyperlinkBlue = NSColor.init(srgbRed: 0,
                                         green: 102.0 / 255.0,
                                         blue: 204.0 / 255.0,
                                         alpha: 1)
        let title = NSAttributedString(string: text,
                                       attributes: [.font: DismissableLinkViewController.font,
                                                    .foregroundColor: hyperlinkBlue,
                                                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                                                    .underlineColor: hyperlinkBlue])
        button.isBordered = false
        button.attributedTitle = title
        button.target = self
        button.action = #selector(handleClick(_:))
        button.translatesAutoresizingMaskIntoConstraints = false
        button.sizeToFit()
        self.button = button

        view = NSView()
        view.frame = NSRect(x: 0, y: 0, width: button.frame.width + rightMargin + 16, height: 5)
        view.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(button)

        view.addConstraint(NSLayoutConstraint(item: button,
                                              attribute: .top,
                                              relatedBy: .equal,
                                              toItem: view,
                                              attribute: .top,
                                              multiplier: 1,
                                              constant: 0))
        view.addConstraint(NSLayoutConstraint(item: button,
                                              attribute: .bottom,
                                              relatedBy: .equal,
                                              toItem: view,
                                              attribute: .bottom,
                                              multiplier: 1,
                                              constant: 0))
        view.addConstraint(NSLayoutConstraint(item: button,
                                              attribute: .trailing,
                                              relatedBy: .equal,
                                              toItem: view,
                                              attribute: .trailing,
                                              multiplier: 1,
                                              constant: -rightMargin))
        view.addConstraint(NSLayoutConstraint(item: button,
                                              attribute: .leading,
                                              relatedBy: .greaterThanOrEqual,
                                              toItem: view,
                                              attribute: .leading,
                                              multiplier: 1,
                                              constant: 0))
        if disabled() {
            view.isHidden = true
        }
        if !clickToHide {
            addHideButton()
        }
    }

    private func addHideButton() {
        guard close == nil else {
            return
        }
        let imageButton = NSButton()
        close = imageButton
        imageButton.image = NSImage(systemSymbolName: SFSymbol.xmarkCircle.rawValue,
                                    accessibilityDescription: "Permanently hide \(text) button")
        imageButton.bezelStyle = .shadowlessSquare
        imageButton.isBordered = false
        imageButton.imagePosition = .imageOnly
        imageButton.target = self
        imageButton.action = #selector(hide(_:))
        imageButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(imageButton)

        view.addConstraint(NSLayoutConstraint(item: imageButton,
                                              attribute: .centerY,
                                              relatedBy: .equal,
                                              toItem: button!,
                                              attribute: .centerY,
                                              multiplier: 1,
                                              constant: 1))
        view.addConstraint(NSLayoutConstraint(item: imageButton,
                                              attribute: .trailing,
                                              relatedBy: .equal,
                                              toItem: button!,
                                              attribute: .leading,
                                              multiplier: 1,
                                              constant: -innerMargin))
        view.addConstraint(NSLayoutConstraint(item: imageButton,
                                              attribute: .leading,
                                              relatedBy: .equal,
                                              toItem: view,
                                              attribute: .leading,
                                              multiplier: 1,
                                              constant: 0))
    }

    @objc func handleClick(_ sender: Any) {
        NSWorkspace.shared.open(url)
        addHideButton()
    }

    @objc func hide(_ sender: Any) {
        iTermUserDefaults.userDefaults().set(true, forKey: userDefaultsKey)
        view.isHidden = true
        // Others for the same key (such as the donate message in the other Settings window) hide
        // too.
        NotificationCenter.default.post(name: Self.didHideNotification, object: userDefaultsKey)
    }

    private static let didHideNotification = Notification.Name("iTermDismissableLinkDidHide")
    private var hideObserver: NSObjectProtocol?

    private func observeHiding() {
        hideObserver = NotificationCenter.default.addObserver(forName: Self.didHideNotification,
                                                              object: nil,
                                                              queue: .main) { [weak self] notification in
            guard let self, notification.object as? String == self.userDefaultsKey, self.isViewLoaded else {
                return
            }
            self.view.isHidden = true
        }
    }

    deinit {
        if let hideObserver {
            NotificationCenter.default.removeObserver(hideObserver)
        }
    }
}
