import AppKit
import SwiftUI

// Only OverlayWindow.swift is linked. Its shortcut hints and error timing reference
// these types, but this process has no shortcut listener, engine or permissions.
struct ShortcutSettings { let readyHint = "", listeningHint = "" }
enum PermissionStatus { static func isPermissionFailureMessage(_ message: String) -> Bool { false } }
enum TranscriptionEngine { static let noSpeechDetectedMessage = "No speech detected." }

private enum SceneStep: String, CaseIterable {
    case listening = "Listening", processing = "Processing", inserted = "Inserted"
    case copied = "Copied", cancelled = "Cancelled", error = "No speech"

    var state: OverlayState {
        switch self {
        case .listening: .listening
        case .processing: .processingLocally
        case .inserted: .inserted
        case .copied: .copiedToClipboard
        case .cancelled: .cancelled
        case .error: .error(TranscriptionEngine.noSpeechDetectedMessage)
        }
    }
}

@MainActor
private final class Studio: ObservableObject {
    let overlay = OverlayWindow()
    @Published var designs = [OverlayStyle(motion: .classic), OverlayStyle()]
    @Published var slot = 1 { didSet { apply() } }
    @Published var step = SceneStep.listening { didSet { show() } }
    @Published var speech = true
    @Published var playing = false
    @Published var visible = true { didSet { show() } }
    @Published var note = ""
    @Published private(set) var active = false
    private var playback: Task<Void, Never>?

    var style: OverlayStyle {
        get { designs[slot] }
        set { designs[slot] = newValue; apply() }
    }

    private func apply() {
        overlay.style = style
        note = ""
    }

    func activate(_ value: Bool) {
        active = value
        if !value { stop() }
        show()
    }

    private func show() {
        guard active && visible else { overlay.hide(); return }
        let display = NSScreen.screens.first { $0.auxiliaryTopLeftArea != nil } ?? NSScreen.main
        overlay.show(state: step.state, on: display, autoHide: false)
    }

    func sample(_ time: TimeInterval) {
        guard active && visible && step == .listening else { return }
        let beat = time.truncatingRemainder(dividingBy: 3)
        let level = speech && beat < 2.4 ? Float(0.34 + 0.22 * sin(beat * 13) + 0.12 * sin(beat * 23)) : 0
        overlay.updateAudioLevels(average: level, peak: level * 1.45)
    }

    func play() {
        visible = true
        playing = true
        playback = Task {
            for (phase, duration) in [(SceneStep.listening, 2800), (.processing, 850), (.inserted, 1800)] {
                guard !Task.isCancelled else { return }
                step = phase
                do { try await Task.sleep(for: .milliseconds(duration)) } catch { return }
            }
            playing = false
            step = .listening
        }
    }

    func stop() {
        playback?.cancel()
        playback = nil
        playing = false
    }

    func copyDesign() {
        let summary = String(format: "Flint notch %@ · black · %@ · dot %.1f pt · bar width %.1f pt · height %.0f%% · bar opacity %.0f%%",
                             slot == 0 ? "A" : "B", style.motion.rawValue, style.dotSize, style.barWidth,
                             style.barScale * 100, style.barOpacity * 100)
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(summary, forType: .string) { note = "Design copied" }
    }
}

private struct Controls: View {
    @StateObject private var studio = Studio()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Notch Studio").font(.title.bold())
                    Text("Simulated audio · No microphone").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Show preview", isOn: $studio.visible)
                    .toggleStyle(.switch).onChange(of: studio.visible) { if !studio.visible { studio.stop() } }
            }
            HStack {
                Picker("Design", selection: $studio.slot) {
                    Text("A").tag(0)
                    Text("B").tag(1)
                }
                .pickerStyle(.segmented)
                .frame(width: 180)
                Spacer()
                Button("Reset") { studio.style = OverlayStyle(motion: studio.slot == 0 ? .classic : .ripple) }
                Button("Copy design", systemImage: "doc.on.doc") { studio.copyDesign() }
            }
            Divider()
            Grid(horizontalSpacing: 16, verticalSpacing: 14) {
                GridRow {
                    Text("Waveform")
                    Picker("Waveform", selection: $studio.style.motion) {
                        ForEach(WaveformMotion.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .gridCellColumns(2)
                }
                setting("Recording dot", $studio.style.dotSize, 3...9, 0.5, points: true)
                setting("Bar width", $studio.style.barWidth, 1...3, 0.5, points: true)
                setting("Bar height", $studio.style.barScale, 0.4...1.4, 0.05)
                setting("Bar opacity", $studio.style.barOpacity, 0.25...1, 0.01)
            }
            Divider()
            HStack {
                Picker("State", selection: $studio.step) {
                    ForEach(SceneStep.allCases, id: \.self) { Text($0.rawValue) }
                }
                .frame(width: 170)
                .disabled(studio.playing)
                Toggle("Speech", isOn: $studio.speech)
                Spacer()
                Button(studio.playing ? "Stop" : "Play cycle", systemImage: studio.playing ? "stop.fill" : "play.fill") {
                    if studio.playing { studio.stop() } else { studio.play() }
                }
                .buttonStyle(.borderedProminent)
            }
            Text(studio.note.isEmpty ? "Look at the top of your display. Switch apps to hide the preview." : studio.note)
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 472)
        .onAppear {
            studio.overlay.configureActions(
                onFix: { studio.note = "Fix is simulated. No corrections were saved." },
                onTeach: { studio.note = "Teach is simulated. No vocabulary was saved." },
                onDismiss: { studio.visible = false }
            )
            NSApp.activate(ignoringOtherApps: true)
            studio.activate(NSApp.isActive)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in studio.activate(true) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in studio.activate(false) }
        .onDisappear { studio.activate(false); NSApp.terminate(nil) }
        .task(id: studio.active && studio.visible && studio.step == .listening && studio.speech) {
            guard studio.active && studio.visible && studio.step == .listening && studio.speech else {
                studio.overlay.resetAudioLevel()
                return
            }
            while !Task.isCancelled {
                studio.sample(ProcessInfo.processInfo.systemUptime)
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private func setting<T: BinaryFloatingPoint>(_ title: String, _ value: Binding<T>,
                                                _ range: ClosedRange<T>, _ step: T, points: Bool = false) -> some View
        where T.Stride: BinaryFloatingPoint {
        GridRow {
            Text(title).gridColumnAlignment(.leading)
            Slider(value: value, in: range, step: T.Stride(step)).accessibilityLabel(title)
            Text(points ? String(format: "%.1f pt", Double(value.wrappedValue))
                        : String(format: "%.0f%%", Double(value.wrappedValue) * 100))
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 46, alignment: .trailing)
        }
    }
}

@main
struct NotchStudio: App {
    var body: some Scene {
        Window("Flint · Notch Studio", id: "studio") { Controls() }
            .windowResizability(.contentSize)
    }
}
