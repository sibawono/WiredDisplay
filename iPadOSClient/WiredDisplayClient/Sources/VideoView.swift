import AVFoundation
import UIKit
import UIKit.UIGestureRecognizerSubclass
import WDGeometry
import WDSession

/// Fullscreen video surface plus input. The picture is aspect-fit; touches in
/// the letterbox are ignored (CoordinateMapper).
/// - Touch, like Sidecar (D-026): tap = click, one-finger drag = scroll with
///   momentum, hold then drag = drag/select, two-finger tap = right click,
///   two-finger drag = scroll, pinch = zoom (Command +/-), three-finger pinch
///   in/out = copy (twice: cut)/paste, three-finger swipe = undo/redo.
/// - Trackpad / mouse (Magic Keyboard): the iPad pointer is hidden and the Mac
///   cursor follows it; a click is a plain button down/up (drag, double click),
///   a two-finger click is a right click, two-finger scroll carries gesture and
///   momentum phases like a Mac trackpad.
/// - Hardware keyboard: every key press/release as a HID usage (R-INP-02).
/// Action triggered by Apple Pencil double-tap (Gen 2 / Pro) or squeeze (Pro).
enum PencilAction: String, CaseIterable {
    case off, rightClick, undo

    var title: String {
        switch self {
        case .off: return "Off"
        case .rightClick: return "Right Click"
        case .undo: return "Undo (⌘Z)"
        }
    }
}

