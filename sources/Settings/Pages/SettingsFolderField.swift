//
//  SettingsFolderField.swift
//  iTerm2SharedARC
//
//  A folder setting in the new Settings window: its path, whether it's usable, and a button to
//  choose it.
//

import AppKit

/// A text field holding a folder's path, a check mark or warning saying whether it's usable, and
/// a Browse button. What's typed is stored as it's typed.
final class SettingsFolderField: NSView, SettingsFormCustomView, NSTextFieldDelegate {
    /// Says what the field shows and how to judge it.
    struct Configuration {
        var setting: SettingReference
        /// Shown in the field while it's empty.
        var placeholder: String? = nil
        /// VoiceOver's name for the field.
        var accessibilityName: String
        /// Whether the folder stored is usable. The setting is stored before this is asked.
        var isValid: (String) -> Bool
        /// The check mark's and warning's descriptions, for VoiceOver and as tooltips.
        var validDescription: String
        var invalidDescription: String
        /// The path changed, by typing or choosing.
        var didChange: (SettingsNodeContext) -> Void = { _ in }
        /// Typing ended having changed the path, or a folder was chosen.
        var didFinishChanging: (SettingsNodeContext) -> Void = { _ in }
    }

    private let configuration: Configuration
    private let field = NSTextField()
    private let status = NSImageView()
    private let browse = NSButton()
    private weak var context: SettingsNodeContext?
    private var edited = false

    init(_ configuration: Configuration) {
        self.configuration = configuration
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        field.translatesAutoresizingMaskIntoConstraints = false
        field.delegate = self
        field.placeholderString = configuration.placeholder
        field.setAccessibilityLabel(configuration.accessibilityName)
        field.setContentHuggingPriority(.init(200), for: .horizontal)
        status.translatesAutoresizingMaskIntoConstraints = false
        browse.translatesAutoresizingMaskIntoConstraints = false
        browse.bezelStyle = .rounded
        browse.title = String(localized: "Settings.FolderField.Browse",
                              defaultValue: "Browse",
                              comment: "Button that picks a folder")
        browse.target = self
        browse.action = #selector(browse(_:))
        browse.setContentHuggingPriority(.required, for: .horizontal)
        let stack = NSStackView(views: [field, status, browse])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            status.widthAnchor.constraint(equalToConstant: 16),
            status.heightAnchor.constraint(equalToConstant: 16),
            field.widthAnchor.constraint(greaterThanOrEqualToConstant: 200),
        ])
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// Test hooks.
    var path: String { field.stringValue }
    var isValidShown: Bool? {
        status.isHidden ? nil : status.image?.accessibilityDescription == configuration.validDescription
    }

    /// The stored value as of the last refresh.
    private var shownStored: String?

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        self.context = context
        field.isEnabled = enabled
        browse.isEnabled = enabled
        let stored = context.value(of: configuration.setting) as? String ?? ""
        // While it's being edited, only a change made elsewhere (such as turning off what it's
        // for, which removes it) replaces what's typed.
        if field.currentEditor() == nil || (stored != shownStored && stored != field.stringValue) {
            field.stringValue = stored
        }
        shownStored = stored
        updateStatus(enabled: enabled)
    }

    private func updateStatus(enabled: Bool) {
        status.isHidden = !enabled
        guard enabled else {
            return
        }
        let valid = configuration.isValid(field.stringValue)
        status.image = valid
            ? NSImage(systemSymbolName: SFSymbol.checkmarkCircleFill.rawValue,
                      accessibilityDescription: configuration.validDescription)
            : NSImage(systemSymbolName: SFSymbol.exclamationmarkTriangleFill.rawValue,
                      accessibilityDescription: configuration.invalidDescription)
        status.contentTintColor = valid ? .systemGreen : .systemYellow
        status.toolTip = status.image?.accessibilityDescription
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let context else {
            return
        }
        context.set(field.stringValue, for: configuration.setting)
        edited = true
        configuration.didChange(context)
        updateStatus(enabled: field.isEnabled)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard edited, let context else {
            return
        }
        edited = false
        configuration.didFinishChanging(context)
    }

    @objc private func browse(_ sender: Any?) {
        guard let context else {
            return
        }
        Self.chooseFolder(configuration, context: context)
    }

    /// Asks for a folder and, if one's chosen, stores it. `completion` says whether one was.
    static func chooseFolder(_ configuration: Configuration, context: SettingsNodeContext,
                             completion: @escaping (Bool) -> Void = { _ in }) {
        guard let window = context.window else {
            completion(false)
            return
        }
        // Finish any typing in the field first, or it would keep showing (and then store) that.
        window.makeFirstResponder(nil)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { [weak context] response in
            guard response == .OK, let context, let path = panel.url?.path else {
                completion(false)
                return
            }
            DLog("Choose folder \(path) for \(configuration.setting)")
            context.set(path, for: configuration.setting)
            configuration.didChange(context)
            configuration.didFinishChanging(context)
            completion(true)
        }
    }
}
