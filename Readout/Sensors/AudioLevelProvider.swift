import AVFoundation
import Foundation

/// Sound level from microphone metering. Audio is read in memory to derive a level and is
/// never written anywhere (R-34, R-56).
@MainActor
@Observable
final class AudioLevelProvider: SensorProvider {
    let readings: Set<ReadingID> = [.soundLevel]
    var output: ((ReadingID, SensorSample) -> Void)?

    /// Added to every reading, from Settings (R-66).
    var calibrationOffset: Double = 0
    /// Fast response follows transients; slow response averages them out (R-34).
    var respondsFast = true {
        didSet { meter.timeConstant = respondsFast ? 0.125 : 1.0 }
    }

    /// What the microphone is actually doing. The Sound meter shows this rather than holding
    /// the last number on screen: a call or another app taking the microphone used to freeze
    /// the reading with no sign that it had stopped being true (P-2, R-34).
    private(set) var status: Status = .stopped

    enum Status: Equatable {
        case stopped
        case live
        /// Something else has the microphone — a call, Siri, another app.
        case interrupted
    }

    private var engine = AVAudioEngine()
    private let meter = LevelMeter()
    private var timer: Timer?
    private var isRunning = false
    /// Whether a view still wants the microphone, as distinct from whether it is running.
    /// An interruption stops the engine without clearing this, so the level comes back by
    /// itself when the call ends.
    private var isWanted = false
    /// Tracked separately from `isRunning`, because a tap installed before a throwing
    /// `engine.start()` is still installed. Removing it only when the engine was running
    /// left it behind, and the next `installTap` on the same bus traps inside AVFAudio.
    private var hasTap = false
    private var observers: [NSObjectProtocol] = []
    private var retry: Task<Void, Never>?

    /// How long to wait before asking for a refused microphone again.
    private static let retryInterval: Duration = .seconds(2)

    /// Every iPhone has a microphone, and `AVAudioSession.availableInputs` answers only for
    /// the session's *current* category — which is a playback one until the meter starts, so
    /// asking it here reported no input on a perfectly capable phone and hid the reading
    /// altogether (R-7). Whether the microphone can actually be opened is reported by
    /// `status` instead, which the meter shows.
    func isSupported(_ reading: ReadingID) -> Bool {
        reading == .soundLevel
    }

    func start(_ reading: ReadingID, rate: ActivationRate) {
        guard reading == .soundLevel, !isRunning else { return }
        guard AVAudioApplication.shared.recordPermission == .granted else { return }
        isWanted = true
        observeSessionEvents()
        startEngine()
    }

    func stop(_ reading: ReadingID) {
        guard reading == .soundLevel else { return }
        isWanted = false
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        retry?.cancel()
        retry = nil
        teardown()
        status = .stopped
    }

    // MARK: - Engine

    private func startEngine() {
        do {
            let session = AVAudioSession.sharedInstance()
            // Measurement mode turns off the automatic gain that would distort a level reading.
            try session.setCategory(.record, mode: .measurement, options: [])
            // Off by default, which silenced Readout's own taps as a recording of the sound
            // level started and stopped (R-51).
            try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            // A new engine each time. One that has already run keeps the format of the input
            // it ran with, and installing a tap after the microphone has changed — headphones
            // in or out — raises an exception Swift cannot catch.
            engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            // With no input to be had the format comes back empty, in either of these ways,
            // and a tap installed with it raises the same exception.
            guard format.sampleRate > 0, format.channelCount > 0 else {
                waitForMicrophone()
                return
            }
            input.installTap(onBus: 0, bufferSize: 1_024, format: format, block: meter.tapBlock)
            hasTap = true
            engine.prepare()
            try engine.start()
            isRunning = true
            status = .live
            startPublishing()
        } catch {
            // Routine: another app holds the microphone, or an interruption is still in force.
            waitForMicrophone()
        }
    }

