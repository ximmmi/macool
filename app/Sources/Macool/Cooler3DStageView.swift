import AppKit
import MacoolCore
import QuartzCore
import SceneKit
import SwiftUI

// MARK: - SwiftUI Interactive 3D Cooler Stage

struct Cooler3DStageView: View {
    let colorway: CoolerColorway
    let rgbModeKind: RGBPresetKind
    let rgbColor: Color
    let rpm: Int
    let isCooling: Bool
    let isDiablo: Bool
    let lowPowerMode: Bool
    let resetToken: Int
    @Binding var isUserRotated: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    init(
        colorway: CoolerColorway,
        rgbModeKind: RGBPresetKind,
        rgbColor: Color,
        rpm: Int,
        isCooling: Bool,
        isDiablo: Bool,
        lowPowerMode: Bool,
        resetToken: Int,
        isUserRotated: Binding<Bool>
    ) {
        self.colorway = colorway
        self.rgbModeKind = rgbModeKind
        self.rgbColor = rgbColor
        self.rpm = rpm
        self.isCooling = isCooling
        self.isDiablo = isDiablo
        self.lowPowerMode = lowPowerMode
        self.resetToken = resetToken
        self._isUserRotated = isUserRotated
    }

    var body: some View {
        Cooler3DSCNViewRepresentable(
            colorway: colorway,
            rgbModeKind: rgbModeKind,
            rgbColor: rgbColor,
            rpm: rpm,
            isCooling: isCooling,
            isDiablo: isDiablo,
            lowPowerMode: lowPowerMode,
            resetToken: resetToken,
            reduceMotion: reduceMotion,
            colorScheme: colorScheme,
            isUserRotated: $isUserRotated
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityHint("拖拽可 360 度旋转视角，双击恢复标准视角")
    }

    private var accessibilitySummary: String {
        let coolingText = isDiablo
            ? "破坏神超频制冷中"
            : ((isCooling || rpm > 100) ? "制冷运行中，风扇 \(rpm) 转每分" : "待机状态")
        return "Macool 8 Pro \(colorway.displayName) 3D 交互模型，\(coolingText)，灯效\(rgbModeKind.displayName)"
    }
}

// MARK: - NSViewRepresentable Bridge

private struct Cooler3DSCNViewRepresentable: NSViewRepresentable {
    let colorway: CoolerColorway
    let rgbModeKind: RGBPresetKind
    let rgbColor: Color
    let rpm: Int
    let isCooling: Bool
    let isDiablo: Bool
    let lowPowerMode: Bool
    let resetToken: Int
    let reduceMotion: Bool
    let colorScheme: ColorScheme
    @Binding var isUserRotated: Bool

    func makeCoordinator() -> Cooler3DStageCoordinator {
        Cooler3DStageCoordinator(initialColorway: colorway, initialResetToken: resetToken)
    }

    func makeNSView(context: Context) -> DraggableCoolerSCNView {
        let coordinator = context.coordinator
        coordinator.configureInitialState(
            colorway: colorway,
            rgbModeKind: rgbModeKind,
            rgbColor: rgbColor,
            rpm: rpm,
            isCooling: isCooling,
            isDiablo: isDiablo,
            lowPowerMode: lowPowerMode,
            resetToken: resetToken,
            reduceMotion: reduceMotion,
            colorScheme: colorScheme
        )

        let view = DraggableCoolerSCNView()
        view.scene = coordinator.rig.scene
        view.pointOfView = coordinator.rig.cameraNode
        view.backgroundColor = .clear
        view.rendersContinuously = false
        view.allowsCameraControl = false
        view.autoenablesDefaultLighting = false
        view.antialiasingMode = lowPowerMode ? .multisampling2X : .multisampling4X
        view.preferredFramesPerSecond = lowPowerMode ? 30 : 60
        view.isPlaying = false
        view.delegate = coordinator

        let rotatedBinding = _isUserRotated
        coordinator.onUserRotatedChanged = { rotated in
            if rotatedBinding.wrappedValue != rotated {
                rotatedBinding.wrappedValue = rotated
            }
        }
        coordinator.attach(scnView: view)

        view.onDragBegan = { [weak coordinator] in
            coordinator?.handleDragBegan()
        }
        view.onDragDelta = { [weak coordinator] dx, dy, dt in
            coordinator?.handleDragDelta(dx: dx, dy: dy, dt: dt)
        }
        view.onDragEnded = { [weak coordinator] in
            coordinator?.handleDragEnded()
        }
        view.onDoubleClick = { [weak coordinator] in
            coordinator?.handleDoubleClickReset()
        }
        view.onWindowVisibilityChanged = { [weak coordinator] visible in
            coordinator?.setWindowVisible(visible)
        }
        view.onAppActiveChanged = { [weak coordinator] active in
            coordinator?.setAppActive(active)
        }

        coordinator.reevaluatePlaybackState()

        return view
    }

