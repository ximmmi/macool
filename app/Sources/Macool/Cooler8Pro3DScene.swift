import AppKit
import CoreGraphics
import CoreText
import Foundation
import MacoolCore
import SceneKit
import SwiftUI

// MARK: - Precision Mesh Builder

private struct MeshBuilder {
    var vertices: [SCNVector3] = []
    var normals: [SCNVector3] = []
    var uvs: [CGPoint] = []
    var indices: [Int32] = []

    mutating func addVertex(_ p: SCNVector3, normal n: SCNVector3, uv: CGPoint = .zero) -> Int32 {
        let idx = Int32(vertices.count)
        vertices.append(p)
        normals.append(n)
        uvs.append(uv)
        return idx
    }

    mutating func addTri(_ a: Int32, _ b: Int32, _ c: Int32) {
        indices.append(a)
        indices.append(b)
        indices.append(c)
    }

    mutating func addQuad(_ a: Int32, _ b: Int32, _ c: Int32, _ d: Int32) {
        indices.append(a)
        indices.append(b)
        indices.append(c)
        indices.append(a)
        indices.append(c)
        indices.append(d)
    }

    mutating func addFlatQuad(
        _ p0: SCNVector3,
        _ p1: SCNVector3,
        _ p2: SCNVector3,
        _ p3: SCNVector3,
        uv0: CGPoint = .zero,
        uv1: CGPoint = CGPoint(x: 1, y: 0),
        uv2: CGPoint = CGPoint(x: 1, y: 1),
        uv3: CGPoint = CGPoint(x: 0, y: 1)
    ) {
        let u = SCNVector3(p1.x - p0.x, p1.y - p0.y, p1.z - p0.z)
        let v = SCNVector3(p3.x - p0.x, p3.y - p0.y, p3.z - p0.z)
        let n = normalize(cross(u, v))
        let i0 = addVertex(p0, normal: n, uv: uv0)
        let i1 = addVertex(p1, normal: n, uv: uv1)
        let i2 = addVertex(p2, normal: n, uv: uv2)
        let i3 = addVertex(p3, normal: n, uv: uv3)
        addQuad(i0, i1, i2, i3)
    }

    /// Extrudes a 2D strut with a genuine 3-faceted chamfered top profile (trapezoidal injection-molded cross-section)
    /// so every honeycomb strut has dark matte top faces and subtle angled edge bevel highlights.
    mutating func addBeveledBar(
        from a: CGPoint,
        to b: CGPoint,
        width: CGFloat,
        bevel: CGFloat,
        z0: CGFloat,
        z1: CGFloat
    ) {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let len = hypot(dx, dy)
        guard len > 1e-5 else { return }
        let hw = width * 0.5
        let tw = max(width * 0.24, hw - bevel)
        let nx = -dy / len
        let ny = dx / len
        let zBevel = z1 - bevel * 0.85

        // Outer base profile (at z0 and zBevel)
        let oA0 = CGPoint(x: a.x - nx * hw, y: a.y - ny * hw)
        let oB0 = CGPoint(x: b.x - nx * hw, y: b.y - ny * hw)
        let oB1 = CGPoint(x: b.x + nx * hw, y: b.y + ny * hw)
        let oA1 = CGPoint(x: a.x + nx * hw, y: a.y + ny * hw)

        // Narrower chamfered top ridge (at z1)
        let tA0 = CGPoint(x: a.x - nx * tw, y: a.y - ny * tw)
        let tB0 = CGPoint(x: b.x - nx * tw, y: b.y - ny * tw)
        let tB1 = CGPoint(x: b.x + nx * tw, y: b.y + ny * tw)
        let tA1 = CGPoint(x: a.x + nx * tw, y: a.y + ny * tw)

        // Top flat ridge (+Z)
        addFlatQuad(
            SCNVector3(tA0.x, tA0.y, z1),
            SCNVector3(tB0.x, tB0.y, z1),
            SCNVector3(tB1.x, tB1.y, z1),
            SCNVector3(tA1.x, tA1.y, z1)
        )
        // Left & right 45° top chamfers
        addFlatQuad(
            SCNVector3(oA0.x, oA0.y, zBevel),
            SCNVector3(oB0.x, oB0.y, zBevel),
            SCNVector3(tB0.x, tB0.y, z1),
            SCNVector3(tA0.x, tA0.y, z1)
        )
        addFlatQuad(
            SCNVector3(tA1.x, tA1.y, z1),
            SCNVector3(tB1.x, tB1.y, z1),
            SCNVector3(oB1.x, oB1.y, zBevel),
            SCNVector3(oA1.x, oA1.y, zBevel)
        )
        // Vertical side walls (z0 -> zBevel)
        addFlatQuad(
            SCNVector3(oA0.x, oA0.y, z0),
            SCNVector3(oB0.x, oB0.y, z0),
            SCNVector3(oB0.x, oB0.y, zBevel),
            SCNVector3(oA0.x, oA0.y, zBevel)
        )
        addFlatQuad(
            SCNVector3(oB1.x, oB1.y, z0),
            SCNVector3(oA1.x, oA1.y, z0),
            SCNVector3(oA1.x, oA1.y, zBevel),
            SCNVector3(oB1.x, oB1.y, zBevel)
        )
        // Bottom face (-Z)
        addFlatQuad(
            SCNVector3(oA1.x, oA1.y, z0),
            SCNVector3(oB1.x, oB1.y, z0),
            SCNVector3(oB0.x, oB0.y, z0),
            SCNVector3(oA0.x, oA0.y, z0)
        )
    }

    /// Appends an axis-aligned solid box with outward flat normals so static fin arrays merge into one draw call.
    mutating func addBox(center: SCNVector3, width: CGFloat, height: CGFloat, length: CGFloat) {
        let x0 = center.x - width * 0.5
        let x1 = center.x + width * 0.5
        let y0 = center.y - height * 0.5
        let y1 = center.y + height * 0.5
        let z0 = center.z - length * 0.5
        let z1 = center.z + length * 0.5

        // +Z (front)
        addFlatQuad(
            SCNVector3(x0, y0, z1),
            SCNVector3(x1, y0, z1),
            SCNVector3(x1, y1, z1),
            SCNVector3(x0, y1, z1)
        )
        // -Z (back)
        addFlatQuad(
            SCNVector3(x1, y0, z0),
            SCNVector3(x0, y0, z0),
            SCNVector3(x0, y1, z0),
            SCNVector3(x1, y1, z0)
        )
        // +X (right)
        addFlatQuad(
            SCNVector3(x1, y0, z1),
            SCNVector3(x1, y0, z0),
            SCNVector3(x1, y1, z0),
            SCNVector3(x1, y1, z1)
        )
        // -X (left)
        addFlatQuad(
            SCNVector3(x0, y0, z0),
            SCNVector3(x0, y0, z1),
            SCNVector3(x0, y1, z1),
            SCNVector3(x0, y1, z0)
        )
        // +Y (top)
        addFlatQuad(
            SCNVector3(x0, y1, z1),
            SCNVector3(x1, y1, z1),
            SCNVector3(x1, y1, z0),
            SCNVector3(x0, y1, z0)
        )
        // -Y (bottom)
        addFlatQuad(
            SCNVector3(x0, y0, z0),
            SCNVector3(x1, y0, z0),
            SCNVector3(x1, y0, z1),
            SCNVector3(x0, y0, z1)
        )
    }

    func build() -> SCNGeometry {
        let vSrc = SCNGeometrySource(vertices: vertices)
        let nSrc = SCNGeometrySource(normals: normals)
        let tSrc = SCNGeometrySource(textureCoordinates: uvs)
        let data = indices.withUnsafeBufferPointer { Data(buffer: $0) }
        let elem = SCNGeometryElement(
            data: data,
            primitiveType: .triangles,
            primitiveCount: indices.count / 3,
            bytesPerIndex: MemoryLayout<Int32>.size
        )
        return SCNGeometry(sources: [vSrc, nSrc, tSrc], elements: [elem])
    }
}

@inline(__always)
private func cross(_ a: SCNVector3, _ b: SCNVector3) -> SCNVector3 {
    SCNVector3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}

@inline(__always)
private func normalize(_ v: SCNVector3) -> SCNVector3 {
    let l = sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
    guard l > 1e-6 else { return SCNVector3(0, 0, 1) }
    return SCNVector3(v.x / l, v.y / l, v.z / l)
}

// MARK: - Squircle Contour Generator (63.5mm x 71.0mm Continuous G2 Curvature)

private struct ContourPoint {
    let x: CGFloat
    let y: CGFloat
    let nx: CGFloat
    let ny: CGFloat
    let t: CGFloat
}

private func makeSquircleContour(
    halfW: CGFloat,
    halfH: CGFloat,
    cornerR: CGFloat,
    segments: Int = 192
) -> [ContourPoint] {
    let n: CGFloat = 3.65
    let invN = 1.0 / n
    var raw: [(CGFloat, CGFloat)] = []
    raw.reserveCapacity(segments)

    let r = min(cornerR, min(halfW, halfH) - 0.05)
    let ix = halfW - r
    let iy = halfH - r

    for i in 0..<segments {
        let theta = CGFloat(i) / CGFloat(segments) * 2.0 * .pi
        let ca = cos(theta)
        let sa = sin(theta)
        let sx = (ca >= 0 ? 1.0 : -1.0) * pow(abs(ca), 2.0 * invN) * halfW
        let sy = (sa >= 0 ? 1.0 : -1.0) * pow(abs(sa), 2.0 * invN) * halfH
        let rrPt = roundedRectPoint(angle: theta, halfW: halfW, halfH: halfH, r: r, ix: ix, iy: iy)
        raw.append((rrPt.x * 0.64 + sx * 0.36, rrPt.y * 0.64 + sy * 0.36))
    }

    var pts: [ContourPoint] = []
    pts.reserveCapacity(segments)
    for i in 0..<segments {
        let prev = raw[(i - 1 + segments) % segments]
        let curr = raw[i]
        let next = raw[(i + 1) % segments]
        let tx = next.0 - prev.0
        let ty = next.1 - prev.1
        let len = max(hypot(tx, ty), 1e-6)
        pts.append(
            ContourPoint(
                x: curr.0,
                y: curr.1,
                nx: ty / len,
                ny: -tx / len,
                t: CGFloat(i) / CGFloat(segments)
            )
        )
    }
    return pts
}

private func roundedRectPoint(
    angle: CGFloat,
    halfW: CGFloat,
    halfH: CGFloat,
    r: CGFloat,
    ix: CGFloat,
    iy: CGFloat
) -> CGPoint {
    let dx = cos(angle)
    let dy = sin(angle)
    var lo: CGFloat = 0.0
    var hi: CGFloat = hypot(halfW, halfH) * 1.2
    for _ in 0..<26 {
        let mid = (lo + hi) * 0.5
        let px = abs(dx * mid) - ix
        let py = abs(dy * mid) - iy
        let sdf = hypot(max(px, 0), max(py, 0)) + min(max(px, py), 0) - r
        if sdf < 0 { lo = mid } else { hi = mid }
    }
    let t = (lo + hi) * 0.5
    return CGPoint(x: dx * t, y: dy * t)
}

// MARK: - Procedural Hardware Geometry Builders

/// Multi-segment smooth-beveled squircle perimeter frame ring (continuous rounded fillet, zero polygonal crease).
private func buildSmoothSquircleFrameRing(
    outerHalfW: CGFloat,
    outerHalfH: CGFloat,
    outerCornerR: CGFloat,
    innerHalfW: CGFloat,
    innerHalfH: CGFloat,
    innerCornerR: CGFloat,
    zBack: CGFloat,
    zFront: CGFloat,
    bevel: CGFloat,
    segments: Int = 192
) -> SCNGeometry {
    var mb = MeshBuilder()
    let profileSteps = 5
    var profileRings: [[ContourPoint]] = []
    var profileZ: [CGFloat] = []
    var profileNWeightR: [CGFloat] = []
    var profileNWeightZ: [CGFloat] = []

    let backInset = makeSquircleContour(
        halfW: outerHalfW - bevel * 0.8,
        halfH: outerHalfH - bevel * 0.8,
        cornerR: max(0.2, outerCornerR - bevel * 0.8),
        segments: segments
    )
    profileRings.append(backInset)
    profileZ.append(zBack)
    profileNWeightR.append(0.4)
    profileNWeightZ.append(-0.9)

    let outer = makeSquircleContour(
        halfW: outerHalfW,
        halfH: outerHalfH,
        cornerR: outerCornerR,
        segments: segments
    )
    profileRings.append(outer)
    profileZ.append(zBack + bevel * 0.8)
    profileNWeightR.append(1.0)
    profileNWeightZ.append(-0.15)

    profileRings.append(outer)
    profileZ.append(zFront - bevel)
    profileNWeightR.append(1.0)
    profileNWeightZ.append(0.1)

    for s in 1...profileSteps {
        let ang = CGFloat(s) / CGFloat(profileSteps) * (.pi * 0.5)
        let inset = bevel * (1.0 - cos(ang))
        let z = (zFront - bevel) + bevel * sin(ang)
        let c = makeSquircleContour(
            halfW: outerHalfW - inset,
            halfH: outerHalfH - inset,
            cornerR: max(0.2, outerCornerR - inset),
            segments: segments
        )
        profileRings.append(c)
        profileZ.append(z)
        profileNWeightR.append(cos(ang))
        profileNWeightZ.append(sin(ang))
    }

    let innerTop = makeSquircleContour(
        halfW: innerHalfW + 0.04,
        halfH: innerHalfH + 0.04,
        cornerR: innerCornerR + 0.04,
        segments: segments
    )
    profileRings.append(innerTop)
    profileZ.append(zFront)
    profileNWeightR.append(-0.15)
    profileNWeightZ.append(0.98)

    let innerWall = makeSquircleContour(
        halfW: innerHalfW,
        halfH: innerHalfH,
        cornerR: innerCornerR,
        segments: segments
    )
    profileRings.append(innerWall)
    profileZ.append(zFront - 0.08)
    profileNWeightR.append(-0.95)
    profileNWeightZ.append(0.3)

    profileRings.append(innerWall)
    profileZ.append(zBack)
    profileNWeightR.append(-1.0)
    profileNWeightZ.append(0.0)

    var grid: [[Int32]] = []
    grid.reserveCapacity(profileRings.count)
    for p in 0..<profileRings.count {
        let ring = profileRings[p]
        let z = profileZ[p]
        let wr = profileNWeightR[p]
        let wz = profileNWeightZ[p]
        var row: [Int32] = []
        row.reserveCapacity(segments + 1)
        for i in 0...segments {
            let c = ring[i % segments]
            let n = normalize(SCNVector3(c.nx * wr, c.ny * wr, wz))
            row.append(mb.addVertex(SCNVector3(c.x, c.y, z), normal: n))
        }
        grid.append(row)
    }

    for p in 0..<(grid.count - 1) {
        for i in 0..<segments {
            mb.addQuad(grid[p][i], grid[p][i + 1], grid[p + 1][i + 1], grid[p + 1][i])
        }
    }
    return mb.build()
}

