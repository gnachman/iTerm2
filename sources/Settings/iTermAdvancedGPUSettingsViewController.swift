//
//  iTermAdvancedGPUSettingsViewController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/18/18.
//

import AppKit
import Metal

// Holds the three checkboxes of the classic settings' Advanced GPU Settings
// sheet. It is an object in iTermAdvancedGPUSettingsWindowController.xib,
// which names this class by its runtime name and connects the checkboxes to
// its outlets. Settings > General reads the checkboxes through these outlets
// and binds each to a preference.
@objc(iTermAdvancedGPUSettingsViewController)
class iTermAdvancedGPUSettingsViewController: NSViewController {
    @IBOutlet var disableWhenDisconnected: NSButton?
    @IBOutlet var disableInLowPowerMode: NSButton?
    @IBOutlet var preferIntegratedGPU: NSButton?

    // True if this Mac has both an integrated (low power) and a discrete GPU,
    // so preferring the integrated one is a real choice.
    @objc
    class func canPreferIntegratedGPU() -> Bool {
        let flags = MTLCopyAllDevices().map { NSNumber(value: $0.isLowPower) }
        return canPreferIntegratedGPU(withLowPowerFlags: flags)
    }

    // The same answer, given each GPU's isLowPower value. A nil list is
    // treated as an empty one, which has neither kind of GPU.
    @objc(canPreferIntegratedGPUWithLowPowerFlags:)
    class func canPreferIntegratedGPU(withLowPowerFlags lowPowerFlags: [NSNumber]?) -> Bool {
        let flags = lowPowerFlags ?? []
        let foundLowPower = flags.contains { $0.boolValue }
        let foundHighPower = flags.contains { !$0.boolValue }
        return foundLowPower && foundHighPower
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        preferIntegratedGPU?.isEnabled = iTermAdvancedGPUSettingsViewController.canPreferIntegratedGPU()
        disableInLowPowerMode?.isEnabled = true
    }
}

// The File's Owner of iTermAdvancedGPUSettingsWindowController.xib, which
// shows the Advanced GPU Settings sheet. Its OK and Cancel buttons end the
// sheet with the matching response.
@objc(iTermAdvancedGPUSettingsWindowController)
class iTermAdvancedGPUSettingsWindowController: NSWindowController {
    @IBOutlet var viewController: iTermAdvancedGPUSettingsViewController?

    @IBAction func ok(_ sender: Any?) {
        endSheet(returnCode: .OK)
    }

    @IBAction func cancel(_ sender: Any?) {
        endSheet(returnCode: .cancel)
    }

    // Ends the sheet this controller's window is shown as. Nothing happens
    // when there is no window or the window is not a sheet.
    private func endSheet(returnCode: NSApplication.ModalResponse) {
        guard let window else {
            return
        }
        window.sheetParent?.endSheet(window, returnCode: returnCode)
    }
}
