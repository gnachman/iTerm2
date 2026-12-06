//
//  iTermCapturedOutputMark.swift
//  iTerm2
//
//  Created by George Nachman on 10/18/15.
//

import Foundation

@objc(iTermCapturedOutputMarkReading)
protocol iTermCapturedOutputMarkReading: NSObjectProtocol, iTermMarkProtocol {
}

// An invisible mark on the line whose output a Capture Output trigger
// captured. It behaves exactly like iTermMark; its class is what matters.
// Saved state records the class by name and restoring looks it up by that
// name, and the screen finds these marks among the others by their class.
@objc(iTermCapturedOutputMark)
class iTermCapturedOutputMark: iTermMark, iTermCapturedOutputMarkReading {
}
