import AppKit
import MacoolCore
import SwiftUI

// MARK: - Calm Content Surface Card (Layer Separation — No Glass-on-Glass Soup)

/// Clean, calm adaptive surface card for content panels, following Apple's macOS 26/27 Liquid Glass HIG.
struct SurfaceCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color?

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                shape
                    .fill(
                        colorScheme == .dark
                            ? Color.white.opacity(0.055)
                            : Color.white.opacity(0.78)
                    )
                    .overlay {
                        if let tint {
                            shape.fill(tint.opacity(colorScheme == .dark ? 0.11 : 0.07))
                        }
                    }
            }
            .overlay {
                shape.strokeBorder(
                    colorScheme == .dark
                        ? Color.white.opacity(0.10)
                        : Color.black.opacity(0.06),
                    lineWidth: 1
                )
            }
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.18 : 0.045),
                radius: 10,
                y: 3
            )
    }
}

/// Subtle inset sub-panel inside a `SurfaceCard` (e.g. stat cell or toggle row) with zero double-glass stacking.
struct InsetSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color?

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                shape.fill(fillColor)
            }
            .overlay {
                shape.strokeBorder(strokeColor, lineWidth: tint != nil ? 1.0 : 0.75)
            }
    }

    private var fillColor: Color {
        let isDark = colorScheme == .dark
        if let tint {
            return tint.opacity(isDark ? 0.14 : 0.09)
        }
        return isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.032)
    }

    private var strokeColor: Color {
        let isDark = colorScheme == .dark
        if let tint {
            return tint.opacity(isDark ? 0.34 : 0.28)
        }
        return isDark ? Color.white.opacity(0.075) : Color.black.opacity(0.045)
    }
}

// MARK: - Native Apple Liquid Glass Primitives (macOS 26/27+ with macOS 14–25 Fallback)

struct LiquidGlassCapsuleModifier: ViewModifier {
    let tint: Color?
    let interactive: Bool

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let capsule = Capsule(style: .continuous)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let base: Glass = .regular
            let tinted: Glass = tint.map { base.tint($0) } ?? base
            let finalGlass: Glass = interactive ? tinted.interactive() : tinted
            content
                .glassEffect(finalGlass, in: capsule)
        } else {
            fallbackBody(content, capsule: capsule)
        }
        #else
        fallbackBody(content, capsule: capsule)
        #endif
    }

    @ViewBuilder
    private func fallbackBody(_ content: Content, capsule: Capsule) -> some View {
        content
            .background {
                capsule
                    .fill(.ultraThinMaterial)
                    .overlay {
                        if let tint {
                            capsule.fill(tint)
                        }
                    }
            }
            .overlay {
                capsule.strokeBorder(
                    Color.white.opacity(colorScheme == .dark ? 0.22 : 0.55),
                    lineWidth: 0.75
                )
            }
    }
}

struct LiquidGlassCircleModifier: ViewModifier {
    let tint: Color?
    let interactive: Bool

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let base: Glass = .regular
            let tinted: Glass = tint.map { base.tint($0) } ?? base
            let finalGlass: Glass = interactive ? tinted.interactive() : tinted
            content
                .glassEffect(finalGlass, in: Circle())
        } else {
            fallbackBody(content)
        }
        #else
        fallbackBody(content)
        #endif
    }

    @ViewBuilder
    private func fallbackBody(_ content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: Circle())
            .overlay {
                Circle().strokeBorder(
                    Color.white.opacity(colorScheme == .dark ? 0.24 : 0.55),
                    lineWidth: 1
                )
            }
    }
}

/// Container that activates macOS 26/27 `GlassEffectContainer` so adjacent interactive glass controls morph cohesively.
struct LiquidGlassGroup<Content: View>: View {
    let spacing: CGFloat?
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat? = 10, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}

/// Push CTA button modifier following Apple iOS 26 / macOS 26 Tahoe Liquid Glass HIG:
/// Always uses `.capsule` (or `.circle` for icon-only) geometry — never legacy boxy small-radius
/// macOS rectangles — so buttons remain concentrically harmonious inside rounded surfaces.
/// Use for primary prominent CTAs and floating toolbar/header actions (NEVER for multi-choice cards!).
struct AdaptiveGlassButtonModifier: ViewModifier {
    let prominent: Bool
    let tint: Color?
    let borderShape: ButtonBorderShape

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if prominent {
                if let tint {
                    content
                        .buttonStyle(.glassProminent)
                        .buttonBorderShape(borderShape)
                        .tint(tint)
                } else {
                    content
                        .buttonStyle(.glassProminent)
                        .buttonBorderShape(borderShape)
                }
            } else {
                if let tint {
                    content
                        .buttonStyle(.glass(.regular.tint(tint.opacity(0.24)).interactive()))
                        .buttonBorderShape(borderShape)
                } else {
                    content
                        .buttonStyle(.glass)
                        .buttonBorderShape(borderShape)
                }
            }
        } else {
            fallbackBody(content)
        }
        #else
        fallbackBody(content)
        #endif
    }

    @ViewBuilder
    private func fallbackBody(_ content: Content) -> some View {
        if prominent {
            if let tint {
                content
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(borderShape)
                    .tint(tint)
            } else {
                content
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(borderShape)
            }
        } else {
            if let tint {
                content
                    .buttonStyle(.bordered)
                    .buttonBorderShape(borderShape)
                    .tint(tint)
            } else {
                content
                    .buttonStyle(.bordered)
                    .buttonBorderShape(borderShape)
            }
        }
    }
}

