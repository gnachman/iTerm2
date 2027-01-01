//
//  iTermScriptChooser.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/23/18.
//

import AppKit

// The accessory view of the script chooser's open panel: a checkbox to
// code-sign the exported scripts, a pop-up of the signing identities in the
// keychain, and a checkbox to offer automatic launch when the export is
// installed. The pop-up and the automatic launch checkbox are enabled only
// while the code-sign checkbox is checked.
@objc(iTermSigningAccessoryView)
class iTermSigningAccessoryView: NSView {
    private let signButton = NSButton(frame: NSRect(x: 0, y: 2, width: 18, height: 18))
    private let launchButton = NSButton(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
    private let identityButton = NSPopUpButton(frame: NSRect(x: 22, y: 0, width: 400, height: 22), pullsDown: false)
    private let identities: [SIGIdentity]
    private var autolaunchStorage = false

    // Whether the user checked the automatic launch checkbox. It changes only
    // when the user clicks the checkbox, not when setAutolaunchByDefault(_:)
    // sets the checkbox's state.
    @objc var autolaunch: Bool {
        return autolaunchStorage
    }

    // The identity chosen in the pop-up, or nil when the code-sign checkbox
    // is not checked.
    @objc var selectedSigningIdentity: SIGIdentity? {
        guard signButton.state == .on else {
            return nil
        }
        return identities[identityButton.selectedTag()]
    }

    // Returns nil when there are no signing identities, since then there is
    // nothing to offer.
    init?(signingIdentities unsorted: [SIGIdentity]) {
        // -[NSString compare:] orders accented letters by their base letter,
        // while Swift's < and String.compare(_:) put them after every
        // unaccented letter. A description that is nil sorts as equal to any
        // other.
        identities = unsorted.sorted { lhs, rhs in
            guard let left = lhs.signingCertificate?.longDescription,
                  let right = rhs.signingCertificate?.longDescription else {
                return false
            }
            return (left as NSString).compare(right) == .orderedAscending
        }
        if identities.isEmpty {
            return nil
        }
        super.init(frame: .zero)

        signButton.target = self
        signButton.action = #selector(didToggleSignButton(_:))
        signButton.translatesAutoresizingMaskIntoConstraints = false
        signButton.setButtonType(.switch)
        signButton.title = NSLocalizedString("ScriptChooser.CodeSignLabel",
                                             tableName: nil,
                                             bundle: .main,
                                             value: "Code-sign exported script using identity: ",
                                             comment: "Checkbox label to code-sign the exported script")
        signButton.sizeToFit()
        addSubview(signButton)

        identityButton.translatesAutoresizingMaskIntoConstraints = false
        identityButton.isEnabled = false
        addSubview(identityButton)
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = DateFormatter.dateFormat(fromTemplate: "MM-dd-yyyy",
                                                            options: 0,
                                                            locale: Locale.current)
        let format = NSLocalizedString("ScriptChooser.IdentityExpires",
                                       tableName: nil,
                                       bundle: .main,
                                       value: "%1$@, expires %2$@",
                                       comment: "Signing identity menu item; first %@ is the identity description, second %@ is the expiration date")
        for (index, identity) in identities.enumerated() {
            let certificate = identity.signingCertificate
            // A certificate with no description or no expiration date shows
            // "(null)" in its place, which is what %@ prints for nil in a
            // format string.
            let description = certificate?.longDescription ?? "(null)"
            let formattedDate = certificate?.expirationDate.map { dateFormatter.string(from: $0) } ?? "(null)"
            let menuItem = NSMenuItem(title: String(format: format, description, formattedDate),
                                      action: nil,
                                      keyEquivalent: "")
            menuItem.tag = index
            identityButton.menu?.addItem(menuItem)
        }

        launchButton.target = self
        launchButton.action = #selector(toggleAutoLaunch(_:))
        launchButton.translatesAutoresizingMaskIntoConstraints = false
        launchButton.setButtonType(.switch)
        launchButton.title = NSLocalizedString("ScriptChooser.OfferAutoLaunch",
                                               tableName: nil,
                                               bundle: .main,
                                               value: "Offer to launch automatically during installation",
                                               comment: "Checkbox to offer auto-launch when installing an exported script")
        launchButton.state = .off
        launchButton.isEnabled = false
        launchButton.sizeToFit()
        addSubview(launchButton)

        let views: [String: Any] = ["signButton": signButton,
                                    "identityButton": identityButton,
                                    "launchButton": launchButton]
        addConstraints(NSLayoutConstraint.constraints(withVisualFormat: "H:|-10-[signButton]-10-[identityButton]-10-|",
                                                      metrics: [:],
                                                      views: views))
        addConstraints(NSLayoutConstraint.constraints(withVisualFormat: "H:|-10-[launchButton]-10-|",
                                                      metrics: [:],
                                                      views: views))
        addConstraints(NSLayoutConstraint.constraints(withVisualFormat: "V:|-8-[signButton]-8-[launchButton]-8-|",
                                                      metrics: [:],
                                                      views: views))
        addConstraint(NSLayoutConstraint(item: signButton,
                                         attribute: .centerY,
                                         relatedBy: .equal,
                                         toItem: identityButton,
                                         attribute: .centerY,
                                         multiplier: 1,
                                         constant: 0))
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    @objc(didToggleSignButton:)
    func didToggleSignButton(_ sender: Any?) {
        identityButton.isEnabled = !identities.isEmpty && signButton.state == .on
        launchButton.isEnabled = identityButton.isEnabled
    }

    @objc(toggleAutoLaunch:)
    func toggleAutoLaunch(_ sender: Any?) {
        autolaunchStorage = launchButton.state == .on
    }

    @objc(setAutolaunchByDefault:)
    func setAutolaunchByDefault(_ launch: Bool) {
        launchButton.state = launch ? .on : .off
    }
}

// Shows an open panel in the Scripts folder for choosing scripts to export,
// with a signing accessory view when the keychain has signing identities.
// The panel's completion handler is the only thing that keeps a chooser
// alive: it lives until the panel completes, reports the result, and then
// goes away.
@objc(iTermScriptChooser)
class iTermScriptChooser: NSObject, NSOpenSavePanelDelegate {
    @objc private var validator: ((URL) -> Bool)?
    @objc private var completion: ((URL?, SIGIdentity?) -> Void)?
    @objc private var multiCompletion: (([URL]?, SIGIdentity?, Bool) -> Void)?
    @objc private var panel: NSOpenPanel?
    @objc private var autoLaunchByDefault = false
    private var signingAccessoryView: iTermSigningAccessoryView?

    // Shows the panel, letting the user choose any number of files and
    // folders that `validator` accepts. The completion block gets nil URLs
    // and no identity when the user cancels.
    @objc(chooseMultipleWithValidator:autoLaunchByDefault:completion:)
    static func chooseMultiple(validator: @escaping (URL) -> Bool,
                               autoLaunchByDefault: Bool,
                               completion: @escaping ([URL]?, SIGIdentity?, Bool) -> Void) {
        let chooser = iTermScriptChooser()
        chooser.validator = validator
        chooser.multiCompletion = completion
        chooser.autoLaunchByDefault = autoLaunchByDefault
        chooser.choose()
    }

    @objc private func newSigningAccessoryView() -> iTermSigningAccessoryView? {
        return iTermSigningAccessoryView(signingIdentities: SIGIdentity.allSigningIdentities())
    }

    @objc private func choose() {
        let panel = NSOpenPanel()
        self.panel = panel
        panel.delegate = self
        panel.directoryURL = URL(fileURLWithPath: Self.scriptsPath())
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = multiCompletion != nil
        signingAccessoryView = newSigningAccessoryView()
        signingAccessoryView?.setAutolaunchByDefault(autoLaunchByDefault)
        panel.accessoryView = signingAccessoryView
        // The handler holds the chooser strongly. Nothing else does, so this
        // keeps the chooser alive until the panel completes.
        panel.begin { result in
            self.didChoose(withResult: result)
        }
        panel.isAccessoryViewDisclosed = true
    }

    @objc(didChooseWithResult:)
    private func didChoose(withResult result: NSApplication.ModalResponse) {
        let autolaunch = signingAccessoryView?.autolaunch ?? false
        if let multiCompletion {
            if result != .OK {
                multiCompletion(nil, nil, autolaunch)
            } else {
                multiCompletion(panel?.urls, signingAccessoryView?.selectedSigningIdentity, autolaunch)
            }
        } else {
            guard let completion else {
                it_fatalError("The script chooser completed without a completion block")
            }
            if result != .OK {
                completion(nil, nil)
            } else {
                completion(panel?.url, signingAccessoryView?.selectedSigningIdentity)
            }
        }
        panel = nil
    }

    // The Scripts folder, which is the custom one when the settings name a
    // valid one. A file URL cannot be made without it.
    private static func scriptsPath() -> String {
        guard let path = FileManager.default.scriptsPath() else {
            it_fatalError("There is no Scripts folder path")
        }
        return path
    }

    // MARK: - NSOpenSavePanelDelegate

    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        guard let validator else {
            it_fatalError("The script chooser's panel asked about a URL before the chooser had a validator")
        }
        return validator(url)
    }

    // Keeps the panel inside the Scripts folder: moving to a directory whose
    // path does not begin with the Scripts folder's path goes back to the
    // Scripts folder.
    func panel(_ sender: Any, didChangeToDirectoryURL url: URL?) {
        let scriptsPath = Self.scriptsPath()
        // The prefix test is -[NSString hasPrefix:] on the string NSURL
        // returns. For a string Foundation made it compares UTF-16 code units
        // literally, so a precomposed accented letter does not match its
        // decomposed form, while String.hasPrefix(_:) always treats the two
        // as equal.
        let path = (url as NSURL?)?.path as NSString?
        let ok = path?.hasPrefix(scriptsPath) ?? false
        if !ok {
            (sender as? NSSavePanel)?.directoryURL = URL(fileURLWithPath: scriptsPath)
        }
    }
}
