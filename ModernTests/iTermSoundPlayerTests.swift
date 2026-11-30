//
//  iTermSoundPlayerTests.swift
//  ModernTests
//
//  Characterization tests for iTermSoundPlayer, which plays the key click
//  that a session makes for the Touch Bar's Escape key when that setting is
//  on. +keyClick returns one shared player for keyclick.m4a from the app's
//  bundle, and -play plays it. No sound is made: while a test runs,
//  -[NSSound play] is replaced by a stand-in that records which sound it
//  was sent to.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// This protocol declares the player's methods so that the tests can send
// them by name through AnyObject. Each method has its own Swift name so
// that no other declaration of the same selector makes the lookup
// ambiguous.
@objc private protocol SoundPlayerSelectors {
    @objc(play) func playSoundForTest()
}

final class iTermSoundPlayerTests: XCTestCase {
    private let unitClassName = "iTermSoundPlayer"

    private func playerClass() throws -> NSObject.Type {
        return try XCTUnwrap(NSClassFromString(unitClassName) as? NSObject.Type)
    }

    private func keyClick() throws -> NSObject {
        let cls: AnyClass = try playerClass()
        let result = (cls as AnyObject).perform(NSSelectorFromString("keyClick"))?.takeUnretainedValue()
        return try XCTUnwrap(result as? NSObject)
    }

    private func classMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getClassMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    private func instanceMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    // Runs the block with -[NSSound play] replaced by a stand-in that plays
    // nothing, answers YES and records each sound it was sent to.
    private func recordingSoundsPlayed(_ block: () throws -> Void) throws -> [NSSound] {
        let method = try XCTUnwrap(class_getInstanceMethod(NSSound.self, NSSelectorFromString("play")))
        var played = [NSSound]()
        let standIn: @convention(block) (NSSound) -> Bool = { sound in
            played.append(sound)
            return true
        }
        let original = method_setImplementation(method, imp_implementationWithBlock(standIn))
        defer { method_setImplementation(method, original) }
        try block()
        return played
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls: AnyClass = try playerClass()
        XCTAssertTrue(class_getSuperclass(cls) === NSObject.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls: AnyClass = try playerClass()
        XCTAssertEqual(classMethodEncoding(cls, "keyClick"), "@16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "play"), "v16@0:8")
    }

    // MARK: - keyClick

    func testKeyClickIsOneSharedPlayer() throws {
        let first = try keyClick()
        let second = try keyClick()
        XCTAssertTrue(first === second)
        XCTAssertEqual(NSStringFromClass(type(of: first)), unitClassName)
    }

    // MARK: - play

    // The shared player plays the key click sound from the app's bundle.
    func testKeyClickPlaysTheKeyClickSound() throws {
        let player = try keyClick()
        let played = try recordingSoundsPlayed {
            (player as AnyObject).playSoundForTest?()
        }
        XCTAssertEqual(played.count, 1)
        let sound = try XCTUnwrap(played.first)
        XCTAssertGreaterThan(sound.duration, 0)
        XCTAssertNotNil(Bundle(for: try playerClass()).path(forResource: "keyclick", ofType: "m4a"))
    }

    // Each play plays the same sound object.
    func testPlayingTwicePlaysTheSameSound() throws {
        let player = try keyClick()
        let played = try recordingSoundsPlayed {
            (player as AnyObject).playSoundForTest?()
            (player as AnyObject).playSoundForTest?()
        }
        XCTAssertEqual(played.count, 2)
        XCTAssertTrue(played.first === played.last)
    }

    // A player made with -init has no sound, so playing it does nothing.
    func testPlayerMadeWithInitPlaysNothing() throws {
        let player = try playerClass().init()
        XCTAssertEqual(NSStringFromClass(type(of: player)), unitClassName)
        let played = try recordingSoundsPlayed {
            (player as AnyObject).playSoundForTest?()
        }
        XCTAssertEqual(played.count, 0)
    }
}
