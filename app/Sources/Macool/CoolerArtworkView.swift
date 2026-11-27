import MacoolCore
import SwiftUI

/// Original programmatic vector cooler artwork replacing proprietary product raster assets.
/// Renders a chamfered squircle magnetic TEC cooler with colorway-aware chassis finishes,
/// turbine fan blades, glowing cryo ring, and optional model badge across 30pt–180pt sizes.
struct CoolerArtworkView: View {
    let model: CoolerModelDescriptor
    let colorway: CoolerColorway
    var accentColor: Color = .cyan
    var isLit: Bool = true
    var isDiablo: Bool = false
    var showModelBadge: Bool = false
    var size: CGFloat = 52

    @Environment(\.colorScheme) private var colorScheme

    private var isFrostWhite: Bool {
        model.supportsColorwaySelection && colorway == .frostWhite
    }

    private var effectiveRingColor: Color {
        if isDiablo { return .red }
        return isLit ? accentColor : (isFrostWhite ? Color(red: 0.28, green: 0.52, blue: 0.92).opacity(0.45) : Color.secondary.opacity(0.35))
    }

    var body: some View {
        let isDetailed = size >= 44
        let frameShape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)

        ZStack {
            chassisLayer(frameShape: frameShape)

            if isDetailed {
                cornerVentAccents(size: size)
                    .clipShape(frameShape.inset(by: size * 0.04))
            }

            faceplateLayer
            haloRingLayer
            turbineLayer(isDetailed: isDetailed)
            hubLayer

            if showModelBadge && size >= 46 {
                modelBadgeLayer
            }
        }
        .frame(width: size * 0.90, height: size)
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.32 : 0.14),
            radius: max(2, size * 0.065),
            y: max(1, size * 0.03)
        )
    }

    private func chassisLayer(frameShape: RoundedRectangle) -> some View {
        let borderColors: [Color] = isFrostWhite
            ? [Color.white.opacity(0.95), Color(red: 0.68, green: 0.74, blue: 0.84).opacity(0.75)]
            : [Color.white.opacity(0.28), Color.black.opacity(0.65)]
        return frameShape
            .fill(chassisGradient)
            .overlay {
                frameShape.strokeBorder(
                    LinearGradient(colors: borderColors, startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: max(0.8, size * 0.022)
                )
            }
    }

    private var faceplateLayer: some View {
        let innerShape = RoundedRectangle(cornerRadius: size * 0.21, style: .continuous)
        let pad = size * 0.065
        let strokeColor: Color = isFrostWhite ? Color.black.opacity(0.08) : Color.white.opacity(0.08)
        return innerShape
            .fill(faceplateGradient)
            .padding(pad)
            .overlay {
                innerShape
                    .inset(by: pad)
                    .strokeBorder(strokeColor, lineWidth: max(0.5, size * 0.01))
            }
    }

    private var haloRingLayer: some View {
        let ringColors: [Color] = (isLit && !isDiablo)
            ? [effectiveRingColor, .blue, .cyan, .indigo, effectiveRingColor]
            : [effectiveRingColor, effectiveRingColor.opacity(0.55), effectiveRingColor]
        let glowColor: Color = (isLit || isDiablo) ? effectiveRingColor.opacity(0.55) : .clear
        return Circle()
            .strokeBorder(
                AngularGradient(colors: ringColors, center: .center),
                lineWidth: max(1.6, size * 0.058)
            )
            .frame(width: size * 0.71, height: size * 0.71)
            .shadow(color: glowColor, radius: max(1.5, size * 0.06))
    }

    private func turbineLayer(isDetailed: Bool) -> some View {
        let chamberColors: [Color] = isFrostWhite
            ? [Color(red: 0.16, green: 0.21, blue: 0.30), Color(red: 0.09, green: 0.12, blue: 0.18)]
            : [Color(red: 0.11, green: 0.13, blue: 0.17), Color(red: 0.04, green: 0.045, blue: 0.06)]
        return ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: chamberColors,
                        center: .center,
                        startRadius: size * 0.04,
                        endRadius: size * 0.32
                    )
                )
                .frame(width: size * 0.59, height: size * 0.59)

            turbineBlades(radius: size * 0.275, count: isDetailed ? 9 : 7)
                .frame(width: size * 0.56, height: size * 0.56)
        }
    }

    private var hubLayer: some View {
        let rimColor: Color = isFrostWhite ? Color.white.opacity(0.90) : Color.white.opacity(0.28)
        return ZStack {
            Circle()
                .fill(hubGradient)
                .frame(width: size * 0.25, height: size * 0.25)
                .overlay {
                    Circle().strokeBorder(rimColor, lineWidth: max(0.6, size * 0.014))
                }

            cryoHubEmblem(diameter: size * 0.145)
        }
    }

    private var modelBadgeLayer: some View {
        let textColor: Color = isFrostWhite
            ? Color(red: 0.10, green: 0.22, blue: 0.44)
            : Color.white.opacity(0.92)
        let bgColor: Color = isFrostWhite ? Color.white.opacity(0.88) : Color.black.opacity(0.72)
        let badgeCapsule = Capsule(style: .continuous)

        return Text(model.badgeLabel)
            .font(.system(size: max(8.5, size * 0.135), weight: .bold, design: .rounded))
            .foregroundStyle(textColor)
            .padding(.horizontal, max(4, size * 0.07))
            .padding(.vertical, max(1, size * 0.02))
            .background {
                badgeCapsule
                    .fill(bgColor)
                    .overlay {
                        badgeCapsule.strokeBorder(effectiveRingColor.opacity(0.55), lineWidth: 0.75)
                    }
            }
            .offset(y: size * 0.38)
    }

    private var chassisGradient: LinearGradient {
        if isFrostWhite {
            return LinearGradient(
                colors: [
                    Color(red: 0.96, green: 0.97, blue: 0.99),
                    Color(red: 0.85, green: 0.88, blue: 0.92),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            colors: [
                Color(red: 0.22, green: 0.24, blue: 0.28),
                Color(red: 0.10, green: 0.11, blue: 0.135),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var faceplateGradient: LinearGradient {
        if isFrostWhite {
            return LinearGradient(
                colors: [
                    Color(red: 0.91, green: 0.93, blue: 0.96),
                    Color(red: 0.80, green: 0.84, blue: 0.89),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            colors: [
                Color(red: 0.14, green: 0.155, blue: 0.185),
                Color(red: 0.075, green: 0.082, blue: 0.10),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var hubGradient: LinearGradient {
        if isFrostWhite {
            return LinearGradient(
                colors: [Color(red: 0.94, green: 0.96, blue: 0.98), Color(red: 0.78, green: 0.82, blue: 0.88)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            colors: [Color(red: 0.18, green: 0.20, blue: 0.24), Color(red: 0.06, green: 0.07, blue: 0.09)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private func cornerVentAccents(size: CGFloat) -> some View {
        let finTint = isFrostWhite
            ? Color(red: 0.12, green: 0.44, blue: 0.96).opacity(0.60)
            : Color.white.opacity(0.08)

        return Canvas { ctx, canvasSize in
            let w = canvasSize.width
            let h = canvasSize.height
            let stroke = max(0.8, size * 0.015)
            for cornerX in [0.16, 0.84] as [CGFloat] {
                for cornerY in [0.09, 0.91] as [CGFloat] {
                    let cx = w * cornerX
                    let cy = h * cornerY
                    var path = Path()
                    path.move(to: CGPoint(x: cx - w * 0.06, y: cy))
                    path.addLine(to: CGPoint(x: cx + w * 0.06, y: cy))
                    ctx.stroke(path, with: .color(finTint), lineWidth: stroke)
                }
            }
        }
    }

    private func turbineBlades(radius: CGFloat, count: Int) -> some View {
        Canvas { ctx, canvasSize in
            let center = CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height * 0.5)
            let innerR = radius * 0.42
            let outerR = radius * 0.96
            let bladeFill = isFrostWhite
                ? Color(red: 0.34, green: 0.42, blue: 0.55).opacity(0.75)
                : Color(red: 0.26, green: 0.30, blue: 0.37).opacity(0.82)
            let bladeEdge = effectiveRingColor.opacity(isLit || isDiablo ? 0.32 : 0.10)

            for i in 0..<count {
                let a0 = (Double(i) / Double(count)) * .pi * 2.0
                let a1 = a0 + 0.42
                let aTip = a0 + 0.68

                var blade = Path()
                blade.move(to: CGPoint(x: center.x + cos(a0) * innerR, y: center.y + sin(a0) * innerR))
                blade.addQuadCurve(
                    to: CGPoint(x: center.x + cos(aTip) * outerR, y: center.y + sin(aTip) * outerR),
                    control: CGPoint(x: center.x + cos(a0 + 0.24) * (radius * 0.78), y: center.y + sin(a0 + 0.24) * (radius * 0.78))
                )
                blade.addQuadCurve(
                    to: CGPoint(x: center.x + cos(a1) * innerR, y: center.y + sin(a1) * innerR),
                    control: CGPoint(x: center.x + cos(a1 + 0.18) * (radius * 0.72), y: center.y + sin(a1 + 0.18) * (radius * 0.72))
                )
                blade.closeSubpath()

                ctx.fill(blade, with: .color(bladeFill))
                ctx.stroke(blade, with: .color(bladeEdge), lineWidth: max(0.5, radius * 0.035))
            }
        }
    }

    private func cryoHubEmblem(diameter: CGFloat) -> some View {
        let markColor = isFrostWhite
            ? Color(red: 0.12, green: 0.44, blue: 0.96)
            : Color.white.opacity(0.86)

        return Canvas { ctx, canvasSize in
            let cx = canvasSize.width * 0.5
            let cy = canvasSize.height * 0.5
            let r = min(canvasSize.width, canvasSize.height) * 0.44
            let lw = max(0.8, diameter * 0.12)

            var hex = Path()
            for i in 0..<6 {
                let ang = Double(i) * .pi / 3.0 - .pi / 2.0
                let pt = CGPoint(x: cx + cos(ang) * r, y: cy + sin(ang) * r)
                if i == 0 { hex.move(to: pt) } else { hex.addLine(to: pt) }
            }
            hex.closeSubpath()
            ctx.stroke(hex, with: .color(markColor), lineWidth: lw)

            let dotR = r * 0.30
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - dotR, y: cy - dotR, width: dotR * 2, height: dotR * 2)),
                with: .color(effectiveRingColor.opacity(isLit || isDiablo ? 0.95 : 0.6))
            )
        }
        .frame(width: diameter, height: diameter)
    }
}
