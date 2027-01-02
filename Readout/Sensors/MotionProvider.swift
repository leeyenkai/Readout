import CoreMotion
import Foundation
import simd

/// Acceleration, rotation rate, orientation and magnetic field, from the single
/// `CMMotionManager` Apple asks apps to share (R-63).
@MainActor
@Observable
final class MotionProvider: SensorProvider {
    let readings: Set<ReadingID> = [.acceleration, .rotationRate, .orientation, .magneticField, .vibration]
    var output: ((ReadingID, SensorSample) -> Void)?

    /// Acceleration hides gravity by default; the detail view can put it back (R-30).
    var includesGravity = false

    /// Whether Location is allowed, which decides whether yaw can be measured from true north.
    /// Set by `SensorHub`.
    var isLocationAuthorized = false

    /// The gravity vector, which the spirit level works from directly (R-32).
    private(set) var gravity: Vector3?
    /// The phone's attitude as a quaternion, for the 3D view (R-86). Pitch, roll and yaw are
    /// what the Orientation reading shows, but they cannot describe a phone held upright.
    private(set) var attitude: Attitude?
    /// Acceleration with gravity taken out, in g, whatever the Include gravity setting says:
    /// the 3D view's sway wants the push alone (R-86).
    private(set) var userAcceleration: Vector3?

    private let manager = CMMotionManager()
    private var active: Set<ReadingID> = []
    /// The rate each running reading asked for. Acceleration and orientation share Core
    /// Motion's one device-motion stream, so it runs at the faster of the two.
    private var rates: [ReadingID: ActivationRate] = [:]
    /// What device motion may measure yaw from. Lowered when Core Motion refuses, so the
    /// stream is not asked for the same thing again until it next starts from scratch.
    private var bestReference = Reference.trueNorth
    /// The pushes of the last two seconds. How strong they are on average comes out the same
    /// at 10 samples a second as at 50, so vibration never asks for a faster stream.
    private var shaking = RollingWindow(length: 2)

    private enum Reference {
        case trueNorth, magneticNorth, arbitrary
    }

    /// The readings Core Motion's one device-motion stream supplies.
    nonisolated private static let deviceMotionReadings: Set<ReadingID> = [
        .acceleration, .orientation, .magneticField, .vibration,
    ]

    func isSupported(_ reading: ReadingID) -> Bool {
        switch reading {
        case .acceleration, .orientation, .vibration: manager.isDeviceMotionAvailable
        case .rotationRate: manager.isGyroAvailable
        case .magneticField: manager.isMagnetometerAvailable
        default: false
        }
    }

    func start(_ reading: ReadingID, rate: ActivationRate) {
        guard isSupported(reading) else { return }
        active.insert(reading)
        rates[reading] = rate
        switch reading {
        case .acceleration, .orientation, .magneticField, .vibration:
            // Setting the interval on every start, as this used to, let whichever reading
            // started last decide for both: a 50 Hz recording of acceleration dropped to
            // 10 Hz when the grid took its lease on orientation.
            if let interval = Self.deviceMotionInterval(for: rates) {
                manager.deviceMotionUpdateInterval = interval
            }
            startDeviceMotion()
        case .rotationRate:
            manager.gyroUpdateInterval = rate.interval
            startGyroscope()
        default:
            break
        }
    }

    func stop(_ reading: ReadingID) {
        active.remove(reading)
        rates[reading] = nil
        switch reading {
        case .acceleration, .orientation, .magneticField, .vibration:
            if let interval = Self.deviceMotionInterval(for: rates) {
                manager.deviceMotionUpdateInterval = interval
            } else {
                manager.stopDeviceMotionUpdates()
                bestReference = .trueNorth
                // Nothing here is true any more. A spirit level opened later would otherwise
                // show the last tilt it saw until the first new value arrived (P-2).
                gravity = nil
                attitude = nil
                userAcceleration = nil
                shaking.removeAll()
            }
        case .rotationRate:
            manager.stopGyroUpdates()
        default:
            break
        }
    }

    /// The device-motion update interval for these leases: the shortest any of the readings
    /// sharing that stream asked for, or nil when neither is running.
    nonisolated static func deviceMotionInterval(for rates: [ReadingID: ActivationRate]) -> TimeInterval? {
        deviceMotionReadings
            .compactMap { rates[$0] }
            .max()
            .map(\.interval)
    }

    // MARK: - Updates