    func updateNSView(_ nsView: DraggableCoolerSCNView, context: Context) {
        let coordinator = context.coordinator
        let rotatedBinding = _isUserRotated
        coordinator.onUserRotatedChanged = { rotated in
            if rotatedBinding.wrappedValue != rotated {
                rotatedBinding.wrappedValue = rotated
            }
        }
        coordinator.applyProps(
            colorway: colorway,
            rgbModeKind: rgbModeKind,
            rgbColor: rgbColor,
            rpm: rpm,
            isCooling: isCooling,
            isDiablo: isDiablo,
            lowPowerMode: lowPowerMode,
            resetToken: resetToken,
            reduceMotion: reduceMotion,
            colorScheme: colorScheme
        )
    }

    static func dismantleNSView(_ nsView: DraggableCoolerSCNView, coordinator: Cooler3DStageCoordinator) {
        nsView.isPlaying = false
        nsView.delegate = nil
        nsView.scene = nil
        nsView.pointOfView = nil
        nsView.tearDown()
        coordinator.detach()
    }
}

// MARK: - Interactive Occlusion-Aware SCNView

private final class DraggableCoolerSCNView: SCNView {
    var onDragBegan: (() -> Void)?
    var onDragDelta: ((CGFloat, CGFloat, TimeInterval) -> Void)?
    var onDragEnded: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var onWindowVisibilityChanged: ((Bool) -> Void)?
    var onAppActiveChanged: ((Bool) -> Void)?

    private var lastDragPoint: NSPoint?
    private var lastDragTimestamp: TimeInterval = 0
    private var isTrackingDrag: Bool = false

    private var windowObservers: [NSObjectProtocol] = []
    private var appObservers: [NSObjectProtocol] = []

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if !isPlaying {
            needsDisplay = true
        }
    }

    // MARK: Mouse Orbit & Double-Click Reset

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            endDragTrackingIfNeeded()
            onDoubleClick?()
            return
        }
        isTrackingDrag = true
        lastDragPoint = convert(event.locationInWindow, from: nil)
        lastDragTimestamp = event.timestamp
        NSCursor.closedHand.push()
        onDragBegan?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard isTrackingDrag else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if let prev = lastDragPoint {
            let dt = max(event.timestamp - lastDragTimestamp, 1.0 / 240.0)
            onDragDelta?(pt.x - prev.x, -(pt.y - prev.y), dt)
        }
        lastDragPoint = pt
        lastDragTimestamp = event.timestamp
    }

    override func mouseUp(with event: NSEvent) {
        guard isTrackingDrag else { return }
        endDragTrackingIfNeeded()
        onDragEnded?()
    }

    private func endDragTrackingIfNeeded() {
        guard isTrackingDrag else { return }
        isTrackingDrag = false
        lastDragPoint = nil
        NSCursor.pop()
    }

    // MARK: Window Occlusion & Miniaturization Lifecycle (Zero Background GPU)

    var isHostWindowVisible: Bool {
        guard let window else { return false }
        return window.isVisible
            && !window.isMiniaturized
            && window.occlusionState.contains(.visible)
            && !NSApp.isHidden
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            endDragTrackingIfNeeded()
            removeWindowObservers()
            onWindowVisibilityChanged?(false)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        installAppObserversIfNeeded()
        installWindowObservers(for: window)
        onWindowVisibilityChanged?(isHostWindowVisible)
        onAppActiveChanged?(NSApp.isActive)

        // Re-check on next runloop tick in case window occlusionState transitions right after makeKeyAndOrderFront
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.onWindowVisibilityChanged?(self.isHostWindowVisible)
            self.onAppActiveChanged?(NSApp.isActive)
        }
    }

    private func installAppObserversIfNeeded() {
        guard appObservers.isEmpty else { return }
        let center = NotificationCenter.default

        let hideObs = center.addObserver(
            forName: NSApplication.didHideNotification,
            object: NSApp,
            queue: .main
        ) { [weak self] _ in
            self?.onWindowVisibilityChanged?(false)
        }

        let unhideObs = center.addObserver(
            forName: NSApplication.didUnhideNotification,
            object: NSApp,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.onWindowVisibilityChanged?(self.isHostWindowVisible)
        }

        let resignActiveObs = center.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: NSApp,
            queue: .main
        ) { [weak self] _ in
            self?.onAppActiveChanged?(false)
        }

        let becomeActiveObs = center.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: NSApp,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.onAppActiveChanged?(true)
            self.onWindowVisibilityChanged?(self.isHostWindowVisible)
        }

        appObservers = [hideObs, unhideObs, resignActiveObs, becomeActiveObs]
    }

    private func installWindowObservers(for targetWindow: NSWindow?) {
        removeWindowObservers()
        guard let targetWindow else { return }
        let center = NotificationCenter.default

        let occlusionObs = center.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: targetWindow,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.onWindowVisibilityChanged?(self.isHostWindowVisible)
        }

        let willMiniObs = center.addObserver(
            forName: NSWindow.willMiniaturizeNotification,
            object: targetWindow,
            queue: .main
        ) { [weak self] _ in
            self?.onWindowVisibilityChanged?(false)
        }

        let didDeminiObs = center.addObserver(
            forName: NSWindow.didDeminiaturizeNotification,
            object: targetWindow,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.onWindowVisibilityChanged?(self.isHostWindowVisible)
        }

        let willCloseObs = center.addObserver(
            forName: NSWindow.willCloseNotification,
            object: targetWindow,
            queue: .main
        ) { [weak self] _ in
            self?.onWindowVisibilityChanged?(false)
        }

        windowObservers = [occlusionObs, willMiniObs, didDeminiObs, willCloseObs]
    }

    private func removeWindowObservers() {
        let center = NotificationCenter.default
        for observer in windowObservers {
            center.removeObserver(observer)
        }
        windowObservers.removeAll()
    }

    private func removeAllObservers() {
        removeWindowObservers()
        let center = NotificationCenter.default
        for observer in appObservers {
            center.removeObserver(observer)
        }
        appObservers.removeAll()
    }

    func tearDown() {
        endDragTrackingIfNeeded()
        removeAllObservers()
        onDragBegan = nil
        onDragDelta = nil
        onDragEnded = nil
        onDoubleClick = nil
        onWindowVisibilityChanged = nil
        onAppActiveChanged = nil
    }

    deinit {
        let center = NotificationCenter.default
        for observer in windowObservers {
            center.removeObserver(observer)
        }
        for observer in appObservers {
            center.removeObserver(observer)
        }
    }
}

