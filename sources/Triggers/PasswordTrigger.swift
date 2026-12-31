//
//  PasswordTrigger.swift
//  iTerm
//
//  Created by George Nachman on 5/15/14.
//

/// A trigger that opens the password manager to an account when it fires. Its parameter, chosen
/// from a popup of the account names the password manager last loaded, is the account's name and
/// may hold backreferences to the match.
@objc(PasswordTrigger)
class PasswordTrigger: Trigger {
    /// The popup's only item, besides the parameter's own account, while no account names are
    /// known. It stands for no account, so the parameter reads as an empty string when it holds
    /// this text.
    private static let placeholder = "Open Password Manager to Unlock"

    /// The account names the popup offers, in the order the password manager gave them, or the
    /// placeholder (after the parameter's account, if any) when it gave none.
    @objc private var accountNames: [String] = []

    override init() {
        super.init()
        reloadData()
        // The header does not say whether the name can be nil, so Swift imports it as an
        // implicitly unwrapped string. It is a constant and never nil.
        let name: String? = iTermPasswordManagerDidLoadAccounts
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(passwordManagerDidLoadAccounts(_:)),
                                               name: name.map { NSNotification.Name($0) },
                                               object: nil)
    }

    override class var title: String {
        return String(localized: "Trigger.Password.Title", defaultValue: "Open Password Manager…", comment: "Trigger action name: open the password manager")
    }

    override var description: String {
        if let accountName = param as? String, !accountName.isEmpty {
            return String(localized: "Trigger.Password.DescriptionWithAccount", defaultValue: "Open Password Manager to “\(accountName)”", comment: "Description of an Open Password Manager trigger. The placeholder is the account name to select.")
        }
        return String(localized: "Trigger.Password.Description", defaultValue: "Open Password Manager", comment: "Description of an Open Password Manager trigger with no account selected")
    }

    // Called when the password manager posts iTermPasswordManagerDidLoadAccounts after it loads
    // its accounts. The popup's options then change, so the delegate, the trigger editor, is told
    // to rebuild the popup.
    @objc(passwordManagerDidLoadAccounts:)
    private func passwordManagerDidLoadAccounts(_ notification: Notification) {
        reloadData()
        delegate?.triggerDidChangeParameterOptions(self)
    }

    // The placeholder item stands for no account, so it reads as an empty parameter. Any other
    // value reads as stored.
    override var param: Any? {
        get {
            let value = super.param
            if let string = value as? String, string == Self.placeholder {
                return ""
            }
            return value
        }
        set {
            super.param = newValue
        }
    }

    override func reloadData() {
        accountNames = iTermPasswordManagerWindowController.cachedCombinedAccountNames() ?? []
        addUnlockToAccountNamesIfNeeded()
    }

    // When the password manager has given no account names other than the placeholder, the popup
    // offers the parameter's account, if there is one, and the placeholder.
    @objc private func addUnlockToAccountNamesIfNeeded() {
        guard accountNames.allSatisfy({ $0 == Self.placeholder }) else {
            return
        }
        if let accountName = param as? String, !accountName.isEmpty {
            accountNames = [accountName, Self.placeholder]
        } else {
            accountNames = [Self.placeholder]
        }
    }

    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return ""
    }

    override func takesParameter() -> Bool {
        return true
    }

    override func paramIsPopupButton() -> Bool {
        return true
    }

    override var allowedMatchTypes: Set<NSNumber> {
        var set: Set<NSNumber> = [NSNumber(value: iTermTriggerMatchType.regex.rawValue)]
        set.formUnion(EventTriggerMatchTypeHelper.allEventTypesSet)
        return set
    }

    // The popup's items, keyed and titled by account name, in an NSMutableDictionary filled in
    // the account names' order. A name the password manager gave more than once is one item,
    // since the account name is the stored parameter. The settings UI lists the items sorted by
    // title, and two names equal ignoring case then keep this dictionary's key order, which for
    // an NSDictionary is the same every time it is filled in the same order. A Swift
    // dictionary's key order depends on a hash seed chosen per process, so this stays an
    // NSDictionary.
    private func popupItems() -> NSMutableDictionary {
        let items = NSMutableDictionary()
        for name in accountNames {
            items[name] = name
        }
        return items
    }

    // The account names in the order the settings UI lists the popup's items, which is the
    // order the popup's indexes count in. The sort is the one Trigger's
    // -objectsSortedByValueInDict: uses, applied to the dictionary itself so that its key order
    // decides between names equal ignoring case. That method is not called here because Swift
    // imports its parameter as a Swift dictionary, and bridging to one loses the key order.
    private func popupAccountNames() -> [String] {
        let selector = #selector(NSString.localizedCaseInsensitiveCompare(_:))
        return popupItems().keysSortedByValue(using: selector).compactMap { $0 as? String }
    }

    // The popup index of an account name, or -1 for an object that is not one. Names are compared
    // by their UTF-16 code units, as -[NSString isEqual:] compares them, so a decomposed accented
    // name does not match a precomposed one, where Swift's == would match them.
    override func index(for object: Any) -> Int {
        return popupAccountNames().firstIndex { ($0 as NSString).isEqual(object) } ?? -1
    }

    // The account name at a popup index, or nil for an index outside the list.
    override func object(at index: Int) -> Any? {
        let names = popupAccountNames()
        guard names.indices.contains(index) else {
            return nil
        }
        return names[index]
    }

    // The items keyed and titled by account name; the popup uses groupedMenuItemsForPopupButton.
    override func menuItemsForPoupupButton() -> [AnyHashable: Any]? {
        addUnlockToAccountNamesIfNeeded()
        var result: [AnyHashable: Any] = [:]
        for name in accountNames {
            result[name] = name
        }
        return result
    }

    // The popup gets the NSDictionary itself, not the bridged result of
    // menuItemsForPoupupButton, so that its key order is the one the popup's indexes count in.
    override func groupedMenuItemsForPopupButton() -> [Any]? {
        addUnlockToAccountNamesIfNeeded()
        return [popupItems()]
    }

    override func performAction(withCapturedStrings strings: [String],
                                capturedRanges: UnsafePointer<NSRange>,
                                in session: iTermTriggerSession,
                                onString stringLine: iTermStringLine,
                                atAbsoluteLineNumber lineNumber: Int64,
                                useInterpolation: Bool,
                                stop: UnsafeMutablePointer<ObjCBool>) -> Bool {
        // Getting the scope may stop the world, if the parameter needs it. Opening the password
        // manager is slow and rare, so that is acceptable.
        let scopeProvider = session.triggerSessionVariableScopeProvider(self)
        let scheduler = scopeProvider.triggerCallbackScheduler()
        paramWithBackreferencesReplaced(withValues: strings,
                                        absLine: lineNumber,
                                        scope: scopeProvider,
                                        useInterpolation: useInterpolation).then { accountName in
            scheduler.scheduleTriggerCallback {
                session.triggerSession(self, openPasswordManagerToAccountName: accountName as String)
            }
        }
        return true
    }

    override func defaultIndex() -> Int32 {
        return 0
    }

    override func defaultPopupParameterObject() -> Any {
        return ""
    }
}