/// Calm, concentric tonal Capsule (or Circle) button for secondary/utility actions sitting INSIDE
/// an already-glass popover, floating sidebar, or content card.
/// Follows Apple Liquid Glass HIG ("avoid stacking glass on glass") and Telegram's restrained
/// Liquid Glass hierarchy: smooth Capsule geometry, crisp hover/press physics, zero heavy bevel shadows.
struct SurfaceCapsuleButtonStyle: ButtonStyle {
    var tint: Color? = nil
    var destructive: Bool = false
    var height: CGFloat = 32
    var horizontalPadding: CGFloat = 14
    var fullWidth: Bool = false
    var isCircle: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        SurfaceCapsuleButtonBody(
            configuration: configuration,
            tint: tint,
            destructive: destructive,
            height: height,
            horizontalPadding: horizontalPadding,
            fullWidth: fullWidth,
            isCircle: isCircle
        )
    }
}

private struct SurfaceCapsuleButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let tint: Color?
    let destructive: Bool
    let height: CGFloat
    let horizontalPadding: CGFloat
    let fullWidth: Bool
    let isCircle: Bool

    @State private var isHovered: Bool = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isPressed = configuration.isPressed
        let activeDestructive = destructive && (isHovered || isPressed)

        configuration.label
            .font(.system(size: height >= 32 ? 12.5 : 12, weight: .medium))
            .foregroundStyle(foregroundColor(activeDestructive: activeDestructive))
            .padding(.horizontal, isCircle ? 0 : horizontalPadding)
            .frame(
                minWidth: isCircle ? height : nil,
                maxWidth: fullWidth ? .infinity : nil,
                minHeight: height,
                maxHeight: height
            )
            .background {
                Capsule(style: .continuous)
                    .fill(fillColor(isPressed: isPressed, activeDestructive: activeDestructive))
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        borderColor(isPressed: isPressed, activeDestructive: activeDestructive),
                        lineWidth: 0.75
                    )
            }
            .contentShape(Capsule(style: .continuous))
            .scaleEffect((isPressed && !reduceMotion) ? 0.98 : 1.0)
            .opacity(isEnabled ? 1.0 : 0.42)
            .animation(
                reduceMotion ? .easeOut(duration: 0.1) : .spring(response: 0.22, dampingFraction: 0.78),
                value: isPressed
            )
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
    }

    private func foregroundColor(activeDestructive: Bool) -> Color {
        if activeDestructive {
            return .red
        }
        if let tint {
            return tint
        }
        return .primary
    }

    private func fillColor(isPressed: Bool, activeDestructive: Bool) -> Color {
        if activeDestructive {
            return Color.red.opacity(isPressed ? (colorScheme == .dark ? 0.28 : 0.18) : (colorScheme == .dark ? 0.20 : 0.11))
        }
        if let tint {
            if isPressed {
                return tint.opacity(colorScheme == .dark ? 0.26 : 0.18)
            }
            return tint.opacity(isHovered ? (colorScheme == .dark ? 0.21 : 0.14) : (colorScheme == .dark ? 0.14 : 0.09))
        }
        if colorScheme == .dark {
            if isPressed { return Color.white.opacity(0.18) }
            return Color.white.opacity(isHovered ? 0.13 : 0.085)
        } else {
            if isPressed { return Color.black.opacity(0.125) }
            return Color.black.opacity(isHovered ? 0.085 : 0.052)
        }
    }

    private func borderColor(isPressed: Bool, activeDestructive: Bool) -> Color {
        if activeDestructive {
            return Color.red.opacity(colorScheme == .dark ? 0.36 : 0.24)
        }
        if let tint {
            return tint.opacity(colorScheme == .dark ? 0.32 : 0.22)
        }
        if colorScheme == .dark {
            return Color.white.opacity(isHovered || isPressed ? 0.16 : 0.10)
        } else {
            return Color.black.opacity(isHovered || isPressed ? 0.10 : 0.065)
        }
    }
}

// MARK: - Component 1: Official Apple iOS 26 / macOS 26+ Native Liquid Glass Switch

/// Uses Apple's official native `.toggleStyle(.switch)` on macOS 26+ (which with `sdk >= 26.0`
/// renders the authentic iOS 26 elongated-pill Liquid Glass switch with native Metal droplet
/// refraction & spring-bloom animation on both click and drag!), while preserving clean
/// right-aligned label layout in forms and providing an animated fallback on macOS 14–25.
struct LiquidGlassSwitchStyle: ToggleStyle {
    var tint: Color = .blue
    var hidesLabel: Bool = false

    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            if !hidesLabel {
                configuration.label
                Spacer(minLength: 12)
            }
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                Toggle("", isOn: configuration.$isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(tint)
            } else {
                fallbackSwitch(configuration: configuration)
            }
            #else
            fallbackSwitch(configuration: configuration)
            #endif
        }
    }

    private func fallbackSwitch(configuration: Configuration) -> some View {
        FallbackLiquidGlassSwitchControl(
            isOn: configuration.$isOn,
            tint: tint,
            metrics: SwitchMetrics(for: controlSize),
            isEnabled: isEnabled,
            colorScheme: colorScheme,
            reduceMotion: reduceMotion
        )
    }

    struct SwitchMetrics {
        let trackWidth: CGFloat
        let trackHeight: CGFloat
        let thumbWidth: CGFloat
        let thumbStretchWidth: CGFloat
        let thumbHeight: CGFloat
        let inset: CGFloat = 2.0

        init(for size: ControlSize) {
            switch size {
            case .large, .extraLarge:
                trackWidth = 58
                trackHeight = 28
                thumbWidth = 34
                thumbStretchWidth = 40
                thumbHeight = 24
            case .small, .mini:
                trackWidth = 38
                trackHeight = 20
                thumbWidth = 22
                thumbStretchWidth = 26
                thumbHeight = 16
            default:
                trackWidth = 48
                trackHeight = 24
                thumbWidth = 28
                thumbStretchWidth = 33
                thumbHeight = 20
            }
        }
    }
}

private struct FallbackLiquidGlassSwitchControl: View {
    @Binding var isOn: Bool
    let tint: Color
    let metrics: LiquidGlassSwitchStyle.SwitchMetrics
    let isEnabled: Bool
    let colorScheme: ColorScheme
    let reduceMotion: Bool

