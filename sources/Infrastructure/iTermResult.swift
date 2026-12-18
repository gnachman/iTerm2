//
//  iTermResult.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/14/20.
//

import Foundation

// SWIFT-MIGRATION-GENERIC: iTermResult<T>
// Objective-C code still uses this class, and Swift cannot give Objective-C a generic class, so the
// object is typed AnyObject. Once no Objective-C uses the class, it becomes generic again, with
// these members of its Objective-C declaration taking the type parameter T:
//   @interface iTermResult<T> : NSObject
//   + (instancetype)withObject:(T)object;
//   - (void)handleObject:(void (^)(T object))object
//                  error:(void (^)(NSError *error))error;
//
// An immutable holder of either an object or an error, passed to callbacks that
// report the outcome of an operation on the multi-server connection. A result is
// made with +withObject: or +withError: and read with -handleObject:error:, which
// calls exactly one of its two blocks.
//
// The object is stored as AnyObject so that it crosses from Objective-C without
// being bridged to a Swift value: the object block receives the very object that
// was given to +withObject:, not a copy.
@objc(iTermResult)
final class iTermResult: NSObject {
    // Exactly one of these is non-nil, because the two constructors are the only
    // way to make a result and each refuses nil.
    private let object: AnyObject?
    private let error: NSError?

    private init(object: AnyObject?, error: NSError?) {
        self.object = object
        self.error = error
        super.init()
    }

    // Returns a new result holding the object. Objective-C callers can pass nil,
    // which is a programming error.
    @objc(withObject:)
    static func withObject(_ object: AnyObject?) -> iTermResult {
        guard let object else {
            it_fatalError("+[iTermResult withObject:] was given nil")
        }
        return iTermResult(object: object, error: nil)
    }

    // Returns a new result holding the error. Objective-C callers can pass nil,
    // which is a programming error.
    @objc(withError:)
    static func withError(_ error: NSError?) -> iTermResult {
        guard let error else {
            it_fatalError("+[iTermResult withError:] was given nil")
        }
        return iTermResult(object: nil, error: error)
    }

    // Calls objectHandler with the object if this result holds one, and otherwise
    // errorHandler with the error, before returning. The handler for the case this
    // result does not hold may be nil and is never called. The result is not
    // consumed, so handling it again calls the same handler again.
    @objc(handleObject:error:)
    func handleObject(_ objectHandler: ((AnyObject) -> Void)?,
                      error errorHandler: ((NSError) -> Void)?) {
        if let object {
            guard let objectHandler else {
                it_fatalError("An iTermResult holding an object was handled with a nil object block")
            }
            objectHandler(object)
            return
        }
        guard let error else {
            it_fatalError("An iTermResult holds neither an object nor an error")
        }
        guard let errorHandler else {
            it_fatalError("An iTermResult holding an error was handled with a nil error block")
        }
        errorHandler(error)
    }

    // For example "<iTermResult: 0x600000c04f40 object=5>" or
    // "<iTermResult: 0x600000c04f40 error=Error Domain=...>". The address is
    // formatted by %p, as Objective-C's own descriptions format it.
    override var description: String {
        let label: String
        let value: String
        if let object {
            label = "object"
            value = String(describing: object)
        } else {
            label = "error"
            // A result always holds an error when it holds no object; "(null)" is
            // what %@ would print for a nil error.
            value = error.map { String(describing: $0) } ?? "(null)"
        }
        return String(format: "<%@: %p %@=%@>",
                      NSStringFromClass(type(of: self)),
                      self,
                      label,
                      value)
    }
}