private func buildCarbonFaceplate(
    halfW: CGFloat,
    halfH: CGFloat,
    cornerR: CGFloat,
    holeRadius: CGFloat,
    zBack: CGFloat,
    zFront: CGFloat,
    segments: Int = 192
) -> SCNGeometry {
    var mb = MeshBuilder()
    let outer = makeSquircleContour(halfW: halfW, halfH: halfH, cornerR: cornerR, segments: segments)
    let uvScale: CGFloat = 1.0 / (halfW * 2.04)

    func planarUV(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: x * uvScale + 0.5, y: y * uvScale + 0.5)
    }

    for i in 0..<segments {
        let j = (i + 1) % segments
        let o0 = outer[i]
        let o1 = outer[j]
        let a0 = atan2(o0.y, o0.x)
        let a1 = atan2(o1.y, o1.x)
        let h0x = cos(a0) * holeRadius
        let h0y = sin(a0) * holeRadius
        let h1x = cos(a1) * holeRadius
        let h1y = sin(a1) * holeRadius

        mb.addQuad(
            mb.addVertex(SCNVector3(h0x, h0y, zFront), normal: SCNVector3(0, 0, 1), uv: planarUV(h0x, h0y)),
            mb.addVertex(SCNVector3(o0.x, o0.y, zFront), normal: SCNVector3(0, 0, 1), uv: planarUV(o0.x, o0.y)),
            mb.addVertex(SCNVector3(o1.x, o1.y, zFront), normal: SCNVector3(0, 0, 1), uv: planarUV(o1.x, o1.y)),
            mb.addVertex(SCNVector3(h1x, h1y, zFront), normal: SCNVector3(0, 0, 1), uv: planarUV(h1x, h1y))
        )

        // Outer step wall down to recessed parting groove
        let no0 = SCNVector3(o0.nx, o0.ny, 0)
        let no1 = SCNVector3(o1.nx, o1.ny, 0)
        mb.addQuad(
            mb.addVertex(SCNVector3(o0.x, o0.y, zBack), normal: no0),
            mb.addVertex(SCNVector3(o1.x, o1.y, zBack), normal: no1),
            mb.addVertex(SCNVector3(o1.x, o1.y, zFront), normal: no1),
            mb.addVertex(SCNVector3(o0.x, o0.y, zFront), normal: no0)
        )

        let n0 = SCNVector3(-cos(a0), -sin(a0), 0)
        let n1 = SCNVector3(-cos(a1), -sin(a1), 0)
        mb.addQuad(
            mb.addVertex(SCNVector3(h0x, h0y, zFront), normal: n0),
            mb.addVertex(SCNVector3(h1x, h1y, zFront), normal: n1),
            mb.addVertex(SCNVector3(h1x, h1y, zBack), normal: n1),
            mb.addVertex(SCNVector3(h0x, h0y, zBack), normal: n0)
        )
    }
    return mb.build()
}

private func buildBeveledSquircleSolid(
    halfW: CGFloat,
    halfH: CGFloat,
    cornerR: CGFloat,
    zBack: CGFloat,
    zFront: CGFloat,
    bevel: CGFloat,
    segments: Int = 160
) -> SCNGeometry {
    var mb = MeshBuilder()
    let outer = makeSquircleContour(halfW: halfW, halfH: halfH, cornerR: cornerR, segments: segments)
    let inset = makeSquircleContour(
        halfW: halfW - bevel,
        halfH: halfH - bevel,
        cornerR: max(0.15, cornerR - bevel),
        segments: segments
    )

    let centerFront = mb.addVertex(SCNVector3(0, 0, zFront), normal: SCNVector3(0, 0, 1), uv: CGPoint(x: 0.5, y: 0.5))
    let centerBack = mb.addVertex(SCNVector3(0, 0, zBack), normal: SCNVector3(0, 0, -1), uv: CGPoint(x: 0.5, y: 0.5))

    for i in 0..<segments {
        let j = (i + 1) % segments
        let o0 = outer[i]
        let o1 = outer[j]
        let in0 = inset[i]
        let in1 = inset[j]

        let n0 = SCNVector3(o0.nx, o0.ny, 0)
        let n1 = SCNVector3(o1.nx, o1.ny, 0)
        mb.addQuad(
            mb.addVertex(SCNVector3(o0.x, o0.y, zBack + bevel), normal: n0),
            mb.addVertex(SCNVector3(o1.x, o1.y, zBack + bevel), normal: n1),
            mb.addVertex(SCNVector3(o1.x, o1.y, zFront - bevel * 0.5), normal: n1),
            mb.addVertex(SCNVector3(o0.x, o0.y, zFront - bevel * 0.5), normal: n0)
        )

        let nF0 = normalize(SCNVector3(o0.nx * 0.7, o0.ny * 0.7, 0.7))
        let nF1 = normalize(SCNVector3(o1.nx * 0.7, o1.ny * 0.7, 0.7))
        mb.addQuad(
            mb.addVertex(SCNVector3(o0.x, o0.y, zFront - bevel * 0.5), normal: nF0),
            mb.addVertex(SCNVector3(o1.x, o1.y, zFront - bevel * 0.5), normal: nF1),
            mb.addVertex(SCNVector3(in1.x, in1.y, zFront), normal: nF1),
            mb.addVertex(SCNVector3(in0.x, in0.y, zFront), normal: nF0)
        )

        let nB0 = normalize(SCNVector3(o0.nx * 0.7, o0.ny * 0.7, -0.7))
        let nB1 = normalize(SCNVector3(o1.nx * 0.7, o1.ny * 0.7, -0.7))
        mb.addQuad(
            mb.addVertex(SCNVector3(in0.x, in0.y, zBack), normal: nB0),
            mb.addVertex(SCNVector3(in1.x, in1.y, zBack), normal: nB1),
            mb.addVertex(SCNVector3(o1.x, o1.y, zBack + bevel), normal: nB1),
            mb.addVertex(SCNVector3(o0.x, o0.y, zBack + bevel), normal: nB0)
        )

        mb.addTri(
            centerFront,
            mb.addVertex(SCNVector3(in0.x, in0.y, zFront), normal: SCNVector3(0, 0, 1)),
            mb.addVertex(SCNVector3(in1.x, in1.y, zFront), normal: SCNVector3(0, 0, 1))
        )
        mb.addTri(
            centerBack,
            mb.addVertex(SCNVector3(in1.x, in1.y, zBack), normal: SCNVector3(0, 0, -1)),
            mb.addVertex(SCNVector3(in0.x, in0.y, zBack), normal: SCNVector3(0, 0, -1))
        )
    }
    return mb.build()
}

/// Recessed aero vent louvers across the 4 deep corner exhaust scoops.
private func buildAeroVentLouvers(
    halfW: CGFloat,
    halfH: CGFloat,
    cornerR: CGFloat,
    zLevels: [CGFloat],
    barThicknessZ: CGFloat,
    radialDepth: CGFloat,
    yCutMin: CGFloat,
    xCenterBridgeHalf: CGFloat
) -> SCNGeometry {
    var mb = MeshBuilder()
    let segments = 192
    let outer = makeSquircleContour(halfW: halfW - 0.09, halfH: halfH - 0.09, cornerR: cornerR - 0.09, segments: segments)
    let bevelOut = makeSquircleContour(halfW: halfW - 0.12, halfH: halfH - 0.12, cornerR: cornerR - 0.12, segments: segments)
    let inner = makeSquircleContour(
        halfW: halfW - 0.09 - radialDepth,
        halfH: halfH - 0.09 - radialDepth,
        cornerR: max(0.2, cornerR - 0.09 - radialDepth),
        segments: segments
    )

    for zc in zLevels {
        let z0 = zc - barThicknessZ * 0.5
        let z1 = zc + barThicknessZ * 0.5
        let zb0 = zc - barThicknessZ * 0.30
        let zb1 = zc + barThicknessZ * 0.30
        for i in 0..<segments {
            let j = (i + 1) % segments
            let o0 = outer[i]
            let o1 = outer[j]
            let b0 = bevelOut[i]
            let b1 = bevelOut[j]
            let midY = abs((o0.y + o1.y) * 0.5)
            let midX = abs((o0.x + o1.x) * 0.5)
            guard midY > yCutMin && midX > xCenterBridgeHalf * 0.85 else { continue }
            let in0 = inner[i]
            let in1 = inner[j]

            let n0 = SCNVector3(o0.nx, o0.ny, 0)
            let n1 = SCNVector3(o1.nx, o1.ny, 0)
            mb.addQuad(
                mb.addVertex(SCNVector3(o0.x, o0.y, zb0), normal: n0),
                mb.addVertex(SCNVector3(o1.x, o1.y, zb0), normal: n1),
                mb.addVertex(SCNVector3(o1.x, o1.y, zb1), normal: n1),
                mb.addVertex(SCNVector3(o0.x, o0.y, zb1), normal: n0)
            )
            mb.addFlatQuad(
                SCNVector3(o0.x, o0.y, zb1),
                SCNVector3(o1.x, o1.y, zb1),
                SCNVector3(b1.x, b1.y, z1),
                SCNVector3(b0.x, b0.y, z1)
            )
            mb.addFlatQuad(
                SCNVector3(b0.x, b0.y, z0),
                SCNVector3(b1.x, b1.y, z0),
                SCNVector3(o1.x, o1.y, zb0),
                SCNVector3(o0.x, o0.y, zb0)
            )
            mb.addFlatQuad(
                SCNVector3(in0.x, in0.y, z1),
                SCNVector3(b0.x, b0.y, z1),
                SCNVector3(b1.x, b1.y, z1),
                SCNVector3(in1.x, in1.y, z1)
            )
            mb.addFlatQuad(
                SCNVector3(b0.x, b0.y, z0),
                SCNVector3(in0.x, in0.y, z0),
                SCNVector3(in1.x, in1.y, z0),
                SCNVector3(b1.x, b1.y, z0)
            )
        }
    }
    return mb.build()
}

/// Sculpted left/right side frame housings with a recessed pocket for flush carbon `COOLER`/`WIN` plates
/// and clean openings into the 4 deep corner exhaust cavities.
private func buildSculptedSideFlanks(
    halfW: CGFloat,
    halfH: CGFloat,
    cornerR: CGFloat,
    zBack: CGFloat,
    zFront: CGFloat,
    flankMaxY: CGFloat,
    centerBridgeHalfX: CGFloat
) -> SCNGeometry {
    var mb = MeshBuilder()
    let segments = 192
    let outer = makeSquircleContour(halfW: halfW - 0.02, halfH: halfH - 0.02, cornerR: cornerR - 0.02, segments: segments)
    let inner = makeSquircleContour(
        halfW: halfW - 0.36,
        halfH: halfH - 0.36,
        cornerR: max(0.2, cornerR - 0.36),
        segments: segments
    )

    let pocketMaxY: CGFloat = 1.34
    let pocketZ0: CGFloat = -0.74
    let pocketZ1: CGFloat = 0.96
    let pocketDepth: CGFloat = 0.065

    for i in 0..<segments {
        let j = (i + 1) % segments
        let o0 = outer[i]
        let o1 = outer[j]
        let midY = abs((o0.y + o1.y) * 0.5)
        let midX = abs((o0.x + o1.x) * 0.5)

        let isSolidFlank = midY <= flankMaxY
        let isCenterBridge = midX <= centerBridgeHalfX
        guard isSolidFlank || isCenterBridge else { continue }

        let in0 = inner[i]
        let in1 = inner[j]
        let n0 = SCNVector3(o0.nx, o0.ny, 0)
        let n1 = SCNVector3(o1.nx, o1.ny, 0)

        if isSolidFlank && midY <= pocketMaxY && midX > halfW * 0.85 {
            let r0 = SCNVector3(o0.x - o0.nx * pocketDepth, o0.y - o0.ny * pocketDepth, 0)
            let r1 = SCNVector3(o1.x - o1.nx * pocketDepth, o1.y - o1.ny * pocketDepth, 0)

            mb.addQuad(
                mb.addVertex(SCNVector3(o0.x, o0.y, zBack), normal: n0),
                mb.addVertex(SCNVector3(o1.x, o1.y, zBack), normal: n1),
                mb.addVertex(SCNVector3(o1.x, o1.y, pocketZ0), normal: n1),
                mb.addVertex(SCNVector3(o0.x, o0.y, pocketZ0), normal: n0)
            )
            mb.addFlatQuad(
                SCNVector3(o0.x, o0.y, pocketZ0),
                SCNVector3(o1.x, o1.y, pocketZ0),
                SCNVector3(r1.x, r1.y, pocketZ0 + 0.04),
                SCNVector3(r0.x, r0.y, pocketZ0 + 0.04)
            )
            mb.addQuad(
                mb.addVertex(SCNVector3(r0.x, r0.y, pocketZ0 + 0.04), normal: n0),
                mb.addVertex(SCNVector3(r1.x, r1.y, pocketZ0 + 0.04), normal: n1),
                mb.addVertex(SCNVector3(r1.x, r1.y, pocketZ1 - 0.04), normal: n1),
                mb.addVertex(SCNVector3(r0.x, r0.y, pocketZ1 - 0.04), normal: n0)
            )
            mb.addFlatQuad(
                SCNVector3(r0.x, r0.y, pocketZ1 - 0.04),
                SCNVector3(r1.x, r1.y, pocketZ1 - 0.04),
                SCNVector3(o1.x, o1.y, pocketZ1),
                SCNVector3(o0.x, o0.y, pocketZ1)
            )
            mb.addQuad(
                mb.addVertex(SCNVector3(o0.x, o0.y, pocketZ1), normal: n0),
                mb.addVertex(SCNVector3(o1.x, o1.y, pocketZ1), normal: n1),
                mb.addVertex(SCNVector3(o1.x, o1.y, zFront), normal: n1),
                mb.addVertex(SCNVector3(o0.x, o0.y, zFront), normal: n0)
            )
        } else {
            mb.addQuad(
                mb.addVertex(SCNVector3(o0.x, o0.y, zBack), normal: n0),
                mb.addVertex(SCNVector3(o1.x, o1.y, zBack), normal: n1),
                mb.addVertex(SCNVector3(o1.x, o1.y, zFront), normal: n1),
                mb.addVertex(SCNVector3(o0.x, o0.y, zFront), normal: n0)
            )
        }

        let ni0 = SCNVector3(-in0.nx, -in0.ny, 0)
        let ni1 = SCNVector3(-in1.nx, -in1.ny, 0)
        mb.addQuad(
            mb.addVertex(SCNVector3(in0.x, in0.y, zFront), normal: ni0),
            mb.addVertex(SCNVector3(in1.x, in1.y, zFront), normal: ni1),
            mb.addVertex(SCNVector3(in1.x, in1.y, zBack), normal: ni1),
            mb.addVertex(SCNVector3(in0.x, in0.y, zBack), normal: ni0)
        )

        let prev = outer[(i - 1 + segments) % segments]
        let prevSolid = (abs((prev.y + o0.y) * 0.5) <= flankMaxY) || (abs((prev.x + o0.x) * 0.5) <= centerBridgeHalfX)
        if !prevSolid {
            mb.addFlatQuad(
                SCNVector3(in0.x, in0.y, zBack),
                SCNVector3(o0.x, o0.y, zBack),
                SCNVector3(o0.x, o0.y, zFront),
                SCNVector3(in0.x, in0.y, zFront)
            )
        }
        let next = outer[(j + 1) % segments]
        let nextSolid = (abs((o1.y + next.y) * 0.5) <= flankMaxY) || (abs((o1.x + next.x) * 0.5) <= centerBridgeHalfX)
        if !nextSolid {
            mb.addFlatQuad(
                SCNVector3(o1.x, o1.y, zBack),
                SCNVector3(in1.x, in1.y, zBack),
                SCNVector3(in1.x, in1.y, zFront),
                SCNVector3(o1.x, o1.y, zFront)
            )
        }
    }
    return mb.build()
}

