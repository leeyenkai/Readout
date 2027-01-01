import UIKit

/// Battery, proximity and thermal state — reported by iOS rather than measured (SPEC §3).
///
/// iOS says when one of these changes and nothing in between, which for a battery can be a
/// quarter of an hour. Each is also repeated once a second while it runs: a recording started
/// on a reading already on screen otherwise waited for a change and kept nothing, and its
/// chart and statistics stayed empty. The Simulator's source repeats, so it never showed there.
@MainActor
final class DeviceProvider: SensorProvider {
    let readings: Set<ReadingID> = [.battery, .proximity, .thermalState]
    var output: ((ReadingID, SensorSample) -> Void)?

    private var active: Set<ReadingID> = []
    private var observers: [ReadingID: [NSObjectProtocol]] = [:]
    private var heartbeat: Timer?

    /// Every iPhone has all three. Proximity used to be tested for by switching it on and
    /// reading it back, but the hub asks before the app has finished launching, when a "no"
    /// would only mean too early — and would hide the tile for good.
    func isSupported(_ reading: ReadingID) -> Bool {
        readings.contains(reading)
    }

    func start(_ reading: ReadingID, rate: ActivationRate) {
        guard !active.contains(reading) else { return }
        active.insert(reading)
        switch reading {
        case .battery:
            UIDevice.current.isBatteryMonitoringEnabled = true
            observe(reading, names: [
                UIDevice.batteryLevelDidChangeNotification,
                UIDevice.batteryStateDidChangeNotification,
            ]) { [weak self] in self?.publishBattery() }
            publishBattery()
        case .proximity:
            // Monitoring blanks the screen when covered, so it only ever runs on request (R-68).
            UIDevice.current.isProximityMonitoringEnabled = true
            observe(reading, names: [UIDevice.proximityStateDidChangeNotification]) { [weak self] in
                self?.publishProximity()
            }
            publishProximity()
        case .thermalState:
            observe(reading, names: [ProcessInfo.thermalStateDidChangeNotification]) { [weak self] in
                self?.publishThermalState()
            }
            publishThermalState()
        default:
            break
        }
        startHeartbeat()
    }

    private func startHeartbeat() {
        guard heartbeat == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.publishActive() }
        }
        RunLoop.main.add(timer, forMode: .common)
        heartbeat = timer
    }

    private func publishActive() {
        if active.contains(.battery) { publishBattery() }
        if active.contains(.proximity) { publishProximity() }
        if active.contains(.thermalState) { publishThermalState() }
    }

    func stop(_ reading: ReadingID) {
        active.remove(reading)
        if active.isEmpty {
            heartbeat?.invalidate()
            heartbeat = nil
        }
        observers[reading]?.forEach(NotificationCenter.default.removeObserver)
        observers[reading] = nil
        switch reading {
        case .battery: UIDevice.current.isBatteryMonitoringEnabled = false
        case .proximity: UIDevice.current.isProximityMonitoringEnabled = false
        default: break
        }
    }

    private func observe(_ reading: ReadingID, names: [Notification.Name], handler: @escaping @MainActor () -> Void) {
        let tokens = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated(handler)
            }
        }
        observers[reading, default: []].append(contentsOf: tokens)
    }

    private func publishBattery() {
        let device = UIDevice.current
        let level = device.batteryLevel
        let note: String? = switch device.batteryState {
        case .charging: "Charging"
        case .full: "Full"
        case .unplugged: nil
        case .unknown: "State unknown"
        @unknown default: nil
        }
        output?(.battery, SensorSample(values: [level < 0 ? 0 : Double(level) * 100], note: note))
    }

    private func publishProximity() {
        let isNear = UIDevice.current.proximityState
        output?(.proximity, SensorSample(values: [isNear ? 1 : 0], state: isNear ? "Near" : "Far"))
    }

    private func publishThermalState() {
        let state = ProcessInfo.processInfo.thermalState
        let label: String
        let note: String?
        switch state {
        case .nominal: label = "Nominal"; note = "Running cool"
        case .fair: label = "Fair"; note = "Warming up"
        case .serious: label = "Serious"; note = "iOS is throttling performance"
        case .critical: label = "Critical"; note = "The phone needs to cool down"
        @unknown default: label = "Unknown"; note = nil
        }
        output?(.thermalState, SensorSample(
            values: [Double(state.rawValue)],
            state: label,
            note: note
        ))
    }
}
