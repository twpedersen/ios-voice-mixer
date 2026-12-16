import SwiftUI
import AVFoundation

@main struct VoiceMixerApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}

final class AudioProbe: ObservableObject {
    @Published var running = false
    @Published var level: Float = 0
    @Published var status = "Stopped"
    @Published var samples: Int = 0
    private let engine = AVAudioEngine()
    private var tapInstalled = false
    private var starting = false

    func start(voiceProcessing: Bool) {
        guard !running && !starting else { return }
        starting = true
        AVAudioApplication.requestRecordPermission { [weak self] granted in
            DispatchQueue.main.async {
                guard let self else { return }
                self.starting = false
                guard granted else { self.status = "Microphone permission denied"; return }
                do {
                    let session = AVAudioSession.sharedInstance()
                    try session.setCategory(.playAndRecord, mode: voiceProcessing ? .voiceChat : .default,
                                            options: [.mixWithOthers, .allowBluetooth, .allowBluetoothA2DP, .defaultToSpeaker])
                    try session.setActive(true)
                    let input = self.engine.inputNode
                    try input.setVoiceProcessingEnabled(voiceProcessing)
                    let format = input.outputFormat(forBus: 0)
                    guard format.sampleRate > 0, format.channelCount > 0 else {
                        throw NSError(domain: "VoiceMixer", code: 1, userInfo: [NSLocalizedDescriptionKey: "No usable microphone format"])
                    }
                    self.samples = 0
                    input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
                        let n = Int(buffer.frameLength)
                        var sum: Float = 0
                        for i in 0..<n { sum += data[i] * data[i] }
                        let rms = sqrt(sum / Float(n))
                        DispatchQueue.main.async {
                            guard let self, self.running else { return }
                            self.level = min(1, rms * 8)
                            self.samples += 1
                        }
                    }
                    self.tapInstalled = true
                    self.engine.prepare()
                    try self.engine.start()
                    self.running = true
                    self.status = "Capturing microphone"
                } catch {
                    self.stop()
                    self.status = error.localizedDescription
                }
            }
        }
    }
    func stop() {
        engine.stop()
        if tapInstalled { engine.inputNode.removeTap(onBus: 0); tapInstalled = false }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        running = false
        level = 0
        status = "Stopped"
    }
    var route: String {
        let route = AVAudioSession.sharedInstance().currentRoute
        return "In: " + route.inputs.map(\.portName).joined(separator: ", ") + "\nOut: " + route.outputs.map(\.portName).joined(separator: ", ")
    }
}

struct ContentView: View {
    @StateObject private var probe = AudioProbe()
    @State private var voiceProcessing = false
    var body: some View {
        NavigationStack {
            Form {
                Section("Audio test") {
                    Toggle("Voice processing", isOn: $voiceProcessing).disabled(probe.running)
                    Button(probe.running ? "Stop microphone" : "Start microphone") {
                        if probe.running { probe.stop() } else { probe.start(voiceProcessing: voiceProcessing) }
                    }
                    Text(probe.status)
                    ProgressView(value: Double(probe.level))
                    Text("Captured buffers: \(probe.samples)").monospacedDigit()
                    Text(probe.route).font(.caption)
                }
                Section("Test procedure") {
                    Text("Start YouTube Music, return here, and start the microphone. Verify that music continues and the meter responds to speech. Switch back to YouTube Music, speak, and return to check whether the buffer counter advanced. Repeat with AirPods and voice processing enabled.")
                    Text("No audio is saved, transmitted, or played back. This is a microphone coexistence test, not an AI client.").font(.footnote)
                }
            }.navigationTitle("Voice Mixer")
                .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notification in
                    if let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                       AVAudioSession.InterruptionType(rawValue: raw) == .began { probe.stop() }
                }
        }
    }
}