/// Flush-recessed octagonal carbon side plate sitting inside the sculpted side pocket.
private func buildFlushSideCarbonPlate(isRightSide: Bool, halfW: CGFloat) -> SCNGeometry {
    var mb = MeshBuilder()
    let xSign: CGFloat = isRightSide ? 1.0 : -1.0
    let xSurface = xSign * (halfW - 0.042)
    let xBack = xSign * (halfW - 0.095)
    let halfY: CGFloat = 1.30
    let z0: CGFloat = -0.68
    let z1: CGFloat = 0.90
    let ch: CGFloat = 0.22

    let pts: [(CGFloat, CGFloat)] = [
        (z0 + ch, -halfY),
        (z1 - ch, -halfY),
        (z1, -halfY + ch),
        (z1, halfY - ch),
        (z1 - ch, halfY),
        (z0 + ch, halfY),
        (z0, halfY - ch),
        (z0, -halfY + ch),
    ]

    let nOut = SCNVector3(xSign, 0, 0)
    let centerIdx = mb.addVertex(
        SCNVector3(xSurface, 0, (z0 + z1) * 0.5),
        normal: nOut,
        uv: CGPoint(x: 0.5, y: 0.5)
    )

    var outerRing: [Int32] = []
    outerRing.reserveCapacity(pts.count)
    for (pz, py) in pts {
        let u = isRightSide ? (z1 - pz) / (z1 - z0) : (pz - z0) / (z1 - z0)
        let v = 1.0 - (py + halfY) / (halfY * 2.0)
        outerRing.append(mb.addVertex(SCNVector3(xSurface, py, pz), normal: nOut, uv: CGPoint(x: u, y: v)))
    }

    for k in 0..<pts.count {
        let kNext = (k + 1) % pts.count
        if isRightSide {
            mb.addTri(centerIdx, outerRing[kNext], outerRing[k])
        } else {
            mb.addTri(centerIdx, outerRing[k], outerRing[kNext])
        }
        let (zA, yA) = pts[k]
        let (zB, yB) = pts[kNext]
        if isRightSide {
            mb.addFlatQuad(
                SCNVector3(xSurface, yA, zA),
                SCNVector3(xSurface, yB, zB),
                SCNVector3(xBack, yB, zB),
                SCNVector3(xBack, yA, zA)
            )
        } else {
            mb.addFlatQuad(
                SCNVector3(xSurface, yB, zB),
                SCNVector3(xSurface, yA, zA),
                SCNVector3(xBack, yA, zA),
                SCNVector3(xBack, yB, zB)
            )
        }
    }
    return mb.build()
}

private func buildCircularSteppedRing(
    rIn: CGFloat,
    rOut: CGFloat,
    zBack: CGFloat,
    zFront: CGFloat,
    bevel: CGFloat = 0.035,
    segments: Int = 160,
    notchedTabs: Bool = false
) -> SCNGeometry {
    var mb = MeshBuilder()

    func innerRadiusAt(_ theta: CGFloat) -> CGFloat {
        guard notchedTabs else { return rIn }
        let deg = (theta * 180.0 / .pi).truncatingRemainder(dividingBy: 360.0)
        let norm = deg < 0 ? deg + 360.0 : deg
        let mod90 = norm.truncatingRemainder(dividingBy: 90.0)
        let distFrom45 = abs(mod90 - 45.0)
        if distFrom45 < 18.0 { return rIn - 0.095 }
        if distFrom45 < 23.0 { return rIn - 0.095 * (1.0 - (distFrom45 - 18.0) / 5.0) }
        return rIn
    }

    for i in 0..<segments {
        let j = (i + 1) % segments
        let a0 = CGFloat(i) / CGFloat(segments) * 2.0 * .pi
        let a1 = CGFloat(j) / CGFloat(segments) * 2.0 * .pi
        let c0 = cos(a0)
        let s0 = sin(a0)
        let c1 = cos(a1)
        let s1 = sin(a1)

        let ri0 = innerRadiusAt(a0)
        let ri1 = innerRadiusAt(a1)
        let roB = rOut - bevel
        let ri0B = ri0 + bevel * 0.7
        let ri1B = ri1 + bevel * 0.7

        let uvOut0 = CGPoint(x: 0.5 + c0 * 0.46, y: 0.5 - s0 * 0.46)
        let uvOut1 = CGPoint(x: 0.5 + c1 * 0.46, y: 0.5 - s1 * 0.46)
        let uvIn0 = CGPoint(x: 0.5 + c0 * 0.36, y: 0.5 - s0 * 0.36)
        let uvIn1 = CGPoint(x: 0.5 + c1 * 0.36, y: 0.5 - s1 * 0.36)

        let nO0 = SCNVector3(c0, s0, 0)
        let nO1 = SCNVector3(c1, s1, 0)
        mb.addQuad(
            mb.addVertex(SCNVector3(c0 * rOut, s0 * rOut, zBack), normal: nO0, uv: uvOut0),
            mb.addVertex(SCNVector3(c1 * rOut, s1 * rOut, zBack), normal: nO1, uv: uvOut1),
            mb.addVertex(SCNVector3(c1 * rOut, s1 * rOut, zFront - bevel), normal: nO1, uv: uvOut1),
            mb.addVertex(SCNVector3(c0 * rOut, s0 * rOut, zFront - bevel), normal: nO0, uv: uvOut0)
        )

        let nOB0 = normalize(SCNVector3(c0 * 0.7, s0 * 0.7, 0.7))
        let nOB1 = normalize(SCNVector3(c1 * 0.7, s1 * 0.7, 0.7))
        mb.addQuad(
            mb.addVertex(SCNVector3(c0 * rOut, s0 * rOut, zFront - bevel), normal: nOB0, uv: uvOut0),
            mb.addVertex(SCNVector3(c1 * rOut, s1 * rOut, zFront - bevel), normal: nOB1, uv: uvOut1),
            mb.addVertex(SCNVector3(c1 * roB, s1 * roB, zFront), normal: nOB1, uv: uvOut1),
            mb.addVertex(SCNVector3(c0 * roB, s0 * roB, zFront), normal: nOB0, uv: uvOut0)
        )

        mb.addQuad(
            mb.addVertex(SCNVector3(c0 * ri0B, s0 * ri0B, zFront), normal: SCNVector3(0, 0, 1), uv: uvIn0),
            mb.addVertex(SCNVector3(c0 * roB, s0 * roB, zFront), normal: SCNVector3(0, 0, 1), uv: uvOut0),
            mb.addVertex(SCNVector3(c1 * roB, s1 * roB, zFront), normal: SCNVector3(0, 0, 1), uv: uvOut1),
            mb.addVertex(SCNVector3(c1 * ri1B, s1 * ri1B, zFront), normal: SCNVector3(0, 0, 1), uv: uvIn1)
        )

        let nIB0 = normalize(SCNVector3(-c0 * 0.7, -s0 * 0.7, 0.7))
        let nIB1 = normalize(SCNVector3(-c1 * 0.7, -s1 * 0.7, 0.7))
        mb.addQuad(
            mb.addVertex(SCNVector3(c0 * ri0B, s0 * ri0B, zFront), normal: nIB0, uv: uvIn0),
            mb.addVertex(SCNVector3(c1 * ri1B, s1 * ri1B, zFront), normal: nIB1, uv: uvIn1),
            mb.addVertex(SCNVector3(c1 * ri1, s1 * ri1, zFront - bevel * 0.7), normal: nIB1, uv: uvIn1),
            mb.addVertex(SCNVector3(c0 * ri0, s0 * ri0, zFront - bevel * 0.7), normal: nIB0, uv: uvIn0)
        )

        let nI0 = SCNVector3(-c0, -s0, 0)
        let nI1 = SCNVector3(-c1, -s1, 0)
        mb.addQuad(
            mb.addVertex(SCNVector3(c0 * ri0, s0 * ri0, zFront - bevel * 0.7), normal: nI0, uv: uvIn0),
            mb.addVertex(SCNVector3(c1 * ri1, s1 * ri1, zFront - bevel * 0.7), normal: nI1, uv: uvIn1),
            mb.addVertex(SCNVector3(c1 * ri1, s1 * ri1, zBack), normal: nI1, uv: uvIn1),
            mb.addVertex(SCNVector3(c0 * ri0, s0 * ri0, zBack), normal: nI0, uv: uvIn0)
        )
    }
    return mb.build()
}

/// Layer A of Optical RGB Ring: 72-Tooth Castellated Optical Light-Pipe Prism Ring.
private func buildCastellatedPrismTeethRing(
    rIn: CGFloat,
    rOut: CGFloat,
    zBase: CGFloat,
    toothHeight: CGFloat,
    teeth: Int = 72
) -> SCNGeometry {
    var mb = MeshBuilder()
    let subSteps = teeth * 4

    for i in 0..<subSteps {
        let a0 = CGFloat(i) / CGFloat(subSteps) * 2.0 * .pi
        let a1 = CGFloat(i + 1) / CGFloat(subSteps) * 2.0 * .pi
        let c0 = cos(a0)
        let s0 = sin(a0)
        let c1 = cos(a1)
        let s1 = sin(a1)
        let phase = i % 4
        let z0: CGFloat
        let z1: CGFloat
        switch phase {
        case 0:
            z0 = zBase
            z1 = zBase + toothHeight
        case 1:
            z0 = zBase + toothHeight
            z1 = zBase + toothHeight
        case 2:
            z0 = zBase + toothHeight
            z1 = zBase
        default:
            z0 = zBase
            z1 = zBase
        }

        let uvIn0 = CGPoint(x: 0.5 + c0 * 0.38, y: 0.5 - s0 * 0.38)
        let uvOut0 = CGPoint(x: 0.5 + c0 * 0.46, y: 0.5 - s0 * 0.46)
        let uvOut1 = CGPoint(x: 0.5 + c1 * 0.46, y: 0.5 - s1 * 0.46)
        let uvIn1 = CGPoint(x: 0.5 + c1 * 0.38, y: 0.5 - s1 * 0.38)

        mb.addFlatQuad(
            SCNVector3(c0 * rIn, s0 * rIn, z0),
            SCNVector3(c0 * rOut, s0 * rOut, z0),
            SCNVector3(c1 * rOut, s1 * rOut, z1),
            SCNVector3(c1 * rIn, s1 * rIn, z1),
            uv0: uvIn0,
            uv1: uvOut0,
            uv2: uvOut1,
            uv3: uvIn1
        )
    }
    return mb.build()
}

/// Layer B of Optical RGB Ring: Crystal-Clear Stepped Smooth PMMA Acrylic Outer Lens.
private func buildSmoothCrystalAcrylicLens(
    rIn: CGFloat,
    rOut: CGFloat,
    zFront: CGFloat,
    segments: Int = 160
) -> SCNGeometry {
    var mb = MeshBuilder()
    let radialSteps = 8

    func lensProfile(_ u: CGFloat) -> (z: CGFloat, nr: CGFloat, nz: CGFloat) {
        if u < 0.14 {
            let t = u / 0.14
            return (zFront - 0.06 + t * 0.06, -0.65, 0.76)
        } else if u < 0.52 {
            let t = (u - 0.14) / 0.38
            return (zFront + sin(t * .pi) * 0.015, 0.0, 1.0)
        } else if u < 0.62 {
            let t = (u - 0.52) / 0.10
            return (zFront + t * 0.055, -0.55, 0.83)
        } else if u < 0.88 {
            let t = (u - 0.62) / 0.26
            return (zFront + 0.055 + sin(t * .pi) * 0.018, (t - 0.5) * 0.22, 0.98)
        } else {
            let t = (u - 0.88) / 0.12
            return (zFront + 0.055 * (1.0 - t) - 0.04 * t, 0.72, 0.69)
        }
    }

    var grid: [[Int32]] = []
    grid.reserveCapacity(radialSteps + 1)
    for ir in 0...radialSteps {
        let u = CGFloat(ir) / CGFloat(radialSteps)
        let r = rIn + (rOut - rIn) * u
        let prof = lensProfile(u)
        var row: [Int32] = []
        row.reserveCapacity(segments + 1)
        for s in 0...segments {
            let th = CGFloat(s) / CGFloat(segments) * 2.0 * .pi
            let c = cos(th)
            let si = sin(th)
            let n = normalize(SCNVector3(c * prof.nr, si * prof.nr, prof.nz))
            let uv = CGPoint(x: 0.5 + c * (0.37 + u * 0.11), y: 0.5 - si * (0.37 + u * 0.11))
            row.append(mb.addVertex(SCNVector3(c * r, si * r, prof.z), normal: n, uv: uv))
        }
        grid.append(row)
    }

    for ir in 0..<radialSteps {
        for s in 0..<segments {
            mb.addQuad(grid[ir][s], grid[ir + 1][s], grid[ir + 1][s + 1], grid[ir][s + 1])
        }
    }
    return mb.build()
}

private func buildPolarInnerWall(
    radius: CGFloat,
    zBack: CGFloat,
    zFront: CGFloat,
    segments: Int = 128
) -> SCNGeometry {
    var mb = MeshBuilder()
    for i in 0..<segments {
        let j = (i + 1) % segments
        let a0 = CGFloat(i) / CGFloat(segments) * 2.0 * .pi
        let a1 = CGFloat(j) / CGFloat(segments) * 2.0 * .pi
        let c0 = cos(a0)
        let s0 = sin(a0)
        let c1 = cos(a1)
        let s1 = sin(a1)
        let uv0 = CGPoint(x: 0.5 + c0 * 0.42, y: 0.5 - s0 * 0.42)
        let uv1 = CGPoint(x: 0.5 + c1 * 0.42, y: 0.5 - s1 * 0.42)
        let n0 = SCNVector3(-c0, -s0, 0)
        let n1 = SCNVector3(-c1, -s1, 0)
        mb.addQuad(
            mb.addVertex(SCNVector3(c0 * radius, s0 * radius, zFront), normal: n0, uv: uv0),
            mb.addVertex(SCNVector3(c1 * radius, s1 * radius, zFront), normal: n1, uv: uv1),
            mb.addVertex(SCNVector3(c1 * radius, s1 * radius, zBack), normal: n1, uv: uv1),
            mb.addVertex(SCNVector3(c0 * radius, s0 * radius, zBack), normal: n0, uv: uv0)
        )
    }
    return mb.build()
}

