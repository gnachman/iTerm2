//
//  iTermResult.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/14/20.
//

import Foundation

// SWIFT-MIGRATION-GENERIC: iTermResult<T>
// Objective-C code still uses this class, and Swift cannot give Objective-C a generic class, so the
// object is typed AnyObject. Once no Objective-C uses it, this wrapper is deleted and its users
// hold Swift's Result<T, NSError> instead. These are the members of the class's Objective-C
// declaration that took the type parameter T:
//   @interface iTermResult<T> : NSObject
//   + (instancetype)withObject:(T)object;
//   - (void)handleObject:(void (^)(T object))object
//                  error:(void (^)(NSError *error))error;
//
// An immutable holder of either an object or an error, passed to callbacks that
// report the outcome of an operation on the multi-server connection. A result is
// made with +withObject: or +withError: and read with -handleObject:error:, which
// calls exactly one of its two blocks. The outcome is held in a Swift Result.
// Swift code that needs such an outcome uses Result directly, with its real
// type arguments; this class only gives Objective-C a name and selectors for it.
//
// The object is stored as AnyObject so that it crosses from Objective-C without
// being bridged to a Swift value: the object block receives the very object that
// was given to +withObject:, not a copy. The failure is typed NSError because
// Objective-C passes in and receives NSError objects, so no cast is needed in
// either direction.
@objc(iTermResult)
final class iTermResult: NSObject {
    private let impl: Result<AnyObject, NSError>

    private init(_ impl: Result<AnyObject, NSError>) {
        self.impl = impl
        super.init()
    }

    // Returns a new result holding the object. Objective-C callers can pass nil,
    // which is a programming error.
    @objc(withObject:)
    static func withObject(_ object: AnyObject?) -> iTermResult {
        guard let object else {
            it_fatalError("+[iTermResult withObject:] was given nil")
        }
        return iTermResult(.success(object))
    }

    // Returns a new result holding the error. Objective-C callers can pass nil,
    // which is a programming error.
    @objc(withError:)
    static func withError(_ error: NSError?) -> iTermResult {
        guard let error else {
            it_fatalError("+[iTermResult withError:] was given nil")
        }
        return iTermResult(.failure(error))
    }

    // Calls objectHandler with the object if this result holds one, and otherwise
    // errorHandler with the error, before returning. The handler for the case this
    // result does not hold may be nil and is never called. The result is not
    // consumed, so handling it again calls the same handler again.
    @objc(handleObject:error:)
    func handleObject(_ objectHandler: ((AnyObject) -> Void)?,
                      error errorHandler: ((NSError) -> Void)?) {
        switch impl {
        case .success(let object):
            guard let objectHandler else {
                it_fatalError("An iTermResult holding an object was handled with a nil object block")
            }
            objectHandler(object)
        case .failure(let error):
            guard let errorHandler else {
                it_fatalError("An iTermResult holding an error was handled with a nil error block")
            }
            errorHandler(error)
        }
    }

    // For example "<iTermResult: 0x600000c04f40 object=5>" or
    // "<iTermResult: 0x600000c04f40 error=Error Domain=...>". The address is
    // formatted by %p, as Objective-C's own descriptions format it.
    override var description: String {
        let label: String
        let value: String
        switch impl {
        case .success(let object):
            label = "object"
            value = String(describing: object)
        case .failure(let error):
            label = "error"
            value = String(describing: error)
        }
        return String(format: "<%@: %p %@=%@>",
                      NSStringFromClass(type(of: self)),
                      self,
                      label,
                      value)
    }
}