    @State private var isPressed: Bool = false
    @State private var isTransitBloom: Bool = false
    @State private var dragProgress: CGFloat? = nil
    @State private var bloomResetWorkItem: DispatchWorkItem?

    var body: some View {
        let bloomActive = (isPressed || isTransitBloom) && !reduceMotion
        let currentWidth = bloomActive ? metrics.thumbStretchWidth : metrics.thumbWidth
        let maxTravel = metrics.trackWidth - currentWidth - (metrics.inset * 2)
        let baseProgress: CGFloat = isOn ? 1.0 : 0.0
        let progress = dragProgress ?? baseProgress
        let xOffset = metrics.inset + (maxTravel * progress)
        let activeTrack = progress > 0.5

        ZStack(alignment: .leading) {
            Capsule(style: .continuous)
                .fill(
                    activeTrack
                        ? AnyShapeStyle(
                            LinearGradient(
                                colors: [tint.opacity(0.90), tint],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        : AnyShapeStyle(
                            colorScheme == .dark
                                ? Color.white.opacity(0.16)
                                : Color.black.opacity(0.12)
                        )
                )
                .frame(width: metrics.trackWidth, height: metrics.trackHeight)
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            activeTrack
                                ? Color.white.opacity(0.24)
                                : (colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08)),
                            lineWidth: 0.75
                        )
                }

            Capsule(style: .continuous)
                .fill(bloomActive ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(Color.white))
                .frame(width: currentWidth, height: metrics.thumbHeight)
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(bloomActive ? 0.90 : 0.80), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.22), radius: bloomActive ? 5 : 2.5, y: bloomActive ? 2 : 1)
                .scaleEffect(bloomActive ? CGSize(width: 1.04, height: 1.24) : CGSize(width: 1.0, height: 1.0))
                .offset(x: xOffset)
        }
        .frame(width: metrics.trackWidth, height: max(metrics.trackHeight, metrics.thumbHeight + 6))
        .contentShape(Rectangle())
        .animation(
            reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.32, dampingFraction: 0.76),
            value: isOn
        )
        .animation(
            reduceMotion ? .easeOut(duration: 0.10) : .spring(response: 0.22, dampingFraction: 0.74),
            value: bloomActive
        )
        .onChange(of: isOn) { _, _ in
            triggerTransitBloom()
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard isEnabled else { return }
                    if !isPressed {
                        isPressed = true
                    }
                    if abs(value.translation.width) > 3 {
                        let start: CGFloat = isOn ? 1.0 : 0.0
                        let delta = value.translation.width / max(maxTravel, 1)
                        dragProgress = min(max(start + delta, 0.0), 1.0)
                    }
                }
                .onEnded { _ in
                    guard isEnabled else { return }
                    let targetOn: Bool
                    if let p = dragProgress {
                        targetOn = p >= 0.5
                    } else {
                        targetOn = !isOn
                    }
                    dragProgress = nil
                    isPressed = false
                    if targetOn != isOn {
                        isOn = targetOn
                    }
                }
        )
        .opacity(isEnabled ? 1.0 : 0.42)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isOn ? "已开启" : "已关闭")
        .accessibilityAction {
            guard isEnabled else { return }
            isOn.toggle()
        }
    }

    private func triggerTransitBloom() {
        guard !reduceMotion else { return }
        bloomResetWorkItem?.cancel()
        isTransitBloom = true
        let work = DispatchWorkItem {
            isTransitBloom = false
        }
        bloomResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.20, execute: work)
    }
}

// MARK: - Component 2: Public Metal Optical Liquid Glass Segmented Control

/// iOS 26 / Telegram-grade Liquid Glass Segmented Control:
/// - Track stays strictly stationary (`height` never grows).
/// - Resting state uses Apple's official `.glassEffect(.regular.tint(...).interactive())` behind crisp text.
/// - During click-glide or drag-scrub, our public zero-blur 120fps Metal optical lens (`MetalOpticalLensContainer`)
///   blooms smoothly outside the stationary track and refracts/magnifies BOTH the text strokes and
///   track borders along its curved glass bevel with `0.0 px` interior blur.
struct LiquidGlassSegmentedControl<Value: Hashable>: View {
    struct SegmentItem: Identifiable {
        let value: Value
        let title: String
        let icon: String?
        var id: Value { value }

        init(_ value: Value, title: String, icon: String? = nil) {
            self.value = value
            self.title = title
            self.icon = icon
        }
    }

    let items: [SegmentItem]
    @Binding var selection: Value
    var tint: Color = .cyan
    var height: CGFloat = 32

    @State private var dragOffsetX: CGFloat? = nil
    @State private var isDragging: Bool = false
    @State private var isTransitMorphing: Bool = false
    @State private var morphResetWorkItem: DispatchWorkItem?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let inset: CGFloat = 3
    private let itemSpacing: CGFloat = 4
    private let overflowPad: CGFloat = 16