/// 3-faceted beveled truncated-hexagonal honeycomb grille.
private func buildBeveledTruncatedHexGrille(
    innerCapR: CGFloat,
    outerRingR: CGFloat,
    zBack: CGFloat,
    zFront: CGFloat
) -> SCNGeometry {
    var mb = MeshBuilder()
    let S: CGFloat = 0.60
    let hexEdge: CGFloat = S / sqrt(3.0)
    let smallHexR: CGFloat = 0.114
    let strutW: CGFloat = 0.044
    let bevel: CGFloat = 0.011

    struct GridKey: Hashable {
        let ix: Int
        let iy: Int
    }
    var hexVertices: [GridKey: CGPoint] = [:]
    var edgePairs: Set<[GridKey]> = []

    func quantize(_ p: CGPoint) -> GridKey {
        GridKey(ix: Int((p.x * 1000.0).rounded()), iy: Int((p.y * 1000.0).rounded()))
    }

    let b1 = CGPoint(x: S, y: 0)
    let b2 = CGPoint(x: S * 0.5, y: S * sqrt(3.0) * 0.5)

    for q in -6...6 {
        for r in -6...6 {
            let cx = CGFloat(q) * b1.x + CGFloat(r) * b2.x
            let cy = CGFloat(q) * b1.y + CGFloat(r) * b2.y
            if hypot(cx, cy) > outerRingR + S { continue }
            var verts: [(GridKey, CGPoint)] = []
            verts.reserveCapacity(6)
            for k in 0..<6 {
                let ang = CGFloat(k) * .pi / 3.0 + .pi / 6.0
                let pt = CGPoint(x: cx + cos(ang) * hexEdge, y: cy + sin(ang) * hexEdge)
                let key = quantize(pt)
                hexVertices[key] = pt
                verts.append((key, pt))
            }
            for k in 0..<6 {
                let a = verts[k].0
                let b = verts[(k + 1) % 6].0
                edgePairs.insert((a.ix < b.ix || (a.ix == b.ix && a.iy < b.iy)) ? [a, b] : [b, a])
            }
        }
    }

    func clipAndAddBar(_ a: CGPoint, _ b: CGPoint) {
        let ra = hypot(a.x, a.y)
        let rb = hypot(b.x, b.y)
        let rMin = innerCapR - 0.12
        let rMax = outerRingR + 0.08
        if (ra < rMin && rb < rMin) || (ra > rMax && rb > rMax) { return }
        var p0 = a
        var p1 = b
        if ra > rMax {
            p0 = CGPoint(x: a.x * rMax / ra, y: a.y * rMax / ra)
        } else if ra < rMin {
            p0 = CGPoint(x: a.x * rMin / max(ra, 1e-4), y: a.y * rMin / max(ra, 1e-4))
        }
        if rb > rMax {
            p1 = CGPoint(x: b.x * rMax / rb, y: b.y * rMax / rb)
        } else if rb < rMin {
            p1 = CGPoint(x: b.x * rMin / max(rb, 1e-4), y: b.y * rMin / max(rb, 1e-4))
        }
        mb.addBeveledBar(from: p0, to: p1, width: strutW, bevel: bevel, z0: zBack, z1: zFront)
    }

    for (_, center) in hexVertices {
        let rc = hypot(center.x, center.y)
        if rc > outerRingR + smallHexR * 1.1 || rc < innerCapR - smallHexR * 1.1 { continue }
        let corners = (0..<6).map { k -> CGPoint in
            let ang = CGFloat(k) * .pi / 3.0 + .pi / 6.0
            return CGPoint(x: center.x + cos(ang) * smallHexR, y: center.y + sin(ang) * smallHexR)
        }
        for k in 0..<6 {
            clipAndAddBar(corners[k], corners[(k + 1) % 6])
        }
    }

    for pair in edgePairs {
        guard let a = hexVertices[pair[0]], let b = hexVertices[pair[1]] else { continue }
        let dx = b.x - a.x
        let dy = b.y - a.y
        let len = hypot(dx, dy)
        guard len > smallHexR * 2.02 else { continue }
        let trim = smallHexR * 0.86
        clipAndAddBar(
            CGPoint(x: a.x + dx / len * trim, y: a.y + dy / len * trim),
            CGPoint(x: b.x - dx / len * trim, y: b.y - dy / len * trim)
        )
    }
    return mb.build()
}

/// Smooth-shaded (interpolated analytical normals) 11-blade swept aero turbine fan.
private func buildSmooth11BladeTurbineFan(
    hubR: CGFloat,
    tipR: CGFloat,
    bladeCount: Int = 11
) -> SCNGeometry {
    var mb = MeshBuilder()
    let hubSegs = 64
    let hubZ0: CGFloat = -0.24
    let hubZ1: CGFloat = 0.18
    let hubCenter = mb.addVertex(SCNVector3(0, 0, hubZ1), normal: SCNVector3(0, 0, 1))
    for i in 0..<hubSegs {
        let j = (i + 1) % hubSegs
        let a0 = CGFloat(i) / CGFloat(hubSegs) * 2.0 * .pi
        let a1 = CGFloat(j) / CGFloat(hubSegs) * 2.0 * .pi
        let c0 = cos(a0)
        let s0 = sin(a0)
        let c1 = cos(a1)
        let s1 = sin(a1)
        mb.addTri(
            hubCenter,
            mb.addVertex(SCNVector3(c0 * hubR, s0 * hubR, hubZ1), normal: SCNVector3(0, 0, 1)),
            mb.addVertex(SCNVector3(c1 * hubR, s1 * hubR, hubZ1), normal: SCNVector3(0, 0, 1))
        )
        mb.addQuad(
            mb.addVertex(SCNVector3(c0 * hubR, s0 * hubR, hubZ0), normal: SCNVector3(c0, s0, 0)),
            mb.addVertex(SCNVector3(c1 * hubR, s1 * hubR, hubZ0), normal: SCNVector3(c1, s1, 0)),
            mb.addVertex(SCNVector3(c1 * hubR, s1 * hubR, hubZ1), normal: SCNVector3(c1, s1, 0)),
            mb.addVertex(SCNVector3(c0 * hubR, s0 * hubR, hubZ1), normal: SCNVector3(c0, s0, 0))
        )
    }

    let radialSteps = 14
    let chordSteps = 10
    let thickness: CGFloat = 0.036

    for b in 0..<bladeCount {
        let baseAngle = CGFloat(b) / CGFloat(bladeCount) * 2.0 * .pi

        func bladeSurface(u: CGFloat, v: CGFloat, side: CGFloat) -> SCNVector3 {
            let r = hubR * 0.94 + (tipR - hubR * 0.94) * u
            let sweep = 0.42 * u * u + 0.16 * u
            let chordAngle = 0.38 - 0.05 * u
            let camber = sin((v + 0.5) * .pi) * 0.075
            let foilThick = thickness * sin((v + 0.5) * .pi)
            let pitchZ = (v * 0.34 + camber) * (0.76 + 0.26 * u)
            let theta = baseAngle + sweep + v * chordAngle
            return SCNVector3(cos(theta) * r, sin(theta) * r, pitchZ + side * foilThick * 0.5)
        }

        func smoothNormal(u: CGFloat, v: CGFloat, side: CGFloat) -> SCNVector3 {
            let du: CGFloat = 0.01
            let dv: CGFloat = 0.01
            let pu1 = bladeSurface(u: min(1, u + du), v: v, side: side)
            let pu0 = bladeSurface(u: max(0, u - du), v: v, side: side)
            let pv1 = bladeSurface(u: u, v: min(0.5, v + dv), side: side)
            let pv0 = bladeSurface(u: u, v: max(-0.5, v - dv), side: side)
            let tu = SCNVector3(pu1.x - pu0.x, pu1.y - pu0.y, pu1.z - pu0.z)
            let tv = SCNVector3(pv1.x - pv0.x, pv1.y - pv0.y, pv1.z - pv0.z)
            let n = normalize(cross(tu, tv))
            return side > 0 ? n : SCNVector3(-n.x, -n.y, -n.z)
        }

        for side in [-1.0, 1.0] as [CGFloat] {
            var grid: [[Int32]] = []
            grid.reserveCapacity(radialSteps + 1)
            for iu in 0...radialSteps {
                let u = CGFloat(iu) / CGFloat(radialSteps)
                var row: [Int32] = []
                row.reserveCapacity(chordSteps + 1)
                for iv in 0...chordSteps {
                    let v = CGFloat(iv) / CGFloat(chordSteps) - 0.5
                    let p = bladeSurface(u: u, v: v, side: side)
                    let n = smoothNormal(u: u, v: v, side: side)
                    row.append(mb.addVertex(p, normal: n))
                }
                grid.append(row)
            }
            for iu in 0..<radialSteps {
                for iv in 0..<chordSteps {
                    if side > 0 {
                        mb.addQuad(grid[iu][iv], grid[iu + 1][iv], grid[iu + 1][iv + 1], grid[iu][iv + 1])
                    } else {
                        mb.addQuad(grid[iu][iv + 1], grid[iu + 1][iv + 1], grid[iu + 1][iv], grid[iu][iv])
                    }
                }
            }
        }
    }
    return mb.build()
}

/// Watch-bezel flat-top center hub cap (88% optically flat center + 12% tight rounded torus bevel).
private func buildPrecisionCenterCap(radius: CGFloat, height: CGFloat) -> SCNGeometry {
    var mb = MeshBuilder()
    let segs = 96
    let bevelRings = 12
    let flatRatio: CGFloat = 0.88

    var ringVerts: [[Int32]] = []
    ringVerts.reserveCapacity(bevelRings + 3)
    for ir in 0...(bevelRings + 2) {
        let r: CGFloat
        let z: CGFloat
        let nr: CGFloat
        let nz: CGFloat
        if ir == 0 {
            r = 0.0
            z = height
            nr = 0.0
            nz = 1.0
        } else if ir == 1 {
            r = radius * flatRatio * 0.5
            z = height
            nr = 0.0
            nz = 1.0
        } else {
            let u = CGFloat(ir - 2) / CGFloat(bevelRings)
            let ang = u * .pi * 0.5
            let bevelR = radius * (1.0 - flatRatio)
            r = radius * flatRatio + sin(ang) * bevelR
            z = (height - bevelR) + cos(ang) * bevelR
            nr = sin(ang)
            nz = cos(ang)
        }
        let nLen = max(hypot(nr, nz), 1e-5)
        var row: [Int32] = []
        row.reserveCapacity(segs + 1)
        for s in 0...segs {
            let th = CGFloat(s) / CGFloat(segs) * 2.0 * .pi
            let c = cos(th)
            let si = sin(th)
            let uv = CGPoint(x: 0.5 + (c * r) / (radius * 2.0), y: 0.5 - (si * r) / (radius * 2.0))
            row.append(
                mb.addVertex(
                    SCNVector3(c * r, si * r, z),
                    normal: SCNVector3(c * nr / nLen, si * nr / nLen, nz / nLen),
                    uv: uv
                )
            )
        }
        ringVerts.append(row)
    }

    for ir in 0..<(ringVerts.count - 1) {
        for s in 0..<segs {
            mb.addQuad(ringVerts[ir][s], ringVerts[ir + 1][s], ringVerts[ir + 1][s + 1], ringVerts[ir][s + 1])
        }
    }

    let zSkirtTop = height - radius * (1.0 - flatRatio)
    for s in 0..<segs {
        let th0 = CGFloat(s) / CGFloat(segs) * 2.0 * .pi
        let th1 = CGFloat(s + 1) / CGFloat(segs) * 2.0 * .pi
        let c0 = cos(th0)
        let s0 = sin(th0)
        let c1 = cos(th1)
        let s1 = sin(th1)
        mb.addQuad(
            mb.addVertex(SCNVector3(c0 * radius, s0 * radius, 0), normal: SCNVector3(c0, s0, 0)),
            mb.addVertex(SCNVector3(c1 * radius, s1 * radius, 0), normal: SCNVector3(c1, s1, 0)),
            mb.addVertex(SCNVector3(c1 * radius, s1 * radius, zSkirtTop), normal: SCNVector3(c1, s1, 0)),
            mb.addVertex(SCNVector3(c0 * radius, s0 * radius, zSkirtTop), normal: SCNVector3(c0, s0, 0))
        )
    }
    return mb.build()
}

private func buildRearColdPlateDisc(radius: CGFloat, zPos: CGFloat, segments: Int = 96) -> SCNGeometry {
    var mb = MeshBuilder()
    let center = mb.addVertex(SCNVector3(0, 0, zPos), normal: SCNVector3(0, 0, -1), uv: CGPoint(x: 0.5, y: 0.5))
    var rim: [Int32] = []
    rim.reserveCapacity(segments)
    for i in 0..<segments {
        let a = CGFloat(i) / CGFloat(segments) * 2.0 * .pi
        let c = cos(a)
        let s = sin(a)
        let uv = CGPoint(x: 0.5 - c * 0.5, y: 0.5 - s * 0.5)
        rim.append(mb.addVertex(SCNVector3(c * radius, s * radius, zPos), normal: SCNVector3(0, 0, -1), uv: uv))
    }
    for i in 0..<segments {
        mb.addTri(center, rim[(i + 1) % segments], rim[i])
    }
    return mb.build()
}

private func buildSquircleFrameRingSimple(
    outerHalfW: CGFloat,
    outerHalfH: CGFloat,
    outerCornerR: CGFloat,
    innerHalfW: CGFloat,
    innerHalfH: CGFloat,
    innerCornerR: CGFloat,
    zPos: CGFloat
) -> SCNGeometry {
    var mb = MeshBuilder()
    let segs = 128
    let outer = makeSquircleContour(halfW: outerHalfW, halfH: outerHalfH, cornerR: outerCornerR, segments: segs)
    let inner = makeSquircleContour(halfW: innerHalfW, halfH: innerHalfH, cornerR: innerCornerR, segments: segs)
    for i in 0..<segs {
        let j = (i + 1) % segs
        mb.addQuad(
            mb.addVertex(SCNVector3(inner[i].x, inner[i].y, zPos), normal: SCNVector3(0, 0, 1)),
            mb.addVertex(SCNVector3(outer[i].x, outer[i].y, zPos), normal: SCNVector3(0, 0, 1)),
            mb.addVertex(SCNVector3(outer[j].x, outer[j].y, zPos), normal: SCNVector3(0, 0, 1)),
            mb.addVertex(SCNVector3(inner[j].x, inner[j].y, zPos), normal: SCNVector3(0, 0, 1))
        )
    }
    return mb.build()
}

// MARK: - Session-Wide Shared Procedural PBR Texture Cache (Thread-Safe, Pure CGContext + CoreText)

enum Cooler3DTextureCache {
    struct ColorwayTextures {
        let carbonDiffuse: CGImage
        let centerLogo: CGImage
        let rightSidePlate: CGImage
        let leftSidePlate: CGImage
        let backColdPlate: CGImage
    }

    struct SharedTextures {
        let carbonNormal: CGImage
        let rainbowEmission: CGImage
        let studioEnvironment: CGImage
    }

    private static let lock = NSLock()
    private static var cachedShared: SharedTextures?
    private static var cachedColorways: [CoolerColorway: ColorwayTextures] = [:]

    private static let colorSpace = CGColorSpaceCreateDeviceRGB()

    static func sharedTextures() -> SharedTextures {
        lock.lock()
        if let existing = cachedShared {
            lock.unlock()
            return existing
        }
        lock.unlock()

        let generated = SharedTextures(
            carbonNormal: generateCarbonWeaveNormal(halfCells: 52),
            rainbowEmission: generateRGBRingEmissionMap(),
            studioEnvironment: generateStudioSoftboxEnvironment()
        )

        lock.lock()
        if let existing = cachedShared {
            lock.unlock()
            return existing
        }
        cachedShared = generated
        lock.unlock()
        return generated
    }

    static func textures(for colorway: CoolerColorway) -> ColorwayTextures {
        lock.lock()
        if let existing = cachedColorways[colorway] {
            lock.unlock()
            return existing
        }
        lock.unlock()

        let generated = ColorwayTextures(
            carbonDiffuse: generateCarbonWeaveDiffuse(colorway: colorway, halfCells: 52, size: 1024),
            centerLogo: generateCenterLogoTexture(colorway: colorway),
            rightSidePlate: generateSidePlateTexture(colorway: colorway, isRightSide: true),
            leftSidePlate: generateSidePlateTexture(colorway: colorway, isRightSide: false),
            backColdPlate: generateBackColdPlateTexture(colorway: colorway)
        )

        lock.lock()
        if let existing = cachedColorways[colorway] {
            lock.unlock()
            return existing
        }
        cachedColorways[colorway] = generated
        lock.unlock()
        return generated
    }

