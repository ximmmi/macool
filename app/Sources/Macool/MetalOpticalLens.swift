import AppKit
import Metal
import QuartzCore
import SwiftUI

// MARK: - Public Metal Optical Liquid Glass Lens Engine (Zero Interior Blur, 120fps On-Demand)

/// Runtime-compiled Metal optical lens engine delivering true iOS 26 / Telegram-grade Liquid Glass
/// edge-lens refraction directly over text, icons, and stationary track borders with strictly
/// `0.0 px` interior blur.
///
/// Why public Metal instead of `.glassEffect(.clear)` over text?
/// Apple's public `SwiftUI.Glass.clear` (`NSGlassEffectViewStyleClear`) couples edge refraction with
/// an unavoidable ~2–4 pt interior Gaussian blur (Apple reserves its zero-blur Loupe variant for
/// private internal controls). Compiling a standard Metal fragment shader via public
/// `MTLDevice.makeLibrary(source:)` gives razor-sharp center magnification, analytical SDF Snell's-law
/// curved rim refraction, subtle chromatic rim dispersion, Fresnel catchlights, and 0.0% idle cost
/// on macOS 14–27.2+ with zero private APIs and zero external `.metallib` toolchain dependencies.
final class MetalOpticalLensEngine: @unchecked Sendable {
    static let shared = MetalOpticalLensEngine()

    let device: MTLDevice?
    let commandQueue: MTLCommandQueue?
    let pipeline: MTLRenderPipelineState?

    struct Uniforms {
        var viewSize: SIMD2<Float>
        var lensCenter: SIMD2<Float>
        var lensHalfSize: SIMD2<Float>
        var cornerRadius: Float
        var intensity: Float         // 0..1 crystal optical bloom
        var isDark: Float            // 0 light, 1 dark
        var settleTintWeight: Float  // 0..1 soft resting pill tint coalescing underneath text on settle
        var _pad0: Float = 0
        var _pad1: Float = 0
        var tintColor: SIMD4<Float>
    }

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexOut {
        float4 position [[position]];
        float2 uv;
    };

    struct Uniforms {
        float2 viewSize;
        float2 lensCenter;
        float2 lensHalfSize;
        float cornerRadius;
        float intensity;
        float isDark;
        float settleTintWeight;
        float _pad0;
        float _pad1;
        float4 tintColor;
    };

    vertex VertexOut opticalLensVertex(uint vid [[vertex_id]]) {
        float2 positions[4] = {
            float2(-1.0, -1.0),
            float2( 1.0, -1.0),
            float2(-1.0,  1.0),
            float2( 1.0,  1.0)
        };
        float2 uvs[4] = {
            float2(0.0, 1.0),
            float2(1.0, 1.0),
            float2(0.0, 0.0),
            float2(1.0, 0.0)
        };
        VertexOut out;
        out.position = float4(positions[vid], 0.0, 1.0);
        out.uv = uvs[vid];
        return out;
    }

    static inline float sdRoundedRect(float2 p, float2 halfSize, float radius) {
        float r = min(radius, min(halfSize.x, halfSize.y));
        float2 q = abs(p) - (halfSize - float2(r));
        return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
    }

