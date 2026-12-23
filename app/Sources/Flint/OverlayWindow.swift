import AppKit
import SwiftUI

enum OverlayState: Equatable {
    case ready
    case preparingModel
    case listening
    case processingLocally
    case inserting
    case inserted
    case copiedToClipboard
    case cancelled
    case error(String)

    var label: String {
        switch self {
        case .ready:
            return "READY"
        case .preparingModel:
            return "PREPARING MODEL"
        case .listening:
            return "LISTENING"
        case .processingLocally:
            return "PROCESSING"
        case .inserting:
            return "INSERTING"
        case .inserted:
            return "INSERTED"
        case .copiedToClipboard:
            return "COPIED"
        case .cancelled:
            return "CANCELLED"
        case .error:
            return "ERROR"
        }
    }

    func hint(settings: ShortcutSettings) -> String {
        switch self {
        case .ready:
            return settings.readyHint
        case .preparingModel:
            return "First launch can take a moment"
        case .listening:
            return settings.listeningHint
        case .processingLocally:
            return "Turning speech into text"
        case .inserting:
            return "Pasting at cursor"
        case .inserted:
            return "Inserted at cursor"
        case .copiedToClipboard:
            return "Paste manually if needed"
        case .cancelled:
            return "Recording discarded"
        case .error(let message):
            return message
        }
    }

    var isActive: Bool {
        self == .preparingModel || self == .listening || self == .processingLocally || self == .inserting
    }

    var showsActions: Bool {
        if case .error = self { return true }
        return self == .inserted || self == .copiedToClipboard
    }

    var autoHideDelay: TimeInterval? {
        switch self {
        case .ready, .cancelled:
            return 1.5
        case .inserted, .copiedToClipboard:
            return 6
        case .error(let message) where message == TranscriptionEngine.noSpeechDetectedMessage:
            return 3
        case .error(let message) where PermissionStatus.isPermissionFailureMessage(message):
            return 5
        default:
            return nil
        }
    }

    var shouldAutoHide: Bool { autoHideDelay != nil }
}

@MainActor
final class OverlayWindow {
    private let model = OverlayModel()
    var style: OverlayStyle {
        get { model.style }
        set { model.style = newValue }
    }

    private var autoHideCoordinator = OverlayAutoHideCoordinator()
    private let window: NSPanel

    init() {
        let view = OverlayView(model: model)
        window = NSPanel(
            contentRect: NSRect(origin: .zero, size: OverlayLayout.size(for: .ready)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.contentView = NSHostingView(rootView: view)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.animationBehavior = .none
        window.becomesKeyOnlyIfNeeded = true
    }

    func configureActions(
        onFix: @escaping @MainActor () -> Void,
        onTeach: @escaping @MainActor () -> Void,
        onDismiss: @escaping @MainActor () -> Void
    ) {
        model.onFix = onFix
        model.onTeach = onTeach
        model.onDismiss = onDismiss
    }

    func show(state: OverlayState, on display: NSScreen? = nil, autoHide: Bool = true) {
        let screen = display ?? preferredScreen()
        let screenGeometry = screen.map(OverlayLayout.screenGeometry(for:))
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(reduceMotion || !window.isVisible ? nil : .easeInOut(duration: 0.28)) {
            model.geometry = screenGeometry
            model.state = state
        }

        let visibilityPlan = autoHideCoordinator.show(state)
        window.ignoresMouseEvents = !state.showsActions
        animateWindow(to: state, on: screen, geometry: screenGeometry)

        if autoHide, let delay = state.autoHideDelay {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self,
                      self.autoHideCoordinator.acceptsAutoHide(generation: visibilityPlan.generation) else {
                    return
                }
                self.animateWindowOut(generation: visibilityPlan.generation)
            }
        }
    }

    func updateAudioLevels(average: Float, peak: Float) {
        withAnimation(.easeOut(duration: 0.09)) {
            model.updateAudioLevels(average: average, peak: peak)
        }
    }

    func resetAudioLevel() {
        model.resetAudioLevel()
    }

    func hide() {
        let visibilityPlan = autoHideCoordinator.show(.ready)
        animateWindowOut(generation: visibilityPlan.generation)
    }

    private func animateWindow(
        to state: OverlayState,
        on screen: NSScreen?,
        geometry: OverlayScreenGeometry?
    ) {
        guard let screen else { return }
        let targetFrame = OverlayLayout.frame(
            on: screen.frame,
            for: state,
            geometry: geometry
        )
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            window.setFrame(targetFrame, display: true)
            window.alphaValue = 1
            window.orderFrontRegardless()
            return
        }
        if !window.isVisible {
            window.alphaValue = 0
            window.setFrame(OverlayMotion.hiddenFrame(from: targetFrame), display: true)
            window.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = OverlayMotion.appearanceDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().alphaValue = 1
                window.animator().setFrame(targetFrame, display: true)
            }
            return
        }

        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().alphaValue = 1
            window.animator().setFrame(targetFrame, display: true)
        }
    }

    private func animateWindowOut(generation: Int) {
        guard window.isVisible,
              autoHideCoordinator.acceptsAutoHide(generation: generation) else {
            return
        }

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            window.orderOut(nil)
            return
        }
        let hiddenFrame = OverlayMotion.hiddenFrame(from: window.frame)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = OverlayMotion.disappearanceDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            window.animator().alphaValue = 0
            window.animator().setFrame(hiddenFrame, display: true)
        } completionHandler: { [weak self] in
            DispatchQueue.main.async {
                guard let self,
                      self.autoHideCoordinator.acceptsAutoHide(generation: generation) else {
                    return
                }
                self.window.orderOut(nil)
            }
        }
    }

    private func preferredScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) ?? NSScreen.main
    }
}

