import AppKit
import QuartzCore
import SwiftUI

/// The show's window: clear, over the whole screen and under the notch.
/// Around the question and the image it only holds the light that leaks out
/// from behind the notch, and lets every click through.
final class YearWindow: NSPanel {
    private let stage: YearStage

    /// `hidesInFullScreen` as the notch does, whose light this is.
    init(
        show: YearShow, renderer: LiquidRenderer, screen: NSScreen, notchSize: CGSize, hidesInFullScreen: Bool
    ) {
        stage = YearStage(
            show: show, renderer: renderer, size: screen.frame.size, scale: screen.backingScaleFactor,
            notchSize: notchSize
        )
        super.init(
            contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if !hidesInFullScreen {
            collectionBehavior.insert(.fullScreenAuxiliary)
        }
        contentView = stage
        setFrame(screen.frame, display: false)
    }

    /// For the space bar, the arrows and Esc.
    override var canBecomeKey: Bool { true }

    func light() {
        ignoresMouseEvents = true
        if isKeyWindow {
            // Gives the keyboard back to the app in front.
            orderOut(nil)
        }
        orderFrontRegardless()
        stage.light()
    }

    /// `ended` says whether it was watched to the end.
    func play(completion: @escaping (_ ended: Bool) -> Void) {
        ignoresMouseEvents = false
        makeKeyAndOrderFront(nil)
        makeFirstResponder(stage)
        stage.play(completion: completion)
    }

    func fadeOut() {
        ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.3
            animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                self.stage.stopDrawing()
                self.close()
            }
        }
    }
}

/// Draws the show and takes the input for it.
final class YearStage: NSView {
    private enum Mode {
        case light
        case playing
        case paused
    }

    /// The notch closes before the drop swells out of it.
    private static let lead = -0.56
    /// How long each still stays with Reduce Motion.
    private static let stillLength = 4.0
    private static let maxWidth: CGFloat = 2300
    private static let frameCount = 36
    /// Leaves the window server its part of a 60th of a second.
    private static let maxGPUTime = 0.0125

    private let show: YearShow
    private let renderer: LiquidRenderer
    private let size: CGSize
    private let sentences: YearSentences
    private let metalLayer = CAMetalLayer()
    private let blur = NSVisualEffectView()
    private let picture = NSView()
    private let controls = ShowControls.Model()
    private let controlsFrame: CGRect
    private let isStill = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval?
    private var completion: ((Bool) -> Void)?
    private var mode = Mode.light
    private var time = -1.0
    /// How long the stills have run.
    private var stillTime = 0.0
    private var lightLevel = 0.0
    private var pointer = SIMD3(0, 0.5, 0.0)
    private var pointerTarget = SIMD3(0, 0.5, 0.0)
    /// Fewer pixels on a Mac that cannot keep up.
    private var quality = 1.0
    private var timedFrames = 0
    private var slowFrames = 0