    var body: some View {
        let trackShape = Capsule(style: .continuous)
        let selectedIndex = items.firstIndex(where: { $0.value == selection }) ?? 0
        let count = max(items.count, 1)
        let isLiquidActive = (isDragging || isTransitMorphing) && !reduceMotion

        GeometryReader { geo in
            let totalWidth = max(geo.size.width, 1)
            let slotWidth = max((totalWidth - inset * 2 - itemSpacing * CGFloat(count - 1)) / CGFloat(count), 1)
            let stepX = slotWidth + itemSpacing
            let pillHeight = max(height - inset * 2, 1)
            let baseOffsetX = inset + CGFloat(selectedIndex) * stepX
            let maxOffsetX = inset + CGFloat(count - 1) * stepX
            let currentOffsetX = dragOffsetX ?? baseOffsetX
            let lensCenterX = currentOffsetX + slotWidth * 0.5

            MetalOpticalLensContainer(
                targetCenterX: lensCenterX,
                restingSize: CGSize(width: slotWidth, height: pillHeight),
                activeSize: CGSize(width: slotWidth + 14.0, height: height + 10.0),
                restingCornerRadius: pillHeight * 0.5,
                activeCornerRadius: (height + 10.0) * 0.5,
                restingTint: tint,
                isActive: isLiquidActive,
                isDragging: isDragging,
                textureRefreshKey: selectedIndex,
                isDark: colorScheme == .dark,
                reduceMotion: reduceMotion,
                overflowPadding: overflowPad
            ) {
                ZStack(alignment: .leading) {
                    // Layer 0: Strictly Fixed-Size Recessed Capsule Track (0.0 px growth!)
                    trackShape
                        .fill(colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.05))
                        .overlay {
                            trackShape.strokeBorder(
                                colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.07),
                                lineWidth: 0.75
                            )
                        }
                        .frame(width: totalWidth, height: height)
                        .zIndex(0)

                    // Layer 1: Official Apple Resting Tinted Glass Pill (removed cleanly during active Metal lens so cacheDisplay captures zero NSGlassEffectView artifact!)
                    if !isLiquidActive {
                        Color.clear
                            .frame(width: totalWidth, height: height)
                            .overlay(alignment: .leading) {
                                restingThumb(width: slotWidth, height: pillHeight)
                                    .offset(x: currentOffsetX)
                                    .animation(
                                        isDragging
                                            ? nil
                                            : (reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.34, dampingFraction: 0.78)),
                                        value: selectedIndex
                                    )
                            }
                            .allowsHitTesting(false)
                            .zIndex(1)
                    }

                    // Layer 2: Strictly Fixed-Size Crisp Foreground Text & Icons (optically refracted by Metal lens during transit)
                    HStack(spacing: itemSpacing) {
                        ForEach(items) { item in
                            let isSelected = (selection == item.value)

                            Button {
                                guard isEnabled, selection != item.value else { return }
                                selection = item.value
                            } label: {
                                HStack(spacing: 5) {
                                    if let icon = item.icon {
                                        Image(systemName: icon)
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundStyle(isSelected ? tint : .secondary)
                                    }
                                    Text(item.title)
                                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .padding(.horizontal, 8)
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, inset)
                    .padding(.vertical, inset)
                    .frame(width: totalWidth, height: height)
                    .zIndex(2)
                }
                .frame(width: totalWidth, height: height)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 6, coordinateSpace: .local)
                        .onChanged { value in
                            guard isEnabled, count > 1 else { return }
                            if !isDragging {
                                isDragging = true
                            }
                            let rawOffset = value.location.x - slotWidth * 0.5
                            let clamped: CGFloat
                            if rawOffset < inset {
                                clamped = inset + (rawOffset - inset) * 0.18
                            } else if rawOffset > maxOffsetX {
                                clamped = maxOffsetX + (rawOffset - maxOffsetX) * 0.18
                            } else {
                                clamped = rawOffset
                            }
                            dragOffsetX = clamped

                            let centerX = value.location.x - inset
                            let idx = min(max(Int((centerX / max(stepX, 1)).rounded(.down)), 0), count - 1)
                            let targetValue = items[idx].value
                            if selection != targetValue {
                                selection = targetValue
                            }
                        }
                        .onEnded { _ in
                            guard isDragging else { return }
                            let anim: Animation = reduceMotion
                                ? .easeOut(duration: 0.12)
                                : .spring(response: 0.30, dampingFraction: 0.78)
                            withAnimation(anim) {
                                isDragging = false
                                dragOffsetX = nil
                            }
                        }
                )
                .padding(overflowPad)
            }
            .frame(width: totalWidth + overflowPad * 2, height: height + overflowPad * 2)
            .offset(x: -overflowPad, y: -overflowPad)
        }
        .frame(height: height)
        .zIndex(isLiquidActive ? 20 : 0)
        .onChange(of: selection) { _, _ in
            if !isDragging {
                triggerTransitMorph()
            }
        }
    }

    @ViewBuilder
    private func restingThumb(width: CGFloat, height: CGFloat) -> some View {
        let pill = Capsule(style: .continuous)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let activeTint = tint.opacity(colorScheme == .dark ? 0.26 : 0.22)
            Color.clear
                .frame(width: width, height: height)
                .glassEffect(.regular.tint(activeTint).interactive(), in: pill)
        } else {
            fallbackRestingThumb(pill: pill, width: width, height: height)
        }
        #else
        fallbackRestingThumb(pill: pill, width: width, height: height)
        #endif
    }

    private func fallbackRestingThumb(pill: Capsule, width: CGFloat, height: CGFloat) -> some View {
        pill
            .fill(colorScheme == .dark ? Color.white.opacity(0.16) : Color.white)
            .frame(width: width, height: height)
            .overlay(pill.strokeBorder(tint.opacity(0.42), lineWidth: 1))
            .shadow(color: .black.opacity(0.10), radius: 2, y: 1)
    }

    private func triggerTransitMorph() {
        guard !reduceMotion else { return }
        morphResetWorkItem?.cancel()
        isTransitMorphing = true
        let work = DispatchWorkItem {
            isTransitMorphing = false
        }
        morphResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32, execute: work)
    }
}

// MARK: - Component 3: Public Metal Optical Liquid Glass Option Card Row

/// Multi-line hardware mode/preset selection row with strictly invariant 1:1:1 geometry,
/// Apple official `.glassEffect(.regular.tint)` resting highlight, and zero-blur 120fps
/// Metal optical refraction gliding cleanly across cards on selection change.
struct SelectableOptionCardRow<Value: Hashable>: View {
    struct OptionItem: Identifiable {
        let value: Value
        let title: String
        let subtitle: String
        let icon: String?
        let trailingBadge: String?
        var id: Value { value }

