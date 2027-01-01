import AVFoundation
import CoreMotion
import Testing
@testable import Readout

/// The handlers Readout gives Core Motion and the audio engine, called the way iOS calls them:
/// on a thread that is not the main one.
///
/// v0.6.1 stopped here on a real iPhone, as soon as Motion & Fitness was allowed and then on
/// every launch. Nothing in the Simulator calls these, so the tests have to. If one of them
/// belongs to the main actor again the test process stops, rather than the test failing.
/// `scripts/check-callbacks.py` covers the same mistake anywhere else in the app.
@Suite("Sensor callbacks off the main thread")
struct SensorCallbackTests {
    @Test("The pedometer's answer reaches the main actor as plain figures")
    func pedometerHandler() async {
        let report = await withCheckedContinuation { continuation in
            let handler = Carried(PedometerProvider.handler { report in
                MainActor.assertIsolated()
                continuation.resume(returning: report)
            })
            offMain { handler.block(WalkingData(), nil) }
        }
        #expect(report == PedometerReport(steps: 4_280, distance: 3_120, floors: 7, cadence: 120, pace: 600))
    }

    @Test("A pedometer that reports an error and no data delivers nothing")
    func pedometerHandlerWithoutData() async {
        await confirmation(expectedCount: 0) { delivered in
            let handler = Carried(PedometerProvider.handler { _ in delivered() })
            await withCheckedContinuation { continuation in
                offMain {
                    handler.block(nil, NSError(domain: CMErrorDomain, code: Int(CMErrorNotAuthorized.rawValue)))
                    continuation.resume()
                }
            }
            await MainActor.run {}
        }
    }

    @Test("Figures a phone does not report are missing, not zero and not a crash")
    func pedometerReportWithoutOptionalFigures() {
        let report = PedometerReport(StepsOnlyData())
        #expect(report.steps == 12)
        #expect(report.distance.isNaN && report.floors.isNaN)
        #expect(report.pace.isNaN, "0 s/km is infinitely fast, and would count towards the average")
        #expect(report.cadence == 0, "no steps a minute is what standing still is")
    }

    @Test("The microphone tap takes a buffer on the audio thread")
    func microphoneTap() async throws {
        let meter = LevelMeter()
        #expect(!meter.hasReading)
        // Made on the main actor, as `AudioLevelProvider` makes it.
        let tap = await MainActor.run { Carried(meter.tapBlock) }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            offMain {
                continuation.resume(with: Result {
                    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
                    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_024))
                    buffer.frameLength = 1_024
                    let channel = try #require(buffer.floatChannelData?[0])
                    for index in 0..<1_024 { channel[index] = 0.5 }
                    tap.block(buffer, AVAudioTime(sampleTime: 0, atRate: 48_000))
                })
            }
        }
        #expect(meter.hasReading)
        #expect(abs(meter.smoothedRMS - 0.5) < 0.000_1)
        let uptime = ProcessInfo.processInfo.systemUptime
        #expect(meter.isFresh(at: uptime))
        #expect(!meter.isFresh(at: uptime + 1), "a level is not repeated once sound stops arriving")
    }

    private func offMain(_ work: @escaping @Sendable () -> Void) {
        DispatchQueue.global().async {
            dispatchPrecondition(condition: .notOnQueue(.main))
            work()
        }
    }
}

/// Carries a handler to another thread, as the framework it is given to does.
private struct Carried<Block>: @unchecked Sendable {
    let block: Block

    init(_ block: Block) {
        self.block = block
    }
}

/// Core Motion's data cannot be made with values in it, so these stand in for it.
private final class WalkingData: CMPedometerData {
    override var numberOfSteps: NSNumber { 4_280 }
    override var distance: NSNumber? { 3_120 }
    override var floorsAscended: NSNumber? { 7 }
    override var currentCadence: NSNumber? { 2 }
    override var currentPace: NSNumber? { 0.6 }
}

private final class StepsOnlyData: CMPedometerData {
    override var numberOfSteps: NSNumber { 12 }
    override var distance: NSNumber? { nil }
    override var floorsAscended: NSNumber? { nil }
    override var currentCadence: NSNumber? { nil }
    override var currentPace: NSNumber? { nil }
}