    /// Says the microphone is taken, and keeps asking until it is given back.
    ///
    /// iOS announces the end of an interruption only to a session that was running when it
    /// began. A meter opened during a phone call never was, so nothing came to tell it the
    /// call had ended and it said "Paused" until the screen was left.
    private func waitForMicrophone() {
        teardown()
        status = .interrupted
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for: Self.retryInterval)
            guard !Task.isCancelled, let self, isWanted, !isRunning else { return }
            startEngine()
        }
    }

    /// Returns the engine to a state `startEngine()` can be called from again.
    private func teardown() {
        timer?.invalidate()
        timer = nil
        if hasTap {
            engine.inputNode.removeTap(onBus: 0)
            hasTap = false
        }
        if engine.isRunning {
            engine.stop()
        }
        isRunning = false
        meter.reset()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func restart() {
        teardown()
        guard isWanted else { return }
        startEngine()
    }

    // MARK: - Session events

    private func observeSessionEvents() {
        guard observers.isEmpty else { return }
        let centre = NotificationCenter.default
        observers.append(centre.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] notification in
            // Notification is not Sendable, so the value that matters is read here and only it
            // crosses to the main actor.
            let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            MainActor.assumeIsolated { self?.handleInterruption(type: type) }
        })
        // A headset or Bluetooth microphone arriving changes the hardware format, and a tap
        // installed with the old one asserts. Reinstall it against the new route.
        observers.append(centre.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated { self?.handleRouteChange(reason: reason) }
        })
        // The audio server died and took the engine with it; nothing survives but a new one.
        observers.append(centre.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleMediaServicesReset() }
        })
        // The input changed its format — an audio interface switching rate — and the engine
        // has stopped itself. It posts this from a queue it is waiting on, and replacing the
        // engine there can deadlock, so this only leaves a note for the main actor.
        observers.append(centre.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleConfigurationChange() }
        })
    }

    /// `shouldResume` is not asked for. It is advice about starting to *play* again without
    /// being told to; a meter that is still on screen is still wanted.
    private func handleInterruption(type: UInt?) {
        guard let type, let kind = AVAudioSession.InterruptionType(rawValue: type) else { return }
        switch kind {
        case .began:
            waitForMicrophone()
        case .ended:
            restart()
        @unknown default:
            restart()
        }
    }

    /// Restarts only when the input itself has changed. The meter's own category change
    /// posts a route change too, and restarting on every one of them tore the engine down
    /// straight after it started — and threw the level back to nothing each time.
    private func handleRouteChange(reason: UInt?) {
        guard isRunning, let reason, let kind = AVAudioSession.RouteChangeReason(rawValue: reason) else { return }
        switch kind {
        case .newDeviceAvailable, .oldDeviceUnavailable:
            restart()
        default:
            break
        }
    }

    /// Restarts only if the engine really has stopped: starting the session can post one of
    /// these of its own, and restarting for that would post another.
    private func handleConfigurationChange() {
        guard isRunning, !engine.isRunning else { return }
        restart()
    }

    private func handleMediaServicesReset() {
        restart()
    }

    private func startPublishing() {
        let interval = 1.0 / 10
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.publish()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func publish() {
        // A level nobody is measuring any more is not repeated as if it were new (P-2).
        guard isRunning, status == .live, meter.isFresh() else { return }
        let rms = meter.smoothedRMS
        let decibels = SoundLevelMaths.decibels(rms: rms, calibrationOffset: calibrationOffset)
        output?(.soundLevel, SensorSample(values: [decibels], note: "Estimate"))
    }
}

/// Bridges the audio thread and the main actor: the tap writes, the timer reads.
final class LevelMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var smoothed: Double = 0
    private var constant: TimeInterval = 0.125
    /// False until the first buffer arrives. The smoothing used to start from silence, so
    /// every start read about 20 dB low and crept up over the next second — and that ramp
    /// went into the average, the quietest figure and any calibration taken straight away.
    private var hasValue = false
    private var lastBuffer: TimeInterval = 0

    var timeConstant: TimeInterval {
        get { lock.withLock { constant } }
        set { lock.withLock { constant = newValue } }
    }

    var smoothedRMS: Double {
        lock.withLock { smoothed }
    }

    var hasReading: Bool {
        lock.withLock { hasValue }
    }

    /// Whether sound has reached the meter within the last half second. Buffers come many
    /// times a second while the microphone runs.
    func isFresh(at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        lock.withLock { hasValue && uptime - lastBuffer < 0.5 }
    }

    /// What the audio engine is given to call, which it does on its own real-time thread. Made
    /// here rather than inline in `AudioLevelProvider`, where it would belong to the main actor
    /// and Swift's check on entry would stop the app at the first buffer.
    var tapBlock: AVAudioNodeTapBlock {
        { @Sendable [self] buffer, _ in consume(buffer) }
    }

    func reset() {
        lock.withLock {
            smoothed = 0
            hasValue = false
        }
    }

    func consume(_ buffer: AVAudioPCMBuffer) {
        guard let channel = buffer.floatChannelData?[0] else { return }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return }
        var sum: Double = 0
        for index in 0..<count {
            let sample = Double(channel[index])
            sum += sample * sample
        }
        let rms = sqrt(sum / Double(count))
        let interval = Double(count) / buffer.format.sampleRate
        let uptime = ProcessInfo.processInfo.systemUptime
        lock.withLock {
            lastBuffer = uptime
            // The first buffer is taken as it is, so the level starts where the room is.
            guard hasValue else {
                smoothed = rms
                hasValue = true
                return
            }
            let alpha = SoundLevelMaths.smoothing(timeConstant: constant, interval: interval)
            smoothed += alpha * (rms - smoothed)
        }
    }
}