    /// Releases all cached procedural PBR textures from CPU RAM (thread-safe).
    static func purge() {
        lock.lock()
        cachedShared = nil
        cachedColorways.removeAll()
        lock.unlock()
    }

    // MARK: - CoreGraphics / CoreText Helpers

    @inline(__always)
    private static func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
        CGColor(colorSpace: colorSpace, components: [r, g, b, a])!
    }

    @inline(__always)
    private static func gray(_ w: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
        rgba(w, w, w, a)
    }

    private static func makeCGImage(width: Int, height: Int, draw: (CGContext, Int, Int) -> Void) -> CGImage {
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        )!
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        draw(ctx, width, height)
        return ctx.makeImage()!
    }

    private static func drawCoreTextCentered(
        cg: CGContext,
        text: String,
        font: NSFont,
        color: CGColor,
        kern: CGFloat,
        centerX: CGFloat,
        bottomY: CGFloat
    ) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            .kern: kern,
        ]
        let attributed = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attributed)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        cg.saveGState()
        cg.textMatrix = .identity
        cg.textPosition = CGPoint(x: centerX - width * 0.5, y: bottomY + descent)
        CTLineDraw(line, cg)
        cg.restoreGState()
    }

    // MARK: - Procedural PBR Generators

    /// True 2:1 interwoven motorsport 2x2 twill carbon fiber weave (1024px for faceplate, 512px for side insert).
    private static func generateCarbonWeaveDiffuse(
        colorway: CoolerColorway,
        halfCells: Int = 52,
        size: Int = 1024
    ) -> CGImage {
        makeCGImage(width: size, height: size) { cg, w, h in
            let scale = CGFloat(size) / 2048.0
            let cell = CGFloat(w) / CGFloat(halfCells)
            let isWhite = (colorway == .frostWhite)

            // Deep interstitial resin matrix
            cg.setFillColor(isWhite ? rgba(0.68, 0.71, 0.76) : rgba(0.022, 0.024, 0.030))
            cg.fill(CGRect(x: 0, y: 0, width: w, height: h))

            // Hoist gradients and strand stroke color outside the cell loop for crisp speed
            let horizColors: [CGColor]
            let vertColors: [CGColor]
            if isWhite {
                horizColors = [
                    rgba(0.76, 0.79, 0.83),
                    rgba(0.95, 0.965, 0.985),
                    rgba(0.98, 0.99, 1.00),
                    rgba(0.78, 0.81, 0.85),
                ]
                vertColors = [
                    rgba(0.66, 0.69, 0.74),
                    rgba(0.82, 0.85, 0.89),
                    rgba(0.85, 0.88, 0.92),
                    rgba(0.68, 0.71, 0.76),
                ]
            } else {
                horizColors = [
                    rgba(0.055, 0.060, 0.072),
                    rgba(0.27, 0.29, 0.33),
                    rgba(0.34, 0.365, 0.41),
                    rgba(0.065, 0.070, 0.084),
                ]
                vertColors = [
                    rgba(0.025, 0.028, 0.035),
                    rgba(0.085, 0.092, 0.110),
                    rgba(0.105, 0.114, 0.135),
                    rgba(0.028, 0.032, 0.040),
                ]
            }

            let locations: [CGFloat] = [0.0, 0.38, 0.62, 1.0]
            let horizGrad = CGGradient(colorsSpace: colorSpace, colors: horizColors as CFArray, locations: locations)!
            let vertGrad = CGGradient(colorsSpace: colorSpace, colors: vertColors as CFArray, locations: locations)!
            let strandColor = rgba(0, 0, 0, isWhite ? 0.045 : 0.24)
            let gap = 1.15 * scale
            let corner = 2.2 * scale
            let lineWidth = max(0.5, 1.0 * scale)

            for row in -2..<(halfCells + 2) {
                for col in -2..<(halfCells + 2) {
                    let phase = ((col - row) % 4 + 4) % 4
                    if phase == 0 {
                        let rect = CGRect(
                            x: CGFloat(col) * cell + gap,
                            y: CGFloat(row) * cell + gap,
                            width: cell * 2.0 - gap * 2.0,
                            height: cell - gap * 2.0
                        )
                        drawCarbonRibbon(
                            cg: cg,
                            rect: rect,
                            gradient: horizGrad,
                            strandColor: strandColor,
                            corner: corner,
                            lineWidth: lineWidth,
                            isHorizontal: true
                        )
                    } else if phase == 2 {
                        let rect = CGRect(
                            x: CGFloat(col) * cell + gap,
                            y: CGFloat(row) * cell + gap,
                            width: cell - gap * 2.0,
                            height: cell * 2.0 - gap * 2.0
                        )
                        drawCarbonRibbon(
                            cg: cg,
                            rect: rect,
                            gradient: vertGrad,
                            strandColor: strandColor,
                            corner: corner,
                            lineWidth: lineWidth,
                            isHorizontal: false
                        )
                    }
                }
            }
        }
    }

    private static func drawCarbonRibbon(
        cg: CGContext,
        rect: CGRect,
        gradient: CGGradient,
        strandColor: CGColor,
        corner: CGFloat,
        lineWidth: CGFloat,
        isHorizontal: Bool
    ) {
        cg.saveGState()
        let rPath = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
        cg.addPath(rPath)
        cg.clip()

        if isHorizontal {
            cg.drawLinearGradient(
                gradient,
                start: CGPoint(x: rect.minX, y: rect.midY),
                end: CGPoint(x: rect.maxX, y: rect.midY),
                options: []
            )
        } else {
            cg.drawLinearGradient(
                gradient,
                start: CGPoint(x: rect.midX, y: rect.minY),
                end: CGPoint(x: rect.midX, y: rect.maxY),
                options: []
            )
        }

        cg.setStrokeColor(strandColor)
        cg.setLineWidth(lineWidth)
        let strands = 6
        for s in 1..<strands {
            let f = CGFloat(s) / CGFloat(strands)
            if isHorizontal {
                let y = rect.minY + rect.height * f
                cg.move(to: CGPoint(x: rect.minX, y: y))
                cg.addLine(to: CGPoint(x: rect.maxX, y: y))
            } else {
                let x = rect.minX + rect.width * f
                cg.move(to: CGPoint(x: x, y: rect.minY))
                cg.addLine(to: CGPoint(x: x, y: rect.maxY))
            }
        }
        cg.strokePath()
        cg.restoreGState()
    }

    /// Matching 2:1 twill tangent-space normal map (512x512).
    private static func generateCarbonWeaveNormal(halfCells: Int = 52) -> CGImage {
        let size = 512
        let bpr = size * 4
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let ctx = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: bpr,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        )!
        let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
        let count = Double(halfCells)
        let invSize = 1.0 / Double(size)
        let strength = 0.22
        let crossStrength = strength * 0.28

        for y in 0..<size {
            let fy = Double(y) * invSize * count
            let row = Int(floor(fy))
            let v = fy - Double(row)
            let rowOffset = y * bpr

            for x in 0..<size {
                let fx = Double(x) * invSize * count
                let col = Int(floor(fx))
                let u = fx - Double(col)
                let phase = ((col - row) % 4 + 4) % 4

                let nx: Double
                let ny: Double
                if phase == 0 || phase == 1 {
                    let u2 = (Double(phase) + u) * 0.5
                    nx = cos(u2 * .pi) * strength
                    ny = cos(v * .pi) * crossStrength
                } else {
                    let v2 = (Double(phase - 2) + v) * 0.5
                    nx = cos(u * .pi) * crossStrength
                    ny = cos(v2 * .pi) * strength
                }
                let nz = sqrt(max(0.2, 1.0 - nx * nx - ny * ny))
                let idx = rowOffset + x * 4
                data[idx + 0] = UInt8(clamping: Int((nx * 0.5 + 0.5) * 255.0))
                data[idx + 1] = UInt8(clamping: Int((ny * 0.5 + 0.5) * 255.0))
                data[idx + 2] = UInt8(clamping: Int((nz * 0.5 + 0.5) * 255.0))
                data[idx + 3] = 255
            }
        }
        return ctx.makeImage()!
    }

    /// 512px Center Hub Cap Texture with original Macool geometric cryo ring & hex-crystal emblem.
    private static func generateCenterLogoTexture(colorway: CoolerColorway) -> CGImage {
        let size = 512
        return makeCGImage(width: size, height: size) { cg, w, h in
            let isWhite = (colorway == .frostWhite)
            cg.setFillColor(isWhite ? rgba(0.84, 0.86, 0.895) : rgba(0.028, 0.030, 0.036))
            cg.fill(CGRect(x: 0, y: 0, width: w, height: h))

            let cx = CGFloat(w) * 0.5
            let cy = CGFloat(h) * 0.5
            let sc = CGFloat(w) * 0.34

            let markColors: [CGColor] = isWhite
                ? [rgba(0.14, 0.40, 0.88), rgba(0.28, 0.56, 0.96), rgba(0.12, 0.34, 0.78)]
                : [rgba(0.76, 0.82, 0.90), rgba(0.96, 0.98, 1.00), rgba(0.62, 0.72, 0.86)]
            let grad = CGGradient(colorsSpace: colorSpace, colors: markColors as CFArray, locations: [0, 0.45, 1])!

            let emblemPath = CGMutablePath()

            // Outer machined hexagon frame
            let outerHexR = sc * 0.96
            let innerHexR = sc * 0.72
            for (idx, r) in [outerHexR, innerHexR].enumerated() {
                let sub = CGMutablePath()
                for k in 0..<6 {
                    let ang = CGFloat(k) * (.pi / 3.0) + (.pi / 2.0)
                    let p = CGPoint(x: cx + cos(ang) * r, y: cy + sin(ang) * r)
                    if k == 0 { sub.move(to: p) } else { sub.addLine(to: p) }
                }
                sub.closeSubpath()
                if idx == 0 {
                    emblemPath.addPath(sub)
                } else {
                    emblemPath.addPath(sub)
                }
            }

            // Fill hexagonal ring using even-odd rule
            cg.saveGState()
            cg.addPath(emblemPath)
            cg.clip(using: .evenOdd)
            cg.drawLinearGradient(
                grad,
                start: CGPoint(x: cx - sc, y: cy + sc),
                end: CGPoint(x: cx + sc, y: cy - sc),
                options: []
            )
            cg.restoreGState()

            // 3 radial cryo-fan spokes + central precision core disc
            let spokePath = CGMutablePath()
            let spokeR0 = sc * 0.24
            let spokeR1 = sc * 0.62
            let halfThick = sc * 0.085
            for k in 0..<3 {
                let ang = CGFloat(k) * (2.0 * .pi / 3.0) + (.pi / 6.0)
                let ux = cos(ang)
                let uy = sin(ang)
                let nx = -uy
                let ny = ux
                let p0 = CGPoint(x: cx + ux * spokeR0 - nx * halfThick, y: cy + uy * spokeR0 - ny * halfThick)
                let p1 = CGPoint(x: cx + ux * spokeR1 - nx * (halfThick * 0.65), y: cy + uy * spokeR1 - ny * (halfThick * 0.65))
                let p2 = CGPoint(x: cx + ux * spokeR1 + nx * (halfThick * 0.65), y: cy + uy * spokeR1 + ny * (halfThick * 0.65))
                let p3 = CGPoint(x: cx + ux * spokeR0 + nx * halfThick, y: cy + uy * spokeR0 + ny * halfThick)
                spokePath.move(to: p0)
                spokePath.addLine(to: p1)
                spokePath.addLine(to: p2)
                spokePath.addLine(to: p3)
                spokePath.closeSubpath()
            }
            let coreR = sc * 0.21
            spokePath.addEllipse(in: CGRect(x: cx - coreR, y: cy - coreR, width: coreR * 2, height: coreR * 2))

            cg.saveGState()
            cg.addPath(spokePath)
            cg.clip()
            cg.drawLinearGradient(
                grad,
                start: CGPoint(x: cx - sc * 0.7, y: cy + sc * 0.7),
                end: CGPoint(x: cx + sc * 0.7, y: cy - sc * 0.7),
                options: []
            )
            cg.restoreGState()
        }
    }

    /// 512x1024 Flush Side Carbon Plate Texture (`MACOOL` / `CRYO`).
    private static func generateSidePlateTexture(colorway: CoolerColorway, isRightSide: Bool) -> CGImage {
        let w = 512
        let h = 1024
        let baseCarbon = generateCarbonWeaveDiffuse(colorway: colorway, halfCells: 18, size: w)
        let isWhite = (colorway == .frostWhite)

        return makeCGImage(width: w, height: h) { cg, width, height in
            cg.draw(baseCarbon, in: CGRect(x: 0, y: 0, width: width, height: height / 2))
            cg.draw(baseCarbon, in: CGRect(x: 0, y: height / 2, width: width, height: height / 2))

            let inkRGB: (CGFloat, CGFloat, CGFloat, CGFloat) = isWhite
                ? (0.14, 0.44, 0.90, 0.98)
                : (0.88, 0.91, 0.96, 0.96)
            let inkColor = rgba(inkRGB.0, inkRGB.1, inkRGB.2, inkRGB.3)
            let barColor = rgba(inkRGB.0, inkRGB.1, inkRGB.2, inkRGB.3 * 0.75)
            let subColor = rgba(inkRGB.0, inkRGB.1, inkRGB.2, inkRGB.3 * 0.78)

            let s = CGFloat(width) / 1024.0
            cg.saveGState()
            cg.translateBy(x: CGFloat(width) * 0.5, y: CGFloat(height) * 0.5)
            cg.rotate(by: isRightSide ? .pi / 2.0 : -.pi / 2.0)
            cg.scaleBy(x: 1.32 * s, y: 0.92 * s)

            let mainText = isRightSide ? "MACOOL" : "CRYO"
            let subText = isRightSide ? "ACTIVE CRYO COOLER" : "PRECISION THERMAL"

            cg.setStrokeColor(barColor)
            cg.setLineWidth(11)
            let barInner: CGFloat = isRightSide ? 390 : 285
            let barOuter: CGFloat = 575
            cg.move(to: CGPoint(x: -barOuter, y: 36))
            cg.addLine(to: CGPoint(x: -barInner, y: 36))
            cg.move(to: CGPoint(x: barInner, y: 36))
            cg.addLine(to: CGPoint(x: barOuter, y: 36))
            cg.strokePath()

            drawCoreTextCentered(
                cg: cg,
                text: mainText,
                font: NSFont.monospacedSystemFont(ofSize: 122, weight: .bold),
                color: inkColor,
                kern: 24.0,
                centerX: 10,
                bottomY: -18
            )

            drawCoreTextCentered(
                cg: cg,
                text: subText,
                font: NSFont.monospacedSystemFont(ofSize: 30, weight: .semibold),
                color: subColor,
                kern: 7.0,
                centerX: 0,
                bottomY: -92
            )

            cg.restoreGState()
        }
    }

    private static func generateBackColdPlateTexture(colorway: CoolerColorway) -> CGImage {
        let size = 512
        let isWhite = (colorway == .frostWhite)
        return makeCGImage(width: size, height: size) { cg, w, _ in
            let designSize: CGFloat = 1024.0
            let s = CGFloat(w) / designSize
            cg.saveGState()
            cg.scaleBy(x: s, y: s)

            let cx = designSize * 0.5
            let cy = designSize * 0.5
            let baseColor = isWhite ? rgba(0.72, 0.75, 0.79) : rgba(0.10, 0.11, 0.13)
            let centerColor = isWhite ? rgba(0.79, 0.82, 0.86) : rgba(0.15, 0.165, 0.19)
            cg.setFillColor(baseColor)
            cg.fill(CGRect(x: 0, y: 0, width: designSize, height: designSize))

            let padGrad = CGGradient(
                colorsSpace: colorSpace,
                colors: [centerColor, baseColor] as CFArray,
                locations: [0, 1]
            )!
            cg.drawRadialGradient(
                padGrad,
                startCenter: CGPoint(x: cx, y: cy),
                startRadius: 0,
                endCenter: CGPoint(x: cx, y: cy),
                endRadius: 480,
                options: []
            )

            let ringColor = isWhite ? rgba(0.52, 0.56, 0.62, 0.85) : rgba(0.26, 0.29, 0.34, 0.85)
            cg.setStrokeColor(ringColor)
            cg.setLineWidth(6)
            cg.strokeEllipse(in: CGRect(x: cx - 425, y: cy - 425, width: 850, height: 850))
            cg.setLineWidth(3)
            cg.strokeEllipse(in: CGRect(x: cx - 320, y: cy - 320, width: 640, height: 640))

            let textRGB: (CGFloat, CGFloat, CGFloat) = isWhite ? (0.30, 0.34, 0.40) : (0.62, 0.66, 0.72)

            drawCoreTextCentered(
                cg: cg,
                text: "MACOOL",
                font: NSFont.systemFont(ofSize: 48, weight: .bold),
                color: rgba(textRGB.0, textRGB.1, textRGB.2, 0.92),
                kern: 12.0,
                centerX: cx,
                bottomY: cy + 32
            )

            drawCoreTextCentered(
                cg: cg,
                text: "ACTIVE TEC · 37W MAX",
                font: NSFont.monospacedSystemFont(ofSize: 23, weight: .semibold),
                color: rgba(textRGB.0, textRGB.1, textRGB.2, 0.74),
                kern: 2.8,
                centerX: cx,
                bottomY: cy - 22
            )

            drawCoreTextCentered(
                cg: cg,
                text: "1640mm² CRYO TEC · N52 MAGNETIC",
                font: NSFont.monospacedSystemFont(ofSize: 17, weight: .medium),
                color: rgba(textRGB.0, textRGB.1, textRGB.2, 0.60),
                kern: 1.8,
                centerX: cx,
                bottomY: cy - 70
            )
            cg.restoreGState()
        }
    }

    /// Deeply saturated full-spectrum rainbow emission map with inner-to-outer optical depth gradient (256x256).
    private static func generateRGBRingEmissionMap() -> CGImage {
        let size = 256
        let bpr = size * 4
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let ctx = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: bpr,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        )!
        let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
        let invSize = 1.0 / Double(size)

        for y in 0..<size {
            let dy = Double(y) * invSize - 0.5
            let rowOffset = y * bpr
            for x in 0..<size {
                let dx = Double(x) * invSize - 0.5
                let rad = hypot(dx, dy)
                let angle = atan2(dy, dx)
                var hue = ((angle + .pi * 0.52) / (2.0 * .pi)).truncatingRemainder(dividingBy: 1.0)
                if hue < 0 { hue += 1.0 }
                let (hr, hg, hb) = hsvToRGB(h: hue, s: 1.0, v: 1.0)

                let radialProfile = max(0.35, min(1.18, 1.24 - max(0, rad - 0.37) * 4.2))
                let idx = rowOffset + x * 4
                data[idx + 0] = UInt8(clamping: Int(min(1.0, hr * radialProfile) * 255.0))
                data[idx + 1] = UInt8(clamping: Int(min(1.0, hg * radialProfile) * 255.0))
                data[idx + 2] = UInt8(clamping: Int(min(1.0, hb * radialProfile) * 255.0))
                data[idx + 3] = 255
            }
        }
        return ctx.makeImage()!
    }

    private static func hsvToRGB(h: Double, s: Double, v: Double) -> (Double, Double, Double) {
        let i = Int(floor(h * 6.0))
        let f = h * 6.0 - Double(i)
        let p = v * (1.0 - s)
        let q = v * (1.0 - f * s)
        let t = v * (1.0 - (1.0 - f) * s)
        switch i % 6 {
        case 0: return (v, t, p)
        case 1: return (q, v, p)
        case 2: return (p, v, t)
        case 3: return (p, q, v)
        case 4: return (t, p, v)
        default: return (v, p, q)
        }
    }

    /// 1024x512 commercial studio softbox environment map.
    private static func generateStudioSoftboxEnvironment() -> CGImage {
        let w = 1024
        let h = 512
        return makeCGImage(width: w, height: h) { cg, _, height in
            let bgGrad = CGGradient(
                colorsSpace: colorSpace,
                colors: [
                    gray(0.05),
                    gray(0.11),
                    gray(0.17),
                    gray(0.08),
                ] as CFArray,
                locations: [0.0, 0.35, 0.68, 1.0]
            )!
            cg.drawLinearGradient(
                bgGrad,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: 0, y: height),
                options: []
            )

            drawSoftbox(cg, rect: CGRect(x: 120, y: 330, width: 290, height: 95), color: gray(0.92), blur: 32, cornerRadius: 20)
            drawSoftbox(cg, rect: CGRect(x: 460, y: 380, width: 140, height: 47.5), color: gray(1.0), blur: 12, cornerRadius: 20)
            drawSoftbox(cg, rect: CGRect(x: 660, y: 230, width: 170, height: 160), color: rgba(0.78, 0.86, 0.98, 0.85), blur: 29, cornerRadius: 20)
            drawSoftbox(cg, rect: CGRect(x: 210, y: 75, width: 210, height: 55), color: rgba(0.70, 0.78, 0.92, 0.58), blur: 26, cornerRadius: 20)
        }
    }

    private static func drawSoftbox(_ cg: CGContext, rect: CGRect, color: CGColor, blur: CGFloat, cornerRadius: CGFloat) {
        cg.saveGState()
        cg.setShadow(offset: .zero, blur: blur, color: color)
        cg.setFillColor(color)
        cg.addPath(CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
        cg.fillPath()
        cg.restoreGState()
    }
}

