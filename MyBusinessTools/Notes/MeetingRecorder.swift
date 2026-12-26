import AVFoundation
import Observation
import UIKit

/// Records a meeting into a note. It belongs to the whole app, so recording carries on while the
/// user looks at other tabs or locks the phone.
@MainActor
@Observable
final class MeetingRecorder: NSObject, AVAudioRecorderDelegate {
    private(set) var noteID: UUID?
    private(set) var isPaused = false
    private(set) var elapsed: TimeInterval = 0
    /// How loud it is now, 0 to 1.
    private(set) var level = 0.0
    var message: String?
    var needsPermission = false

    var isActive: Bool { noteID != nil }

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var book: NoteBook?
    @ObservationIgnored private var clock: Task<Void, Never>?
    /// Paused by a call or alarm rather than by the user.
    @ObservationIgnored private var wasInterrupted = false
    @ObservationIgnored private var isPretend = false

    override init() {
        super.init()
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, let kind = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            MainActor.assumeIsolated { self?.interrupted(kind) }
        }
    }

    /// Starts recording into `note`. Call only after the user confirms that everyone agreed.
    func start(_ note: UUID, in book: NoteBook) async -> Bool {
        guard !isActive else { return false }
        #if DEBUG
        // Testing aid: `-demoMic YES` runs the controls without using the Mac's microphone.
        isPretend = UserDefaults.standard.bool(forKey: "demoMic")
        #endif
        if !isPretend {
            guard await AVAudioApplication.requestRecordPermission() else {
                needsPermission = true
                return false
            }
        }
        // This kind of file stays playable even if the app is closed partway through.
        let recording = MeetingNote.Recording(file: "\(note.uuidString).aac", duration: 0, consentAt: Date())
        if !isPretend {
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.record, mode: .default)
                try session.setActive(true)
                let recorder = try AVAudioRecorder(url: book.url(recording), settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48_000,
                ])
                recorder.delegate = self
                recorder.isMeteringEnabled = true
                guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
                try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: book.url(recording).path)
                self.recorder = recorder
            } catch {
                try? FileManager.default.removeItem(at: book.url(recording))
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                message = "Recording couldn't start. If you're on a call, end it and try again."
                return false
            }
        }
        self.book = book
        book.update(note) { $0.recording = recording }
        book.save(note)
        noteID = note
        isPaused = false
        wasInterrupted = false
        elapsed = 0
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                self?.tick()
            }
        }
        return true
    }

    func pause() {
        recorder?.pause()
        isPaused = true
        level = 0
    }

    func resume() {
        if !isPretend {
            try? AVAudioSession.sharedInstance().setActive(true)
            guard recorder?.record() == true else {
                message = "Recording couldn't continue. If you're on a call, end it and try again."
                return
            }
        }
        isPaused = false
        wasInterrupted = false
    }

    func stop() {
        guard let note = noteID, let book else { return }
        clock?.cancel()
        if let time = recorder?.currentTime, time > 0 { elapsed = time }
        recorder?.delegate = nil
        recorder?.stop()
        recorder = nil
        #if DEBUG
        if isPretend, let recording = book.note(note)?.recording { Self.writeSilence(to: book.url(recording), seconds: elapsed) }
        #endif
        if elapsed < 0.5 {
            book.deleteRecording(note)
        } else {
            let length = elapsed
            book.update(note) { $0.recording?.duration = length }
            book.save(note)
        }
        noteID = nil
        level = 0
        // Can take a moment, so it doesn't hold up the screen.
        Task.detached { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    private func tick() {
        guard isActive, !isPaused else { return }
        if isPretend {
            elapsed += 0.2
            level = Double.random(in: 0.2...0.8)
        } else if let recorder {
            // Reads 0 when the system has stopped it; keep the last real time.
            if recorder.currentTime > 0 { elapsed = recorder.currentTime }
            recorder.updateMeters()
            level = max(0, min(1, (Double(recorder.averagePower(forChannel: 0)) + 50) / 50))
        }
    }

    private func interrupted(_ kind: AVAudioSession.InterruptionType) {
        guard isActive else { return }
        switch kind {
        case .began where !isPaused:
            pause()
            wasInterrupted = true
        case .ended where wasInterrupted:
            resume()
        default:
            break
        }
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor in endedEarly() }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        Task { @MainActor in endedEarly() }
    }

    private func endedEarly() {
        guard isActive else { return }
        stop()
        message = "Recording stopped early. What was recorded is saved. Check that the iPhone has free space."
    }

    #if DEBUG
    private static func writeSilence(to url: URL, seconds: TimeInterval) {
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 1]
        guard let file = try? AVAudioFile(forWriting: url, settings: settings),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(seconds * 24_000)) else { return }
        buffer.frameLength = buffer.frameCapacity
        try? file.write(from: buffer)
    }
    #endif
}

/// Plays one recording.
@MainActor
@Observable
final class RecordingPlayer: NSObject, AVAudioPlayerDelegate {
    private(set) var isPlaying = false
    private(set) var time: TimeInterval = 0
    private(set) var length: TimeInterval = 0
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var clock: Task<Void, Never>?

    func toggle(_ url: URL) {
        if isPlaying { return pause() }
        if player == nil {
            player = try? AVAudioPlayer(contentsOf: url)
            player?.delegate = self
            length = player?.duration ?? 0
            player?.currentTime = time
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        guard player?.play() == true else { return }
        isPlaying = true
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                if let self, let player = self.player, self.isPlaying { self.time = player.currentTime }
            }
        }
    }

    func seek(_ to: TimeInterval) {
        time = to
        player?.currentTime = to
    }

    func pause() {
        player?.pause()
        clock?.cancel()
        isPlaying = false
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            pause()
            time = 0
        }
    }
}

extension TimeInterval {
    /// "4:05" or "1:02:30".
    var clock: String {
        let s = Int(self)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}