// MARK: - Thread-Safe SceneKit Coordinator (Orbit Inertia + RPM + RGB + Idle Sleep)

private final class Cooler3DStageCoordinator: NSObject, SCNSceneRendererDelegate {
    private static let heroYaw: CGFloat = Cooler8ProSceneRig.heroYaw       // -0.53
    private static let heroPitch: CGFloat = Cooler8ProSceneRig.heroPitch   // 0.045
    private static let pitchLimit: CGFloat = 1.25
    private static let rotatedThreshold: CGFloat = 0.08
    private static let settledPoseEpsilon: CGFloat = 0.0008
    private static let settledVelocityEpsilon: CGFloat = 0.003

    let rig: Cooler8ProSceneRig

    private weak var scnView: DraggableCoolerSCNView?
    var onUserRotatedChanged: ((Bool) -> Void)?

    // Guards only pure-Swift RenderState (never held across any SceneKit call to prevent AB-BA deadlocks
    // with SceneKit's internal C3DTransaction rwlock). All post-init SCNNode/SCNMaterial mutations happen
    // exclusively inside `renderer(_:updateAtTime:)` on SceneKit's render thread.
    private let stateLock = NSLock()

    private struct PropSnapshot: Equatable {
        let colorway: CoolerColorway
        let rgbModeKind: RGBPresetKind
        let rgbColor: Color
        let rpm: Int
        let isCooling: Bool
        let isDiablo: Bool
        let lowPowerMode: Bool
        let resetToken: Int
        let reduceMotion: Bool
        let colorScheme: ColorScheme
    }

    // Main-thread-only tracked props (for change detection & visibility gating)
    private var isWindowVisible: Bool = false
    private var isAppActive: Bool = true
    private var lastPropSnapshot: PropSnapshot?
    private var lastCalibratedRGBColor: NSColor = NSColor(calibratedRed: 0.0, green: 0.76, blue: 1.0, alpha: 1.0)
    private var lastColorway: CoolerColorway
    private var lastLowPowerMode: Bool = false
    private var lastColorScheme: ColorScheme = .dark
    private var lastRGBModeKind: RGBPresetKind = .rainbow
    private var lastRGBColorKey: UInt32 = 0
    private var lastIsDiablo: Bool = false
    private var lastReduceMotion: Bool = false
    private var lastResetToken: Int

    private struct RenderState {
        var colorway: CoolerColorway = .carbonBlack
        var colorScheme: ColorScheme = .dark
        var rgbModeKind: RGBPresetKind = .rainbow
        var rgbColor: NSColor = NSColor(calibratedRed: 0.0, green: 0.76, blue: 1.0, alpha: 1.0)
        var rpm: Int = 0
        var isCooling: Bool = false
        var isDiablo: Bool = false
        var lowPowerMode: Bool = false
        var reduceMotion: Bool = false
        var isAppActive: Bool = true

        var pendingColorwaySync: Bool = false
        var pendingLowPowerSync: Bool = false
        var pendingColorSchemeSync: Bool = false
        var pendingFrameRefresh: Bool = false