// MARK: - RedMagic Cooler 8 Pro Production Studio PBR Scene Rig

final class Cooler8ProSceneRig {
    static let heroYaw: CGFloat = -0.53
    static let heroPitch: CGFloat = 0.045

    let scene: SCNScene
    let productRoot: SCNNode
    let fanRotorNode: SCNNode
    let cameraNode: SCNNode

    // Studio Light Nodes
    private let keyLightNode = SCNNode()
    private let rimLightNode = SCNNode()
    private let fillLightNode = SCNNode()

    // PBR Materials
    private let outerFrameMat = SCNMaterial()
    private let darkSeamMat = SCNMaterial()
    private let carbonFaceMat = SCNMaterial()
    private let rightSidePlateMat = SCNMaterial()
    private let leftSidePlateMat = SCNMaterial()
    private let heatsinkFinMat = SCNMaterial()
    private let innerChamberFinMat = SCNMaterial()
    private let fanChamberFloorMat = SCNMaterial()
    private let innerBezelMat = SCNMaterial()
    private let grilleMat = SCNMaterial()
    private let fanBladeMat = SCNMaterial()
    private let centerCapMat = SCNMaterial()
    private let prismTeethMat = SCNMaterial()
    private let acrylicLensMat = SCNMaterial()
    private let rgbDiffuserMat = SCNMaterial()
    private let backPlateMat = SCNMaterial()
    private let metallicAccentMat = SCNMaterial()

    // 8 Perimeter SMD RGB Chamber Lights at r = 1.88
    private var chamberLights: [(node: SCNNode, light: SCNLight, baseHue: Double)] = []
    private let fanChamberLightMask: Int = 1 << 2
    private let studioLightMask: Int = 1 << 0

    // Shared session textures
    private let sharedTextures: Cooler3DTextureCache.SharedTextures

    // Current rig state
    private(set) var currentColorway: CoolerColorway
    private(set) var currentColorScheme: ColorScheme = .dark
    private(set) var isLowPowerMode: Bool = false

    // Material-binding caches to avoid redundant per-frame texture rebinds
    private var lastAppliedRGBMode: RGBPresetKind?
    private var lastAppliedSolidKey: UInt32 = 0
    private var lastAppliedSolidColor: NSColor?
    private var lastAppliedDiablo: Bool = false

    // Physical dimensions (1 unit = 10mm -> 63.5mm W x 71.0mm H x 30.5mm D)
    private let halfW: CGFloat = 3.175
    private let halfH: CGFloat = 3.550
    private let halfD: CGFloat = 1.525
    private let cornerR: CGFloat = 1.78

    init(initialColorway: CoolerColorway = .carbonBlack) {
        self.scene = SCNScene()
        self.productRoot = SCNNode()
        self.fanRotorNode = SCNNode()
        self.cameraNode = SCNNode()
        self.currentColorway = initialColorway
        self.sharedTextures = Cooler3DTextureCache.sharedTextures()

        setupEnvironmentAndLights()
        buildCoolerHierarchy()
        setupCamera()
        setLowPowerMode(false)
        applyColorway(initialColorway)
        applyRGB(
            mode: .rainbow,
            color: NSColor(calibratedRed: 0.0, green: 0.76, blue: 1.0, alpha: 1.0),
            phaseRad: 0,
            brightness: 1.12,
            isDiablo: false
        )
    }

    // MARK: - Studio Lighting & Camera Setup

    private func setupEnvironmentAndLights() {
        scene.background.contents = NSColor.clear
        scene.lightingEnvironment.contents = sharedTextures.studioEnvironment
        scene.lightingEnvironment.intensity = 0.92

        // Key studio directional light with crisp contact shadow map
        let keyLight = SCNLight()
        keyLight.type = .directional
        keyLight.intensity = 580
        keyLight.color = NSColor(calibratedRed: 1.0, green: 0.99, blue: 0.98, alpha: 1)
        keyLight.castsShadow = true
        keyLight.shadowMode = .deferred
        keyLight.shadowSampleCount = 16
        keyLight.shadowRadius = 2.2
        keyLight.shadowBias = 0.008
        keyLight.orthographicScale = 5.2
        keyLight.zNear = 1.0
        keyLight.zFar = 25.0
        keyLight.shadowColor = NSColor.black.withAlphaComponent(0.46)
        keyLight.categoryBitMask = studioLightMask | fanChamberLightMask
        keyLightNode.light = keyLight
        keyLightNode.position = SCNVector3(-5.5, 6.2, 10.0)
        keyLightNode.look(at: SCNVector3(0, 0, 0))
        scene.rootNode.addChildNode(keyLightNode)

        // Cool right-side rim studio strip
        let rimLight = SCNLight()
        rimLight.type = .directional
        rimLight.intensity = 520
        rimLight.color = NSColor(calibratedRed: 0.92, green: 0.96, blue: 1.0, alpha: 1)
        rimLight.categoryBitMask = studioLightMask | fanChamberLightMask
        rimLightNode.light = rimLight
        rimLightNode.eulerAngles = SCNVector3(-0.12, -0.92, 0)
        scene.rootNode.addChildNode(rimLightNode)

        // Soft left-side fill angled away from front mirror axis
        let fillLight = SCNLight()
        fillLight.type = .directional
        fillLight.intensity = 150
        fillLight.color = NSColor(calibratedRed: 0.92, green: 0.94, blue: 0.98, alpha: 1)
        fillLight.categoryBitMask = studioLightMask | fanChamberLightMask
        fillLightNode.light = fillLight
        fillLightNode.eulerAngles = SCNVector3(0.24, 1.15, 0)
        scene.rootNode.addChildNode(fillLightNode)
    }

    private func setupCamera() {
        let cam = SCNCamera()
        cam.fieldOfView = 28.5
        cam.zNear = 2.0
        cam.zFar = 45.0
        cam.wantsHDR = true
        cam.exposureOffset = -0.02
        cam.bloomIntensity = 0.28
        cam.bloomThreshold = 1.08
        cam.bloomBlurRadius = 8.5
        cam.wantsExposureAdaptation = false

        // Native Metal Screen-Space Ambient Occlusion (SSAO)
        cam.screenSpaceAmbientOcclusionIntensity = 0.95
        cam.screenSpaceAmbientOcclusionRadius = 0.16
        cam.screenSpaceAmbientOcclusionBias = 0.015
        cam.screenSpaceAmbientOcclusionDepthThreshold = 0.12
        cam.screenSpaceAmbientOcclusionNormalThreshold = 0.25

        cameraNode.camera = cam
        cameraNode.position = SCNVector3(0, 0, 19.6)
        scene.rootNode.addChildNode(cameraNode)
    }

    // MARK: - Power & Appearance Controls

    /// Switches between Full Studio Quality (SSAO + contact shadows + richer bloom) and
    /// Low-Power Mode (SSAO disabled + shadow map off + lighter bloom) to cut Metal GPU load.
    func setLowPowerMode(_ enabled: Bool) {
        isLowPowerMode = enabled
        guard let cam = cameraNode.camera else { return }

        if enabled {
            cam.screenSpaceAmbientOcclusionIntensity = 0.0
            cam.bloomIntensity = 0.14
            keyLightNode.light?.castsShadow = false
        } else {
            cam.screenSpaceAmbientOcclusionIntensity = 0.95
            cam.bloomIntensity = 0.28
            keyLightNode.light?.castsShadow = true
        }

        let anisotropy: CGFloat = enabled ? 4.0 : 8.0
        carbonFaceMat.diffuse.maxAnisotropy = anisotropy
        carbonFaceMat.normal.maxAnisotropy = anisotropy
        rightSidePlateMat.diffuse.maxAnisotropy = anisotropy
        leftSidePlateMat.diffuse.maxAnisotropy = anisotropy
        centerCapMat.diffuse.maxAnisotropy = anisotropy
        backPlateMat.diffuse.maxAnisotropy = anisotropy
    }

    /// Subtly adapts studio exposure & fill balance for macOS Light Mode vs Dark Mode cards
    /// so Frost White never washes out on bright glass and Carbon Black keeps tactile depth.
    func applyColorScheme(_ colorScheme: ColorScheme) {
        currentColorScheme = colorScheme
        updateLightingForAppearance()
    }

    private func updateLightingForAppearance() {
        guard let cam = cameraNode.camera else { return }

        switch (currentColorScheme, currentColorway) {
        case (.light, .frostWhite):
            // Slight contrast tightening prevents white chassis highlights from blending into light cards
            cam.exposureOffset = -0.10
            scene.lightingEnvironment.intensity = 0.85
            keyLightNode.light?.intensity = 550
            rimLightNode.light?.intensity = 495
            fillLightNode.light?.intensity = 115
        case (.light, .carbonBlack):
            // Slight fill lift preserves weave legibility against bright surrounding surfaces
            cam.exposureOffset = -0.01
            scene.lightingEnvironment.intensity = 0.96
            keyLightNode.light?.intensity = 600
            rimLightNode.light?.intensity = 540
            fillLightNode.light?.intensity = 170
        case (.dark, _):
            // Exact studio v4 calibration
            cam.exposureOffset = -0.02
            scene.lightingEnvironment.intensity = 0.92
            keyLightNode.light?.intensity = 580
            rimLightNode.light?.intensity = 520
            fillLightNode.light?.intensity = 150
        @unknown default:
            cam.exposureOffset = -0.02
            scene.lightingEnvironment.intensity = 0.92
            keyLightNode.light?.intensity = 580
            rimLightNode.light?.intensity = 520
            fillLightNode.light?.intensity = 150
        }
    }

