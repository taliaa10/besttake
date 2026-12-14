#if os(iOS)
import SwiftUI
import AVFoundation

/// Connects the camera to the screen: permissions, countdown, record / stop, timer.
final class CameraController: ObservableObject {
    let engine = CameraEngine()
    @Published var stats = ""
    @Published var isRecording = false
    @Published var elapsed: Double = 0
    @Published var countdown: Int?
    @Published private(set) var isFinishing = false
    @Published var reviewTake: Take?

    private var timer: Timer?
    private var startDate: Date?
    private var countdownWork: [DispatchWorkItem] = []

    init() {
        engine.onStats = { [weak self] text in self?.stats = text }
    }

    func start(front: Bool) {
        AVCaptureDevice.requestAccess(for: .video) { videoOK in
            AVCaptureDevice.requestAccess(for: .audio) { audioOK in
                DispatchQueue.main.async {
                    if videoOK {
                        self.engine.start(front: front)
                        if !audioOK { self.stats = "Microphone is off. Turn it on in Settings › FirstTake." }
                    } else {
                        self.stats = "Camera access is off. Turn it on in Settings › FirstTake."
                    }
                }
            }
        }
    }

    func toggleRecord(store: AppStore, prompter: PrompterModel) {
        guard !isFinishing, reviewTake == nil else { return }
        if isRecording {
            stop(store: store, prompter: prompter)
            return
        }
        if countdown != nil {
            cancelCountdown()
            return
        }
        let seconds = store.settings.countdown
        guard seconds > 0 else {
            begin(store: store, prompter: prompter)
            return
        }
        countdown = seconds
        for i in 1...seconds {
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if i == seconds {
                    self.countdown = nil
                    self.countdownWork = []
                    self.begin(store: store, prompter: prompter)
                } else {
                    self.countdown = seconds - i
                }
            }
            countdownWork.append(item)
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(i), execute: item)
        }
    }

    private func cancelCountdown() {
        countdownWork.forEach { $0.cancel() }
        countdownWork = []
        countdown = nil
    }

    private func begin(store: AppStore, prompter: PrompterModel) {
        let name = TakeNaming.fileName(date: Date(), label: store.takeLabel)
        var url = AppStore.takesDir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) {
            let uniqueName = url.deletingPathExtension().lastPathComponent + "_" + UUID().uuidString
            url = AppStore.takesDir.appendingPathComponent(uniqueName).appendingPathExtension("mp4")
        }
        do {
            try engine.startRecording(to: url, studio: store.settings.studioAudio)
        } catch {
            store.banner = "Couldn't start recording. \(error.localizedDescription)"
            return
        }
        isRecording = true
        startDate = Date()
        elapsed = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            guard let self, let start = self.startDate else { return }
            self.elapsed = Date().timeIntervalSince(start)
        }
        if store.settings.prompterStartsWithRecord && store.settings.showPrompter {
            prompter.play()
        }
    }

    func stop(store: AppStore, prompter: PrompterModel) {
        cancelCountdown()
        guard isRecording else { return }
        isRecording = false
        timer?.invalidate()
        timer = nil
        prompter.pause()
        let label = store.takeLabel
        isFinishing = true
        engine.stopRecording { url, duration, spatialURL in
            guard let url else {
                self.isFinishing = false
                if let spatialURL { try? FileManager.default.removeItem(at: spatialURL) }
                store.banner = "That take didn't save. Try again."
                return
            }
            func showReview() {
                self.reviewTake = store.addDraft(url: url, duration: duration, label: label)
                self.isFinishing = false
            }
            guard let spatialURL else {
                showReview()
                return
            }
            StudioAudio.bake(take: url, spatial: spatialURL) { ok in
                if !ok { store.banner = "This take kept its original audio." }
                showReview()
            }
        }
    }
}

#endif