        init(
            _ value: Value,
            title: String,
            subtitle: String,
            icon: String? = nil,
            trailingBadge: String? = nil
        ) {
            self.value = value
            self.title = title
            self.subtitle = subtitle
            self.icon = icon
            self.trailingBadge = trailingBadge
        }
    }

    let items: [OptionItem]
    let selection: Value?
    var accent: Color = .cyan
    var spacing: CGFloat = 10
    var minHeight: CGFloat = 76
    let onSelect: (Value) -> Void

    @State private var hoveredValue: Value? = nil
    @State private var isTransitMorphing: Bool = false
    @State private var morphResetWorkItem: DispatchWorkItem?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let overflowPad: CGFloat = 16

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let selectedIndex = selection.flatMap { sel in items.firstIndex(where: { $0.value == sel }) }
        let count = max(items.count, 1)
        let isLiquidActive = isTransitMorphing && !reduceMotion
        let rowHeight = max(minHeight, 78)

        GeometryReader { geo in
            let totalWidth = max(geo.size.width, 1)
            let cardWidth = max((totalWidth - spacing * CGFloat(count - 1)) / CGFloat(count), 1)
            let effectiveIdx = selectedIndex ?? 0
            let offsetX = CGFloat(effectiveIdx) * (cardWidth + spacing)
            let lensCenterX = offsetX + cardWidth * 0.5

            MetalOpticalLensContainer(
                targetCenterX: lensCenterX,
                restingSize: CGSize(width: cardWidth, height: rowHeight),
                activeSize: CGSize(width: cardWidth + 10.0, height: rowHeight + 10.0),
                restingCornerRadius: 14,
                activeCornerRadius: 18,
                restingTint: accent,
                isActive: selectedIndex != nil && isLiquidActive,
                isDragging: false,
                textureRefreshKey: selectedIndex ?? -1,
                isDark: colorScheme == .dark,
                reduceMotion: reduceMotion,
                overflowPadding: overflowPad
            ) {
                ZStack(alignment: .leading) {
                    // Layer 0: Fixed-Size Recessed Card Surfaces
                    HStack(spacing: spacing) {
                        ForEach(items) { item in
                            let isSelected = (selection == item.value)
                            let isHovered = (hoveredValue == item.value)

                            cardShape
                                .fill(
                                    colorScheme == .dark
                                        ? Color.white.opacity(isHovered ? 0.075 : 0.045)
                                        : Color.black.opacity(isHovered ? 0.05 : 0.032)
                                )
                                .overlay {
                                    cardShape.strokeBorder(
                                        colorScheme == .dark ? Color.white.opacity(0.085) : Color.black.opacity(0.06),
                                        lineWidth: 1
                                    )
                                }
                                .frame(maxWidth: .infinity, minHeight: rowHeight, maxHeight: rowHeight)
                                .opacity((isSelected && !isLiquidActive) ? 0 : 1)
                        }
                    }
                    .frame(width: totalWidth, height: rowHeight)
                    .allowsHitTesting(false)
                    .zIndex(0)

                    // Layer 1: Official Apple Resting Tinted Card Glass (removed cleanly during active Metal lens)
                    if !isLiquidActive, selectedIndex != nil {
                        Color.clear
                            .frame(width: totalWidth, height: rowHeight)
                            .overlay(alignment: .leading) {
                                restingCardGlass(
                                    shape: cardShape,
                                    width: cardWidth,
                                    height: rowHeight
                                )
                                .offset(x: offsetX)
                                .animation(
                                    reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.34, dampingFraction: 0.78),
                                    value: selectedIndex
                                )
                            }
                            .allowsHitTesting(false)
                            .zIndex(1)
                    }

                    // Layer 2: Fixed-Size Crisp Card Labels & Icons
                    HStack(spacing: spacing) {
                        ForEach(items) { item in
                            let isSelected = (selection == item.value)

                            Button {
                                onSelect(item.value)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 4) {
                                        if let icon = item.icon {
                                            Image(systemName: icon)
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundStyle(isSelected ? accent : Color.secondary)
                                        }

                                        Text(item.title)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.85)
                                            .layoutPriority(1)

                                        Spacer(minLength: 2)

                                        if let trailingBadge = item.trailingBadge {
                                            Text(trailingBadge)
                                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                                .monospacedDigit()
                                                .foregroundStyle(isSelected ? accent : Color.secondary)
                                        } else {
                                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundStyle(isSelected ? accent : Color.secondary.opacity(0.32))
                                        }
                                    }

                                    Text(item.subtitle)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(isSelected ? Color.primary.opacity(0.80) : Color.secondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)

                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 11)
                                .frame(maxWidth: .infinity, minHeight: rowHeight, maxHeight: rowHeight, alignment: .topLeading)
                                .contentShape(cardShape)
                            }
                            .buttonStyle(.plain)
                            .onHover { hovering in
                                hoveredValue = hovering ? item.value : (hoveredValue == item.value ? nil : hoveredValue)
                            }
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                    .frame(width: totalWidth, height: rowHeight)
                    .zIndex(2)
                }
                .frame(width: totalWidth, height: rowHeight)
                .padding(overflowPad)
            }
            .frame(width: totalWidth + overflowPad * 2, height: rowHeight + overflowPad * 2)
            .offset(x: -overflowPad, y: -overflowPad)
        }
        .frame(height: rowHeight)
        .zIndex(isLiquidActive ? 20 : 0)
        .onChange(of: selection) { oldVal, newVal in
            if oldVal != nil, newVal != nil, oldVal != newVal {
                triggerTransitMorph()
            }
        }
    }

    @ViewBuilder
    private func restingCardGlass(
        shape: RoundedRectangle,
        width: CGFloat,
        height: CGFloat
    ) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let tintOpacity = colorScheme == .dark ? 0.24 : 0.18
            Color.clear
                .frame(width: width, height: height)
                .glassEffect(.regular.tint(accent.opacity(tintOpacity)).interactive(), in: shape)
        } else {
            fallbackRestingCardGlass(shape: shape, width: width, height: height)
        }
        #else
        fallbackRestingCardGlass(shape: shape, width: width, height: height)
        #endif
    }

    private func fallbackRestingCardGlass(
        shape: RoundedRectangle,
        width: CGFloat,
        height: CGFloat
    ) -> some View {
        let rim = shape.strokeBorder(
            LinearGradient(
                colors: [
                    accent.opacity(0.88),
                    Color.white.opacity(colorScheme == .dark ? 0.44 : 0.68),
                    accent.opacity(0.36),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            lineWidth: 1.5
        )
        return shape
            .fill(accent.opacity(colorScheme == .dark ? 0.18 : 0.12))
            .frame(width: width, height: height)
            .overlay { rim }
            .shadow(color: accent.opacity(colorScheme == .dark ? 0.18 : 0.10), radius: 8, y: 2)
    }

    private func triggerTransitMorph() {
        guard !reduceMotion else { return }
        morphResetWorkItem?.cancel()
        isTransitMorphing = true
        let work = DispatchWorkItem {
            isTransitMorphing = false
        }
        morphResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32, execute: work)
    }
}