    // MARK: - Product Hierarchy Construction

    private func buildCoolerHierarchy() {
        scene.rootNode.addChildNode(productRoot)

        // 1. Front Smooth-Filleted Squircle Perimeter Frame Ring
        let frontRimGeo = buildSmoothSquircleFrameRing(
            outerHalfW: halfW,
            outerHalfH: halfH,
            outerCornerR: cornerR,
            innerHalfW: halfW - 0.22,
            innerHalfH: halfH - 0.22,
            innerCornerR: cornerR - 0.20,
            zBack: halfD - 0.42,
            zFront: halfD,
            bevel: 0.16
        )
        frontRimGeo.materials = [outerFrameMat]
        let frontRimNode = SCNNode(geometry: frontRimGeo)
        frontRimNode.categoryBitMask = studioLightMask
        productRoot.addChildNode(frontRimNode)

        // Recessed shadow-seam backing under the carbon faceplate perimeter
        let seamGeo = buildSquircleFrameRingSimple(
            outerHalfW: halfW - 0.20,
            outerHalfH: halfH - 0.20,
            outerCornerR: cornerR - 0.18,
            innerHalfW: halfW - 0.30,
            innerHalfH: halfH - 0.30,
            innerCornerR: cornerR - 0.28,
            zPos: halfD - 0.10
        )
        seamGeo.materials = [darkSeamMat]
        let seamNode = SCNNode(geometry: seamGeo)
        seamNode.categoryBitMask = studioLightMask
        productRoot.addChildNode(seamNode)

        // 2. Back Outer Chamfered Shell
        let backShellGeo = buildBeveledSquircleSolid(
            halfW: halfW,
            halfH: halfH,
            cornerR: cornerR,
            zBack: -halfD,
            zFront: -halfD + 0.44,
            bevel: 0.16
        )
        backShellGeo.materials = [outerFrameMat]
        let backShellNode = SCNNode(geometry: backShellGeo)
        backShellNode.categoryBitMask = studioLightMask
        productRoot.addChildNode(backShellNode)

        // 3. Sculpted Side Flanks (with recessed pocket for flush carbon plates & wide corner vents)
        let flanksGeo = buildSculptedSideFlanks(
            halfW: halfW,
            halfH: halfH,
            cornerR: cornerR,
            zBack: -halfD + 0.38,
            zFront: halfD - 0.36,
            flankMaxY: 1.54,
            centerBridgeHalfX: 0.80
        )
        flanksGeo.materials = [outerFrameMat]
        let flanksNode = SCNNode(geometry: flanksGeo)
        flanksNode.categoryBitMask = studioLightMask
        productRoot.addChildNode(flanksNode)

        // 4. Recessed Aero Corner Vent Louvers
        let louversGeo = buildAeroVentLouvers(
            halfW: halfW,
            halfH: halfH,
            cornerR: cornerR,
            zLevels: [-0.34, 0.30],
            barThicknessZ: 0.095,
            radialDepth: 0.11,
            yCutMin: 1.46,
            xCenterBridgeHalf: 0.76
        )
        louversGeo.materials = [outerFrameMat]
        let louversNode = SCNNode(geometry: louversGeo)
        louversNode.categoryBitMask = studioLightMask
        productRoot.addChildNode(louversNode)

        // 5. Flush-Recessed Chamfered Octagonal Carbon Side Plates (`COOLER` on +X, `WIN` on -X)
        let rightPlateGeo = buildFlushSideCarbonPlate(isRightSide: true, halfW: halfW)
        rightPlateGeo.materials = [rightSidePlateMat]
        let rightPlateNode = SCNNode(geometry: rightPlateGeo)
        rightPlateNode.categoryBitMask = studioLightMask
        productRoot.addChildNode(rightPlateNode)

        let leftPlateGeo = buildFlushSideCarbonPlate(isRightSide: false, halfW: halfW)
        leftPlateGeo.materials = [leftSidePlateMat]
        let leftPlateNode = SCNNode(geometry: leftPlateGeo)
        leftPlateNode.categoryBitMask = studioLightMask
        productRoot.addChildNode(leftPlateNode)

        // 6. Front 2x2 Twill Carbon-Fiber Faceplate
        let faceplateGeo = buildCarbonFaceplate(
            halfW: halfW - 0.235,
            halfH: halfH - 0.235,
            cornerR: cornerR - 0.215,
            holeRadius: 2.67,
            zBack: halfD - 0.40,
            zFront: halfD - 0.055
        )
        faceplateGeo.materials = [carbonFaceMat]
        let faceplateNode = SCNNode(geometry: faceplateGeo)
        faceplateNode.categoryBitMask = studioLightMask
        productRoot.addChildNode(faceplateNode)

        // 7. Internal 3D Through-Airflow Aluminum Heatsink Fin Array (52 static fins merged into 2 draw calls)
        let finStackNode = SCNNode()
        var outerFinsBuilder = MeshBuilder()
        var innerFinsBuilder = MeshBuilder()
        let finCount = 31
        let finSpanX: CGFloat = 5.76
        for i in 0..<finCount {
            let t = CGFloat(i) / CGFloat(finCount - 1) - 0.5
            let fx = t * finSpanX
            let normX = abs(fx) / (halfW - 0.14)
            let maxY = (halfH - 0.15) * pow(max(0.04, 1.0 - pow(min(0.985, normX), 3.5)), 1.0 / 3.5)

            outerFinsBuilder.addBox(
                center: SCNVector3(fx, 0, -0.04),
                width: 0.052,
                height: maxY * 2.0,
                length: 1.72
            )

            if abs(fx) < 1.95 {
                let innerH = sqrt(max(0.1, 2.02 * 2.02 - fx * fx)) * 1.94
                innerFinsBuilder.addBox(
                    center: SCNVector3(fx, 0, halfD - 1.02),
                    width: 0.032,
                    height: innerH,
                    length: 0.24
                )
            }
        }

        let outerFinsGeo = outerFinsBuilder.build()
        outerFinsGeo.materials = [heatsinkFinMat]
        let outerFinsNode = SCNNode(geometry: outerFinsGeo)
        outerFinsNode.categoryBitMask = studioLightMask
        finStackNode.addChildNode(outerFinsNode)

        let innerFinsGeo = innerFinsBuilder.build()
        innerFinsGeo.materials = [innerChamberFinMat]
        let innerFinsNode = SCNNode(geometry: innerFinsGeo)
        innerFinsNode.categoryBitMask = studioLightMask | fanChamberLightMask
        finStackNode.addChildNode(innerFinsNode)

        let cavityFloor = SCNCylinder(radius: 2.24, height: 0.12)
        cavityFloor.radialSegmentCount = 64
        cavityFloor.materials = [fanChamberFloorMat]
        let cavityNode = SCNNode(geometry: cavityFloor)
        cavityNode.eulerAngles.x = .pi / 2.0
        cavityNode.position = SCNVector3(0, 0, halfD - 1.18)
        cavityNode.categoryBitMask = studioLightMask | fanChamberLightMask
        finStackNode.addChildNode(cavityNode)
        productRoot.addChildNode(finStackNode)

        // 8. Outer Stepped Circular Bezel Collar
        let outerRingGeo = buildCircularSteppedRing(
            rIn: 2.60,
            rOut: 2.71,
            zBack: halfD - 0.36,
            zFront: halfD + 0.01,
            bevel: 0.03
        )
        outerRingGeo.materials = [innerBezelMat]
        let outerRingNode = SCNNode(geometry: outerRingGeo)
        outerRingNode.categoryBitMask = studioLightMask
        productRoot.addChildNode(outerRingNode)

        // 9. Optical RGB Ring Assembly (3 Physical Layers)
        let diffuserGeo = buildCircularSteppedRing(
            rIn: 2.10,
            rOut: 2.60,
            zBack: halfD - 0.56,
            zFront: halfD - 0.16,
            bevel: 0.02
        )
        diffuserGeo.materials = [rgbDiffuserMat]
        let diffuserNode = SCNNode(geometry: diffuserGeo)
        diffuserNode.categoryBitMask = studioLightMask
        productRoot.addChildNode(diffuserNode)

        let innerGlowGeo = buildPolarInnerWall(radius: 2.08, zBack: halfD - 0.96, zFront: halfD - 0.16)
        innerGlowGeo.materials = [rgbDiffuserMat]
        let innerGlowNode = SCNNode(geometry: innerGlowGeo)
        innerGlowNode.categoryBitMask = studioLightMask
        productRoot.addChildNode(innerGlowNode)

        let teethGeo = buildCastellatedPrismTeethRing(
            rIn: 2.14,
            rOut: 2.42,
            zBase: halfD - 0.145,
            toothHeight: 0.068,
            teeth: 72
        )
        teethGeo.materials = [prismTeethMat]
        let teethNode = SCNNode(geometry: teethGeo)
        teethNode.renderingOrder = 8
        teethNode.categoryBitMask = studioLightMask
        productRoot.addChildNode(teethNode)

        let lensGeo = buildSmoothCrystalAcrylicLens(
            rIn: 2.13,
            rOut: 2.60,
            zFront: halfD - 0.045
        )
        lensGeo.materials = [acrylicLensMat]
        let lensNode = SCNNode(geometry: lensGeo)
        lensNode.renderingOrder = 12
        lensNode.categoryBitMask = studioLightMask
        productRoot.addChildNode(lensNode)

        // 10. Inner 4-Tab Stepped Honeycomb Retention Bezel
        let retentionRingGeo = buildCircularSteppedRing(
            rIn: 2.04,
            rOut: 2.15,
            zBack: halfD - 0.34,
            zFront: halfD - 0.015,
            bevel: 0.025,
            notchedTabs: true
        )
        retentionRingGeo.materials = [grilleMat]
        let retentionNode = SCNNode(geometry: retentionRingGeo)
        retentionNode.categoryBitMask = studioLightMask | fanChamberLightMask
        productRoot.addChildNode(retentionNode)

        // 11. Smooth-Shaded 11-Blade Semi-Translucent Smoked Turbine Fan
        let fanGeo = buildSmooth11BladeTurbineFan(hubR: 0.75, tipR: 2.00, bladeCount: 11)
        fanGeo.materials = [fanBladeMat]
        fanRotorNode.geometry = fanGeo
        fanRotorNode.position = SCNVector3(0, 0, halfD - 0.64)
        fanRotorNode.castsShadow = true
        fanRotorNode.categoryBitMask = studioLightMask | fanChamberLightMask
        productRoot.addChildNode(fanRotorNode)

        // 12. 3-Faceted Beveled Truncated-Hexagonal Honeycomb Grille
        let grilleGeo = buildBeveledTruncatedHexGrille(
            innerCapR: 0.77,
            outerRingR: 2.06,
            zBack: halfD - 0.145,
            zFront: halfD - 0.048
        )
        grilleGeo.materials = [grilleMat]
        let grilleNode = SCNNode(geometry: grilleGeo)
        grilleNode.castsShadow = true
        grilleNode.categoryBitMask = studioLightMask | fanChamberLightMask
        productRoot.addChildNode(grilleNode)

        // 13. Precision Watch-Bezel Center Hub Cap
        let capGeo = buildPrecisionCenterCap(radius: 0.80, height: 0.21)
        capGeo.materials = [centerCapMat]
        let capNode = SCNNode(geometry: capGeo)
        capNode.position = SCNVector3(0, 0, halfD - 0.16)
        capNode.castsShadow = true
        capNode.categoryBitMask = studioLightMask
        productRoot.addChildNode(capNode)

        // 14. Rear Magnetic Silicone TEC Cold Plate + Brushed Metallic Ring
        let backDiscGeo = buildRearColdPlateDisc(radius: 2.48, zPos: -halfD - 0.04)
        backDiscGeo.materials = [backPlateMat]
        let backDiscNode = SCNNode(geometry: backDiscGeo)
        backDiscNode.categoryBitMask = studioLightMask
        productRoot.addChildNode(backDiscNode)

        let backTrimRing = SCNTorus(ringRadius: 2.50, pipeRadius: 0.055)
        backTrimRing.ringSegmentCount = 96
        backTrimRing.pipeSegmentCount = 20
        backTrimRing.materials = [metallicAccentMat]
        let backTrimNode = SCNNode(geometry: backTrimRing)
        backTrimNode.eulerAngles.x = .pi / 2.0
        backTrimNode.position = SCNVector3(0, 0, -halfD - 0.01)
        backTrimNode.categoryBitMask = studioLightMask
        productRoot.addChildNode(backTrimNode)

        // 15. Bottom USB-C Port & Top Tactile Power Button
        buildPortsAndButtons()

        // 16. 8 Perimeter SMD RGB Chamber Lights at r = 1.88
        let ringLightCount = 8
        let lightR: CGFloat = 1.88
        for k in 0..<ringLightCount {
            let theta = Double(k) / Double(ringLightCount) * 2.0 * .pi
            var baseHue = ((-theta + .pi * 0.52) / (2.0 * .pi)).truncatingRemainder(dividingBy: 1.0)
            if baseHue < 0 { baseHue += 1.0 }

            let light = SCNLight()
            light.type = .omni
            light.intensity = 290
            light.attenuationStartDistance = 0.08
            light.attenuationEndDistance = 1.52
            light.attenuationFalloffExponent = 2.2
            light.categoryBitMask = fanChamberLightMask

            let node = SCNNode()
            node.light = light
            node.position = SCNVector3(CGFloat(cos(theta)) * lightR, CGFloat(sin(theta)) * lightR, halfD - 0.48)
            productRoot.addChildNode(node)
            chamberLights.append((node, light, baseHue))
        }

        setHeroPose()
    }

    private func buildPortsAndButtons() {
        let usbHousing = SCNBox(width: 0.94, height: 0.14, length: 0.38, chamferRadius: 0.15)
        usbHousing.materials = [metallicAccentMat]
        let usbNode = SCNNode(geometry: usbHousing)
        usbNode.position = SCNVector3(0, -halfH + 0.03, -0.05)
        usbNode.categoryBitMask = studioLightMask
        productRoot.addChildNode(usbNode)

        let usbCavity = SCNBox(width: 0.78, height: 0.16, length: 0.25, chamferRadius: 0.10)
        usbCavity.materials = [darkSeamMat]
        let usbCavityNode = SCNNode(geometry: usbCavity)
        usbCavityNode.position = SCNVector3(0, -halfH + 0.01, -0.05)
        usbCavityNode.categoryBitMask = studioLightMask
        productRoot.addChildNode(usbCavityNode)

        let btnGeo = SCNBox(width: 0.76, height: 0.12, length: 0.32, chamferRadius: 0.08)
        btnGeo.materials = [metallicAccentMat]
        let btnNode = SCNNode(geometry: btnGeo)
        btnNode.position = SCNVector3(0, halfH - 0.01, 0.05)
        btnNode.categoryBitMask = studioLightMask
        productRoot.addChildNode(btnNode)
    }

    func setHeroPose() {
        productRoot.eulerAngles = SCNVector3(Self.heroPitch, Self.heroYaw, 0.0)
    }

    // MARK: - Live Studio Material Calibration (暗夜黑 <-> 霜月白)