    init(show: YearShow, renderer: LiquidRenderer, size: CGSize, scale: CGFloat, notchSize: CGSize) {
        self.show = show
        self.renderer = renderer
        self.size = size
        controlsFrame = CGRect(
            x: size.width / 2 - ShowControls.width / 2, y: size.height - notchSize.height,
            width: ShowControls.width, height: notchSize.height
        )
        sentences = YearSentences(show: show, size: size, scale: scale)
        super.init(frame: CGRect(origin: .zero, size: size))

        blur.material = .fullScreenUI
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.isHidden = true

        metalLayer.device = renderer.device
        metalLayer.pixelFormat = LiquidRenderer.outputFormat
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metalLayer.isOpaque = false
        metalLayer.frame = bounds
        picture.wantsLayer = true
        picture.layer?.addSublayer(metalLayer)
        picture.layer?.addSublayer(sentences.layer)

        let overlay = NSHostingView(rootView: ShowControls(
            model: controls, notchSize: notchSize,
            togglePause: { [weak self] in self?.togglePause() }, stop: { [weak self] in self?.finish(ended: false) }
        ))
        overlay.sizingOptions = []
        overlay.frame = controlsFrame
        for view in [blur, picture] {
            view.frame = bounds
            addSubview(view)
        }
        addSubview(overlay)
        resize()
        addTrackingArea(NSTrackingArea(
            rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways], owner: self
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: Playing

    /// The light around the notch. It only draws while it changes.
    func light() {
        mode = .light
        time = -1
        controls.isShown = false
        startDrawing()
    }

    func play(completion: @escaping (Bool) -> Void) {
        self.completion = completion
        mode = .playing
        time = Self.lead
        stillTime = 0
        controls.isPaused = false
        startDrawing()
    }

    private func finish(ended: Bool) {
        let completion = completion
        self.completion = nil
        completion?(ended)
    }

    private func togglePause() {
        guard mode != .light else { return }
        mode = mode == .paused ? .playing : .paused
        controls.isPaused = mode == .paused
    }

    private func jump(forward: Bool) {
        guard mode != .light else { return }
        if isStill {
            stillTime = max(0, ((stillTime / Self.stillLength).rounded(.down) + (forward ? 1 : -1)) * Self.stillLength)
            return
        }
        let stops = show.script.stops
        if forward {
            let gone = show.script.start(of: .gone) ?? show.end
            time = stops.first { $0 > time + 0.05 } ?? (time < gone ? gone : show.end)
        } else {
            // Shortly after a scene started it goes to the one before.
            time = stops.last { $0 < time - 1.4 } ?? 0
        }
    }

    // MARK: Drawing

    private func startDrawing() {
        guard link == nil else { return }
        lastTick = nil
        let link = displayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stopDrawing() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        // A stall moves the show on by three frames at most, so nothing is skipped.
        let elapsed = min(lastTick.map { link.targetTimestamp - $0 } ?? 0, 0.05)
        lastTick = link.targetTimestamp
        step(by: elapsed)
    }

    private func step(by elapsed: Double) {
        movePointer()
        if mode == .light {
            lightLevel += (1 - lightLevel) * min(1, elapsed * 4.5)
            if lightLevel > 0.996 {
                stopDrawing()
            }
        } else {
            lightLevel -= lightLevel * min(1, elapsed * 7)
            guard advance(by: mode == .playing ? elapsed : 0) else {
                finish(ended: true)
                return
            }
        }
        draw()
    }

    /// False once the show is over.
    private func advance(by elapsed: Double) -> Bool {
        guard isStill else {
            time += elapsed
            return time < show.end
        }
        stillTime += elapsed
        let index = Int(stillTime / Self.stillLength), stills = show.script.stills
        guard index < stills.count else { return false }
        time = stills[index]
        let age = stillTime - Double(index) * Self.stillLength
        alphaValue = mode == .paused ? 1 : min(1, age / 0.5, (Self.stillLength - age) / 0.4)
        return true
    }

    private func movePointer() {
        let follow = SIMD3(0.12, 0.12, 0.08)
        pointer += (pointerTarget - pointer) * follow
    }

    private func draw() {
        var frame = show.frame(at: mode == .light ? -1 : time, pointer: isStill ? .zero : pointer)
        if mode == .light || time < 0 {
            alphaValue = 1
            frame.halo = SIMD4(0, 0.04, 0.3 + 0.34 * lightLevel, 0.62 * lightLevel)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sentences.update(to: mode == .light ? -1 : time, isStill: isStill)
        CATransaction.commit()
        blur.isHidden = frame.blur <= 0
        blur.alphaValue = frame.blur

        // The drawable first: it waits for the oldest frame, whose buffers this one reuses.
        guard let drawable = metalLayer.nextDrawable(), let commands = renderer.makeCommands() else { return }
        renderer.draw(
            frame, width: drawable.texture.width, height: drawable.texture.height, to: drawable.texture, in: commands
        )
        commands.present(drawable)
        commands.addCompletedHandler { [weak self] commands in
            let time = commands.gpuEndTime - commands.gpuStartTime
            Task { @MainActor in self?.frameTook(time) }
        }
        commands.commit()
    }

    /// Never before the first drop has burst: a change of size shows on
    /// something that hangs still.
    private func frameTook(_ seconds: Double) {
        guard mode == .playing, time > YearScript.free else { return }
        timedFrames += 1
        slowFrames += seconds > Self.maxGPUTime ? 1 : 0
        guard timedFrames == Self.frameCount else { return }
        if slowFrames > Self.frameCount / 2, quality > 0.5 {
            quality *= 0.78
            resize()
        }
        timedFrames = 0
        slowFrames = 0
    }

    private func resize() {
        let scale = min(1.5, Self.maxWidth / size.width) * quality
        metalLayer.drawableSize = CGSize(
            width: (size.width * scale).rounded(), height: (size.height * scale).rounded()
        )
    }

    // MARK: Input

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        pointerTarget = SIMD3((point.x - size.width / 2) / size.height, 1 - point.y / size.height, 1)
        if mode != .light, isStill || time > YearScript.free {
            controls.show(staying: controlsFrame.contains(point))
        }
    }

    override func mouseExited(with event: NSEvent) {
        pointerTarget.z = 0
        if controls.isShown {
            controls.show(staying: false)
        }
    }

    /// Not before the first drop is free, for the second click of a double
    /// click on Play.
    override func mouseUp(with event: NSEvent) {
        if isStill || time > YearScript.free {
            jump(forward: true)
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: finish(ended: false)
        case 49: togglePause()
        case 123: jump(forward: false)
        case 124: jump(forward: true)
        default: super.keyDown(with: event)
        }
    }
}

/// Pause and stop on either side of the cutout, for as long as the pointer
/// moves or is on them.
struct ShowControls: View {
    @Observable
    final class Model {
        var isShown = false
        var isPaused = false
        @ObservationIgnored private var hiding: Task<Void, Never>?

        func show(staying: Bool) {
            isShown = true
            hiding?.cancel()
            guard !staying else { return }
            hiding = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.6))
                guard !Task.isCancelled else { return }
                self?.isShown = false
            }
        }
    }

    static let width: CGFloat = 340

    let model: Model
    let notchSize: CGSize
    let togglePause: () -> Void
    let stop: () -> Void

    var body: some View {
        HStack {
            NotchIconButton(
                systemName: model.isPaused ? "play.fill" : "pause.fill",
                isActive: true,
                action: togglePause
            )
            .help(model.isPaused ? "Play" : "Pause")
            Spacer()
            NotchIconButton(systemName: "xmark", isActive: true, action: stop)
                .help("Stop")
        }
        .padding(.horizontal, 20)
        .opacity(model.isShown ? 1 : 0)
        .frame(width: notchSize.width + (model.isShown ? 100 : 0), height: notchSize.height)
        .background(.black, in: NotchShape(topRadius: NotchGeometry.notchTopCornerRadius, bottomRadius: 10))
        .opacity(model.isShown ? 1 : 0)
        .allowsHitTesting(model.isShown)
        .animation(.spring(duration: 0.35, bounce: 0.15), value: model.isShown)
        .frame(maxWidth: .infinity)
    }
}
