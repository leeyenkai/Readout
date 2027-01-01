import CoreMotion
import Foundation

/// Today's step totals, plus live cadence and pace while walking (R-70).
@MainActor
final class PedometerProvider: SensorProvider {
    let readings: Set<ReadingID> = [.activity, .cadence]
    var output: ((ReadingID, SensorSample) -> Void)?

    private let pedometer = CMPedometer()
    private var active: Set<ReadingID> = []
    private var isStreaming = false
    private var dayObserver: NSObjectProtocol?
    private var stillness: Task<Void, Never>?

    /// While somebody walks, Core Motion reports every few seconds; when they stop it may say
    /// nothing at all. This long without a word means standing still.
    private static let silence: Duration = .seconds(10)

    func isSupported(_ reading: ReadingID) -> Bool {
        switch reading {
        case .activity: CMPedometer.isStepCountingAvailable()
        case .cadence: CMPedometer.isPaceAvailable() || CMPedometer.isCadenceAvailable()
        default: false
        }
    }

    func start(_ reading: ReadingID, rate: ActivationRate) {
        guard isSupported(reading) else { return }
        active.insert(reading)
        if reading == .activity {
            queryToday()
        }
        startStreaming()
    }

    func stop(_ reading: ReadingID) {
        active.remove(reading)
        if active.isEmpty, isStreaming {
            stopStreaming()
        }
    }

    private func stopStreaming() {
        pedometer.stopUpdates()
        isStreaming = false
        stillness?.cancel()
        stillness = nil
        dayObserver.map(NotificationCenter.default.removeObserver)
        dayObserver = nil
    }

    /// Today's totals come from the motion coprocessor's own log, not from live counting.
    private func queryToday() {
        let startOfDay = Calendar.current.startOfDay(for: .now)
        pedometer.queryPedometerData(from: startOfDay, to: .now, withHandler: Self.handler { [weak self] report in
            self?.publishTotals(report)
        })
    }

    private func startStreaming() {
        guard !isStreaming else { return }
        isStreaming = true
        let startOfDay = Calendar.current.startOfDay(for: .now)
        pedometer.startUpdates(from: startOfDay, withHandler: Self.handler { [weak self] report in
            self?.publishTotals(report)
            self?.publishLive(report)
        })
        // The totals run from the moment asked for, which stops being "today" at midnight.
        dayObserver = NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.startNewDay() }
        }
    }

    private func startNewDay() {
        guard isStreaming else { return }
        stopStreaming()
        startStreaming()
        if active.contains(.activity) { queryToday() }
    }

    /// What Core Motion is given to call. It calls it on a queue of its own, so the handler
    /// must not belong to the main actor: written inline in this class it did, and Swift's
    /// check on entry stopped the app at the first step count — on every launch, once Motion
    /// & Fitness was allowed. The figures are read where they arrive and only they cross over.
    nonisolated static func handler(
        _ deliver: @escaping @MainActor @Sendable (PedometerReport) -> Void
    ) -> CMPedometerHandler {
        { @Sendable data, _ in
            guard let data else { return }
            let report = PedometerReport(data)
            Task { @MainActor in deliver(report) }
        }
    }

    private func publishTotals(_ report: PedometerReport) {
        guard active.contains(.activity) else { return }
        output?(.activity, SensorSample(values: [report.steps, report.distance, report.floors]))
    }

    private func publishLive(_ report: PedometerReport) {
        guard active.contains(.cadence) else { return }
        output?(.cadence, SensorSample(
            values: [report.cadence, report.pace],
            note: report.cadence > 0 ? nil : "Start walking"
        ))
        stillness?.cancel()
        guard report.cadence > 0 else { return }
        // Otherwise the last pace of the walk stayed on screen as if it were still going.
        stillness = Task { [weak self] in
            try? await Task.sleep(for: Self.silence)
            guard !Task.isCancelled, let self, active.contains(.cadence) else { return }
            output?(.cadence, SensorSample(values: [0, .nan], note: "Start walking"))
        }
    }
}

/// One report from the pedometer as plain values, which can cross to the main actor where
/// Core Motion's own object cannot.
///
/// What the phone does not know is NaN and not zero, as it is for location: a pace of 0 s/km is
/// infinitely fast, and counting it halved the average of a walk with pauses in it. Cadence is
/// the exception, because no steps a minute is exactly what standing still is.
struct PedometerReport: Sendable, Equatable {
    var steps: Double
    /// Metres.
    var distance: Double
    var floors: Double
    /// Steps per minute; Core Motion gives steps per second.
    var cadence: Double
    /// Seconds per kilometre; Core Motion gives seconds per metre.
    var pace: Double
}

extension PedometerReport {
    init(_ data: CMPedometerData) {
        steps = data.numberOfSteps.doubleValue
        distance = data.distance?.doubleValue ?? .nan
        floors = data.floorsAscended?.doubleValue ?? .nan
        cadence = (data.currentCadence?.doubleValue ?? 0) * 60
        pace = (data.currentPace?.doubleValue ?? .nan) * 1_000
    }
}