    func applyColorway(_ colorway: CoolerColorway) {
        currentColorway = colorway
        let isWhite = (colorway == .frostWhite)
        let cwTex = Cooler3DTextureCache.textures(for: colorway)
        let anisotropy: CGFloat = isLowPowerMode ? 4.0 : 8.0

        // Seam shadow groove material
        darkSeamMat.lightingModel = .physicallyBased
        darkSeamMat.diffuse.contents = isWhite
            ? NSColor(calibratedRed: 0.45, green: 0.48, blue: 0.54, alpha: 1)
            : NSColor(calibratedWhite: 0.015, alpha: 1)
        darkSeamMat.roughness.contents = 0.85

        // 1. Satin Matte Anodized / Molded Outer Frame & Aero Louvers
        outerFrameMat.lightingModel = .physicallyBased
        outerFrameMat.diffuse.contents = isWhite
            ? NSColor(calibratedRed: 0.90, green: 0.915, blue: 0.935, alpha: 1)
            : NSColor(calibratedRed: 0.085, green: 0.092, blue: 0.106, alpha: 1)
        outerFrameMat.metalness.contents = isWhite ? 0.03 : 0.18
        outerFrameMat.roughness.contents = isWhite ? 0.48 : 0.46
        outerFrameMat.clearCoat.contents = 0.06

        // 2. True 2x2 Twill Carbon Fiber Front Faceplate
        carbonFaceMat.lightingModel = .physicallyBased
        carbonFaceMat.diffuse.contents = cwTex.carbonDiffuse
        carbonFaceMat.diffuse.mipFilter = .linear
        carbonFaceMat.diffuse.maxAnisotropy = anisotropy
        carbonFaceMat.normal.contents = sharedTextures.carbonNormal
        carbonFaceMat.normal.mipFilter = .linear
        carbonFaceMat.normal.maxAnisotropy = anisotropy
        carbonFaceMat.normal.intensity = isWhite ? 0.24 : 0.34
        carbonFaceMat.metalness.contents = isWhite ? 0.06 : 0.24
        carbonFaceMat.roughness.contents = isWhite ? 0.34 : 0.28
        carbonFaceMat.clearCoat.contents = isWhite ? 0.20 : 0.26
        carbonFaceMat.clearCoatRoughness.contents = 0.36

        // 3. Flush-Recessed Carbon Branded Side Plates (`COOLER` / `WIN`)
        for (mat, tex) in [(rightSidePlateMat, cwTex.rightSidePlate), (leftSidePlateMat, cwTex.leftSidePlate)] {
            mat.lightingModel = .physicallyBased
            mat.diffuse.contents = tex
            mat.diffuse.mipFilter = .linear
            mat.diffuse.maxAnisotropy = anisotropy
            mat.normal.contents = sharedTextures.carbonNormal
            mat.normal.intensity = 0.20
            mat.metalness.contents = isWhite ? 0.05 : 0.22
            mat.roughness.contents = 0.34
            mat.clearCoat.contents = 0.20
            mat.clearCoatRoughness.contents = 0.36
        }

        // 4. Outer Corner Vent Heatsink Fins (Cobalt/Sapphire Blue on Frost White)
        heatsinkFinMat.lightingModel = .physicallyBased
        heatsinkFinMat.diffuse.contents = isWhite
            ? NSColor(calibratedRed: 0.06, green: 0.36, blue: 0.95, alpha: 1)
            : NSColor(calibratedRed: 0.13, green: 0.145, blue: 0.175, alpha: 1)
        heatsinkFinMat.metalness.contents = 0.84
        heatsinkFinMat.roughness.contents = isWhite ? 0.24 : 0.32

        innerChamberFinMat.lightingModel = .physicallyBased
        innerChamberFinMat.diffuse.contents = isWhite
            ? NSColor(calibratedRed: 0.10, green: 0.32, blue: 0.78, alpha: 1)
            : NSColor(calibratedRed: 0.12, green: 0.14, blue: 0.17, alpha: 1)
        innerChamberFinMat.metalness.contents = 0.80
        innerChamberFinMat.roughness.contents = 0.28

        fanChamberFloorMat.lightingModel = .physicallyBased
        fanChamberFloorMat.diffuse.contents = NSColor(calibratedWhite: 0.025, alpha: 1)
        fanChamberFloorMat.roughness.contents = 0.65

        // 5. Machined Outer RGB Bezel Collar
        innerBezelMat.lightingModel = .physicallyBased
        innerBezelMat.diffuse.contents = isWhite
            ? NSColor(calibratedRed: 0.76, green: 0.79, blue: 0.84, alpha: 1)
            : NSColor(calibratedRed: 0.055, green: 0.060, blue: 0.072, alpha: 1)
        innerBezelMat.metalness.contents = isWhite ? 0.18 : 0.52
        innerBezelMat.roughness.contents = 0.26

        // 6. 3-Faceted Beveled Truncated-Hex Honeycomb Grille
        grilleMat.lightingModel = .physicallyBased
        grilleMat.diffuse.contents = isWhite
            ? NSColor(calibratedRed: 0.075, green: 0.082, blue: 0.098, alpha: 1)
            : NSColor(calibratedRed: 0.052, green: 0.056, blue: 0.068, alpha: 1)
        grilleMat.metalness.contents = 0.38
        grilleMat.roughness.contents = 0.38

        // 7. Smooth-Shaded Semi-Translucent Smoked Turbine Fan Blades
        fanBladeMat.lightingModel = .physicallyBased
        fanBladeMat.diffuse.contents = isWhite
            ? NSColor(calibratedRed: 0.20, green: 0.22, blue: 0.26, alpha: 0.76)
            : NSColor(calibratedRed: 0.13, green: 0.14, blue: 0.165, alpha: 0.78)
        fanBladeMat.metalness.contents = 0.20
        fanBladeMat.roughness.contents = 0.20
        fanBladeMat.clearCoat.contents = 0.55
        fanBladeMat.transparencyMode = .aOne

        // 8. Watch-Bezel Flat-Center Hub Cap + Vector Macool Emblem
        centerCapMat.lightingModel = .physicallyBased
        centerCapMat.diffuse.contents = cwTex.centerLogo
        centerCapMat.diffuse.mipFilter = .linear
        centerCapMat.diffuse.maxAnisotropy = anisotropy
        centerCapMat.metalness.contents = isWhite ? 0.04 : 0.12
        centerCapMat.roughness.contents = isWhite ? 0.22 : 0.06
        centerCapMat.clearCoat.contents = isWhite ? 0.42 : 1.0
        centerCapMat.clearCoatRoughness.contents = 0.03

        // 9a. 72-Tooth Castellated Optical Prism Gear Ring
        prismTeethMat.lightingModel = .physicallyBased
        prismTeethMat.diffuse.contents = NSColor(calibratedRed: 0.92, green: 0.96, blue: 1.0, alpha: 0.34)
        prismTeethMat.metalness.contents = 0.05
        prismTeethMat.roughness.contents = 0.10
        prismTeethMat.clearCoat.contents = 1.0
        prismTeethMat.clearCoatRoughness.contents = 0.04
        prismTeethMat.transparencyMode = .aOne

        // 9b. Smooth Crystal-Clear PMMA Outer Lens
        acrylicLensMat.lightingModel = .physicallyBased
        acrylicLensMat.diffuse.contents = NSColor(calibratedRed: 0.96, green: 0.98, blue: 1.0, alpha: 0.13)
        acrylicLensMat.metalness.contents = 0.02
        acrylicLensMat.roughness.contents = 0.035
        acrylicLensMat.clearCoat.contents = 1.0
        acrylicLensMat.clearCoatRoughness.contents = 0.015
        acrylicLensMat.transparencyMode = .aOne

        // 10. Rear Silicone Magnetic TEC Cold Plate
        backPlateMat.lightingModel = .physicallyBased
        backPlateMat.diffuse.contents = cwTex.backColdPlate
        backPlateMat.diffuse.mipFilter = .linear
        backPlateMat.diffuse.maxAnisotropy = anisotropy
        backPlateMat.metalness.contents = 0.02
        backPlateMat.roughness.contents = 0.78

        // 11. Metallic Trim & USB-C Collar
        metallicAccentMat.lightingModel = .physicallyBased
        metallicAccentMat.diffuse.contents = isWhite
            ? NSColor(calibratedRed: 0.68, green: 0.72, blue: 0.78, alpha: 1)
            : NSColor(calibratedRed: 0.28, green: 0.31, blue: 0.36, alpha: 1)
        metallicAccentMat.metalness.contents = 0.86
        metallicAccentMat.roughness.contents = 0.26

        updateLightingForAppearance()
    }

    // MARK: - Live RGB & Diablo Turbo State Sync

    private static let diabloCrimson = NSColor(calibratedRed: 1.0, green: 0.12, blue: 0.16, alpha: 1.0)
    private static let diffuserOffDiffuse = NSColor(calibratedWhite: 0.12, alpha: 1.0)
    private static let diffuserOnDiffuse = NSColor(calibratedWhite: 0.03, alpha: 1.0)
    private static let rainbowHueLUTSize = 128
    private static let rainbowHueLUT: [NSColor] = (0..<rainbowHueLUTSize).map { i in
        NSColor(
            calibratedHue: CGFloat(i) / CGFloat(rainbowHueLUTSize),
            saturation: 1.0,
            brightness: 1.0,
            alpha: 1.0
        )
    }

    private static func colorKey(_ color: NSColor) -> UInt32 {
        let s: NSColor
        if color.type == .componentBased,
           color.colorSpace == .deviceRGB || color.colorSpace == .genericRGB || color.colorSpace == .sRGB
        {
            s = color
        } else {
            s = color.usingColorSpace(.deviceRGB) ?? color
        }
        let r = UInt32(clamping: Int((s.redComponent * 255.0).rounded()))
        let g = UInt32(clamping: Int((s.greenComponent * 255.0).rounded()))
        let b = UInt32(clamping: Int((s.blueComponent * 255.0).rounded()))
        return (r << 16) | (g << 8) | b
    }

    func applyRGB(
        mode: RGBPresetKind,
        color: NSColor,
        phaseRad: CGFloat,
        brightness: CGFloat,
        isDiablo: Bool
    ) {
        let modeChanged = (lastAppliedRGBMode != mode) || (lastAppliedDiablo != isDiablo)
        let effectiveBrightness: CGFloat = (mode == .off) ? 0.0 : brightness * (isDiablo ? 1.24 : 1.0)

        if modeChanged {
            rgbDiffuserMat.lightingModel = .physicallyBased
            rgbDiffuserMat.diffuse.contents = (mode == .off) ? Self.diffuserOffDiffuse : Self.diffuserOnDiffuse
            rgbDiffuserMat.roughness.contents = 0.30
        }

        switch mode {
        case .off:
            if modeChanged {
                rgbDiffuserMat.emission.contents = isDiablo ? Self.diabloCrimson : NSColor.black
                prismTeethMat.emission.contents = NSColor.black
                acrylicLensMat.emission.contents = NSColor.black
                rgbDiffuserMat.emission.contentsTransform = SCNMatrix4Identity
                prismTeethMat.emission.contentsTransform = SCNMatrix4Identity
                acrylicLensMat.emission.contentsTransform = SCNMatrix4Identity
            }
            if isDiablo {
                // Restrained crimson ember inside turbine chamber when 37W Diablo turbo is active with main RGB off
                let ember = max(0.32, brightness * 0.40)
                rgbDiffuserMat.emission.intensity = ember * 0.45
                prismTeethMat.emission.intensity = 0.0
                acrylicLensMat.emission.intensity = 0.0
                for item in chamberLights {
                    item.light.color = Self.diabloCrimson
                    item.light.intensity = 175 * ember
                }
            } else {
                rgbDiffuserMat.emission.intensity = 0.0
                prismTeethMat.emission.intensity = 0.0
                acrylicLensMat.emission.intensity = 0.0
                for item in chamberLights {
                    item.light.intensity = 0
                }
            }

        case .rainbow, .colorBreath:
            if modeChanged || lastAppliedRGBMode != mode {
                rgbDiffuserMat.emission.contents = sharedTextures.rainbowEmission
                prismTeethMat.emission.contents = sharedTextures.rainbowEmission
                acrylicLensMat.emission.contents = sharedTextures.rainbowEmission
            }

            let rot = SCNMatrix4Mult(
                SCNMatrix4MakeTranslation(-0.5, -0.5, 0),
                SCNMatrix4Mult(
                    SCNMatrix4MakeRotation(phaseRad, 0, 0, 1),
                    SCNMatrix4MakeTranslation(0.5, 0.5, 0)
                )
            )
            rgbDiffuserMat.emission.intensity = effectiveBrightness * 1.05
            rgbDiffuserMat.emission.contentsTransform = rot

            prismTeethMat.emission.intensity = effectiveBrightness * 0.58
            prismTeethMat.emission.contentsTransform = rot

            acrylicLensMat.emission.intensity = effectiveBrightness * (isDiablo ? 0.22 : 0.16)
            acrylicLensMat.emission.contentsTransform = rot

            let lutCount = Self.rainbowHueLUTSize
            let hueShift = Double(phaseRad) / (2.0 * .pi)
            for (index, item) in chamberLights.enumerated() {
                if isDiablo && (index % 2 == 0) {
                    // Alternating pure Diablo crimson turbo kicker inside turbine blades while preserving rainbow ring
                    item.light.color = Self.diabloCrimson
                    item.light.intensity = 355 * effectiveBrightness
                } else {
                    var h = (item.baseHue - hueShift).truncatingRemainder(dividingBy: 1.0)
                    if h < 0 { h += 1.0 }
                    let lutIdx = Int(h * Double(lutCount)) & (lutCount - 1)
                    item.light.color = Self.rainbowHueLUT[lutIdx]
                    item.light.intensity = 310 * effectiveBrightness
                }
            }

        case .monoBreath, .solid:
            let needsRebind: Bool
            if modeChanged {
                needsRebind = true
                lastAppliedSolidKey = Self.colorKey(color)
                lastAppliedSolidColor = color
            } else if lastAppliedSolidColor === color {
                needsRebind = false
            } else {
                let key = Self.colorKey(color)
                needsRebind = (lastAppliedSolidKey != key)
                lastAppliedSolidKey = key
                lastAppliedSolidColor = color
            }

            if needsRebind {
                rgbDiffuserMat.emission.contents = color
                prismTeethMat.emission.contents = color
                acrylicLensMat.emission.contents = isDiablo ? Self.diabloCrimson : color
                rgbDiffuserMat.emission.contentsTransform = SCNMatrix4Identity
                prismTeethMat.emission.contentsTransform = SCNMatrix4Identity
                acrylicLensMat.emission.contentsTransform = SCNMatrix4Identity
            }

            rgbDiffuserMat.emission.intensity = effectiveBrightness * 1.02
            prismTeethMat.emission.intensity = effectiveBrightness * 0.52
            acrylicLensMat.emission.intensity = effectiveBrightness * (isDiablo ? 0.24 : 0.14)

            for (index, item) in chamberLights.enumerated() {
                if isDiablo && (index % 2 == 0) {
                    // Crisp dual-tone crimson turbo accent inside turbine chamber without washing out user RGB color
                    item.light.color = Self.diabloCrimson
                    item.light.intensity = 350 * effectiveBrightness
                } else {
                    item.light.color = color
                    item.light.intensity = (isDiablo ? 310 : 280) * effectiveBrightness
                }
            }
        }

        lastAppliedRGBMode = mode
        lastAppliedDiablo = isDiablo
    }
}