    static inline float4 sampleTex(float2 pos, texture2d<float> tex, sampler s, float2 viewSize) {
        float2 uv = pos / max(viewSize, float2(1.0));
        if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
            return float4(0.0);
        }
        return tex.sample(s, uv);
    }

    fragment float4 opticalLensFragment(
        VertexOut in [[stage_in]],
        texture2d<float> tex [[texture(0)]],
        constant Uniforms &u [[buffer(0)]]
    ) {
        constexpr sampler s(address::clamp_to_edge, filter::linear);
        float2 pos = in.uv * u.viewSize;
        float4 backdrop = sampleTex(pos, tex, s, u.viewSize);

        float bloom = u.intensity;
        if (bloom <= 0.002 && u.settleTintWeight <= 0.002) {
            return backdrop;
        }

        float2 p = pos - u.lensCenter;
        float2 halfSize = max(u.lensHalfSize, float2(1.0));
        float r = min(u.cornerRadius, min(halfSize.x, halfSize.y));
        float d = sdRoundedRect(p, halfSize, r);

        if (d > 22.0) {
            return backdrop;
        }

        // Soft elevated drop shadow composited cleanly OVER un-lensed backdrop
        float shadowY = mix(1.4, 2.8, bloom);
        float2 sp = p - float2(0.0, shadowY);
        float dShadow = sdRoundedRect(sp, halfSize, r);
        float shadowFalloff = mix(0.45, 0.27, bloom);
        float shadowMask = exp(-max(dShadow, 0.0) * shadowFalloff) * smoothstep(20.0, 0.0, max(dShadow, 0.0));
        float baseShadow = (u.isDark > 0.5) ? mix(0.28, 0.34, bloom) : mix(0.14, 0.13, bloom);
        float shadowAlpha = shadowMask * baseShadow * max(bloom, u.settleTintWeight * 0.4);

        float3 outRGB = backdrop.rgb * (1.0 - shadowAlpha);
        float outA = shadowAlpha + backdrop.a * (1.0 - shadowAlpha);
        float4 outsideOut = float4(outRGB, outA);

        if (d > 0.8) {
            return outsideOut;
        }

        // Analytical outward normal of the rounded-rect / capsule SDF
        float eps = 0.65;
        float2 grad = float2(
            sdRoundedRect(p + float2(eps, 0.0), halfSize, r) - sdRoundedRect(p - float2(eps, 0.0), halfSize, r),
            sdRoundedRect(p + float2(0.0, eps), halfSize, r) - sdRoundedRect(p - float2(0.0, eps), halfSize, r)
        );
        float gLen = length(grad);
        float2 n = (gLen > 1e-4) ? (grad / gLen) : float2(0.0, -1.0);

        float edgeDist = max(-d, 0.0);
        float minHalf = min(halfSize.x, halfSize.y);
        float bevel = clamp(minHalf * 0.72, 6.0, 14.0);
        float t = clamp(edgeDist / bevel, 0.0, 1.0);
        float edgeFactor = 1.0 - t;

        // 0.0 px INTERIOR BLUR! True physical optical convex glass droplet:
        // Razor-sharp ~1.068x center optical magnification + crisp Snell's-law inward rim bending
        // directly over text strokes, numbers, and stationary track borders!
        float rimBend = pow(edgeFactor, 2.15);
        float2 centerMag = -p * (0.068 * bloom);
        float2 edgeRefract = -n * (rimBend * 13.5 * bloom);
        float2 samplePos = pos + centerMag + edgeRefract;

        // Delicate RGB prism dispersion strictly along the steepest outer glass bevel
        float disp = rimBend * 0.72 * bloom;
        float4 sR = sampleTex(samplePos - n * disp, tex, s, u.viewSize);
        float4 sG = sampleTex(samplePos, tex, s, u.viewSize);
        float4 sB = sampleTex(samplePos + n * disp, tex, s, u.viewSize);

        float3 refractedRGB = float3(sR.r, sG.g, sB.b);
        float refractedA = max(max(sR.a, sG.a), sB.a);

        // Pure crystal-clear interior (no milky fog); on settle, softly coalesce resting tint UNDER crisp text
        float3 glassBody = refractedRGB;
        float glassA = refractedA;
        if (u.settleTintWeight > 0.002) {
            float underA = clamp(u.tintColor.a * u.settleTintWeight, 0.0, 0.55);
            float3 underRGB = u.tintColor.rgb * underA;
            glassBody = refractedRGB + underRGB * (1.0 - refractedA);
            glassA = refractedA + underA * (1.0 - refractedA);
        } else {
            float crystalSheen = ((u.isDark > 0.5) ? 0.035 : 0.02) * bloom;
            glassBody = refractedRGB + float3(1.0) * crystalSheen * (1.0 - refractedA);
            glassA = refractedA + crystalSheen * (1.0 - refractedA);
        }

        // Directional Fresnel specular rim catchlights (top-left key light + bottom-right internal caustic)
        float2 lightTL = normalize(float2(-0.55, -0.83));
        float2 lightBR = normalize(float2( 0.55,  0.83));
        float d1 = max(dot(n, lightTL), 0.0);
        float d2 = max(dot(n, lightBR), 0.0);

        float outerRim = smoothstep(2.2, 0.0, edgeDist);
        float innerSheen = pow(edgeFactor, 3.0);
        float spec = outerRim * (0.38 + 0.62 * d1 + 0.34 * d2) + innerSheen * (0.07 + 0.20 * d1 + 0.13 * d2);
        spec = clamp(spec * ((u.isDark > 0.5) ? 0.68 : 0.90) * bloom, 0.0, 0.90);

        // Premultiplied Source-Over specular catchlight
        float3 crystalRGB = float3(1.0) * spec + glassBody * (1.0 - spec);
        float crystalA = spec + glassA * (1.0 - spec);

        // Delicate outer contact rim contour so pure transparent crystal reads crisply on bright cards
        float contour = smoothstep(1.3, 0.25, edgeDist) * (1.0 - smoothstep(0.25, 0.0, edgeDist));
        float contourA = contour * ((u.isDark > 0.5) ? 0.28 : 0.20) * bloom;
        float3 contourColor = (u.isDark > 0.5) ? float3(1.0) : float3(0.08, 0.14, 0.24);
        crystalRGB = contourColor * contourA + crystalRGB * (1.0 - contourA);
        crystalA = contourA + crystalA * (1.0 - contourA);

        float4 lensOut = float4(crystalRGB, crystalA);
        float insideAlpha = smoothstep(0.65, -0.65, d);
        return mix(outsideOut, lensOut, insideAlpha);
    }
    """

    private init() {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let queue = dev.makeCommandQueue()
        else {
            device = nil
            commandQueue = nil
            pipeline = nil
            return
        }
        device = dev
        commandQueue = queue
        do {
            let lib = try dev.makeLibrary(source: Self.shaderSource, options: nil)
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = lib.makeFunction(name: "opticalLensVertex")
            desc.fragmentFunction = lib.makeFunction(name: "opticalLensFragment")
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            desc.colorAttachments[0].isBlendingEnabled = true
            desc.colorAttachments[0].sourceRGBBlendFactor = .one
            desc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            desc.colorAttachments[0].sourceAlphaBlendFactor = .one
            desc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            pipeline = try dev.makeRenderPipelineState(descriptor: desc)
        } catch {
            pipeline = nil
        }
    }

    @MainActor
    func captureTexture(from view: NSView, scale: CGFloat, colorSpace: CGColorSpace) -> MTLTexture? {
        guard let dev = device else { return nil }
        let b = view.bounds
        guard b.width > 1, b.height > 1 else { return nil }
        let wPx = max(Int((b.width * scale).rounded()), 1)
        let hPx = max(Int((b.height * scale).rounded()), 1)

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: wPx,
            pixelsHigh: hPx,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: wPx * 4,
            bitsPerPixel: 32
        ) else { return nil }
        rep.size = b.size

        view.cacheDisplay(in: b, to: rep)

        guard let cgImage = rep.cgImage else { return nil }
        var bgra = [UInt8](repeating: 0, count: wPx * hPx * 4)
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(
            data: &bgra,
            width: wPx,
            height: hPx,
            bitsPerComponent: 8,
            bytesPerRow: wPx * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: wPx, height: hPx))

        let td = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: wPx,
            height: hPx,
            mipmapped: false
        )
        td.usage = .shaderRead
        guard let tex = dev.makeTexture(descriptor: td) else { return nil }
        tex.replace(
            region: MTLRegionMake2D(0, 0, wPx, hPx),
            mipmapLevel: 0,
            withBytes: bgra,
            bytesPerRow: wPx * 4
        )
        return tex
    }
}

// MARK: - 120fps Spring-Driven Metal Optical Lens Container (Stationary Track + Zero-Blur Overflowing Droplet)

/// Hosts a fixed-size SwiftUI control inside a zero-layout-shift padded surface with an on-demand
/// 120fps transparent `CAMetalLayer` on top. Idle GPU/CPU cost is strictly `0.0%` (`CADisplayLink`
/// runs ONLY while the crystal-clear Liquid Glass droplet is actively blooming, gliding, or dragging).
struct MetalOpticalLensContainer<Content: View>: NSViewRepresentable {
    let targetCenterX: CGFloat          // in unpadded control coordinates (0...controlWidth)
    let restingSize: CGSize             // unpadded slot size
    let activeSize: CGSize              // enlarged overflowing crystal lens size
    let restingCornerRadius: CGFloat
    let activeCornerRadius: CGFloat
    let restingTint: Color
    let isActive: Bool                  // true during click-glide or active drag
    let isDragging: Bool                // true during continuous pointer drag (0ms X tracking)
    let textureRefreshKey: Int          // changes when selected label highlight changes
    let isDark: Bool
    let reduceMotion: Bool
    let overflowPadding: CGFloat
    @ViewBuilder let content: () -> Content

    func makeNSView(context: Context) -> MetalOpticalLensHostView<Content> {
        let host = MetalOpticalLensHostView(rootView: content(), overflowPadding: overflowPadding)
        host.applyState(
            rootView: content(),
            targetCenterX: targetCenterX,
            restingSize: restingSize,
            activeSize: activeSize,
            restingCornerRadius: restingCornerRadius,
            activeCornerRadius: activeCornerRadius,
            restingTint: restingTint,
            isActive: isActive,
            isDragging: isDragging,
            textureRefreshKey: textureRefreshKey,
            isDark: isDark,
            reduceMotion: reduceMotion
        )
        return host
    }

    func updateNSView(_ nsView: MetalOpticalLensHostView<Content>, context: Context) {
        nsView.applyState(
            rootView: content(),
            targetCenterX: targetCenterX,
            restingSize: restingSize,
            activeSize: activeSize,
            restingCornerRadius: restingCornerRadius,
            activeCornerRadius: activeCornerRadius,
            restingTint: restingTint,
            isActive: isActive,
            isDragging: isDragging,
            textureRefreshKey: textureRefreshKey,
            isDark: isDark,
            reduceMotion: reduceMotion
        )
    }

    static func dismantleNSView(_ nsView: MetalOpticalLensHostView<Content>, coordinator: ()) {
        nsView.tearDown()
    }
}

@MainActor
final class MetalOpticalLensHostView<Content: View>: NSView {
    private let backdropHolder = NSView(frame: .zero)
    private let hosting: NSHostingView<Content>
    private let metalLayer = CAMetalLayer()
    private let overflowPadding: CGFloat

    private var cachedTexture: MTLTexture?
    private var lastTextureRefreshKey: Int = -1
    private var needsTextureCapture: Bool = false

    // Targets
    private var targetX: CGFloat = 0
    private var targetBloom: CGFloat = 0
    private var restingSize: CGSize = .zero
    private var activeSize: CGSize = .zero
    private var restingRadius: CGFloat = 14
    private var activeRadius: CGFloat = 18
    private var restingTintColor: Color = .cyan
    private var tintRGBA: SIMD4<Float> = SIMD4<Float>(0.0, 0.72, 0.96, 0.22)
    private var lastResolvedTintColor: Color?
    private var lastResolvedIsDark: Bool?
    private var lastResolvedAppearanceName: NSAppearance.Name?
    private var isDragging: Bool = false
    private var isDark: Bool = false
    private var reduceMotion: Bool = false

    // Live spring state
    private var hasInitializedX: Bool = false
    private var curX: CGFloat = 0
    private var velX: CGFloat = 0
    private var curBloom: CGFloat = 0
    private var velBloom: CGFloat = 0

    private nonisolated(unsafe) var displayLink: CADisplayLink?
    private var lastFrameTimestamp: CFTimeInterval = 0

    init(rootView: Content, overflowPadding: CGFloat) {
        self.hosting = NSHostingView(rootView: rootView)
        self.overflowPadding = overflowPadding
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.backgroundColor = NSColor.clear.cgColor

        backdropHolder.wantsLayer = true
        backdropHolder.layer?.masksToBounds = false
        backdropHolder.layer?.backgroundColor = NSColor.clear.cgColor
        backdropHolder.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backdropHolder)
        NSLayoutConstraint.activate([
            backdropHolder.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdropHolder.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdropHolder.topAnchor.constraint(equalTo: topAnchor),
            backdropHolder.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.translatesAutoresizingMaskIntoConstraints = false
        backdropHolder.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: backdropHolder.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: backdropHolder.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: backdropHolder.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: backdropHolder.bottomAnchor),
        ])

        metalLayer.device = MetalOpticalLensEngine.shared.device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.isOpaque = false
        metalLayer.framebufferOnly = true
        // Synchronize Metal presentation with Core Animation transactions so hiding `backdropHolder`
        // and revealing `metalLayer` happens on the EXACT same vsync frame (zero 1-frame white flash!).
        metalLayer.presentsWithTransaction = true
        metalLayer.zPosition = 999
        metalLayer.isHidden = true
        layer?.addSublayer(metalLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        displayLink?.invalidate()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            stopDisplayLinkAndHide()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        resolveTintRGBAIfNeeded()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        let activeRect = bounds.insetBy(dx: overflowPadding, dy: overflowPadding)
        guard activeRect.contains(local) else { return nil }
        return super.hitTest(point)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.frame = bounds
        CATransaction.commit()
        if !metalLayer.isHidden {
            if targetBloom > 0.5 {
                needsTextureCapture = true
            }
            renderFrame()
        }
    }

    private func resolveTintRGBAIfNeeded() {
        let appearanceName = effectiveAppearance.name
        if lastResolvedTintColor == restingTintColor,
           lastResolvedIsDark == isDark,
           lastResolvedAppearanceName == appearanceName
        {
            return
        }
        lastResolvedTintColor = restingTintColor
        lastResolvedIsDark = isDark
        lastResolvedAppearanceName = appearanceName

        let baseAlpha: Float = isDark ? 0.24 : 0.20
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if let srgb = NSColor(restingTintColor).usingColorSpace(.sRGB) {
                self.tintRGBA = SIMD4<Float>(
                    Float(srgb.redComponent),
                    Float(srgb.greenComponent),
                    Float(srgb.blueComponent),
                    baseAlpha
                )
            }
        }
    }

    private func resolvedColorSpace() -> CGColorSpace {
        window?.colorSpace?.cgColorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    }

    func applyState(
        rootView: Content,
        targetCenterX: CGFloat,
        restingSize: CGSize,
        activeSize: CGSize,
        restingCornerRadius: CGFloat,
        activeCornerRadius: CGFloat,
        restingTint: Color,
        isActive: Bool,
        isDragging: Bool,
        textureRefreshKey: Int,
        isDark: Bool,
        reduceMotion: Bool
    ) {
        hosting.rootView = rootView

        let paddedX = targetCenterX + overflowPadding
        let wasActive = self.targetBloom > 0.5
        let selectionChanged = (textureRefreshKey != lastTextureRefreshKey)

        self.targetX = paddedX
        self.restingSize = restingSize
        self.activeSize = activeSize
        self.restingRadius = restingCornerRadius
        self.activeRadius = activeCornerRadius
        self.restingTintColor = restingTint
        self.isDragging = isDragging
        self.isDark = isDark
        self.reduceMotion = reduceMotion
        self.targetBloom = (isActive && !reduceMotion) ? 1.0 : 0.0
        resolveTintRGBAIfNeeded()

        if !hasInitializedX || targetCenterX <= 0.01 {
            if targetCenterX > 0.01 {
                curX = paddedX
                velX = 0
                hasInitializedX = true
            }
        } else if isDragging {
            curX = paddedX
            velX = 0
        } else if !isActive && curBloom <= 0.004 && !selectionChanged {
            // Keep resting X aligned across window resizes while preserving previous X for click-glides
            curX = paddedX
            velX = 0
        }

        if isActive && !wasActive {
            needsTextureCapture = true
        }
        if selectionChanged {
            lastTextureRefreshKey = textureRefreshKey
            if isActive || curBloom > 0.01 {
                needsTextureCapture = true
            }
        }

        let shouldRun = (targetBloom > 0.002) || (curBloom > 0.004)
        if shouldRun {
            // Capture synchronously on Frame 0 (only while active, never capturing restingThumb during settle tail)
            if (needsTextureCapture && targetBloom > 0.5) || cachedTexture == nil {
                captureBackdropTexture()
            }
            if cachedTexture != nil {
                renderFrame()
            }
            // Schedule one deferred capture after SwiftUI finishes any async text style commit
            if targetBloom > 0.5 && (selectionChanged || (isActive && !wasActive)) {
                scheduleCleanCapture()
            }
            startDisplayLinkIfNeeded()
        } else {
            stopDisplayLinkAndHide()
        }
    }

    private func scheduleCleanCapture() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.targetBloom > 0.5 else { return }
            self.captureBackdropTexture()
            self.renderFrame()
        }
    }

    private func captureBackdropTexture() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let cs = resolvedColorSpace()
        hosting.layoutSubtreeIfNeeded()
        // cacheDisplay reads `hosting` offscreen independent of `backdropHolder.layer.opacity`
        // and excludes sibling `metalLayer`, capturing 100% pure un-lensed stationary track + text!
        if let tex = MetalOpticalLensEngine.shared.captureTexture(from: hosting, scale: scale, colorSpace: cs) {
            cachedTexture = tex
            needsTextureCapture = false
        }
    }

    private func startDisplayLinkIfNeeded() {
        guard displayLink == nil else { return }
        lastFrameTimestamp = CACurrentMediaTime()
        let link = self.displayLink(target: self, selector: #selector(handleDisplayLink(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func tearDown() {
        stopDisplayLinkAndHide()
        cachedTexture = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.drawableSize = .zero
        CATransaction.commit()
    }

    private func stopDisplayLinkAndHide() {
        displayLink?.invalidate()
        displayLink = nil
        curBloom = 0
        velBloom = 0
        velX = 0
        cachedTexture = nil
        // Atomic CA transaction: restore underlying SwiftUI view and hide Metal layer on the exact same vsync
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropHolder.layer?.opacity = 1.0
        metalLayer.isHidden = true
        CATransaction.commit()
    }

    @objc private func handleDisplayLink(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = CGFloat(min(max(now - lastFrameTimestamp, 1.0 / 240.0), 1.0 / 30.0))
        lastFrameTimestamp = now

        // Spring physics for horizontal glide (0ms direct tracking while pointer-dragging)
        if !isDragging {
            let kX: CGFloat = 280.0
            let cX: CGFloat = 25.0
            let accX = kX * (targetX - curX) - cX * velX
            velX += accX * dt
            curX += velX * dt
        } else {
            curX = targetX
            velX = 0
        }

        // Spring physics for crystal droplet bloom / settle
        let kB: CGFloat = targetBloom > curBloom ? 520.0 : 320.0
        let cB: CGFloat = targetBloom > curBloom ? 30.0 : 27.0
        let accB = kB * (targetBloom - curBloom) - cB * velBloom
        velBloom += accB * dt
        curBloom = min(max(curBloom + velBloom * dt, 0.0), 1.12)

        if (needsTextureCapture && targetBloom > 0.5) || cachedTexture == nil {
            captureBackdropTexture()
        }

        renderFrame()

        let xSettled = abs(targetX - curX) < 0.25 && abs(velX) < 1.0
        let bSettled = abs(targetBloom - curBloom) < 0.008 && abs(velBloom) < 0.05
        if targetBloom <= 0.002 && bSettled && (xSettled || curBloom <= 0.002) {
            curX = targetX
            stopDisplayLinkAndHide()
        } else if !isDragging && targetBloom > 0.5 && xSettled && bSettled {
            curX = targetX
            velX = 0
            curBloom = 1.0
            velBloom = 0
            renderFrame()
            displayLink?.invalidate()
            displayLink = nil
        }
    }

    private func renderFrame() {
        guard let queue = MetalOpticalLensEngine.shared.commandQueue,
              let pipeline = MetalOpticalLensEngine.shared.pipeline,
              let tex = cachedTexture,
              bounds.width > 2, bounds.height > 2
        else { return }

        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let cs = resolvedColorSpace()
        if metalLayer.colorspace !== cs {
            metalLayer.colorspace = cs
        }
        metalLayer.contentsScale = scale
        let dW = max(Int((bounds.width * scale).rounded()), 1)
        let dH = max(Int((bounds.height * scale).rounded()), 1)
        if Int(metalLayer.drawableSize.width) != dW || Int(metalLayer.drawableSize.height) != dH {
            metalLayer.drawableSize = CGSize(width: dW, height: dH)
        }

        guard let drawable = metalLayer.nextDrawable(),
              let cmd = queue.makeCommandBuffer()
        else { return }

        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = drawable.texture
        rpd.colorAttachments[0].loadAction = .clear
        rpd.colorAttachments[0].storeAction = .store
        rpd.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)

        guard let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }
        enc.setRenderPipelineState(pipeline)
        enc.setFragmentTexture(tex, index: 0)

        let bClamped = Float(min(max(curBloom, 0.0), 1.0))
        let w = Float(restingSize.width + (activeSize.width - restingSize.width) * curBloom)
        let h = Float(restingSize.height + (activeSize.height - restingSize.height) * curBloom)
        let r = Float(restingRadius + (activeRadius - restingRadius) * curBloom)
        // Smooth resting-tint morph on BOTH lift-off (0 -> 1) and settle-down (1 -> 0) for zero color pop!
        let tintWeight: Float = max(0.0, 1.0 - min(bClamped / 0.65, 1.0))

        var uniforms = MetalOpticalLensEngine.Uniforms(
            viewSize: SIMD2<Float>(Float(bounds.width), Float(bounds.height)),
            lensCenter: SIMD2<Float>(Float(curX), Float(bounds.height * 0.5)),
            lensHalfSize: SIMD2<Float>(max(w * 0.5, 1.0), max(h * 0.5, 1.0)),
            cornerRadius: max(r, 1.0),
            intensity: bClamped,
            isDark: isDark ? 1.0 : 0.0,
            settleTintWeight: tintWeight,
            tintColor: tintRGBA
        )
        enc.setFragmentBytes(&uniforms, length: MemoryLayout<MetalOpticalLensEngine.Uniforms>.stride, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        enc.endEncoding()

        // Commit & waitUntilScheduled, then present drawable + swap layer visibility inside ONE atomic
        // CATransaction so the GPU texture and layer visibility land on the EXACT same vsync frame!
        cmd.commit()
        cmd.waitUntilScheduled()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.isHidden = false
        backdropHolder.layer?.opacity = 0.0
        drawable.present()
        CATransaction.commit()
    }
}
