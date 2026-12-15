//
//  StatusBarComponentClass.swift
//  iTerm2SharedARC
//
//  Looks up a status bar component's class by a name that could have come from anywhere, such as a
//  control sequence.
//

import Foundation

@objc(iTermStatusBarComponentClass)
class StatusBarComponentClass: NSObject {
    // Returns nil unless the class is a status bar component. Some classes, such as Object, do not
    // implement even basic methods like +conformsToProtocol:, and sending them one crashes. The
    // runtime functions used here do not send messages.
    @objc(classNamed:)
    static func named(_ name: Any?) -> AnyClass? {
        guard let name = name as? String else {
            return nil
        }
        let componentClass: AnyClass? = NSClassFromString(name)
        var current: AnyClass? = componentClass
        while let candidate = current {
            if class_conformsToProtocol(candidate, iTermStatusBarComponent.self) {
                return componentClass
            }
            current = class_getSuperclass(candidate)
        }
        return nil
    }
}