// MARK: - Component 4: Public Metal Optical Liquid Glass 0–8 Gear Strip

/// Stationary 58pt concentric track (`0`–`8`) with Apple official resting tinted glass cell
/// and zero-blur 120fps Metal optical lens overflowing above & below the stationary track
/// while refracting gear numbers, wattage labels, and track borders on click-glide or drag-scrub.
struct TactileGearStrip: View {
    let selectedGear: Int?
    let fanLimit: Int
    let isDiabloActive: Bool
    let onSelectGear: (Int) -> Void

    @State private var dragOffsetX: CGFloat? = nil
    @State private var isDragging: Bool = false
    @State private var isTransitMorphing: Bool = false
    @State private var morphResetWorkItem: DispatchWorkItem?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let trackInset: CGFloat = 4
    private let cellSpacing: CGFloat = 3
    private let trackHeight: CGFloat = 58
    private let overflowPad: CGFloat = 16

    var body: some View {
        let trackShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let cellShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let accent: Color = colorScheme == .dark ? .cyan : .blue
        let gears = CoolerGear.allCases
        let count = max(gears.count, 1)
        let activeIndex: Int? = (!isDiabloActive)
            ? selectedGear.flatMap { g in gears.firstIndex(where: { $0.rawValue == g }) }
            : nil
        let isLiquidActive = (isDragging || isTransitMorphing) && !reduceMotion

        GeometryReader { geo in
            let totalWidth = max(geo.size.width, 1)
            let cellWidth = max((totalWidth - trackInset * 2 - cellSpacing * CGFloat(count - 1)) / CGFloat(count), 1)
            let stepX = cellWidth + cellSpacing
            let cellHeight = trackHeight - trackInset * 2
            let effectiveIdx = activeIndex ?? 0
            let baseOffsetX = trackInset + CGFloat(effectiveIdx) * stepX
            let maxAllowedIndex = gears.lastIndex(where: { $0.rawValue <= fanLimit }) ?? (count - 1)
            let maxOffsetX = trackInset + CGFloat(maxAllowedIndex) * stepX
            let currentOffsetX = dragOffsetX ?? baseOffsetX
            let lensCenterX = currentOffsetX + cellWidth * 0.5

            MetalOpticalLensContainer(
                targetCenterX: lensCenterX,
                restingSize: CGSize(width: cellWidth, height: cellHeight),
                activeSize: CGSize(width: cellWidth + 14.0, height: trackHeight + 12.0),
                restingCornerRadius: 10,
                activeCornerRadius: 16,
                restingTint: accent,
                isActive: activeIndex != nil && isLiquidActive,
                isDragging: isDragging,
                textureRefreshKey: activeIndex ?? -1,
                isDark: colorScheme == .dark,
                reduceMotion: reduceMotion,
                overflowPadding: overflowPad
            ) {
                ZStack(alignment: .leading) {
                    // Layer 0: Strictly Fixed-Size 58pt Concentric Recessed Track (0.0 px growth!)
                    trackShape
                        .fill(colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.04))
                        .overlay {
                            trackShape.strokeBorder(
                                colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.07),
                                lineWidth: 0.75
                            )
                        }
                        .frame(width: totalWidth, height: trackHeight)
                        .zIndex(0)

                    // Layer 1: Official Apple Resting Tinted Gear Glass (removed cleanly during active Metal lens)
                    if !isLiquidActive, activeIndex != nil {
                        Color.clear
                            .frame(width: totalWidth, height: trackHeight)
                            .overlay(alignment: .leading) {
                                restingGearGlass(
                                    shape: cellShape,
                                    width: cellWidth,
                                    height: cellHeight,
                                    accent: accent
                                )
                                .offset(x: currentOffsetX)
                                .animation(
                                    isDragging
                                        ? nil
                                        : (reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.34, dampingFraction: 0.78)),
                                    value: activeIndex
                                )
                            }
                            .allowsHitTesting(false)
                            .zIndex(1)
                    }

                    // Layer 2: Strictly Fixed-Size Crisp 0–8 Gear Numbers & Wattages
                    HStack(spacing: cellSpacing) {
                        ForEach(gears) { gear in
                            let isSelected = !isDiabloActive && selectedGear == gear.rawValue
                            let isOverLimit = gear.rawValue > fanLimit

                            Button {
                                onSelectGear(gear.rawValue)
                            } label: {
                                VStack(spacing: 2) {
                                    Text("\(gear.rawValue)")
                                        .font(.system(size: 14.5, weight: .bold, design: .rounded))
                                        .foregroundStyle(
                                            isSelected
                                                ? Color.primary
                                                : (isOverLimit ? Color.secondary.opacity(0.4) : Color.primary.opacity(0.85))
                                        )
                                    Text("\(gear.nominalWatts)W")
                                        .font(.system(size: 10, weight: .medium))
                                        .monospacedDigit()
                                        .lineLimit(1)
                                        .foregroundStyle(isSelected ? accent : Color.secondary)
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .contentShape(cellShape)
                            }
                            .buttonStyle(.plain)
                            .disabled(isOverLimit)
                            .opacity(isOverLimit ? 0.34 : 1.0)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                    .padding(trackInset)
                    .frame(width: totalWidth, height: trackHeight)
                    .zIndex(2)
                }
                .frame(width: totalWidth, height: trackHeight)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 6, coordinateSpace: .local)
                        .onChanged { value in
                            if !isDragging {
                                isDragging = true
                            }
                            let rawOffset = value.location.x - cellWidth * 0.5
                            let clamped: CGFloat
                            if rawOffset < trackInset {
                                clamped = trackInset + (rawOffset - trackInset) * 0.16
                            } else if rawOffset > maxOffsetX {
                                clamped = maxOffsetX + (rawOffset - maxOffsetX) * 0.16
                            } else {
                                clamped = rawOffset
                            }
                            dragOffsetX = clamped

                            let centerX = value.location.x - trackInset
                            let idx = min(max(Int((centerX / max(stepX, 1)).rounded(.down)), 0), maxAllowedIndex)
                            let targetGear = gears[idx].rawValue
                            if selectedGear != targetGear || isDiabloActive {
                                onSelectGear(targetGear)
                            }
                        }
                        .onEnded { _ in
                            guard isDragging else { return }
                            let anim: Animation = reduceMotion
                                ? .easeOut(duration: 0.12)
                                : .spring(response: 0.30, dampingFraction: 0.78)
                            withAnimation(anim) {
                                isDragging = false
                                dragOffsetX = nil
                            }
                        }
                )
                .padding(overflowPad)
            }
            .frame(width: totalWidth + overflowPad * 2, height: trackHeight + overflowPad * 2)
            .offset(x: -overflowPad, y: -overflowPad)
        }
        .frame(height: trackHeight)
        .zIndex(isLiquidActive ? 20 : 0)
        .onChange(of: selectedGear) { oldVal, newVal in
            if !isDragging, oldVal != newVal, !isDiabloActive {
                triggerTransitMorph()
            }
        }
    }

    @ViewBuilder
    private func restingGearGlass(
        shape: RoundedRectangle,
        width: CGFloat,
        height: CGFloat,
        accent: Color
    ) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let tintOpacity = colorScheme == .dark ? 0.26 : 0.20
            Color.clear
                .frame(width: width, height: height)
                .glassEffect(.regular.tint(accent.opacity(tintOpacity)).interactive(), in: shape)
        } else {
            fallbackRestingGearGlass(shape: shape, width: width, height: height, accent: accent)
        }
        #else
        fallbackRestingGearGlass(shape: shape, width: width, height: height, accent: accent)
        #endif
    }

    private func fallbackRestingGearGlass(
        shape: RoundedRectangle,
        width: CGFloat,
        height: CGFloat,
        accent: Color
    ) -> some View {
        let rim = shape.strokeBorder(
            LinearGradient(
                colors: [accent.opacity(0.92), Color.white.opacity(0.42)],
                startPoint: .top,
                endPoint: .bottom
            ),
            lineWidth: 1.25
        )
        return shape
            .fill(accent.opacity(colorScheme == .dark ? 0.22 : 0.15))
            .frame(width: width, height: height)
            .overlay { rim }
    }

    private func triggerTransitMorph() {
        guard !reduceMotion else { return }
        morphResetWorkItem?.cancel()
        isTransitMorphing = true
        let work = DispatchWorkItem {
            isTransitMorphing = false
        }
        morphResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32, execute: work)
    }
}

