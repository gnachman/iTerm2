//
//  iTermMetalLayerBoxDrawableReleaseTests.swift
//  ModernTests
//
//  A CAMetalLayer's drawables are IOSurfaces that stay charged to the process
//  after the layer is released, for as long as any GPU work keeps happening.
//  Every closed tab used to leave its drawables behind (about 36 MB for a
//  full-window Retina tab). iTermMetalLayerBox remembers the drawable textures
//  it hands out and marks them purgeable-empty when it goes away.
//

import XCTest
import Metal
import QuartzCore
@testable import iTerm2SharedARC

final class iTermMetalLayerBoxDrawableReleaseTests: XCTestCase {
    private func makeLayer(_ device: MTLDevice) -> CAMetalLayer {
        let layer = CAMetalLayer()
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.drawableSize = CGSize(width: 32, height: 32)
        return layer
    }

    func testDeinitRetiresEveryDrawableTextureItHandedOut() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal is unavailable")
        }
        var retired = [MTLTexture]()
        var retireCalls = 0
        var handedOut = Set<ObjectIdentifier>()
        autoreleasepool {
            var box: iTermMetalLayerBox? = iTermMetalLayerBox(metalLayer: makeLayer(device)) { textures in
                retireCalls += 1
                retired.append(contentsOf: textures)
            }
            autoreleasepool {
                if let drawable = try? box?.nextDrawable() {
                    handedOut.insert(ObjectIdentifier(drawable.texture))
                }
                if let (drawable, _) = box?.nextContextualizedDrawable() {
                    handedOut.insert(ObjectIdentifier(drawable.texture))
                }
            }
            XCTAssertFalse(handedOut.isEmpty)
            XCTAssertEqual(retireCalls, 0)
            box = nil
        }
        XCTAssertEqual(retireCalls, 1)
        XCTAssertEqual(Set(retired.map { ObjectIdentifier($0) }), handedOut)
    }

    func testDeinitWithoutDrawablesRetiresNothing() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal is unavailable")
        }
        var retireCalls = 0
        autoreleasepool {
            var box: iTermMetalLayerBox? = iTermMetalLayerBox(metalLayer: makeLayer(device)) { _ in
                retireCalls += 1
            }
            XCTAssertNotNil(box)
            box = nil
        }
        XCTAssertEqual(retireCalls, 0)
    }

    func testPurgeEmptiesDrawableTextures() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal is unavailable")
        }
        let layer = makeLayer(device)
        let texture = try XCTUnwrap(layer.nextDrawable()?.texture)
        XCTAssertNotEqual(texture.setPurgeableState(.keepCurrent), .empty)
        iTermMetalLayerBox.purgeDrawableTextures([texture])
        XCTAssertEqual(texture.setPurgeableState(.keepCurrent), .empty)
    }
}
