//
//  SnoozeDurationPrompt.swift
//  iTerm2SharedARC
//
//  Asks how long to snooze for, for the Snooze submenu's Custom item.
//

import AppKit

class SnoozeDurationPrompt: NSObject {
    static let maximumHours = 168
    static let maximumMinutes = 59

    // The last duration entered, offered next time. A remembered choice, not
    // a setting.
    private static let lastDurationKey = "NoSyncCustomSnoozeDurationMinutes"  // Localization unneeded
    private static let defaultDurationMinutes = 90

    /// The snooze length for these field values, or nil when it is zero or out
    /// of range.
    static func interval(hours: Int, minutes: Int) -> TimeInterval? {
        guard (0...maximumHours).contains(hours),
              (0...maximumMinutes).contains(minutes),
              hours > 0 || minutes > 0 else {
            return nil
        }
        return TimeInterval(hours * 60 * 60 + minutes * 60)
    }

    /// Splits a remembered duration into field values.
    static func fieldValues(totalMinutes: Int) -> (hours: Int, minutes: Int) {
        let clamped = max(1, min(totalMinutes, maximumHours * 60 + maximumMinutes))
        return (clamped / 60, clamped % 60)
    }

    /// Shows the prompt modally. Returns nil if the user cancelled or entered
    /// no time.
    static func show(sessionGuid: String?) -> TimeInterval? {
        let userDefaults = iTermUserDefaults.userDefaults()
        let remembered = userDefaults.object(forKey: lastDurationKey) as? Int ?? defaultDurationMinutes
        let initial = fieldValues(totalMinutes: remembered)

        let hoursLabel = String(localized: "SnoozeDurationPrompt.Hours",
                                defaultValue: "Hours:",
                                comment: "Label for the number-of-hours field in the prompt that asks how long to snooze a session.")
        let minutesLabel = String(localized: "SnoozeDurationPrompt.Minutes",
                                  defaultValue: "Minutes:",
                                  comment: "Label for the number-of-minutes field in the prompt that asks how long to snooze a session.")
        let hoursField = makeField(value: initial.hours, maximum: maximumHours)
        let minutesField = makeField(value: initial.minutes, maximum: maximumMinutes)

        let warning = iTermWarning()
        warning.heading = String(localized: "SnoozeDurationPrompt.Heading",
                                 defaultValue: "Snooze For How Long?",
                                 comment: "Heading of the prompt that asks how long to snooze a session.")
        warning.title = String(localized: "SnoozeDurationPrompt.Body",
                               defaultValue: "The snooze also ends if the status changes first.",
                               comment: "Explanation in the prompt that asks how long to snooze a session. A snoozed session wakes when its time is up or when its status changes, whichever comes first.")
        warning.actionLabels = [iTermLocalizedOK(), iTermLocalizedCancel()]
        warning.cancelLabel = iTermLocalizedCancel()
        warning.warningType = .kiTermWarningTypePersistent
        warning.accessory = accessory(rows: [(hoursLabel, hoursField), (minutesLabel, minutesField)])
        warning.remoteInputs = [
            remoteInput(identifier: "hours",  // Localization unneeded
                        label: hoursLabel,
                        field: hoursField,
                        maximum: maximumHours),
            remoteInput(identifier: "minutes",  // Localization unneeded
                        label: minutesLabel,
                        field: minutesField,
                        maximum: maximumMinutes),
        ]
        warning.sessionGuid = sessionGuid
        warning.initialFirstResponder = hoursField
        guard warning.runModal() == .kiTermWarningSelection0 else {
            return nil
        }
        hoursField.validateEditing()
        minutesField.validateEditing()
        guard let interval = interval(hours: Int(hoursField.stringValue) ?? -1,
                                      minutes: Int(minutesField.stringValue) ?? -1) else {
            DLog("Invalid custom snooze duration \(hoursField.stringValue)h \(minutesField.stringValue)m")
            NSSound.beep()
            return nil
        }
        userDefaults.set(Int(interval / 60), forKey: lastDurationKey)
        return interval
    }

    private static func makeField(value: Int, maximum: Int) -> NSTextField {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 60, height: 22))
        let formatter = NumberFormatter()
        formatter.numberStyle = .none
        formatter.allowsFloats = false
        formatter.minimum = 0
        formatter.maximum = NSNumber(value: maximum)
        field.formatter = formatter
        field.stringValue = String(value)
        field.alignment = .right
        return field
    }

    private static func remoteInput(identifier: String,
                                    label: String,
                                    field: NSTextField,
                                    maximum: Int) -> iTermWarningRemoteInput {
        return .integerInput(withIdentifier: identifier,
                             label: label,
                             minimum: 0,
                             maximum: maximum,
                             getter: { Int(field.stringValue) ?? 0 },
                             setter: { field.stringValue = String($0) })
    }

    /// Label and field rows. iTermWarning sizes its accessory from the view's
    /// frame, and a grid laid out by constraints has none until it is in a
    /// window, so it goes in a container with a real frame.
    private static func accessory(rows: [(String, NSTextField)]) -> NSView {
        let grid = NSGridView(views: rows.map { label, field in
            field.translatesAutoresizingMaskIntoConstraints = false
            field.widthAnchor.constraint(equalToConstant: 60).isActive = true
            return [NSTextField(labelWithString: label), field]
        })
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.layoutSubtreeIfNeeded()
        let container = NSView(frame: NSRect(origin: .zero, size: grid.fittingSize))
        container.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            grid.topAnchor.constraint(equalTo: container.topAnchor),
            grid.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }
}