        var currentYaw: CGFloat = Cooler3DStageCoordinator.heroYaw
        var currentPitch: CGFloat = Cooler3DStageCoordinator.heroPitch
        var targetYaw: CGFloat = Cooler3DStageCoordinator.heroYaw
        var targetPitch: CGFloat = Cooler3DStageCoordinator.heroPitch
        var yawVelocity: CGFloat = 0
        var pitchVelocity: CGFloat = 0
        var isDragging: Bool = false
        var isResetting: Bool = false
        var lastDragTime: CFTimeInterval = 0

        var lastFrameTime: TimeInterval = 0
        var fanAngle: CGFloat = 0
        var currentFanRadPerSec: Double = 0
        var rgbPhase: CGFloat = 0
        var breathClock: Double = 0

        var lastReportedUserRotated: Bool = false
        var pendingIdleCheck: Bool = false
    }

    private var state = RenderState()

    init(initialColorway: CoolerColorway, initialResetToken: Int) {
        self.rig = Cooler8ProSceneRig(initialColorway: initialColorway)
        self.lastColorway = initialColorway
        self.lastResetToken = initialResetToken
        self.state.colorway = initialColorway
        super.init()
    }

    /// Configures initial rig materials and render state before `SCNView` attaches the scene/delegate,
    /// so the very first displayed frame matches current props with zero render-thread contention.
    func configureInitialState(
        colorway: CoolerColorway,
        rgbModeKind: RGBPresetKind,
        rgbColor: Color,
        rpm: Int,
        isCooling: Bool,
        isDiablo: Bool,
        lowPowerMode: Bool,
        resetToken: Int,
        reduceMotion: Bool,
        colorScheme: ColorScheme
    ) {
        let calibratedColor = Self.calibratedNSColor(from: rgbColor)
        let colorKey = Self.colorKey(calibratedColor)
        let activeNow = NSApp.isActive

        lastPropSnapshot = PropSnapshot(
            colorway: colorway,
            rgbModeKind: rgbModeKind,
            rgbColor: rgbColor,
            rpm: rpm,
            isCooling: isCooling,
            isDiablo: isDiablo,
            lowPowerMode: lowPowerMode,
            resetToken: resetToken,
            reduceMotion: reduceMotion,
            colorScheme: colorScheme
        )
        lastCalibratedRGBColor = calibratedColor
        isAppActive = activeNow
        lastColorway = colorway
        lastLowPowerMode = lowPowerMode
        lastColorScheme = colorScheme
        lastRGBModeKind = rgbModeKind
        lastRGBColorKey = colorKey
        lastIsDiablo = isDiablo
        lastReduceMotion = reduceMotion
        lastResetToken = resetToken

        stateLock.lock()
        state.colorway = colorway
        state.colorScheme = colorScheme
        state.rgbModeKind = rgbModeKind
        state.rgbColor = calibratedColor
        state.rpm = rpm
        state.isCooling = isCooling
        state.isDiablo = isDiablo
        state.lowPowerMode = lowPowerMode
        state.reduceMotion = reduceMotion
        state.isAppActive = activeNow
        state.pendingColorwaySync = false
        state.pendingLowPowerSync = false
        state.pendingColorSchemeSync = false
        state.pendingFrameRefresh = false
        let pitch = state.currentPitch
        let yaw = state.currentYaw
        let fanAngle = state.fanAngle
        let brightness: CGFloat = (rgbModeKind == .off) ? 0.0 : (reduceMotion ? 1.08 : 1.12)
        stateLock.unlock()

        rig.setLowPowerMode(lowPowerMode)
        if rig.currentColorway != colorway {
            rig.applyColorway(colorway)
        }
        rig.applyColorScheme(colorScheme)
        rig.productRoot.eulerAngles = SCNVector3(pitch, yaw, 0)
        rig.fanRotorNode.eulerAngles.z = fanAngle
        rig.applyRGB(
            mode: rgbModeKind,
            color: calibratedColor,
            phaseRad: 0.0,
            brightness: brightness,
            isDiablo: isDiablo
        )
    }

    func attach(scnView: DraggableCoolerSCNView) {
        self.scnView = scnView
        self.isWindowVisible = scnView.isHostWindowVisible
        self.isAppActive = NSApp.isActive
        stateLock.lock()
        state.isAppActive = isAppActive
        stateLock.unlock()
        updatePreferredFrameRate()
    }

    func detach() {
        scnView = nil
        onUserRotatedChanged = nil
        isWindowVisible = false
        lastPropSnapshot = nil
    }

    // MARK: - Prop Synchronization (Main Thread)