struct OverlayScreenGeometry: Equatable {
    let screenFrame: CGRect
    let notchMinX: CGFloat
    let notchWidth: CGFloat
    let height: CGFloat

    var hasHardwareNotch: Bool { notchWidth > 0 }

    var notchMaxX: CGFloat { notchMinX + notchWidth }
}

struct OverlayWingWidths: Equatable {
    let left: CGFloat
    let right: CGFloat
}

enum OverlayMotion {
    static let appearanceDuration: TimeInterval = 0.24
    static let disappearanceDuration: TimeInterval = 0.2
    static let verticalOffset: CGFloat = 5

    static func hiddenFrame(from visibleFrame: CGRect) -> CGRect {
        visibleFrame.offsetBy(dx: 0, dy: verticalOffset)
    }
}

enum OverlayLayout {
    static let defaultNotchWidth: CGFloat = 142
    static let fallbackHeight: CGFloat = 28
    static let compactSize = CGSize(width: defaultNotchWidth, height: fallbackHeight)
    static let statusWingWidth: CGFloat = 32
    static let waveformWingWidth: CGFloat = 44
    static let spinnerWingWidth: CGFloat = 32
    static let completedActionsWingWidth: CGFloat = 136
    static let errorStatusWingWidth: CGFloat = 36
    static let minimumErrorMessageWingWidth: CGFloat = 132
    static let maximumErrorMessageWingWidth: CGFloat = 250

    // Give the seven bars a tapered silhouette even during steady vowels.
    static func barHeight(sample: Float, index: Int, scale: CGFloat = 1) -> CGFloat {
        let middle = CGFloat(AudioWaveformSmoother.sampleCount - 1) / 2
        let distance = abs(CGFloat(index) - middle) / middle
        return 2 + CGFloat(sample) * (14 - 9 * distance * distance) * scale
    }

    static var listeningSize: CGSize { size(for: .listening) }
    static var activitySize: CGSize { size(for: .processingLocally) }
    static var completedSize: CGSize { size(for: .inserted) }

    static func wingWidths(for state: OverlayState) -> OverlayWingWidths {
        switch state {
        case .ready, .cancelled:
            if state == .cancelled {
                return OverlayWingWidths(left: statusWingWidth, right: 78)
            }
            return OverlayWingWidths(left: 0, right: 0)
        case .listening:
            return OverlayWingWidths(left: statusWingWidth, right: waveformWingWidth)
        case .preparingModel, .processingLocally, .inserting:
            return OverlayWingWidths(left: statusWingWidth, right: spinnerWingWidth)
        case .inserted, .copiedToClipboard:
            return OverlayWingWidths(left: statusWingWidth, right: completedActionsWingWidth)
        case .error(let message):
            return OverlayWingWidths(
                left: errorStatusWingWidth,
                right: errorMessageWingWidth(for: message)
            )
        }
    }

