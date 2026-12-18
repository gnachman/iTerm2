import Foundation

func arithmetic64(i: Int, j: Int, l: Int64, u: UInt, v: UInt, w: UInt64, a: Int32, b: UInt32, h: Int16) {
    _ = i + j
    _ = i - 1
    _ = l + l
    _ = l - 1
    _ = u + v
    _ = w + 1
    var k = i
    k += 1
    k -= j
    var m = u
    m += 1
    _ = u - v
    _ = w - 1
    m -= 1
    _ = i * j
    _ = i << 2
    _ = -i
    k *= 2
    _ = a + a
    _ = a - a
    _ = b + b
    _ = h + h
    _ = u - v // bounded-by-guard: the fixture's caller passes v <= u
    var p = l
    p -= 1
    var r = w
    r += 1
    _ = p
    _ = r
}
