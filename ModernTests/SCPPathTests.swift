//
//  SCPPathTests.swift
//  ModernTests
//
//  Characterization tests for SCPPath, a remote file location made of a
//  path, a host name and a user name, any of which may be nil. File
//  downloads and uploads, semantic history and the context menu make them
//  from what the terminal knows about the remote host. The string forms
//  print a missing part as “(null)”, as Objective-C formatting does.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

final class SCPPathTests: XCTestCase {
    private let unitClassName = "SCPPath"

    private func instanceMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    private func attributes(_ cls: AnyClass, _ name: String) -> [String] {
        guard let property = class_getProperty(cls, name),
              let attributes = property_getAttributes(property) else {
            return []
        }
        return String(cString: attributes).split(separator: ",").map(String.init)
    }

    private func make(path: String?, hostname: String?, username: String?) -> SCPPath {
        let scpPath = SCPPath()
        scpPath.path = path
        scpPath.hostname = hostname
        scpPath.username = username
        return scpPath
    }

    // The object's address as %p prints it.
    private func address(_ object: AnyObject) -> String {
        return "0x" + String(UInt(bitPattern: ObjectIdentifier(object)), radix: 16)
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeName() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertTrue(cls.superclass() === NSObject.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let expected: [(String, String)] = [
            ("path", "@16@0:8"),
            ("setPath:", "v24@0:8@16"),
            ("hostname", "@16@0:8"),
            ("setHostname:", "v24@0:8@16"),
            ("username", "@16@0:8"),
            ("setUsername:", "v24@0:8@16"),
            ("usernameHostnameString", "@16@0:8"),
            ("stringValue", "@16@0:8"),
            ("URL", "@16@0:8"),
            ("description", "@16@0:8"),
        ]
        for (selector, encoding) in expected {
            XCTAssertEqual(instanceMethodEncoding(cls, selector), encoding, selector)
        }
        XCTAssertNil(class_getInstanceMethod(cls, NSSelectorFromString("setUsernameHostnameString:")))
    }

    func testPropertyAttributes() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        for name in ["path", "hostname", "username"] {
            let parts = attributes(cls, name)
            XCTAssertEqual(parts.first, "T@\"NSString\"", name)
            XCTAssertTrue(parts.contains("C"), "\(name) \(parts)")
            XCTAssertFalse(parts.contains("R"), "\(name) \(parts)")
        }
        let derived = attributes(cls, "usernameHostnameString")
        XCTAssertEqual(derived.first, "T@\"NSString\"")
        XCTAssertTrue(derived.contains("R"), "\(derived)")
    }

    // MARK: - Properties

    func testFreshPathHasNilParts() {
        let scpPath = SCPPath()
        XCTAssertNil(scpPath.path)
        XCTAssertNil(scpPath.hostname)
        XCTAssertNil(scpPath.username)
    }

    func testPropertiesKeepWhatWasSet() {
        let scpPath = make(path: "/tmp/a.txt", hostname: "example.com", username: "george")
        XCTAssertEqual(scpPath.path, "/tmp/a.txt")
        XCTAssertEqual(scpPath.hostname, "example.com")
        XCTAssertEqual(scpPath.username, "george")
        scpPath.username = nil
        XCTAssertNil(scpPath.username)
    }

    // A mutable string set from Objective-C and changed afterwards must not
    // change the property.
    func testMutableStringsAreCopied() {
        let scpPath = SCPPath()
        let mutable = NSMutableString(string: "before")
        scpPath.setValue(mutable, forKey: "path")
        scpPath.setValue(mutable, forKey: "hostname")
        scpPath.setValue(mutable, forKey: "username")
        mutable.setString("after")
        XCTAssertEqual(scpPath.path, "before")
        XCTAssertEqual(scpPath.hostname, "before")
        XCTAssertEqual(scpPath.username, "before")
    }

    // MARK: - stringValue

    func testStringValue() {
        let scpPath = make(path: "/home/g/file.txt", hostname: "host.example", username: "g")
        XCTAssertEqual(scpPath.stringValue(), "g@host.example:/home/g/file.txt")
    }

    func testStringValuePrintsMissingPartsAsNull() {
        XCTAssertEqual(make(path: "/p", hostname: "h", username: nil).stringValue(), "(null)@h:/p")
        XCTAssertEqual(make(path: nil, hostname: nil, username: nil).stringValue(), "(null)@(null):(null)")
    }

    func testStringValueKeepsNonASCIIAndSpaces() {
        let scpPath = make(path: "/tmp/naïve file ☃.txt", hostname: "hôte", username: "üser")
        XCTAssertEqual(scpPath.stringValue(), "üser@hôte:/tmp/naïve file ☃.txt")
    }

    // MARK: - URL

    func testURLIsTheStringValueParsedAsAURL() throws {
        let scpPath = make(path: "/tmp/a.txt", hostname: "example.com", username: "george")
        let url = try XCTUnwrap(scpPath.url() as NSURL?)
        XCTAssertEqual(url.absoluteString, "george@example.com:/tmp/a.txt")
        XCTAssertEqual(url, NSURL(string: "george@example.com:/tmp/a.txt"))
    }

    // Whatever NSURL makes of a string with characters a URL may not hold
    // (a space, non-ASCII text), the URL is that.
    func testURLOfAStringWithSpacesAndNonASCIIIsWhatNSURLMakesOfIt() {
        let scpPath = make(path: "/tmp/a b é.txt", hostname: "h", username: "u")
        let expected = NSURL(string: "u@h:/tmp/a b é.txt")
        XCTAssertEqual(scpPath.url() as NSURL?, expected)
    }

    func testURLWithMissingParts() {
        let scpPath = make(path: nil, hostname: "h", username: nil)
        XCTAssertEqual(scpPath.url() as NSURL?, NSURL(string: "(null)@h:(null)"))
    }

    // MARK: - usernameHostnameString

    func testUsernameHostnameString() {
        XCTAssertEqual(make(path: nil, hostname: "example.com", username: "george").usernameHostnameString,
                       "george@example.com")
    }

    func testUsernameHostnameStringWithoutAUsernameIsTheHostname() {
        XCTAssertEqual(make(path: "/x", hostname: "example.com", username: nil).usernameHostnameString,
                       "example.com")
        XCTAssertNil(make(path: "/x", hostname: nil, username: nil).usernameHostnameString)
    }

    // An empty user name is not a missing one.
    func testUsernameHostnameStringWithAnEmptyUsername() {
        XCTAssertEqual(make(path: nil, hostname: "h", username: "").usernameHostnameString, "@h")
    }

    func testUsernameHostnameStringWithoutAHostname() {
        XCTAssertEqual(make(path: nil, hostname: nil, username: "u").usernameHostnameString, "u@(null)")
    }

    // MARK: - description

    func testDescription() {
        let scpPath = make(path: "/p", hostname: "h", username: "u")
        XCTAssertEqual(scpPath.description,
                       "<SCPPath: \(address(scpPath)) hostname=h username=u path=/p>")
    }

    func testDescriptionWithNilPartsAndASubclass() {
        let scpPath = SCPPathSubclass()
        XCTAssertEqual(scpPath.description,
                       "<\(NSStringFromClass(SCPPathSubclass.self)): \(address(scpPath)) hostname=(null) username=(null) path=(null)>")
    }
}

private class SCPPathSubclass: SCPPath {}