// MARK: - Component 5: Official Apple macOS 26+ Native Liquid Glass Slider

/// Uses Apple's official native SwiftUI `Slider` on macOS 26+ (which with `sdk >= 26.0` automatically
/// renders the authentic iOS 26 / macOS Tahoe elongated-capsule track + official zero-blur optical
/// Liquid Glass loupe droplet on press/drag!). Uses a quantized `Binding<Double>` without passing
/// `step:` to `Slider` so macOS renders the clean tickless Liquid Glass track while still honoring
/// discrete step snapping, and provides a clean animated fallback on macOS 14–25.
struct LiquidGlassSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double?
    let tint: Color
    let compact: Bool

    init(
        value: Binding<Double>,
        in range: ClosedRange<Double>,
        step: Double? = nil,
        tint: Color = .blue,
        compact: Bool = false
    ) {
        self._value = value
        self.range = range
        self.step = step
        self.tint = tint
        self.compact = compact
    }

    @State private var dragFraction: CGFloat? = nil
    @State private var isPressed: Bool = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let quantizedBinding = Binding<Double>(
                get: { min(max(value, range.lowerBound), range.upperBound) },
                set: { newValue in
                    let snapped = quantizedValue(raw: newValue)
                    if abs(snapped - value) > 1e-9 {
                        value = snapped
                    }
                }
            )
            Slider(value: quantizedBinding, in: range)
                .labelsHidden()
                .tint(tint)
                .controlSize(compact ? .small : .regular)
        } else {
            fallbackSlider
        }
        #else
        fallbackSlider
        #endif
    }

    private var trackHeight: CGFloat { compact ? 5 : 6 }
    private var restingThumbSize: CGSize { compact ? CGSize(width: 24, height: 15) : CGSize(width: 28, height: 18) }
    private var controlHeight: CGFloat { compact ? 26 : 30 }

    private var normalizedValue: CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        return CGFloat((clamped - range.lowerBound) / span)
    }

    private var fallbackSlider: some View {
        GeometryReader { geo in
            let totalWidth = max(geo.size.width, restingThumbSize.width)
            let travelWidth = max(totalWidth - restingThumbSize.width, 1)
            let activeFrac = dragFraction ?? normalizedValue
            let thumbCenterX = restingThumbSize.width * 0.5 + travelWidth * activeFrac

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.11))
                    .frame(width: totalWidth, height: trackHeight)

                Capsule(style: .continuous)
                    .fill(tint)
                    .frame(width: max(trackHeight, thumbCenterX), height: trackHeight)

                Capsule(style: .continuous)
                    .fill(Color.white)
                    .frame(width: restingThumbSize.width, height: restingThumbSize.height)
                    .overlay(Capsule(style: .continuous).strokeBorder(Color.black.opacity(0.10), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.18), radius: 3, y: 1.5)
                    .scaleEffect((isPressed && !reduceMotion) ? 1.18 : 1.0)
                    .offset(x: thumbCenterX - restingThumbSize.width * 0.5)
            }
            .frame(width: totalWidth, height: controlHeight)
            .contentShape(Rectangle())
            .animation(
                dragFraction != nil ? nil : (reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.28, dampingFraction: 0.78)),
                value: normalizedValue
            )
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: isPressed)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { gesture in
                        guard isEnabled else { return }
                        isPressed = true
                        let rawFrac = (gesture.location.x - restingThumbSize.width * 0.5) / travelWidth
                        let clampedFrac = min(max(rawFrac, 0), 1)
                        dragFraction = clampedFrac
                        let stepped = quantizedValue(for: clampedFrac)
                        if abs(stepped - value) > 1e-9 {
                            value = stepped
                        }
                    }
                    .onEnded { _ in
                        guard isEnabled else { return }
                        dragFraction = nil
                        isPressed = false
                    }
            )
        }
        .frame(height: controlHeight)
        .opacity(isEnabled ? 1.0 : 0.42)
    }

    private func quantizedValue(for fraction: CGFloat) -> Double {
        let raw = range.lowerBound + Double(fraction) * (range.upperBound - range.lowerBound)
        return quantizedValue(raw: raw)
    }

    private func quantizedValue(raw: Double) -> Double {
        let clamped = min(max(raw, range.lowerBound), range.upperBound)
        guard let step, step > 0 else { return clamped }
        let steps = ((clamped - range.lowerBound) / step).rounded()
        let snapped = range.lowerBound + steps * step
        let precision = step < 0.1 ? 1000.0 : (step < 1.0 ? 100.0 : 1.0)
        let clean = (snapped * precision).rounded() / precision
        return min(max(clean, range.lowerBound), range.upperBound)
    }
}