    static func size(for state: OverlayState, geometry: OverlayScreenGeometry? = nil) -> CGSize {
        let wings = wingWidths(for: state)
        return CGSize(
            width: centerWidth(for: state, geometry: geometry) + wings.left + wings.right,
            height: geometry?.height ?? fallbackHeight
        )
    }

    static func centerWidth(for state: OverlayState, geometry: OverlayScreenGeometry?) -> CGFloat {
        if let geometry, geometry.hasHardwareNotch { return geometry.notchWidth }
        return state == .ready ? defaultNotchWidth : 0
    }

    static func errorMessageWingWidth(for message: String) -> CGFloat {
        let estimatedTextWidth = CGFloat(message.count) * 5.7 + 22
        return min(
            max(estimatedTextWidth.rounded(.up), minimumErrorMessageWingWidth),
            maximumErrorMessageWingWidth
        )
    }

    static func screenGeometry(for screen: NSScreen) -> OverlayScreenGeometry {
        screenGeometry(
            screenFrame: screen.frame,
            auxiliaryTopLeftArea: screen.auxiliaryTopLeftArea,
            auxiliaryTopRightArea: screen.auxiliaryTopRightArea
        )
    }

    static func screenGeometry(
        screenFrame: CGRect,
        auxiliaryTopLeftArea: CGRect?,
        auxiliaryTopRightArea: CGRect?
    ) -> OverlayScreenGeometry {
        if let leftArea = auxiliaryTopLeftArea,
           let rightArea = auxiliaryTopRightArea,
           !leftArea.isEmpty,
           !rightArea.isEmpty,
           leftArea.maxX < rightArea.minX {
            return OverlayScreenGeometry(
                screenFrame: screenFrame,
                notchMinX: leftArea.maxX,
                notchWidth: rightArea.minX - leftArea.maxX,
                height: min(leftArea.height, rightArea.height)
            )
        }

        return OverlayScreenGeometry(
            screenFrame: screenFrame,
            notchMinX: screenFrame.midX,
            notchWidth: 0,
            height: fallbackHeight
        )
    }

    static func frame(
        on screenFrame: CGRect,
        for state: OverlayState,
        geometry: OverlayScreenGeometry? = nil
    ) -> CGRect {
        let geometry = geometry ?? screenGeometry(
            screenFrame: screenFrame,
            auxiliaryTopLeftArea: nil,
            auxiliaryTopRightArea: nil
        )
        let wings = wingWidths(for: state)
        let size = size(for: state, geometry: geometry)
        let originX = geometry.hasHardwareNotch
            ? geometry.notchMinX - wings.left
            : screenFrame.midX - size.width / 2
        return CGRect(
            x: originX,
            y: screenFrame.maxY - size.height,
            width: size.width,
            height: size.height
        )
    }
}

struct AudioWaveformSmoother: Equatable {
    static let sampleCount = 7

    private(set) var level: Float = 0
    private(set) var samples = Array(repeating: Float.zero, count: sampleCount)
    private var phase: Float = 0
    private var previousPeak: Float = 0

    mutating func update(averageLevel: Float, peakLevel: Float) {
        let average = sensitiveLevel(from: averageLevel)
        let peak = max(sensitiveLevel(from: peakLevel), average)
        let crest = max(peak - average, 0)
        let risingTransient = max(peak - previousPeak, 0)
        let targetLevel = min(average * 0.68 + peak * 0.32, 1)
        let levelResponse: Float = targetLevel > level ? 0.76 : 0.3
        level += (targetLevel - level) * levelResponse
        if level < 0.002 {
            level = 0
        }

        phase += 0.42 + crest * 1.8 + risingTransient * 1.2
        phase = phase.truncatingRemainder(dividingBy: 2 * .pi)
        let middle = Float(Self.sampleCount - 1) / 2
        for index in samples.indices {
            let distanceFromMiddle = abs(Float(index) - middle) / middle
            let envelope = 1 - distanceFromMiddle * 0.28
            let oscillation = 0.58 + 0.42 * abs(sin(phase + Float(index) * 1.17))
            let alternatingTransient: Float = index.isMultiple(of: 2) ? 0.2 : 0.08
            let crestShape = 0.1 + Float(index % 3) * 0.055
            let target = min(
                level * envelope * oscillation
                    + crest * crestShape
                    + risingTransient * alternatingTransient,
                1
            )
            let response: Float = target > samples[index] ? 0.74 : 0.34
            samples[index] += (target - samples[index]) * response
            if samples[index] < 0.002 {
                samples[index] = 0
            }
        }
        previousPeak = peak
    }