@MainActor
final class VideoView: UIView, UIPointerInteractionDelegate, UIGestureRecognizerDelegate, UIPencilInteractionDelegate {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }

    var displayLayer: AVSampleBufferDisplayLayer {
        // layerClass guarantees the type.
        layer as! AVSampleBufferDisplayLayer // swiftlint:disable:this force_cast
    }

    static let smoothGradientsKey = "smoothGradients"
    /// Opacity just below 1 keeps iOS from promoting the full-screen video
    /// layer to a hardware overlay plane; the GPU compositor then renders it
    /// (with dithering). On the overlay plane the 10-bit picture reached the
    /// panel without dithering and smooth gradients showed rings (BUG-035).
    /// Cost: 0.1 % darker (≈0.25 of an 8-bit level) and GPU composition.
    var smoothGradients = UserDefaults.standard.object(forKey: VideoView.smoothGradientsKey) as? Bool ?? true {
        didSet { applySmoothGradients() }
    }

    private func applySmoothGradients() {
        displayLayer.opacity = smoothGradients ? 0.999 : 1
    }

    /// Host display size in points (from StreamConfig); nil until streaming.
    var streamSize: CGSize? {
        didSet { if streamSize == nil { resetTouches() } }
    }
    var onInput: ((InputEvent) -> Void)?
    /// A Mac action from the soft keyboard's bar: lock, volume, mute (P1-218).
    var onMacAction: ((SoftKeyboardMacAction) -> Void)?
    /// Emergency 4-finger tap gesture to toggle the Controls panel when the floating button is hidden.
    var onFourFingerTap: (() -> Void)?
    /// Shows the Mac's mute state on the bar's mute key.
    func setMacMuted(_ muted: Bool) { softKeyboard.setMacMuted(muted) }

    /// The stream's frame rate (StreamConfig.refreshHz). Above 60 a display
    /// link asks iOS to run a ProMotion panel at up to 120 Hz while streaming
    /// (D-036): video enqueued with "display immediately" carries no frame
    /// rate, so without it the adaptive panel may stay at 60 Hz.
    var streamRefreshHz = 0 {
        didSet { if streamRefreshHz != oldValue { updateRefreshPacer() } }
    }
    private var refreshPacer: CADisplayLink?

    // MARK: Metal renderer (D-040, the default)

    let metalRenderer = MetalVideoRenderer()
    static let metalRendererKey = "metalRenderer"

    /// Shows the Metal layer over the system display layer when on.
    var usesMetal = false {
        didSet {
            metalRenderer?.layer.isHidden = !usesMetal
            setNeedsLayout()
        }
    }

    // MARK: local cursor (D-038)

    /// The Mac cursor, drawn here from the host's position stream: it moves
    /// ~1 ms after the Mac pointer instead of with the video (~16 ms later).
    private let cursorLayer = CALayer()
    private var cursorShape: (width: CGFloat, height: CGFloat, hotX: CGFloat, hotY: CGFloat)?
    private var cursorPoint: CGPoint?
    /// While the iPad's own trackpad moves the pointer, draw it where the
    /// finger put it and ignore the (slightly older) echo from the Mac.
    private var localPointerUntil: TimeInterval = 0

    func setCursor(x: Float, y: Float, visible: Bool) {
        guard ProcessInfo.processInfo.systemUptime >= localPointerUntil else { return }
        cursorPoint = visible ? CGPoint(x: CGFloat(x), y: CGFloat(y)) : nil
        layoutCursor()
    }

    func setCursorImage(png: [UInt8], width: Float, height: Float, hotX: Float, hotY: Float) {
        guard let image = UIImage(data: Data(png))?.cgImage else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cursorLayer.contents = image
        CATransaction.commit()
        cursorShape = (CGFloat(width), CGFloat(height), CGFloat(hotX), CGFloat(hotY))
        layoutCursor()
    }

    private func layoutCursor() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard streamSize != nil, let point = cursorPoint, let shape = cursorShape, let mapper else {
            cursorLayer.isHidden = true
            return
        }
        let picture = mapper.contentRect
        let width = shape.width * picture.width, height = shape.height * picture.height
        cursorLayer.frame = CGRect(x: picture.minX + point.x * picture.width - shape.hotX * width,
                                   y: picture.minY + point.y * picture.height - shape.hotY * height,
                                   width: width, height: height)
        cursorLayer.isHidden = false
    }

    /// Portrait vs landscape of the view, reported when it flips (D-039).
    var onShapeChange: ((Bool) -> Void)?
    private var lastPortrait: Bool?

    override func layoutSubviews() {
        super.layoutSubviews()
        metalRenderer?.layout(bounds: bounds, scale: window?.screen.nativeScale ?? 2)
        layoutCursor()
        guard bounds.width > 0, bounds.height > 0 else { return }
        let portrait = bounds.height > bounds.width
        if portrait != lastPortrait {
            lastPortrait = portrait
            onShapeChange?(portrait)
        }
    }

    private func updateRefreshPacer() {
        refreshPacer?.invalidate()
        refreshPacer = nil
        guard streamRefreshHz > 60, window != nil else { return }
        let maximum = Float(window?.screen.maximumFramesPerSecond ?? 60)
        let link = CADisplayLink(target: self, selector: #selector(refreshPacerTick(_:)))
        let preferred = min(Float(streamRefreshHz), maximum)
        // Lock the ProMotion floor to `preferred` (e.g. 120 Hz) while streaming > 60 Hz so
        // LTPO panels do not step down to 80-90 Hz on minor frame arrival jitter; the link is
        // invalidated as soon as streaming stops so normal LTPO power saving resumes.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: preferred, maximum: preferred, preferred: preferred)
        link.add(to: .main, forMode: .common)
        refreshPacer = link
        ClientLog.write("refresh: stream \(streamRefreshHz) Hz, screen up to \(Int(maximum)) Hz, requested \(Int(preferred)) Hz")
    }

    @objc private func refreshPacerTick(_ link: CADisplayLink) {}

    private var interpreter = TouchInterpreter()
    /// The one direct touch the interpreter follows; other fingers belong to
    /// the multi-finger recognizers.
    private var primaryTouch: UITouch?
    /// Active non-pencil direct finger touches; once >1 finger is down, single-finger
    /// interpretation stays suppressed until all fingers lift (K1).
    private var activeDirectTouches: Set<UITouch> = []
    private var multiTouchSuppressed = false
    private weak var fourFingerTapRecognizer: UITapGestureRecognizer?
    private var transformTracker = TransformTracker()
    private var lastEdit: (gesture: EditGesture, time: TimeInterval)?
    private var longPress: DispatchWorkItem?
    /// Trackpad/mouse button presses in progress, with the button they hold.
    private var pointerPresses: [UITouch: PointerButton] = [:]
    private var lastPointerPoint = CGPoint(x: 0.5, y: 0.5)
    static let pencilActionKey = "pencilAction"
    var pencilAction: PencilAction = UserDefaults.standard.string(forKey: VideoView.pencilActionKey)
        .flatMap(PencilAction.init(rawValue:)) ?? .rightClick
    static let remapControlShortcutsKey = "remapControlShortcuts"
    var remapControlShortcuts: Bool = UserDefaults.standard.object(forKey: VideoView.remapControlShortcutsKey) as? Bool ?? true {
        didSet {
            if !remapControlShortcuts { shortcuts.reset() }
        }
    }

    /// Apple Pencil touch in progress (direct click/drag/draw, no hold delay).
    private var pencilTouch: UITouch?
    private var lastPencilPoint = CGPoint(x: 0.5, y: 0.5)
    /// Brief palm-rejection window after lifting the Pencil so a resting palm
    /// does not immediately trigger a finger tap or scroll.
    private var palmRejectUntil: TimeInterval = 0
    private var heldKeys = Set<UInt16>()
    private var momentum: CADisplayLink?
    private var momentumVelocity = CGPoint.zero
    private var momentumStarted = false

    private let softKeyboard = SoftKeyboardInputView()

    /// Brings up the iPad on-screen keyboard for typing into the Mac when no
    /// hardware keyboard is attached (e.g. Mac Lock Screen password).
    func showSoftKeyboard() {
        softKeyboard.becomeFirstResponder()
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .black
        displayLayer.videoGravity = .resizeAspect
        if let metal = metalRenderer?.layer {
            metal.isHidden = true
            metal.zPosition = 5
            layer.addSublayer(metal)
        }
        cursorLayer.isHidden = true
        cursorLayer.zPosition = 10
        cursorLayer.magnificationFilter = .linear
        layer.addSublayer(cursorLayer)
        displayLayer.backgroundColor = UIColor.black.cgColor
        applySmoothGradients()
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:)))
        addGestureRecognizer(hover)
        // Two-finger scroll via the system recognizer: on hardware the raw
        // touch path never saw the second finger (E-07). It also turns
        // trackpad two-finger scrolling into the same events. When it begins
        // it cancels the raw touches, which releases any drag in progress.
        let pan = UIPanGestureRecognizer(target: self, action: #selector(twoFingerPan(_:)))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        pan.allowedScrollTypesMask = .all
        pan.delegate = self
        addGestureRecognizer(pan)
        // Two-finger tap = right click (touch screen; a trackpad's two-finger
        // click arrives as a secondary-button press instead).
        let twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(twoFingerTapped(_:)))
        twoFingerTap.numberOfTouchesRequired = 2
        twoFingerTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        twoFingerTap.delegate = self
        addGestureRecognizer(twoFingerTap)
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        pinch.delegate = self
        addGestureRecognizer(pinch)
        // Pinch and rotate become real macOS magnify / rotate gestures (D-029),
        // from the touch screen and from a Magic Keyboard trackpad alike.
        let rotation = UIRotationGestureRecognizer(target: self, action: #selector(rotated(_:)))
        rotation.delegate = self
        addGestureRecognizer(rotation)
        let three = ThreeFingerRecognizer(target: self, action: #selector(threeFingers(_:)))
        three.delegate = self
        addGestureRecognizer(three)
        // Four-finger tap toggles the Controls panel (emergency gesture when floating button is hidden).
        let fourFingerTap = UITapGestureRecognizer(target: self, action: #selector(fourFingerTapped(_:)))
        fourFingerTap.numberOfTouchesRequired = 4
        fourFingerTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        fourFingerTap.delegate = self
        addGestureRecognizer(fourFingerTap)
        fourFingerTapRecognizer = fourFingerTap
        addInteraction(UIPointerInteraction(delegate: self))
        let pencilInteraction = UIPencilInteraction()
        pencilInteraction.delegate = self
        addInteraction(pencilInteraction)
        softKeyboard.onEvents = { [weak self] events in self?.emit(events) }
        softKeyboard.onDismiss = { [weak self] in self?.becomeFirstResponder() }
        softKeyboard.onMacAction = { [weak self] action in self?.onMacAction?(action) }
        addSubview(softKeyboard)
    }

    // MARK: Apple Pencil double-tap & squeeze

    nonisolated func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        MainActor.assumeIsolated { performPencilAction() }
    }

    @available(iOS 17.5, *)
    nonisolated func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        MainActor.assumeIsolated {
            guard squeeze.phase == .ended else { return }
            performPencilAction()
        }
    }

    private func performPencilAction() {
        guard streamSize != nil else { return }
        switch pencilAction {
        case .off:
            break
        case .rightClick:
            let point = cursorPoint ?? lastPencilPoint
            let x = Float(point.x), y = Float(point.y)
            emit([.pointer(phase: .move, button: .none, x: x, y: y),
                  .pointer(phase: .down, button: .right, x: x, y: y),
                  .pointer(phase: .up, button: .right, x: x, y: y)])
        case .undo:
            // Command-Z
            emit([.key(usage: 0xE3, down: true), .key(usage: 0x1D, down: true),
                  .key(usage: 0x1D, down: false), .key(usage: 0xE3, down: false)])
        }
    }

    /// Keep Apple Pencil touches out of multi-finger gesture recognizers and
    /// reject resting-palm finger touches while the Pencil is active.
    nonisolated func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        MainActor.assumeIsolated {
            if gestureRecognizer is UIHoverGestureRecognizer { return true }
            if touch.type == .pencil { return false }
            if touch.type == .direct, pencilTouch != nil || ProcessInfo.processInfo.systemUptime < palmRejectUntil {
                return false
            }
            return true
        }
    }

    /// Scroll, pinch and rotate run together, as on a Mac trackpad.
    /// Four-finger tap runs simultaneously with other recognizers so staggered finger landings
    /// are never failed early by ThreeFingerRecognizer or pan/pinch (K1).
    nonisolated func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                                       shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        MainActor.assumeIsolated {
            if gestureRecognizer === fourFingerTapRecognizer || other === fourFingerTapRecognizer {
                return true
            }
            func isTransform(_ recognizer: UIGestureRecognizer) -> Bool {
                recognizer is UIPinchGestureRecognizer || recognizer is UIRotationGestureRecognizer
            }
            return (isTransform(gestureRecognizer) && (isTransform(other) || other is UIPanGestureRecognizer))
                || (gestureRecognizer is UIPanGestureRecognizer && isTransform(other))
        }
    }

    // MARK: multi-finger gestures

    @objc private func twoFingerTapped(_ recognizer: UITapGestureRecognizer) {
        guard streamSize != nil, recognizer.state == .ended, let point = normalized(recognizer.location(in: self)) else { return }
        let x = Float(point.x), y = Float(point.y)
        emit([.pointer(phase: .move, button: .none, x: x, y: y),
              .pointer(phase: .down, button: .right, x: x, y: y),
              .pointer(phase: .up, button: .right, x: x, y: y)])
    }

    @objc private func fourFingerTapped(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        ClientLog.write("gesture: four-finger tap recognized")
        onFourFingerTap?()
    }

    @objc private func pinched(_ recognizer: UIPinchGestureRecognizer) {
        guard streamSize != nil else { return }
        switch recognizer.state {
        case .began:
            moveCursor(to: recognizer)
            emit([transformTracker.beganPinch()])
            if let event = transformTracker.pinch(scale: recognizer.scale) { emit([event]) }
        case .changed:
            if let event = transformTracker.pinch(scale: recognizer.scale) { emit([event]) }
        case .ended: emit([TransformTracker.endPinch(cancelled: false)])
        case .cancelled, .failed: emit([TransformTracker.endPinch(cancelled: true)])
        default: break
        }
    }

    @objc private func rotated(_ recognizer: UIRotationGestureRecognizer) {
        guard streamSize != nil else { return }
        switch recognizer.state {
        case .began:
            moveCursor(to: recognizer)
            emit([transformTracker.beganRotation()])
            if let event = transformTracker.rotation(radians: recognizer.rotation) { emit([event]) }
        case .changed:
            if let event = transformTracker.rotation(radians: recognizer.rotation) { emit([event]) }
        case .ended: emit([TransformTracker.endRotation(cancelled: false)])
        case .cancelled, .failed: emit([TransformTracker.endRotation(cancelled: true)])
        default: break
        }
    }

    /// Mac gestures go to the window under the cursor: put it where the
    /// fingers (touch screen) or the pointer (trackpad) are.
    private func moveCursor(to recognizer: UIGestureRecognizer) {
        guard let point = normalized(recognizer.location(in: self)) else { return }
        emit([.pointer(phase: .move, button: .none, x: Float(point.x), y: Float(point.y))])
    }

    @objc private func threeFingers(_ recognizer: ThreeFingerRecognizer) {
        guard streamSize != nil, recognizer.state == .ended else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard let gesture = EditGesture.classify(startSpread: recognizer.startSpread, endSpread: recognizer.endSpread,
                                                 travel: recognizer.travel, previous: lastEdit?.gesture,
                                                 sincePrevious: now - (lastEdit?.time ?? 0)) else { return }
        NSLog("WiredDisplay: three-finger \(gesture)")
        lastEdit = (gesture, now)
        emit(gesture.keys)
    }

    // MARK: pointer and keyboard focus

    /// Only the Mac cursor is visible while streaming.
    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        streamSize == nil ? nil : .hidden()
    }

    override var canBecomeFirstResponder: Bool { true }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateRefreshPacer()
        if window != nil { becomeFirstResponder() }
    }

    // MARK: hardware keyboard

    /// Control stands in for Command for the shortcuts iPadOS keeps
    /// (Command-Tab, Command-Space, Command-Shift-3/4/5; D-030).
    private var shortcuts = ShortcutRemapper()
    /// Mirrors the iPad keyboard's Caps Lock light onto the Mac (P1-157).
    private var capsLock = CapsLockSync()

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if softKeyboard.isFirstResponder {
            softKeyboard.resignFirstResponder()
            becomeFirstResponder()
        }
        var unhandled = Set<UIPress>()
        for press in presses {
            guard streamSize != nil, let key = press.key else { unhandled.insert(press); continue }
            let usage = UInt16(clamping: key.keyCode.rawValue)
            guard KeyMap.usageRange.contains(usage) else { unhandled.insert(press); continue }
            heldKeys.insert(usage)
            // Caps Lock travels as a state ("now on/off"), not a press.
            guard usage != KeyMap.capsLockUsage else { emit(capsLock.key(usage: usage, down: true)); continue }
            emit(remapControlShortcuts ? shortcuts.key(usage: usage, down: true) : [.key(usage: usage, down: true)])
        }
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        releasePresses(presses, with: event, cancelled: false)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        releasePresses(presses, with: event, cancelled: true)
    }

    private func releasePresses(_ presses: Set<UIPress>, with event: UIPressesEvent?, cancelled: Bool) {
        var unhandled = Set<UIPress>()
        for press in presses {
            guard let key = press.key, heldKeys.remove(UInt16(clamping: key.keyCode.rawValue)) != nil else {
                unhandled.insert(press)
                continue
            }
            let usage = UInt16(clamping: key.keyCode.rawValue)
            if usage == KeyMap.capsLockUsage { continue } // only the press toggles
            emit(remapControlShortcuts ? shortcuts.key(usage: usage, down: false) : [.key(usage: usage, down: false)])
        }
        guard !unhandled.isEmpty else { return }
        if cancelled { super.pressesCancelled(unhandled, with: event) } else { super.pressesEnded(unhandled, with: event) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: geometry

    private var mapper: CoordinateMapper? {
        guard let streamSize else { return nil }
        return CoordinateMapper(viewSize: bounds.size, displayBounds: CGRect(origin: .zero, size: streamSize))
    }

    private func normalized(_ point: CGPoint) -> CGPoint? {
        guard let mapper, let mapped = mapper.displayPoint(forViewPoint: point) else { return nil }
        let size = mapper.displayBounds.size
        return CGPoint(x: min(max(mapped.x / size.width, 0), 1), y: min(max(mapped.y / size.height, 0), 1))
    }

    /// Host points per view point, for scrolling.
    private var pointScale: CGFloat {
        guard let mapper, mapper.contentRect.width > 0 else { return 1 }
        return mapper.displayBounds.width / mapper.contentRect.width
    }

    // MARK: touches

    @objc private func twoFingerPan(_ recognizer: UIPanGestureRecognizer) {
        guard streamSize != nil else { return }
        switch recognizer.state {
        case .began:
            stopMomentum()
            emit(interpreter.cancelled()) // release a drag that started with one finger
            if let point = normalized(recognizer.location(in: self)) {
                emit([.pointer(phase: .move, button: .none, x: Float(point.x), y: Float(point.y))])
            }
            recognizer.setTranslation(.zero, in: self)
            emit([.gestureScroll(dx: 0, dy: 0, phase: .began, momentum: .none)])
        case .changed:
            let delta = recognizer.translation(in: self)
            recognizer.setTranslation(.zero, in: self)
            let dx = Float(delta.x * pointScale), dy = Float(delta.y * pointScale)
            guard dx != 0 || dy != 0 else { return }
            emit([.gestureScroll(dx: clampScroll(dx), dy: clampScroll(dy), phase: .changed, momentum: .none)])
        case .ended:
            emit([.gestureScroll(dx: 0, dy: 0, phase: .ended, momentum: .none)])
            let velocity = recognizer.velocity(in: self)
            startMomentum(CGPoint(x: velocity.x * pointScale, y: velocity.y * pointScale))
        case .cancelled, .failed:
            emit([.gestureScroll(dx: 0, dy: 0, phase: .cancelled, momentum: .none)])
        default:
            break
        }
    }

    private func clampScroll(_ value: Float) -> Float {
        min(max(value, -SessionCodec.maxScrollDelta), SessionCodec.maxScrollDelta)
    }

    // MARK: scroll momentum (the Mac expects the device to generate it)

    /// Same deceleration as UIScrollView's normal rate (0.998 per ms).
    private static let deceleration = 0.998
    private static let minimumMomentumSpeed: CGFloat = 30 // points per second

    private func startMomentum(_ velocity: CGPoint) {
        stopMomentum()
        guard hypot(velocity.x, velocity.y) > Self.minimumMomentumSpeed * 3 else { return }
        momentumVelocity = velocity
        momentumStarted = false
        let link = CADisplayLink(target: self, selector: #selector(momentumTick(_:)))
        link.add(to: .main, forMode: .common)
        momentum = link
    }

    @objc private func momentumTick(_ link: CADisplayLink) {
        let dt = max(link.targetTimestamp - link.timestamp, 1.0 / 120)
        let decay = CGFloat(pow(Self.deceleration, dt * 1000))
        momentumVelocity = CGPoint(x: momentumVelocity.x * decay, y: momentumVelocity.y * decay)
        guard hypot(momentumVelocity.x, momentumVelocity.y) > Self.minimumMomentumSpeed else { return stopMomentum() }
        let dx = clampScroll(Float(momentumVelocity.x * dt)), dy = clampScroll(Float(momentumVelocity.y * dt))
        emit([.gestureScroll(dx: dx, dy: dy, phase: .none, momentum: momentumStarted ? .continue : .begin)])
        momentumStarted = true
    }

    private func stopMomentum() {
        guard let link = momentum else { return }
        link.invalidate()
        momentum = nil
        if momentumStarted { emit([.gestureScroll(dx: 0, dy: 0, phase: .none, momentum: .end)]) }
        momentumStarted = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard streamSize != nil else { return }
        if !isFirstResponder, !softKeyboard.isFirstResponder { becomeFirstResponder() }
        stopMomentum()
        let now = ProcessInfo.processInfo.systemUptime
        for touch in touches {
            // Apple Pencil: immediate precision left-click / drag / draw with
            // pressure sensitivity and palm rejection (no hold delay).
            if touch.type == .pencil {
                if primaryTouch != nil {
                    primaryTouch = nil
                    cancelLongPress()
                    emit(interpreter.cancelled())
                }
                guard let point = normalized(touch.preciseLocation(in: self)) else { continue }
                pencilTouch = touch
                lastPencilPoint = point
                let x = Float(point.x), y = Float(point.y)
                emit([.stylus(phase: .down, x: x, y: y, pressure: pencilPressure(touch))])
                continue
            }
            // Trackpad/mouse click: a real button press, held until release
            // (drag, double click). Secondary (two-finger click) = right button.
            if touch.type == .indirectPointer {
                let button: PointerButton = event?.buttonMask.contains(.secondary) == true ? .right : .left
                guard let point = normalized(touch.location(in: self)) else { continue }
                pointerPresses[touch] = button
                lastPointerPoint = point
                let x = Float(point.x), y = Float(point.y)
                emit([.pointer(phase: .move, button: .none, x: x, y: y),
                      .pointer(phase: .down, button: button, x: x, y: y)])
                continue
            }
            // Palm rejection: ignore resting-hand touches while Pencil is active.
            if pencilTouch != nil || now < palmRejectUntil { continue }
            activeDirectTouches.insert(touch)
            let liveDirectCount = event?.allTouches?.filter {
                $0.type == .direct && $0.phase != .ended && $0.phase != .cancelled
            }.count ?? activeDirectTouches.count
            // K3: if all earlier multi-touch fingers have already lifted (even after a recognizer
            // cancelled them without calling touchesEnded), clear suppression for this fresh touch.
            if activeDirectTouches.count <= 1 && liveDirectCount <= 1 {
                multiTouchSuppressed = false
            }
            // Once more than one finger is on screen (including touches already claimed by a
            // gesture recognizer), suppress new single-finger starts until all fingers lift (K1).
            // Only cancel an existing touch while still `.pending` so an active drag or scroll
            // is not dropped if a second finger/palm brushes the glass (K2).
            if activeDirectTouches.count > 1 || liveDirectCount > 1 {
                multiTouchSuppressed = true
                if primaryTouch != nil, case .pending = interpreter.state {
                    primaryTouch = nil
                    cancelLongPress()
                    emit(interpreter.cancelled())
                }
                continue
            }
            guard !multiTouchSuppressed, primaryTouch == nil else { continue }
            primaryTouch = touch
            let point = touch.location(in: self)
            emit(interpreter.began(viewPoint: point, normalized: normalized(point), time: touch.timestamp))
        }
        scheduleHoldIfPending()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard streamSize != nil else { return }
        if let pencil = pencilTouch, touches.contains(pencil) {
            let samples = event?.coalescedTouches(for: pencil) ?? [pencil]
            var events: [InputEvent] = []
            events.reserveCapacity(samples.count)
            for sample in samples {
                if let point = normalized(sample.preciseLocation(in: self)) {
                    lastPencilPoint = point
                    events.append(.stylus(phase: .move, x: Float(point.x), y: Float(point.y),
                                          pressure: pencilPressure(sample)))
                }
            }
            if !events.isEmpty { emit(events) }
        }
        for touch in touches where pointerPresses[touch] != nil {
            if let point = normalized(touch.location(in: self)) {
                lastPointerPoint = point
                emit([.pointer(phase: .move, button: .none, x: Float(point.x), y: Float(point.y))])
            }
        }
        guard let primaryTouch, touches.contains(primaryTouch) else { return }
        let point = primaryTouch.location(in: self)
        emit(interpreter.moved(viewPoint: point, normalized: normalized(point), pointScale: pointScale,
                               time: primaryTouch.timestamp))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        endPencilIfNeeded(touches)
        endPointerPresses(touches)
        activeDirectTouches.subtract(touches)
        let remainingDirect = event?.allTouches?.contains {
            $0.type == .direct && !touches.contains($0) && $0.phase != .ended && $0.phase != .cancelled
        } ?? false
        if activeDirectTouches.isEmpty && !remainingDirect { multiTouchSuppressed = false }
        guard let primary = primaryTouch, touches.contains(primary) else { return }
        primaryTouch = nil
        cancelLongPress()
        emit(interpreter.ended(time: primary.timestamp))
        if let fling = interpreter.takeFling() { startMomentum(fling) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        // A recognizer (two or more fingers) took over, or the system did.
        endPencilIfNeeded(touches)
        endPointerPresses(touches)
        activeDirectTouches.subtract(touches)
        let remainingDirect = event?.allTouches?.contains {
            $0.type == .direct && !touches.contains($0) && $0.phase != .ended && $0.phase != .cancelled
        } ?? false
        if activeDirectTouches.isEmpty && !remainingDirect { multiTouchSuppressed = false }
        guard let primary = primaryTouch, touches.contains(primary) else { return }
        primaryTouch = nil
        cancelLongPress()
        emit(interpreter.cancelled())
    }

    private func pencilPressure(_ touch: UITouch) -> Float {
        guard touch.maximumPossibleForce > 0 else { return 0.5 }
        return Float(min(max(touch.force / touch.maximumPossibleForce, 0), 1))
    }

    private func endPencilIfNeeded(_ touches: Set<UITouch>) {
        guard let pencil = pencilTouch, touches.contains(pencil) else { return }
        pencilTouch = nil
        palmRejectUntil = ProcessInfo.processInfo.systemUptime + 0.25
        let point = normalized(pencil.preciseLocation(in: self)) ?? lastPencilPoint
        emit([.stylus(phase: .up, x: Float(point.x), y: Float(point.y), pressure: 0)])
    }

    private func endPointerPresses(_ touches: Set<UITouch>) {
        for touch in touches {
            guard let button = pointerPresses.removeValue(forKey: touch) else { continue }
            let point = normalized(touch.location(in: self)) ?? lastPointerPoint
            emit([.pointer(phase: .up, button: button, x: Float(point.x), y: Float(point.y))])
        }
    }

    @objc private func hovered(_ recognizer: UIHoverGestureRecognizer) {
        // Trackpad pointer / Pencil hover: move the Mac cursor, no button.
        guard streamSize != nil, interpreter.state == .idle, pointerPresses.isEmpty, pencilTouch == nil,
              recognizer.state == .began || recognizer.state == .changed,
              let point = normalized(recognizer.location(in: self)) else { return }
        // Local echo happens in emit().
        emit([.pointer(phase: .move, button: .none, x: Float(point.x), y: Float(point.y))])
    }

    private func scheduleHoldIfPending() {
        guard case .pending = interpreter.state, longPress == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.longPress = nil
                self.emit(self.interpreter.holdElapsed(time: ProcessInfo.processInfo.systemUptime))
            }
        }
        longPress = work
        DispatchQueue.main.asyncAfter(deadline: .now() + interpreter.holdDelay, execute: work)
    }

    private func cancelLongPress() {
        longPress?.cancel()
        longPress = nil
    }

    func resetTouches() {
        stopMomentum()
        if let pencil = pencilTouch { endPencilIfNeeded([pencil]) }
        endPointerPresses(Set(pointerPresses.keys))
        if !heldKeys.isEmpty {
            // Release regular keys before modifiers so macOS does not see stray unmodified keys.
            heldKeys.remove(KeyMap.capsLockUsage) // a state, not a held key
            let ordered = heldKeys.sorted {
                (KeyMap.modifier(forUsage: $0) != nil ? 1 : 0) < (KeyMap.modifier(forUsage: $1) != nil ? 1 : 0)
            }
            emit(ordered.flatMap { shortcuts.key(usage: $0, down: false) })
            heldKeys.removeAll()
            shortcuts.reset()
        }
        emit(capsLock.reset()) // off on both sides; a new host session starts off
        cancelLongPress()
        primaryTouch = nil
        activeDirectTouches.removeAll()
        multiTouchSuppressed = false
        emit(interpreter.cancelled())
    }

    private func emit(_ events: [InputEvent]) {
        for event in events {
            // Local echo for every pointer/stylus position the iPad sends,
            // so the cursor follows at once instead of one round trip later.
            switch event {
            case .pointer(_, _, let x, let y), .stylus(_, let x, let y, _):
                localPointerUntil = ProcessInfo.processInfo.systemUptime + 0.15
                cursorPoint = CGPoint(x: CGFloat(x), y: CGFloat(y))
                layoutCursor()
            default:
                break
            }
            onInput?(event)
        }
    }
}

/// Recognizes a three-finger gesture from touch-down to lift and reports how
/// the fingers' spread and centroid changed; `EditGesture` classifies it.
/// Begins as soon as three fingers are down (a pinch barely moves the centroid,
/// so a pan recognizer would never begin).
final class ThreeFingerRecognizer: UIGestureRecognizer {
    private(set) var startSpread: CGFloat = 0
    private(set) var endSpread: CGFloat = 0
    private(set) var travel = CGVector.zero
    private var startCentroid = CGPoint.zero
    private var touches = Set<UITouch>()

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
    }

    override func reset() {
        super.reset()
        touches.removeAll()
        startSpread = 0
        endSpread = 0
        travel = .zero
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        self.touches.formUnion(touches)
        if self.touches.count > 3 { state = state == .possible ? .failed : .cancelled; return }
        if self.touches.count == 3, state == .possible {
            startCentroid = centroid
            startSpread = spread
            endSpread = startSpread
            state = .began
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .began || state == .changed, self.touches.count == 3 else { return }
        endSpread = spread
        let now = centroid
        travel = CGVector(dx: now.x - startCentroid.x, dy: now.y - startCentroid.y)
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible {
            self.touches.subtract(touches)
            if self.touches.isEmpty { state = .failed }
            return
        }
        // First lift ends the gesture with the last full three-finger shape.
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = state == .possible ? .failed : .cancelled
    }

    private var centroid: CGPoint {
        let points = touches.map { $0.location(in: view) }
        guard !points.isEmpty else { return .zero }
        return CGPoint(x: points.map(\.x).reduce(0, +) / CGFloat(points.count),
                       y: points.map(\.y).reduce(0, +) / CGFloat(points.count))
    }

    private var spread: CGFloat {
        let center = centroid
        let points = touches.map { $0.location(in: view) }
        guard !points.isEmpty else { return 0 }
        return points.map { hypot($0.x - center.x, $0.y - center.y) }.reduce(0, +) / CGFloat(points.count)
    }
}

/// Hidden `UIKeyInput` responder that summons the iPad on-screen keyboard on
/// demand without popping it up on normal screen taps, and forwards typed
/// characters + the bar's keys (esc and the modifiers) to the Mac as HID keys.
@MainActor
private final class SoftKeyboardInputView: UIView, UIKeyInput {
    var onEvents: (([InputEvent]) -> Void)?
    var onDismiss: (() -> Void)?
    var onMacAction: ((SoftKeyboardMacAction) -> Void)?
    private var muteButton: UIButton?

    func setMacMuted(_ muted: Bool) { muteButton?.isSelected = muted }

    // Always true so Backspace works even for text already on the Mac.
    var hasText: Bool { true }
    override var canBecomeFirstResponder: Bool { true }

    // Disable iPadOS text rewriting so passwords and Terminal commands are never altered.
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var keyboardAppearance: UIKeyboardAppearance = .default

    /// Sticky modifier toggles for the soft keyboard's Mac keys (e.g. ⌘C, ⌃C on a headless Mac).
    private var stickyModifiers: Set<UInt16> = []
    private var modifierButtons: [UInt16: UIButton] = [:]

    /// The Mac keys (P1-217): a thin strip in the keyboard's own colour that sits flush on top of it,
    /// with plain white symbols like the keyboard's suggestion row. iPadOS 27 shows no shortcuts row
    /// for this kind of input, so the keys cannot go inside the keyboard itself.
    private lazy var macKeyStrip: UIView = {
        let strip = MacKeyStrip()
        @MainActor func key(_ symbol: String?, _ title: String?, _ label: String, usage: UInt16, sticky: Bool = false) -> UIButton {
            let button = MacKeyStrip.keyButton(symbol: symbol, title: title, label: label)
            button.tag = Int(usage)
            if sticky {
                button.addTarget(self, action: #selector(modifierToggled(_:)), for: .touchUpInside)
                modifierButtons[usage] = button
            } else {
                button.addTarget(self, action: #selector(accessoryKeyTapped(_:)), for: .touchUpInside)
            }
            return button
        }
        @MainActor func action(_ which: SoftKeyboardMacAction, _ symbol: String, _ label: String) -> UIButton {
            let button = MacKeyStrip.keyButton(symbol: symbol, title: nil, label: label)
            button.tag = which.rawValue
            button.addTarget(self, action: #selector(macActionTapped(_:)), for: .touchUpInside)
            if which == .mute { muteButton = button }
            return button
        }
        strip.setGroups([
            // No tab: the keyboard has its own (owner, 2026-12-09).
            [key(nil, "esc", "Escape", usage: 0x29)],
            // No Shift: the keyboard's own Shift reaches the Mac with a held ⌘, ⌃ or ⌥ (owner, 2026-12-09).
            [key("control", nil, "Control", usage: 0xE0, sticky: true),
             key("option", nil, "Option", usage: 0xE2, sticky: true),
             key("command", nil, "Command", usage: 0xE3, sticky: true)],
        ], trailing: [
            // Mac controls instead of arrows (owner, 2026-12-09): mute, volume down, up · lock.
            [action(.mute, "speaker.slash", "Mute"),
             action(.volumeDown, "speaker.wave.1", "Volume Down"),
             action(.volumeUp, "speaker.wave.3", "Volume Up")],
            [action(.lock, "lock", "Lock Mac")],
        ])
        return strip
    }()

    override var inputAccessoryView: UIView? { macKeyStrip }

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        alpha = 0.01
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func wrapWithStickyModifiers(_ events: [InputEvent]) -> [InputEvent] {
        guard !stickyModifiers.isEmpty else { return events }
        let mods = Array(stickyModifiers)
        let downs = mods.map { InputEvent.key(usage: $0, down: true) }
        let ups = mods.reversed().map { InputEvent.key(usage: $0, down: false) }
        clearStickyModifiers()
        return downs + events + ups
    }

    private func clearStickyModifiers() {
        for usage in stickyModifiers {
            modifierButtons[usage]?.isSelected = false
        }
        stickyModifiers.removeAll()
    }

    func insertText(_ text: String) {
        let events = KeyMap.keyEvents(for: text)
        if !events.isEmpty { onEvents?(wrapWithStickyModifiers(events)) }
    }

    func deleteBackward() {
        onEvents?(wrapWithStickyModifiers([.key(usage: 0x2A, down: true), .key(usage: 0x2A, down: false)]))
    }

    @objc private func modifierToggled(_ sender: UIButton) {
        let usage = UInt16(sender.tag)
        if stickyModifiers.remove(usage) != nil {
            sender.isSelected = false
        } else {
            stickyModifiers.insert(usage)
            sender.isSelected = true
        }
    }

    @objc private func macActionTapped(_ sender: UIButton) {
        guard let action = SoftKeyboardMacAction(rawValue: sender.tag) else { return }
        clearStickyModifiers()
        onMacAction?(action)
    }

    @objc private func accessoryKeyTapped(_ sender: UIButton) {
        let usage = UInt16(sender.tag)
        onEvents?(wrapWithStickyModifiers([.key(usage: usage, down: true), .key(usage: usage, down: false)]))
    }

    override func resignFirstResponder() -> Bool {
        clearStickyModifiers()
        let resigned = super.resignFirstResponder()
        // Hidden with the keyboard's own key: hand keys back to the Mac screen view (P1-217).
        if resigned { DispatchQueue.main.async { [weak self] in self?.onDismiss?() } }
        return resigned
    }
}

/// The thin bar of Mac keys above the soft keyboard (P1-217). It takes the keyboard's look and spans
/// to where the keyboard's round top corners end, so the two read as one keyboard.
private final class MacKeyStrip: UIInputView {
    static let inset: CGFloat = 26
    static let barHeight: CGFloat = 54
    static let gapAboveKeyboard: CGFloat = 0
    static let height: CGFloat = barHeight + gapAboveKeyboard
    // The keyboard's own keys, measured in the simulator: 14 pt apart, ~10 pt continuous corners,
    // a cap a little lighter than the panel.
    static let keyWidth: CGFloat = 56
    static let keyHeight: CGFloat = 36
    static let keyGap: CGFloat = 14
    static let groupGap: CGFloat = 30
    static let keyRadius: CGFloat = 10
    // Light and Dark follow the keyboard (P1-219), which follows the system appearance.
    static func adaptive(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }
    static let keyFill = adaptive(light: .white, dark: UIColor(white: 1, alpha: 0.146))
    static let keyPressedFill = adaptive(light: UIColor(white: 0.78, alpha: 1), dark: UIColor(white: 1, alpha: 0.32))
    static let keyLabel = adaptive(light: .black, dark: .white)
    /// A held modifier: the label's colour as the cap, the cap's as the label.
    static let heldFill = adaptive(light: UIColor(white: 0.12, alpha: 1), dark: .white)
    static let heldLabel = adaptive(light: .white, dark: .black)
    /// The panel's grey layer over the blur, tuned to the keyboard (dark: P1-217; light: P1-219).
    static let lightGlassTint = UIColor(red: 0.886, green: 0.886, blue: 0.902, alpha: 0.6)
    static let panelTint = adaptive(light: UIColor(red: 0.886, green: 0.886, blue: 0.902, alpha: 0.85),
                                    dark: UIColor(white: 0.132, alpha: 0.83))

    static let cornerRadius: CGFloat = 26     // the keyboard's own top corner, measured in the simulator

    private let leadingStack = UIStackView()
    private let trailingStack = UIStackView()
    private let background = UIVisualEffectView()

    override func layoutSubviews() {
        super.layoutSubviews()
        background.frame = CGRect(x: Self.inset, y: 0, width: bounds.width - Self.inset * 2, height: Self.barHeight)
    }

    /// Light: the keyboard's Liquid Glass. Dark: a tuned blur, because glass darkens itself over a
    /// dark screen there and stops matching the dark keyboard (P1-217, P1-220).
    private func applyMaterial() {
        if #available(iOS 26.0, *), traitCollection.userInterfaceStyle != .dark {
            let glass = UIGlassEffect(style: .regular)
            glass.tintColor = Self.lightGlassTint
            background.effect = glass
            background.contentView.backgroundColor = .clear
            // Glass draws its own capsule; keep the keyboard's round top and square bottom.
            background.cornerConfiguration = .corners(topLeftRadius: .fixed(Self.cornerRadius),
                                                      topRightRadius: .fixed(Self.cornerRadius),
                                                      bottomLeftRadius: .fixed(0), bottomRightRadius: .fixed(0))
        } else {
            background.effect = UIBlurEffect(style: .systemUltraThinMaterial)
            background.contentView.backgroundColor = Self.panelTint
        }
    }


    init() {
        // An input view, so it can stand flush on the keyboard; it draws its own background below.
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: Self.height), inputViewStyle: .keyboard)
        autoresizingMask = .flexibleWidth
        allowsSelfSizing = true

        // The keyboard's look over any screen: a blur with a grey layer, tuned against the
        // iPadOS 27 keyboard over a light and a dark screen (P1-217).
        // The bar stands flush on the keyboard and ends where the keyboard's round top corners end
        // (26 pt in from each side), with the keyboard's own top corners and straight sides.
        background.layer.cornerRadius = Self.cornerRadius
        background.layer.cornerCurve = .continuous
        background.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        background.clipsToBounds = true
        addSubview(background)
        applyMaterial()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (strip: MacKeyStrip, _) in
            strip.applyMaterial()
        }
        for stack in [leadingStack, trailingStack] {
            stack.axis = .horizontal
            stack.alignment = .center
            stack.spacing = Self.keyGap
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
        }
        NSLayoutConstraint.activate([
            leadingStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.inset + 24),
            leadingStack.centerYAnchor.constraint(equalTo: topAnchor, constant: Self.barHeight / 2),
            // The keys sit clear of the bar's round ends (owner, 2026-12-09).
            trailingStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -(Self.inset + 24)),
            trailingStack.centerYAnchor.constraint(equalTo: leadingStack.centerYAnchor),
            trailingStack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingStack.trailingAnchor, constant: 16),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: Self.height) }

    /// Groups of keys on the left and Mac controls on the right, a wider gap between groups.
    func setGroups(_ leading: [[UIButton]], trailing: [[UIButton]]) {
        for (stack, groups) in [(leadingStack, leading), (trailingStack, trailing)] {
            for (i, group) in groups.enumerated() {
                group.forEach { stack.addArrangedSubview($0) }
                if i < groups.count - 1, let last = group.last {
                    stack.setCustomSpacing(Self.groupGap, after: last)
                }
            }
        }
    }

    /// A key-cap like the keyboard's: a lighter cap, a bold white label (owner, 2026-12-09). Pressed: lighter;
    /// a held modifier: a white cap with a dark symbol, as Shift shows on the iPad keyboard.
    static func keyButton(symbol: String?, title: String?, label: String) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.contentInsets = .zero
        config.background.cornerRadius = keyRadius
        config.background.backgroundColor = keyFill
        config.baseForegroundColor = keyLabel
        if let symbol {
            config.image = UIImage(systemName: symbol,
                                   withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
        }
        if let title {
            var text = AttributedString(title)
            text.font = .systemFont(ofSize: 17, weight: .semibold)
            config.attributedTitle = text
        }
        let button = UIButton(configuration: config)
        button.configurationUpdateHandler = { button in
            var c = button.configuration
            c?.background.backgroundColor = button.isSelected ? heldFill
                : (button.isHighlighted ? keyPressedFill : keyFill)
            c?.baseForegroundColor = button.isSelected ? heldLabel : keyLabel
            button.configuration = c
        }
        button.accessibilityLabel = label
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: title != nil ? 64 : keyWidth),
            button.heightAnchor.constraint(equalToConstant: keyHeight),
        ])
        return button
    }
}

/// The Mac controls on the soft keyboard's bar (P1-218).
enum SoftKeyboardMacAction: Int {
    case lock = 1, volumeDown, volumeUp, mute
}