    /// True north where Location allows it, so yaw means something; magnetic north where it
    /// does not; an arbitrary but magnetometer-steadied heading on a phone with neither.
    ///
    /// True north needs a location. Asked for without one, Core Motion reports
    /// `CMErrorTrueNorthNotAvailable` and no motion at all — which, unhandled, left
    /// acceleration, orientation and the spirit level waiting for ever on a phone that had
    /// refused Location, for want of a heading none of them use.
    ///
    /// Either north also needs a calibrated magnetometer, and near metal or in a magnetic case
    /// Core Motion reports `CMErrorDeviceRequiresMovement` and waits. Yaw from an arbitrary
    /// start is a fair price for a spirit level that works there.
    private var referenceFrame: CMAttitudeReferenceFrame {
        let available = CMMotionManager.availableAttitudeReferenceFrames()
        if isLocationAuthorized, bestReference == .trueNorth, available.contains(.xTrueNorthZVertical) {
            return .xTrueNorthZVertical
        }
        if bestReference != .arbitrary, available.contains(.xMagneticNorthZVertical) { return .xMagneticNorthZVertical }
        if available.contains(.xArbitraryCorrectedZVertical) { return .xArbitraryCorrectedZVertical }
        return .xArbitraryZVertical
    }

    private func startDeviceMotion() {
        guard !manager.isDeviceMotionActive else { return }
        let reference = referenceFrame
        manager.startDeviceMotionUpdates(using: reference, to: .main) { [weak self] motion, error in
            let code = (error as NSError?).flatMap { $0.domain == CMErrorDomain ? $0.code : nil }
            MainActor.assumeIsolated {
                guard let self else { return }
                if let motion {
                    self.publish(motion)
                }
                switch code {
                case Int(CMErrorTrueNorthNotAvailable.rawValue) where reference == .xTrueNorthZVertical:
                    self.restartDeviceMotion(measuringFrom: .magneticNorth)
                case Int(CMErrorDeviceRequiresMovement.rawValue)
                    where reference == .xTrueNorthZVertical || reference == .xMagneticNorthZVertical:
                    self.restartDeviceMotion(measuringFrom: .arbitrary)
                default:
                    break
                }
            }
        }
    }

    /// Restarts the stream asking for less, after Core Motion refused what it was asked for.
    private func restartDeviceMotion(measuringFrom reference: Reference) {
        bestReference = reference
        manager.stopDeviceMotionUpdates()
        guard !active.isDisjoint(with: Self.deviceMotionReadings) else { return }
        startDeviceMotion()
    }

    private func startGyroscope() {
        guard !manager.isGyroActive else { return }
        manager.startGyroUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            MainActor.assumeIsolated {
                self?.output?(.rotationRate, SensorSample(time: SensorClock.date(timestamp: data.timestamp), values: [
                    data.rotationRate.x.degrees,
                    data.rotationRate.y.degrees,
                    data.rotationRate.z.degrees,
                ]))
            }
        }
    }

    private func publish(_ motion: CMDeviceMotion) {
        let user = motion.userAcceleration
        let gravity = motion.gravity
        let quaternion = motion.attitude.quaternion
        let time = SensorClock.date(timestamp: motion.timestamp)
        self.gravity = Vector3(x: gravity.x, y: gravity.y, z: gravity.z)
        attitude = Attitude(simd_quatd(ix: quaternion.x, iy: quaternion.y, iz: quaternion.z, r: quaternion.w))
        userAcceleration = Vector3(x: user.x, y: user.y, z: user.z)
        if active.contains(.acceleration) {
            let values = includesGravity
                ? [user.x + gravity.x, user.y + gravity.y, user.z + gravity.z]
                : [user.x, user.y, user.z]
            output?(.acceleration, SensorSample(
                time: time,
                values: values,
                note: includesGravity ? "Including gravity" : "Gravity removed"
            ))
        }
        if active.contains(.vibration) {
            shaking.add((user.x * user.x + user.y * user.y + user.z * user.z).squareRoot(), at: time)
            if let strength = shaking.strength {
                output?(.vibration, SensorSample(time: time, values: [strength]))
            }
        }
        if active.contains(.orientation) {
            output?(.orientation, SensorSample(time: time, values: [
                motion.attitude.pitch.degrees,
                motion.attitude.roll.degrees,
                motion.attitude.yaw.degrees,
            ]))
        }
        if active.contains(.magneticField) {
            output?(.magneticField, Self.magneticSample(motion.magneticField, at: time))
        }
    }

    /// The field with the phone's own magnetism taken out.
    ///
    /// The bare magnetometer includes it, and the magnets in an iPhone can outweigh the Earth's
    /// field many times over, beside a scale saying the Earth is 25–65 µT. Until Core Motion has worked the correction out
    /// there is no number to give, and the note says what will help (P-2).
    nonisolated static func magneticSample(_ field: CMCalibratedMagneticField, at time: Date) -> SensorSample {
        guard field.accuracy != .uncalibrated else {
            return SensorSample(
                time: time,
                values: [.nan, .nan, .nan],
                note: "Calibrating — move the phone in a figure of eight"
            )
        }
        return SensorSample(time: time, values: [field.field.x, field.field.y, field.field.z])
    }
}

extension Double {
    /// Core Motion reports angles in radians; everything user-facing is in degrees.
    var degrees: Double { self * 180 / .pi }
}
