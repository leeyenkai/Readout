import CoreMotion
import Foundation

/// What iOS thinks the user is doing, from the motion chip (R-89).
@MainActor
final class MovementProvider: SensorProvider {
    let readings: Set<ReadingID> = [.movement]
    var output: ((ReadingID, SensorSample) -> Void)?

    private let manager = CMMotionActivityManager()
    private var isActive = false
    private var latest: Movement?
    private var heartbeat: Timer?

    func isSupported(_ reading: ReadingID) -> Bool {
        CMMotionActivityManager.isActivityAvailable()
    }

    func start(_ reading: ReadingID, rate: ActivationRate) {
        guard isSupported(reading), !isActive else { return }
        isActive = true
        manager.startActivityUpdates(to: .main, withHandler: Self.handler { [weak self] movement in
            guard let self, isActive else { return }
            latest = movement
            publish()
        })
        // Core Motion speaks only when its mind changes, which on a train is not for an hour.
        // Repeated once a second, as the device's own readings are, so a recording has a row
        // for each moment and not one for the whole journey.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.publish() }
        }
        RunLoop.main.add(timer, forMode: .common)
        heartbeat = timer
    }

    func stop(_ reading: ReadingID) {
        guard isActive else { return }
        isActive = false
        manager.stopActivityUpdates()
        heartbeat?.invalidate()
        heartbeat = nil
        // What somebody was doing when this last ran says nothing about now.
        latest = nil
    }

    private func publish() {
        guard let latest else { return }
        output?(.movement, latest.sample())
    }

    /// Built off the main actor and hopping to it from inside, for the same reason as the
    /// pedometer's: a handler that belongs to the main actor stops the app if Core Motion ever
    /// calls it from anywhere else (AGENTS §5).
    nonisolated static func handler(
        _ deliver: @escaping @MainActor @Sendable (Movement) -> Void
    ) -> CMMotionActivityHandler {
        { @Sendable activity in
            guard let activity else { return }
            let movement = Movement(activity)
            Task { @MainActor in deliver(movement) }
        }
    }
}

/// Core Motion's activity as one plain answer, which can cross to the main actor.
enum Movement: Int, Sendable, CaseIterable {
    case unknown, still, walking, running, cycling, vehicle

    /// iOS can report several at once — stopped at a red light is both still and in a vehicle
    /// — and the vehicle is the part worth knowing.
    init(_ activity: CMMotionActivity) {
        self = if activity.automotive { .vehicle }
            else if activity.cycling { .cycling }
            else if activity.running { .running }
            else if activity.walking { .walking }
            else if activity.stationary { .still }
            else { .unknown }
    }

    var title: String {
        switch self {
        case .unknown: "Not sure"
        case .still: "Still"
        case .walking: "Walking"
        case .running: "Running"
        case .cycling: "Cycling"
        case .vehicle: "In a vehicle"
        }
    }

    func sample(at time: Date = .now, note: String? = nil) -> SensorSample {
        SensorSample(time: time, values: [Double(rawValue)], state: title, note: note)
    }
}
