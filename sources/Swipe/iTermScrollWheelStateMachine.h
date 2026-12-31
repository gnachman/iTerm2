//
//  iTermScrollWheelStateMachine.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/26/20.
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// The states of iTermScrollWheelStateMachine, which is written in Swift. The
// enumeration is declared here because Objective-C code switches on it.
typedef NS_ENUM(NSUInteger, iTermScrollWheelStateMachineState) {
    iTermScrollWheelStateMachineStateGround,
    iTermScrollWheelStateMachineStateStartDrag,
    iTermScrollWheelStateMachineStateDrag,
    iTermScrollWheelStateMachineStateTouchAndHold,
};

// A short description of a scroll wheel event for the debug log. It is defined
// in iTermScrollWheelStateMachine.swift, and Swift code calls that definition
// directly, so Swift sees this declaration only under a hidden name.
extern NSString *iTermShortEventPhasesString(NSEvent *event) NS_REFINED_FOR_SWIFT;

NS_ASSUME_NONNULL_END