    func applyProps(
        colorway: CoolerColorway,
        rgbModeKind: RGBPresetKind,
        rgbColor: Color,
        rpm: Int,
        isCooling: Bool,
        isDiablo: Bool,
        lowPowerMode: Bool,
        resetToken: Int,
        reduceMotion: Bool,
        colorScheme: ColorScheme
    ) {
        let incoming = PropSnapshot(
            colorway: colorway,
            rgbModeKind: rgbModeKind,
            rgbColor: rgbColor,
            rpm: rpm,
            isCooling: isCooling,
            isDiablo: isDiablo,
            lowPowerMode: lowPowerMode,
            resetToken: resetToken,
            reduceMotion: reduceMotion,
            colorScheme: colorScheme
        )
        if incoming == lastPropSnapshot {
            return
        }
        let rgbColorChanged = (lastPropSnapshot?.rgbColor != rgbColor)
        lastPropSnapshot = incoming

        let colorwayChanged = (lastColorway != colorway)
        let lowPowerChanged = (lastLowPowerMode != lowPowerMode)
        let schemeChanged = (lastColorScheme != colorScheme)

        let calibratedColor: NSColor
        let colorKey: UInt32
        if rgbColorChanged || schemeChanged {
            calibratedColor = Self.calibratedNSColor(from: rgbColor)
            colorKey = Self.colorKey(calibratedColor)
            lastCalibratedRGBColor = calibratedColor
        } else {
            calibratedColor = lastCalibratedRGBColor
            colorKey = lastRGBColorKey
        }

        let rgbChanged = (lastRGBModeKind != rgbModeKind)
            || (lastRGBColorKey != colorKey)
            || (lastIsDiablo != isDiablo)
            || (lastReduceMotion != reduceMotion)

        lastColorway = colorway
        lastLowPowerMode = lowPowerMode
        lastColorScheme = colorScheme
        lastRGBModeKind = rgbModeKind
        lastRGBColorKey = colorKey
        lastIsDiablo = isDiablo
        lastReduceMotion = reduceMotion

        stateLock.lock()
        state.colorway = colorway
        state.colorScheme = colorScheme
        state.rgbModeKind = rgbModeKind
        state.rgbColor = calibratedColor
        state.rpm = rpm
        state.isCooling = isCooling
        state.isDiablo = isDiablo
        state.lowPowerMode = lowPowerMode
        state.reduceMotion = reduceMotion
        if colorwayChanged {
            state.pendingColorwaySync = true
        }
        if lowPowerChanged {
            state.pendingLowPowerSync = true
        }
        if schemeChanged {
            state.pendingColorSchemeSync = true
        }
        if colorwayChanged || lowPowerChanged || schemeChanged || rgbChanged {
            state.pendingFrameRefresh = true
        }
        if reduceMotion {
            state.currentFanRadPerSec = 0
            state.yawVelocity = 0
            state.pitchVelocity = 0
        }
        stateLock.unlock()

        if lowPowerChanged, let scnView {
            updatePreferredFrameRate()
            scnView.antialiasingMode = lowPowerMode ? .multisampling2X : .multisampling4X
        }

        if resetToken != lastResetToken {
            lastResetToken = resetToken
            resetHeroPose(animated: !reduceMotion)
        }

        reevaluatePlaybackState()
    }

    // MARK: - Window Visibility & Playback Power Management (Main Thread)

    func setWindowVisible(_ visible: Bool) {
        let changed = (isWindowVisible != visible)
        isWindowVisible = visible
        if visible && changed {
            stateLock.lock()
            state.pendingFrameRefresh = true
            stateLock.unlock()
        }
        reevaluatePlaybackState()
    }

    func setAppActive(_ active: Bool) {
        let changed = (isAppActive != active)
        isAppActive = active
        stateLock.lock()
        state.isAppActive = active
        if active && changed && isWindowVisible {
            state.pendingFrameRefresh = true
        }
        stateLock.unlock()
        updatePreferredFrameRate()
        reevaluatePlaybackState()
    }

    private func updatePreferredFrameRate() {
        guard let scnView else { return }
        let targetFPS: Int
        if !isAppActive {
            targetFPS = 15
        } else {
            targetFPS = lastLowPowerMode ? 30 : 60
        }
        if scnView.preferredFramesPerSecond != targetFPS {
            scnView.preferredFramesPerSecond = targetFPS
        }
    }

    private func ensurePlayingIfVisible() {
        guard isWindowVisible, let scnView else { return }
        if !scnView.isPlaying {
            stateLock.lock()
            state.lastFrameTime = 0
            state.pendingIdleCheck = false
            stateLock.unlock()
            scnView.isPlaying = true
        }
    }