// MARK: - View Extensions

extension View {
    func surfaceCard(cornerRadius: CGFloat = 20, tint: Color? = nil) -> some View {
        modifier(SurfaceCardModifier(cornerRadius: cornerRadius, tint: tint))
    }

    func insetSurface(cornerRadius: CGFloat = 12, tint: Color? = nil) -> some View {
        modifier(InsetSurfaceModifier(cornerRadius: cornerRadius, tint: tint))
    }

    func liquidGlassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(LiquidGlassCapsuleModifier(tint: tint, interactive: interactive))
    }

    func liquidGlassCircle(tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(LiquidGlassCircleModifier(tint: tint, interactive: interactive))
    }

    func liquidGlassButton(
        prominent: Bool = false,
        tint: Color? = nil,
        shape: ButtonBorderShape = .capsule
    ) -> some View {
        modifier(AdaptiveGlassButtonModifier(prominent: prominent, tint: tint, borderShape: shape))
    }

    func surfaceCapsuleButton(
        tint: Color? = nil,
        destructive: Bool = false,
        height: CGFloat = 32,
        horizontalPadding: CGFloat = 14,
        fullWidth: Bool = false,
        isCircle: Bool = false
    ) -> some View {
        buttonStyle(
            SurfaceCapsuleButtonStyle(
                tint: tint,
                destructive: destructive,
                height: height,
                horizontalPadding: horizontalPadding,
                fullWidth: fullWidth,
                isCircle: isCircle
            )
        )
    }

    func liquidGlassSwitch(tint: Color = .blue, hidesLabel: Bool = false) -> some View {
        toggleStyle(LiquidGlassSwitchStyle(tint: tint, hidesLabel: hidesLabel))
    }
}

// MARK: - Calm Atmospheric Backdrop

enum CoolerAmbientMood: Equatable {
    case idle
    case cooling
    case diablo
    case warning
    case yielded
}

struct AmbientLiquidBackdrop: View {
    let mood: CoolerAmbientMood
    let customAccent: Color?

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            baseSurface

            RadialGradient(
                colors: [primaryGlow.opacity(colorScheme == .dark ? 0.20 : 0.12), .clear],
                center: .topLeading,
                startRadius: 30,
                endRadius: 560
            )

            RadialGradient(
                colors: [secondaryGlow.opacity(colorScheme == .dark ? 0.14 : 0.09), .clear],
                center: .bottomTrailing,
                startRadius: 40,
                endRadius: 520
            )
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.7), value: mood)
    }

    private var baseSurface: Color {
        colorScheme == .dark
            ? Color(nsColor: .windowBackgroundColor)
            : Color(nsColor: .underPageBackgroundColor)
    }

    private var primaryGlow: Color {
        if let customAccent, mood == .cooling {
            return customAccent
        }
        switch mood {
        case .idle: return Color.blue.opacity(0.45)
        case .cooling: return Color.cyan
        case .diablo: return Color.red
        case .warning: return Color.orange
        case .yielded: return Color.indigo
        }
    }

    private var secondaryGlow: Color {
        switch mood {
        case .idle: return Color.indigo.opacity(0.30)
        case .cooling: return Color.blue
        case .diablo: return Color.orange
        case .warning: return Color.red
        case .yielded: return Color.orange.opacity(0.45)
        }
    }
}