    mutating func reset() {
        level = 0
        samples = Array(repeating: 0, count: Self.sampleCount)
        phase = 0
        previousPeak = 0
    }

    private func sensitiveLevel(from rawLevel: Float) -> Float {
        let clamped = min(max(rawLevel.isFinite ? rawLevel : 0, 0), 1)
        let noiseGated = max((clamped - 0.025) / 0.975, 0)
        return pow(noiseGated, 0.6)
    }
}

struct OverlayStyle: Equatable {
    var tint = 0.48
    var dotSize: CGFloat = 6
    var barWidth: CGFloat = 2
    var barScale: CGFloat = 1
    var barOpacity = 0.84
}

@MainActor
final class OverlayModel: ObservableObject {
    @Published var style = OverlayStyle()
    @Published var state: OverlayState = .ready
    @Published private(set) var waveformSamples = AudioWaveformSmoother().samples
    @Published var geometry: OverlayScreenGeometry?
    private var waveformSmoother = AudioWaveformSmoother()

    var onFix: @MainActor () -> Void = {}
    var onTeach: @MainActor () -> Void = {}
    var onDismiss: @MainActor () -> Void = {}

    var presentation: OverlayPresentation {
        OverlayPresentation(state: state)
    }

    func updateAudioLevels(average: Float, peak: Float) {
        waveformSmoother.update(averageLevel: average, peakLevel: peak)
        waveformSamples = waveformSmoother.samples
    }

    func resetAudioLevel() {
        waveformSmoother.reset()
        waveformSamples = waveformSmoother.samples
    }
}

enum OverlayAccent: Equatable {
    case active
    case success
    case error
    case inactive
}

struct OverlayPresentation: Equatable {
    let state: OverlayState

    var accent: OverlayAccent {
        if case .error = state { return .error }
        if state == .inserted || state == .copiedToClipboard { return .success }
        return state.isActive ? .active : .inactive
    }
}

struct OverlayVisibilityPlan: Equatable {
    let generation: Int
    let shouldAutoHide: Bool
}

struct OverlayAutoHideCoordinator {
    private(set) var generation = 0

    mutating func show(_ state: OverlayState) -> OverlayVisibilityPlan {
        generation += 1
        return OverlayVisibilityPlan(generation: generation, shouldAutoHide: state.shouldAutoHide)
    }

    func acceptsAutoHide(generation requestedGeneration: Int) -> Bool {
        generation == requestedGeneration
    }
}

// Leave the top edge open so the rim flows into the display bezel.
// Filling the path closes it across the top without drawing a line over the notch.
struct NotchContour: Shape {
    func path(in rect: CGRect) -> Path {
        let shoulder = min(3, rect.width / 4, rect.height / 4)
        let left = rect.minX + shoulder
        let right = rect.maxX - shoulder
        let radius = min(10, (right - left) / 2, rect.height - shoulder)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: left, y: rect.minY + shoulder),
                          control: CGPoint(x: left, y: rect.minY))
        path.addLine(to: CGPoint(x: left, y: rect.maxY - radius))
        path.addArc(tangent1End: CGPoint(x: left, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.midX, y: rect.maxY), radius: radius)
        path.addLine(to: CGPoint(x: right - radius, y: rect.maxY))
        path.addArc(tangent1End: CGPoint(x: right, y: rect.maxY),
                    tangent2End: CGPoint(x: right, y: rect.minY), radius: radius)
        path.addLine(to: CGPoint(x: right, y: rect.minY + shoulder))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                          control: CGPoint(x: right, y: rect.minY))
        return path
    }
}

// Blur the menu bar behind the transparent panel. Only resize the mask when
// the panel changes shape, never on individual audio samples.
private final class NotchGlass: NSVisualEffectView {
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard newSize.width > 0, newSize.height > 0, maskImage?.size != newSize else { return }
        maskImage = NSImage(size: newSize, flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(NotchContour().path(in: rect).cgPath)
            context.fillPath()
            return true
        }
    }
}