    func reevaluatePlaybackState() {
        guard let scnView else { return }

        stateLock.lock()
        state.pendingIdleCheck = false
        let needsContinuous: Bool
        if !isWindowVisible {
            needsContinuous = false
        } else {
            let pauseForInactiveLowPower = !isAppActive && state.lowPowerMode

            let orbitActive = state.isDragging
                || state.isResetting
                || abs(state.yawVelocity) > Self.settledVelocityEpsilon
                || abs(state.pitchVelocity) > Self.settledVelocityEpsilon
                || abs(state.targetYaw - state.currentYaw) > Self.settledPoseEpsilon
                || abs(state.targetPitch - state.currentPitch) > Self.settledPoseEpsilon

            let fanActive = !pauseForInactiveLowPower && !state.reduceMotion && (
                state.isCooling
                    || state.rpm > 100
                    || state.currentFanRadPerSec > 0.05
            )

            let rgbActive = !pauseForInactiveLowPower && !state.reduceMotion && (
                state.rgbModeKind == .rainbow
                    || state.rgbModeKind == .colorBreath
                    || state.rgbModeKind == .monoBreath
            )

            let hasPendingRigUpdate = state.pendingColorwaySync
                || state.pendingLowPowerSync
                || state.pendingColorSchemeSync
                || state.pendingFrameRefresh

            needsContinuous = orbitActive || fanActive || rgbActive || hasPendingRigUpdate
        }

        if !needsContinuous {
            state.lastFrameTime = 0
        }
        stateLock.unlock()

        if scnView.isPlaying != needsContinuous {
            scnView.isPlaying = needsContinuous
        }
    }

    // MARK: - Interactive Mouse Drag, Inertia & Reset (Main Thread)

    func handleDragBegan() {
        stateLock.lock()
        state.isDragging = true
        state.isResetting = false
        state.yawVelocity = 0
        state.pitchVelocity = 0
        state.lastDragTime = CACurrentMediaTime()
        stateLock.unlock()

        ensurePlayingIfVisible()
    }

    func handleDragDelta(dx: CGFloat, dy: CGFloat, dt: TimeInterval) {
        let yawDelta = dx * 0.0135
        let pitchDelta = dy * 0.0115
        let clampedDt = max(min(dt, 0.1), 1.0 / 240.0)

        var userRotatedUpdate: Bool?

        stateLock.lock()
        state.isResetting = false
        state.targetYaw += yawDelta
        state.targetPitch = min(max(state.targetPitch + pitchDelta, -Self.pitchLimit), Self.pitchLimit)

        if state.reduceMotion {
            state.yawVelocity = 0
            state.pitchVelocity = 0
        } else {
            let instYawVel = min(max(yawDelta / CGFloat(clampedDt), -8.5), 8.5)
            let instPitchVel = min(max(pitchDelta / CGFloat(clampedDt), -6.5), 6.5)
            state.yawVelocity = state.yawVelocity * 0.45 + instYawVel * 0.55
            state.pitchVelocity = state.pitchVelocity * 0.45 + instPitchVel * 0.55
        }
        state.lastDragTime = CACurrentMediaTime()

        let rotatedNow = Self.isPoseRotated(yaw: state.targetYaw, pitch: state.targetPitch)
        if rotatedNow != state.lastReportedUserRotated {
            state.lastReportedUserRotated = rotatedNow
            userRotatedUpdate = rotatedNow
        }
        stateLock.unlock()

        if let rotated = userRotatedUpdate {
            dispatchUserRotated(rotated)
        }
        ensurePlayingIfVisible()
    }

    func handleDragEnded() {
        let now = CACurrentMediaTime()

        stateLock.lock()
        state.isDragging = false
        if state.reduceMotion || (now - state.lastDragTime) > 0.065 {
            state.yawVelocity = 0
            state.pitchVelocity = 0
        } else {
            state.yawVelocity *= 0.65
            state.pitchVelocity *= 0.65
        }
        stateLock.unlock()

        reevaluatePlaybackState()
    }

    func handleDoubleClickReset() {
        stateLock.lock()
        let animated = !state.reduceMotion
        stateLock.unlock()
        resetHeroPose(animated: animated)
    }

    private func resetHeroPose(animated: Bool) {
        var userRotatedUpdate: Bool?

        stateLock.lock()
        // Take the shortest angular route (< 180 deg) back to hero yaw
        state.currentYaw = Self.heroYaw + Self.shortestAngleDelta(state.currentYaw, Self.heroYaw)
        state.targetYaw = Self.heroYaw
        state.targetPitch = Self.heroPitch
        state.yawVelocity = 0
        state.pitchVelocity = 0
        state.isDragging = false

        if animated {
            state.isResetting = true
        } else {
            state.currentYaw = Self.heroYaw
            state.currentPitch = Self.heroPitch
            state.isResetting = false
            state.pendingFrameRefresh = true
        }

        if state.lastReportedUserRotated {
            state.lastReportedUserRotated = false
            userRotatedUpdate = false
        }
        stateLock.unlock()

        if let rotated = userRotatedUpdate {
            dispatchUserRotated(rotated)
        }

        if animated {
            ensurePlayingIfVisible()
        } else {
            reevaluatePlaybackState()
        }
    }

