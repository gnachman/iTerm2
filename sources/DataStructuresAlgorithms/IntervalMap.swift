//
//  IntervalMap.swift
//  iTerm
//
//  Created by George Nachman on 12/8/11.
//  Copyright (c) 2011 Georgetech. All rights reserved.
//

import Foundation

// The half-open range of ints [min, min + size).
@objc(IntRange)
class IntRange: NSObject {
    private(set) var min: Int32 = 0
    private(set) var size: Int32 = 0

    @objc(rangeWithMin:size:)
    class func range(withMin min: Int32, size: Int32) -> IntRange {
        return IntRange.range(withMin: min, limit: it_add(min, size))
    }

    // A limit below min gives an empty range at min.
    @objc(rangeWithMin:limit:)
    class func range(withMin min: Int32, limit: Int32) -> IntRange {
        let range = IntRange()
        range.min = min
        range.size = Swift.max(0, it_subtract(limit, min))
        return range
    }

    @objc(isEqualToIntRange:)
    func isEqual(toIntRange other: IntRange?) -> Bool {
        guard let other else {
            it_fatalError("isEqualToIntRange: needs a range")
        }
        return min == other.min && size == other.size
    }

    @objc func limit() -> Int32 {
        return it_add(min, size)
    }

    // With no other range, a range that starts at or above zero answers false,
    // as if the other range ended at zero. A range that starts below zero has
    // no answer, so the call stops.
    @objc(intersectsRange:)
    func intersects(_ other: IntRange?) -> Bool {
        guard let other else {
            if min < 0 {
                it_fatalError("intersectsRange: needs a range when min is negative")
            }
            return false
        }
        return min < other.limit() && limit() > other.min
    }

    @objc(intersectionWithRange:)
    func intersection(with other: IntRange?) -> IntRange {
        guard let other else {
            it_fatalError("intersectionWithRange: needs a range")
        }
        return IntRange.range(withMin: Swift.max(min, other.min),
                              limit: Swift.min(limit(), other.limit()))
    }

    @objc(rangesAfterSubtractingRange:)
    func ranges(afterSubtracting other: IntRange?) -> [IntRange] {
        guard let other else {
            it_fatalError("rangesAfterSubtractingRange: needs a range")
        }
        // Possibilities:
        // 1.      2.      3.       4.       5.       6.
        // sssss |  sss  | sss    |    sss |   ssss | ssss
        //  ooo  | ooooo |    ooo | ooo    | oooo   |   oooo
        if other.min > min && other.limit() < limit() {
            // 1. Other is strictly inside self so return two results
            return [IntRange.range(withMin: min, limit: other.limit()),
                    IntRange.range(withMin: other.min, limit: limit())]
        }
        if other.min <= min && other.limit() >= limit() {
            // 2. Self is contained by other
            return []
        }
        if other.limit() <= min || other.min >= limit() {
            // 3, 4. Disjoint
            return [IntRange.range(withMin: min, limit: limit())]
        }
        if other.min <= min {
            // 5. Other starts before self but overlaps
            return [IntRange.range(withMin: other.limit(), limit: limit())]
        }
        // 6. Self starts before other but overlaps
        return [IntRange.range(withMin: min, limit: other.min)]
    }

    override var description: String {
        return "[\(min),\(limit()))"
    }
}

// Reads -intValue from a value of any class that has it, such as NSNumber or
// NSString.
@objc private protocol IntervalMapIntValue {
    @objc(intValue)
    func intervalMapIntValue() -> Int32
}

// Describes an object as a %@ format would, with nil as "(null)".
private func intervalMapDescription(_ object: AnyObject?) -> String {
    guard let object else {
        return "(null)"
    }
    return String(describing: object)
}

// One range of an IntervalMap and the object it maps to.
@objc(IntervalMapElement)
fileprivate class IntervalMapElement: NSObject {
    @objc var range: IntRange?
    @objc var value: AnyObject?

    @objc(elementWithRange:value:)
    class func element(withRange range: IntRange?, value: AnyObject?) -> IntervalMapElement {
        let element = IntervalMapElement()
        element.range = range
        element.value = value
        return element
    }

    // Orders elements by the start of their ranges.
    @objc(compare:)
    func compare(_ other: IntervalMapElement?) -> ComparisonResult {
        guard let mine = range, let theirs = other?.range else {
            it_fatalError("compare: needs two elements with ranges")
        }
        if mine.min < theirs.min {
            return .orderedAscending
        }
        if mine.min > theirs.min {
            return .orderedDescending
        }
        return .orderedSame
    }

    override var description: String {
        return "\(intervalMapDescription(range))=\(intervalMapDescription(value))"
    }
}

// Maps a range of integers to an object. There is special handling for objects that are numbers.
@objc(IntervalMap)
class IntervalMap: NSObject {
    // In the order they were added. Ranges may overlap, as setting a value
    // inside an existing range keeps two overlapping pieces of the old one.
    private var elements = [IntervalMapElement]()

    @objc(elementsInRange:)
    private func elements(in range: IntRange?) -> [IntervalMapElement] {
        return elements.filter { $0.range?.intersects(range) ?? false }
    }

    @objc(insertElement:)
    private func insert(_ element: IntervalMapElement) {
        elements.append(element)
    }

    @objc(setObject:forRange:)
    func setObject(_ object: AnyObject?, forRange range: IntRange?) {
        for element in elements(in: range) {
            // Remove overlapping element
            elements.removeAll { $0 === element }

            // Break into zero or more elements that don't include any part of 'range'
            // and add them back with the original value.
            for fragment in element.range?.ranges(afterSubtracting: range) ?? [] {
                insert(IntervalMapElement.element(withRange: fragment, value: element.value))
            }
        }
        // Insert a new element with just 'range' and its new value.
        insert(IntervalMapElement.element(withRange: range, value: object))
    }

    @objc(ranges:bySubtractingRange:)
    private func ranges(_ original: [IntRange], bySubtracting subtrahend: IntRange?) -> [IntRange] {
        return original.flatMap { $0.ranges(afterSubtracting: subtrahend) }
    }

    @objc(incrementNumbersBy:inRange:)
    func incrementNumbers(by amount: Int32, inRange range: IntRange?) {
        let overlapping = elements(in: range)
        guard let range else {
            it_fatalError("incrementNumbersBy:inRange: needs a range")
        }
        var newRanges = [range]
        for element in overlapping {
            var number: Int32 = 0
            if let value = element.value {
                guard let intValue = value.intervalMapIntValue?() else {
                    it_fatalError("\(type(of: value)) has no intValue")
                }
                number = intValue
            }
            let intersection = element.range?.intersection(with: range)
            setObject(NSNumber(value: it_add(number, amount)), forRange: intersection)
            newRanges = ranges(newRanges, bySubtracting: element.range)
        }
        for newRange in newRanges {
            setObject(NSNumber(value: amount), forRange: newRange)
        }
    }

    // Every element's value, in the order the elements were added. An element
    // with no value is a crash, as an array cannot hold nil.
    @objc func allValues() -> [AnyObject] {
        return elements.map { element in
            guard let value = element.value else {
                it_fatalError("allValues found an element with no value")
            }
            return value
        }
    }

    override var description: String {
        return elements.map { "\($0.description) " }.joined()
    }
}