private struct NotchMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let glass = NotchGlass()
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        return glass
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct OverlayView: View {
    @ObservedObject var model: OverlayModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private let orange = Color.orange
    private let green = Color(red: 0.28, green: 0.82, blue: 0.48)
    private let red = Color(red: 1.0, green: 0.28, blue: 0.25)

    var body: some View {
        let size = OverlayLayout.size(for: model.state, geometry: model.geometry)
        stateContent
            .frame(width: size.width, height: size.height)
            .background {
                if !reduceTransparency {
                    NotchMaterial().allowsHitTesting(false)
                }
                NotchContour().fill(.black.opacity(reduceTransparency ? 1 : model.style.tint))
            }
            .clipped()
            .preferredColorScheme(.dark)
    }

    private var stateContent: some View {
        let wings = OverlayLayout.wingWidths(for: model.state)
        let centerWidth = OverlayLayout.centerWidth(for: model.state, geometry: model.geometry)
        return HStack(spacing: 0) {
            leftAccessory
                .frame(width: wings.left)
                .offset(x: 1)

            centerNotchContent
                .frame(width: centerWidth)

            rightAccessory
                .frame(width: wings.right)
        }
    }

    @ViewBuilder
    private var leftAccessory: some View {
        switch model.state {
        case .ready:
            EmptyView()
        case .cancelled:
            statusIcon("xmark", color: .white.opacity(0.7))
        case .listening, .preparingModel, .processingLocally, .inserting:
            pulsingDot
        case .inserted, .copiedToClipboard:
            statusIcon(
                model.state == .inserted ? "checkmark.circle.fill" : "doc.on.clipboard.fill",
                color: green,
                size: 13
            )
        case .error:
            statusIcon("exclamationmark.triangle.fill", color: red)
        }
    }

    @ViewBuilder
    private var centerNotchContent: some View {
        if model.state == .ready {
            compactStatus(icon: "waveform", title: "Flint", color: orange)
        } else {
            Color.clear
        }
    }

    @ViewBuilder
    private var rightAccessory: some View {
        switch model.state {
        case .ready:
            EmptyView()
        case .cancelled:
            Text("Cancelled")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.72))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 7)
        case .listening:
            levelMeter
                .offset(x: -1)
        case .preparingModel, .processingLocally, .inserting:
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
                let turns = context.date.timeIntervalSinceReferenceDate / 0.85
                Circle()
                    .trim(from: 0.04, to: 0.88)
                    .stroke(
                        .white.opacity(0.78),
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                    )
                    .frame(width: 10, height: 10)
                    .rotationEffect(.degrees(reduceMotion ? 0 : turns.truncatingRemainder(dividingBy: 1) * 360))
            }
            .offset(x: -1)
            .accessibilityHidden(true)
        case .inserted, .copiedToClipboard:
            HStack(spacing: 7) {
                actionButton("Fix", systemImage: "pencil", action: model.onFix)
                actionButton("Teach", systemImage: "plus", action: model.onTeach)
            }
            .padding(.trailing, 13)
        case .error(let message):
            HStack(spacing: 4) {
                Text(message)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .minimumScaleFactor(0.89)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: model.onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.72))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss Flint status")
            }
            .padding(.leading, 3)
            .padding(.trailing, 10)
        }
    }

    private func statusIcon(_ name: String, color: Color, size: CGFloat = 12) -> some View {
        Image(systemName: name)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(color)
    }

    private func compactStatus(icon: String, title: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
        }
    }

    private var pulsingDot: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let pulse = reduceMotion ? 0.5 : (1 - cos(time * .pi)) / 2
            Circle()
                .fill(orange)
                .frame(width: model.style.dotSize, height: model.style.dotSize)
                .opacity(0.75 + pulse * 0.25)
        }
        .accessibilityLabel(model.state.label)
    }

    private var levelMeter: some View {
        HStack(spacing: 2) {
            ForEach(model.waveformSamples.indices, id: \.self) { index in
                let sample = model.waveformSamples[index]
                let height = OverlayLayout.barHeight(sample: sample, index: index, scale: model.style.barScale)
                Capsule()
                    .frame(width: model.style.barWidth, height: height)
            }
        }
        .foregroundStyle(.white.opacity(model.style.barOpacity))
        .accessibilityHidden(true)
    }

    private func actionButton(
        _ title: String,
        systemImage: String,
        action: @escaping @MainActor () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(.white.opacity(0.1), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.13), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }
}