    private func dispatchUserRotated(_ rotated: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.onUserRotatedChanged?(rotated)
        }
    }

    // MARK: - SceneKit Render Loop (Background Render Thread)

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        var userRotatedUpdate: Bool?
        var triggerIdlePause = false

        stateLock.lock()

        let dt: Double
        if state.lastFrameTime == 0 {
            dt = !state.isAppActive ? (1.0 / 15.0) : (state.lowPowerMode ? (1.0 / 30.0) : (1.0 / 60.0))
        } else {
            dt = min(max(time - state.lastFrameTime, 0.0), 0.08)
        }
        state.lastFrameTime = time

        // 1. Damped inertial coast after drag release
        if !state.isDragging && !state.isResetting {
            if abs(state.yawVelocity) > Self.settledVelocityEpsilon || abs(state.pitchVelocity) > Self.settledVelocityEpsilon {
                state.targetYaw += state.yawVelocity * CGFloat(dt)
                let nextPitch = state.targetPitch + state.pitchVelocity * CGFloat(dt)
                if nextPitch > Self.pitchLimit || nextPitch < -Self.pitchLimit {
                    state.targetPitch = min(max(nextPitch, -Self.pitchLimit), Self.pitchLimit)
                    state.pitchVelocity = 0
                } else {
                    state.targetPitch = nextPitch
                }

                let friction = CGFloat(exp(-dt * 5.8))
                state.yawVelocity *= friction
                state.pitchVelocity *= friction
                if abs(state.yawVelocity) <= Self.settledVelocityEpsilon { state.yawVelocity = 0 }
                if abs(state.pitchVelocity) <= Self.settledVelocityEpsilon { state.pitchVelocity = 0 }
            }
        }

        // 2. Smooth spring-like critically damped pose approach
        let responseRate: Double = state.isDragging ? 22.0 : (state.isResetting ? 9.5 : 12.0)
        let alpha = CGFloat(1.0 - exp(-dt * responseRate))
        state.currentYaw += (state.targetYaw - state.currentYaw) * alpha
        state.currentPitch += (state.targetPitch - state.currentPitch) * alpha

        let orbitSettled = !state.isDragging
            && abs(state.yawVelocity) <= Self.settledVelocityEpsilon
            && abs(state.pitchVelocity) <= Self.settledVelocityEpsilon
            && abs(state.targetYaw - state.currentYaw) < Self.settledPoseEpsilon
            && abs(state.targetPitch - state.currentPitch) < Self.settledPoseEpsilon

        if orbitSettled {
            state.currentYaw = state.targetYaw
            state.currentPitch = state.targetPitch
            state.isResetting = false
        }

        if !state.isResetting {
            let rotatedNow = Self.isPoseRotated(yaw: state.currentYaw, pitch: state.currentPitch)
            if rotatedNow != state.lastReportedUserRotated {
                state.lastReportedUserRotated = rotatedNow
                userRotatedUpdate = rotatedNow
            }
        }

        // 3. Real-time 11-blade turbine fan rotation proportional to RPM (anti-aliasing capped at 30fps)
        let fanShouldSpin = !state.reduceMotion && (state.isCooling || state.rpm > 100)
        let targetFanSpeed: Double
        if fanShouldSpin {
            let effectiveRPM = state.rpm > 100
                ? Double(state.rpm)
                : (state.isDiablo ? 6500.0 : 3200.0)
            let normalized = min(max(effectiveRPM / 6500.0, 0.15), 1.15)
            targetFanSpeed = state.lowPowerMode
                ? (normalized * 5.8 + 1.4)
                : (normalized * 11.2 + 1.8)
        } else {
            targetFanSpeed = 0.0
        }

        if state.reduceMotion {
            state.currentFanRadPerSec = 0.0
        } else {
            let spoolRate = fanShouldSpin ? 5.5 : 4.2
            let fanAlpha = 1.0 - exp(-dt * spoolRate)
            state.currentFanRadPerSec += (targetFanSpeed - state.currentFanRadPerSec) * fanAlpha
            if !fanShouldSpin && state.currentFanRadPerSec < 0.06 {
                state.currentFanRadPerSec = 0.0
            }
        }

        if state.currentFanRadPerSec > 0.0 {
            state.fanAngle = (state.fanAngle - CGFloat(dt * state.currentFanRadPerSec))
                .truncatingRemainder(dividingBy: .pi * 2.0)
        }

        // 4. Real-time RGB phase & breathing animation
        let rgbNeedsAnimation = !state.reduceMotion && (
            state.rgbModeKind == .rainbow
                || state.rgbModeKind == .colorBreath
                || state.rgbModeKind == .monoBreath
        )

        if !state.reduceMotion {
            if state.rgbModeKind == .rainbow || state.rgbModeKind == .colorBreath {
                let baseSpeed = (state.rgbModeKind == .rainbow) ? 1.15 : 0.88
                let phaseSpeed = baseSpeed * (state.isDiablo ? 1.55 : 1.0)
                state.rgbPhase = (state.rgbPhase + CGFloat(dt * phaseSpeed))
                    .truncatingRemainder(dividingBy: .pi * 2.0)
            }
            if state.rgbModeKind == .colorBreath || state.rgbModeKind == .monoBreath {
                state.breathClock += dt * (state.isDiablo ? 1.35 : 1.0)
            }
        }

        let brightness: CGFloat
        if state.reduceMotion {
            brightness = (state.rgbModeKind == .off) ? 0.0 : 1.08
        } else if state.rgbModeKind == .colorBreath || state.rgbModeKind == .monoBreath {
            brightness = CGFloat(0.38 + 0.76 * (0.5 + 0.5 * sin(state.breathClock * 2.4)))
        } else if state.rgbModeKind == .off {
            brightness = 0.0
        } else {
            brightness = 1.12
        }

        // 5. Consume pending material/appearance syncs and check auto-sleep
        let pendingLowPower: Bool? = state.pendingLowPowerSync ? state.lowPowerMode : nil
        let pendingColorway: CoolerColorway? = state.pendingColorwaySync ? state.colorway : nil
        let pendingColorScheme: ColorScheme? = state.pendingColorSchemeSync ? state.colorScheme : nil
        state.pendingLowPowerSync = false
        state.pendingColorwaySync = false
        state.pendingColorSchemeSync = false
        state.pendingFrameRefresh = false

        let fanStopped = state.currentFanRadPerSec <= 0.0 && !fanShouldSpin
        let pauseForInactiveLowPower = !state.isAppActive && state.lowPowerMode
        let continuousIdle = pauseForInactiveLowPower
            ? orbitSettled
            : (orbitSettled && fanStopped && !rgbNeedsAnimation)
        if continuousIdle && !state.pendingIdleCheck {
            state.pendingIdleCheck = true
            triggerIdlePause = true
        }

        let pitch = state.currentPitch
        let yaw = state.currentYaw
        let fanAngle = state.fanAngle
        let rgbMode = state.rgbModeKind
        let rgbColor = state.rgbColor
        let rgbPhase = state.reduceMotion ? 0.0 : state.rgbPhase
        let isDiablo = state.isDiablo

        stateLock.unlock()

        // Apply all SceneKit mutations exclusively on the render thread with no custom lock held,
        // eliminating lock-order inversion against SceneKit's internal C3DTransaction rwlock.
        if let lowPower = pendingLowPower {
            rig.setLowPowerMode(lowPower)
        }
        if let colorway = pendingColorway {
            rig.applyColorway(colorway)
        }
        if let colorScheme = pendingColorScheme {
            rig.applyColorScheme(colorScheme)
        }
        rig.productRoot.eulerAngles = SCNVector3(pitch, yaw, 0)
        rig.fanRotorNode.eulerAngles.z = fanAngle
        rig.applyRGB(
            mode: rgbMode,
            color: rgbColor,
            phaseRad: rgbPhase,
            brightness: brightness,
            isDiablo: isDiablo
        )

        if let rotated = userRotatedUpdate {
            dispatchUserRotated(rotated)
        }
        if triggerIdlePause {
            DispatchQueue.main.async { [weak self] in
                self?.reevaluatePlaybackState()
            }
        }
    }

    // MARK: - Math & Color Helpers

    private static func shortestAngleDelta(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
        var d = (a - b).truncatingRemainder(dividingBy: .pi * 2.0)
        if d > .pi { d -= .pi * 2.0 }
        if d < -.pi { d += .pi * 2.0 }
        return d
    }

    private static func isPoseRotated(yaw: CGFloat, pitch: CGFloat) -> Bool {
        abs(shortestAngleDelta(yaw, heroYaw)) > rotatedThreshold
            || abs(pitch - heroPitch) > rotatedThreshold
    }

    private static func calibratedNSColor(from color: Color) -> NSColor {
        let nsColor = NSColor(color)
        if let rgb = nsColor.usingColorSpace(.deviceRGB) {
            return NSColor(
                calibratedRed: rgb.redComponent,
                green: rgb.greenComponent,
                blue: rgb.blueComponent,
                alpha: 1.0
            )
        }
        if let srgb = nsColor.usingColorSpace(.sRGB) {
            return NSColor(
                calibratedRed: srgb.redComponent,
                green: srgb.greenComponent,
                blue: srgb.blueComponent,
                alpha: 1.0
            )
        }
        return NSColor(calibratedRed: 0.0, green: 0.76, blue: 1.0, alpha: 1.0)
    }

    private static func colorKey(_ color: NSColor) -> UInt32 {
        let s = color.usingColorSpace(.deviceRGB) ?? color
        let r = UInt32(clamping: Int((s.redComponent * 255.0).rounded()))
        let g = UInt32(clamping: Int((s.greenComponent * 255.0).rounded()))
        let b = UInt32(clamping: Int((s.blueComponent * 255.0).rounded()))
        return (r << 16) | (g << 8) | b
    }
}
