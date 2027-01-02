import Foundation

/// Every reading, with its copy, units and comparison scales (SPEC §3).
///
/// This is the only place a reading is described. The grid, the detail view and the
/// permission flow all read from here.
enum ReadingCatalog {
    static let all: [ReadingDescriptor] = [
        // MARK: Motion

        ReadingDescriptor(
            id: .acceleration,
            name: "Acceleration",
            group: .motion,
            symbol: "arrow.up.and.down.and.arrow.left.and.right",
            source: "Core Motion, accelerometer",
            channels: [
                ReadingChannel("X", .acceleration, axis: .x),
                ReadingChannel("Y", .acceleration, axis: .y),
                ReadingChannel("Z", .acceleration, axis: .z),
            ],
            tile: .magnitude(label: "Total"),
            explainer: Explainer(
                what: "The accelerometer measures how hard the phone is being pushed along each of its three axes. With gravity removed you are seeing only movement; include gravity and a phone lying still reads 1 g downwards.",
                precision: "Read straight from the accelerometer through Core Motion, at up to a few hundred samples a second. Small readings while the phone sits still are sensor noise, not movement.",
                tryThis: "Hold the phone flat and drop your hand a few centimetres: Z swings one way as your hand drops and the other way as it stops."
            ),
            comparisons: ComparisonScale(
                references: [
                    .init(0.3, "Car pulling away"),
                    .init(0.8, "Hard braking"),
                    .init(1, "Gravity at rest"),
                    .init(3.5, "Roller coaster"),
                ],
                span: 0...4
            ),
            recordingCadence: .driven,
            // SPEC §8.4 names acceleration's columns accel_x_g.
            csvPrefix: "accel"
        ),

        ReadingDescriptor(
            id: .rotationRate,
            name: "Rotation rate",
            group: .motion,
            symbol: "gyroscope",
            source: "Core Motion, gyroscope",
            channels: [
                ReadingChannel("X", .angularVelocity, axis: .x),
                ReadingChannel("Y", .angularVelocity, axis: .y),
                ReadingChannel("Z", .angularVelocity, axis: .z),
            ],
            tile: .magnitude(label: "Total"),
            explainer: Explainer(
                what: "The gyroscope measures how fast the phone is turning about each axis, in degrees per second. It says nothing about which way up the phone is — only how quickly that is changing.",
                precision: "A vibrating-structure gyroscope, accurate to a fraction of a degree per second. It drifts slowly, which is why orientation combines it with the accelerometer.",
                tryThis: "Spin on an office chair with the phone flat in your lap and watch Z climb; one lazy turn a second is about 360 °/s."
            ),
            comparisons: ComparisonScale(
                references: [
                    .init(30, "Slow pan"),
                    .init(180, "Half a turn a second"),
                    .init(360, "One turn a second"),
                    .init(900, "A quick flick"),
                ],
                span: 0...1_000
            ),
            recordingCadence: .driven
        ),

        ReadingDescriptor(
            id: .orientation,
            name: "Orientation",
            group: .motion,
            symbol: "rotate.3d",
            source: "Core Motion, device motion",
            channels: [
                ReadingChannel("Pitch", .angle, axis: .x),
                ReadingChannel("Roll", .angle, axis: .y, wrap: .halfTurn),
                ReadingChannel("Yaw", .angle, axis: .z, wrap: .halfTurn),
            ],
            tile: .channel(0),
            explainer: Explainer(
                what: "How the phone is tilted: pitch is nose up or down, roll is side to side, and yaw is the direction it is pointing. iOS works these out by combining the accelerometer, gyroscope and magnetometer.",
                precision: "Pitch and roll are steady to about a tenth of a degree because gravity anchors them. Yaw drifts unless the magnetometer is calibrated — the Compass tool is the better tool for direction.",
                tryThis: "Stand the phone upright against a wall: pitch should read close to 90°."
            ),
            comparisons: ComparisonScale(
                references: [
                    .init(0, "Flat"),
                    .init(45, "Propped up"),
                    .init(90, "Upright"),
                ],
                span: -90...90
            ),
            recordingCadence: .driven
        ),

        ReadingDescriptor(
            id: .magneticField,
            name: "Magnetic field",
            group: .motion,
            symbol: "bolt.horizontal.circle",
            source: "Core Motion, magnetometer",
            channels: [
                ReadingChannel("X", .magneticFlux, axis: .x),
                ReadingChannel("Y", .magneticFlux, axis: .y),
                ReadingChannel("Z", .magneticFlux, axis: .z),
            ],
            tile: .magnitude(label: "Strength"),
            explainer: Explainer(
                what: "The magnetometer measures magnetic field strength in microtesla. Most of what it sees is the Earth's own field, which is why it doubles as a compass — but any magnet or motor nearby will swamp it.",
                precision: "Core Motion takes out the phone's own magnetism, which it works out as the phone moves — so it may ask for a figure of eight first, and settles again after a strong magnet has been close. The Earth's field is about 25–65 µT depending on where you are.",
                tryThis: "Wave a fridge magnet past the top of the phone and watch the total jump into the hundreds."
            ),
            comparisons: ComparisonScale(
                references: [
                    .init(25, "Earth, near the equator"),
                    .init(50, "Earth, mid-latitudes"),
                    .init(500, "Fridge magnet, close"),
                ],
                span: 0...600
            ),
            recordingCadence: .driven
        ),

        ReadingDescriptor(
            id: .heading,
            name: "Heading",
            group: .motion,
            symbol: "location.north.line",
            source: "Core Location, heading",
            channels: [ReadingChannel("Heading", .angle, wrap: .fullTurn)],
            // No permission of its own: the magnetometer needs none. Only pointing at true
            // north needs Location, and the compass asks for that when it is switched on
            // (SPEC §3, reading 5).
            tile: .channel(0),
            explainer: Explainer(
                what: "Which way the top of the phone is pointing, in degrees clockwise from north. Magnetic north is what the magnetometer sees; true north is the geographic pole, and finding it needs your location.",
                precision: "Typically within a few degrees once calibrated. Accuracy drops near metal, speakers and magnetic cases — iOS asks you to wave the phone in a figure of eight when it needs a fresh calibration.",
                tryThis: "Point the phone along a street you know runs north–south and see how close to 0° or 180° it gets."
            ),
            comparisons: ComparisonScale(
                references: [
                    .init(0, "North"),
                    .init(90, "East"),
                    .init(180, "South"),
                    .init(270, "West"),
                ],
                span: 0...360,
                circular: true
            ),
            recordingCadence: .free
        ),

        ReadingDescriptor(
            id: .vibration,
            name: "Vibration",
            group: .motion,
            symbol: "waveform.path",
            source: "Worked out from the accelerometer",
            channels: [ReadingChannel("Vibration", .vibration)],
            tile: .channel(0),
            explainer: Explainer(
                what: "How much the phone is being shaken, with gravity taken out, as one figure for the last two seconds. Acceleration shows each jolt; this shows how rough the ride is.",
                precision: "In thousandths of g. A phone on a solid table reads only a few, which is the sensor's own noise. In a hand or a pocket it measures you as much as the vehicle, so rest it on a seat or a table to compare rides.",
                tryThis: "Put the phone on a train table and see how the figure changes between smooth track and a set of points."
            ),
            comparisons: ComparisonScale(
                references: [
                    .init(0.003, "Solid table"),
                    .init(0.03, "Smooth train"),
                    .init(0.1, "Car on a rough road"),
                    .init(0.3, "Walking, in a pocket"),
                ],
                span: 0.001...1,
                logarithmic: true
            )
        ),

        // MARK: Environment

        ReadingDescriptor(
            id: .airPressure,
            name: "Air pressure",
            group: .environment,
            symbol: "barometer",
            source: "Core Motion, altimeter (barometer)",
            channels: [ReadingChannel("Pressure", .pressure)],
            permissions: [.motionFitness],
            tile: .channel(0),
            explainer: Explainer(
                what: "The barometer measures the weight of the air above the phone. It falls as you climb and as weather fronts move in, which is how the phone helps count floors.",
                precision: "Sensitive to a fraction of a hectopascal — enough to notice a lift ride. It is absolute pressure where you are, not the sea-level figure a weather forecast quotes.",
                tryThis: "Take a lift up a few floors and watch the number fall by roughly 1 hPa every 8 metres."
            ),
            comparisons: ComparisonScale(
                references: [
                    .init(780, "Airliner cabin"),
                    .init(900, "1,000 m up"),
                    .init(990, "Stormy low"),
                    .init(1_013, "Sea level average"),
                ],
                span: 700...1_060
            ),
            recordingCadence: .free
        ),

        ReadingDescriptor(
            id: .relativeAltitude,
            name: "Relative altitude",
            group: .environment,
            symbol: "arrow.up.arrow.down",
            source: "Core Motion, altimeter",
            channels: [ReadingChannel("Change", .altitude)],
            permissions: [.motionFitness],
            tile: .channel(0),
            explainer: Explainer(
                what: "How far up or down you have moved since this reading started, worked out from the change in air pressure. It is a change, not a height above sea level — for that, use GPS altitude.",
                precision: "Good to about a metre over short periods, which is why it can count floors. Weather changes make it drift over hours, so it resets each time it starts.",
                tryThis: "Start it at the bottom of a staircase and walk up: each storey is about 3 metres."
            ),
            comparisons: ComparisonScale(
                references: [
                    .init(3, "One storey"),
                    .init(10, "Three storeys"),
                    .init(30, "Ten storeys"),
                ],
                span: -30...30
            ),
            recordingCadence: .free
        ),

        ReadingDescriptor(
            id: .verticalSpeed,
            name: "Vertical speed",
            group: .environment,
            symbol: "arrow.up.right",
            source: "Worked out from the barometer",
            channels: [ReadingChannel("Climb", .verticalSpeed)],
            permissions: [.motionFitness],
            tile: .channel(0),
            explainer: Explainer(
                what: "How fast you are going up or down: the change in the barometer's altitude over the last ten seconds or so. Going down is negative.",
                precision: "Good to about a tenth of a metre per second, and a few seconds behind. A door closing, a gust or a train entering a tunnel changes the pressure too, and shows up as a climb that never happened.",
                tryThis: "Take a lift: most climb at 1 to 2 metres a second, and the fast ones in tall buildings at 5 or more."
            ),
            comparisons: ComparisonScale(
                references: [
                    .init(-5, "Airliner coming in to land"),
                    .init(0.3, "Walking upstairs"),
                    .init(1.5, "Lift"),
                    .init(5, "Cable car"),
                ],
                span: -10...10
            ),
            recordingCadence: .free
        ),

        ReadingDescriptor(
            id: .airTemperature,
            name: "Air temperature",
            group: .environment,
            symbol: "thermometer.variable",
            source: "Worked out from the barometer and GPS height",
            channels: [ReadingChannel("Temperature", .temperature)],
            permissions: [.motionFitness, .locationWhenInUse],
            tile: .channel(0),
            explainer: Explainer(
                what: "iPhones have no thermometer an app can read, so this one is worked out. Air pressure falls more slowly with height in warm air than in cold, so comparing the barometer with GPS height over a climb gives the temperature of the air outside — even from inside a heated train.",
                precision: "It needs a climb or descent of 300 to 600 metres before it can answer, more if the climb is quick, and says how far out it may be: often 4 or 5 °C at first, nearer 2 °C after 1,000 metres. It is the outdoor air around your height, not the room, and it cannot work on the flat or in an aircraft cabin.",
                tryThis: "Start it at the bottom of a mountain railway, a cable car or a long hill road, and compare it with the sign at the top."
            ),
            comparisons: ComparisonScale(
                references: [
                    .init(-18, "Home freezer"),
                    .init(0, "Water freezes"),
                    .init(20, "Comfortable room"),
                    .init(37, "Body temperature"),
                ],
                span: -30...45
            ),
            estimateNote: "Calculated, not measured",
            pendingNote: "Needs a climb",
            recordingCadence: .free
        ),

        ReadingDescriptor(
            id: .oxygen,
            name: "Oxygen",
            group: .environment,
            symbol: "lungs",
            source: "Worked out from the barometer",
            channels: [ReadingChannel("Of sea level", .percentage)],
            permissions: [.motionFitness],
            tile: .channel(0),
            explainer: Explainer(
                what: "How much oxygen each breath holds, compared with average sea level. Air is about 21% oxygen at any height; higher up there is simply less air, so it falls in step with the pressure.",
                precision: "As good as the barometer, so well within 1%. It describes the air and not you: it is not a blood oxygen reading, and says nothing about how you are coping with the height.",
                tryThis: "Watch it on a mountain journey. At 2,500 metres, where some people start to feel the height, it is near 74%."
            ),
            comparisons: ComparisonScale(
                references: [
                    .init(33, "Top of Everest"),
                    .init(61, "4,000 m up"),
                    .init(76, "Airliner cabin"),
                    .init(100, "Sea level"),
                ],
                span: 30...105
            ),
            recordingCadence: .free
        ),

        ReadingDescriptor(
            id: .soundLevel,
            name: "Sound level",
            group: .environment,
            symbol: "waveform",
            source: "AVFoundation, microphone level metering",
            channels: [ReadingChannel("Level", .soundPressure)],
            activation: .onDemand,
            permissions: [.microphone],
            tile: .channel(0),
            explainer: Explainer(
                what: "How loud it is around you, in decibels. Decibels are logarithmic: every 10 dB is roughly a doubling of how loud something seems, and 85 dB is where long exposure starts to risk your hearing.",
                precision: "An estimate. Readout measures the microphone's signal level and converts it with a fixed offset, so it is useful for comparisons, not for anything official. A proper sound level meter is calibrated against a reference tone.",
                tryThis: "Measure the quietest room you can find, then your kitchen with the tap running — the gap is usually 30 dB or more."
            ),
            comparisons: ComparisonScale(
                references: [
                    .init(30, "Whisper"),
                    .init(40, "Quiet library"),
                    .init(60, "Conversation"),
                    .init(85, "Heavy traffic", caution: true),
                    .init(100, "Concert", caution: true),
                ],
                span: 20...120
            ),
            estimateNote: "Microphone estimate, uncalibrated"
        ),

        ReadingDescriptor(
            id: .light,
            name: "Light",
            group: .environment,
            symbol: "sun.max",
            source: "AVFoundation, camera exposure data",
            channels: [ReadingChannel("Illuminance", .illuminance)],
            activation: .onDemand,
            permissions: [.camera],
            tile: .channel(0),
            explainer: Explainer(
                what: "How bright the light falling on the camera is, in lux. iPhones have an ambient light sensor, but iOS keeps it to itself — so Readout works brightness out from the camera's exposure settings instead.",
                precision: "An estimate, and the reason the value carries a “≈”. It is derived from ISO, shutter speed and aperture, so it depends on where the camera is pointed and needs calibrating per phone model.",
                tryThis: "Point it at a window, then at the floor of the same room — daylight is usually ten to a hundred times brighter than you would guess."
            ),
            comparisons: ComparisonScale(
                references: [
                    .init(1, "Moonlight"),
                    .init(50, "Dim living room"),
                    .init(400, "Office"),
                    .init(1_000, "Overcast day"),
                    .init(100_000, "Direct sun"),
                ],
                span: 0.1...100_000,
                logarithmic: true
            ),
            estimateNote: "Camera estimate"
        ),

        // MARK: Location

        ReadingDescriptor(
            id: .coordinates,
            name: "Coordinates",
            group: .location,
            symbol: "mappin.and.ellipse",
            source: "Core Location",
            channels: [
                ReadingChannel("Latitude", .angle),
                ReadingChannel("Longitude", .angle),
            ],
            kind: .coordinates,
            permissions: [.locationWhenInUse],
            tile: .coordinates,
            explainer: Explainer(
                what: "Where you are, as latitude and longitude. The phone works it out from GPS and the other satellite systems, helped along by known Wi-Fi networks and mobile masts.",
                precision: "Typically within 5 metres outdoors with a clear view of the sky, and much worse indoors or between tall buildings. The Accuracy reading tells you how much to trust it.",
                tryThis: "Note your coordinates indoors, then step outside and watch the accuracy figure tighten up."
            ),
            recordingCadence: .free
        ),

        ReadingDescriptor(
            id: .gpsAltitude,
            name: "GPS altitude",
            group: .location,
            symbol: "mountain.2",
            source: "Core Location",
            channels: [ReadingChannel("Altitude", .altitude)],
            permissions: [.locationWhenInUse],
            tile: .channel(0),
            explainer: Explainer(
                what: "Your height above mean sea level, from the satellites. Unlike relative altitude, this is an absolute figure — but it is the least precise thing GPS gives you.",
                precision: "Often out by 10 metres or more, because satellite geometry is poor in the vertical direction. The barometer is better at measuring a change in height; GPS is better at where you are.",
                tryThis: "Compare it against a map height for where you are standing — being 10 metres out is perfectly normal."
            ),
            comparisons: ComparisonScale(
                references: [
                    .init(0, "Sea level"),
                    .init(100, "Low hill"),
                    .init(500, "High ground"),
                    .init(2_000, "Mountain"),
                ],
                span: -100...3_000
            ),
            recordingCadence: .free
        ),

        ReadingDescriptor(
            id: .speed,
            name: "Speed",
            group: .location,
            symbol: "speedometer",
            source: "Core Location",
            channels: [ReadingChannel("Speed", .speed)],
            permissions: [.locationWhenInUse],
            tile: .channel(0),
            explainer: Explainer(
                what: "How fast you are moving over the ground, measured by the shift in the satellites' signals rather than by timing one position against the next.",
                precision: "Good to a few tenths of a metre per second when moving. Standing still it can read a stubborn 1 or 2 km/h, and indoors it often reports nothing at all.",
                tryThis: "Check it on a bus or train — the number settles far more smoothly than it does when you are walking."
            ),
            comparisons: ComparisonScale(
                references: [
                    .init(1.4, "Walking"),
                    .init(2.8, "Jogging"),
                    .init(5.6, "Cycling"),
                    .init(22, "Metro train"),
                ],
                span: 0...30
            ),
            recordingCadence: .free
        ),

        ReadingDescriptor(
            id: .course,
            name: "Course",
            group: .location,
            symbol: "arrow.triangle.turn.up.right.diamond",
            source: "Core Location",
            channels: [ReadingChannel("Course", .angle, wrap: .fullTurn)],
            permissions: [.locationWhenInUse],
            tile: .channel(0),
            explainer: Explainer(
                what: "The direction you are actually travelling in, in degrees from north. It is not the same as heading: you can walk north while holding the phone pointing east.",
                precision: "Only meaningful while you are moving; standing still, there is no course to report. It comes from successive satellite fixes, so it lags a sudden change of direction.",
                tryThis: "Walk in a square and watch the course step round in roughly 90° jumps."
            ),
            comparisons: ComparisonScale(
                references: [
                    .init(0, "North"),
                    .init(90, "East"),
                    .init(180, "South"),
                    .init(270, "West"),
                ],
                span: 0...360,
                circular: true
            ),
            recordingCadence: .free
        ),

        ReadingDescriptor(
            id: .locationAccuracy,
            name: "Accuracy",
            group: .location,
            symbol: "scope",
            source: "Core Location",
            channels: [
                ReadingChannel("Horizontal", .length),
                ReadingChannel("Vertical", .length),
            ],
            permissions: [.locationWhenInUse],
            tile: .channel(0),
            explainer: Explainer(
                what: "How wrong your position might be. A horizontal accuracy of 5 metres means the phone believes you are somewhere within 5 metres of the coordinates it reported.",
                precision: "This is the phone's own estimate of its error, so treat it as a guide. Smaller is better; a sudden jump usually means you have lost sight of the sky.",
                tryThis: "Watch it as you walk out of a building — it often drops from tens of metres to under ten within a few seconds."
            ),
            comparisons: ComparisonScale(
                references: [
                    .init(5, "Clear sky"),
                    .init(20, "Built-up street"),
                    .init(65, "Indoors"),
                ],
                span: 0...100
            ),
            recordingCadence: .free
        ),

        ReadingDescriptor(
            id: .sun,
            name: "Sun",
            group: .location,
            symbol: "sun.horizon",
            source: "Calculated from your position and the time",
            channels: [
                ReadingChannel("Height", .angle),
                ReadingChannel("Direction", .angle, wrap: .fullTurn),
            ],
            permissions: [.locationWhenInUse],
            tile: .channel(0),
            explainer: Explainer(
                what: "Where the sun is: how high above the horizon, then which way to look, in degrees clockwise from true north. Below zero, it has set.",
                precision: "Worked out from astronomy, not seen by a sensor, and right to a small fraction of a degree. It assumes a flat horizon, so behind a mountain the sun goes long before this says so.",
                tryThis: "Compare it with your shadow: when the sun is 45° up, your shadow is as long as you are tall."
            ),
            comparisons: ComparisonScale(
                references: [
                    .init(-18, "Full darkness"),
                    .init(0, "Sunrise or sunset"),
                    .init(45, "Shadow as long as you"),
                    .init(90, "Straight overhead"),
                ],
                span: -30...90
            ),
            recordingCadence: .free
        ),

        // MARK: Device & activity

        ReadingDescriptor(
            id: .activity,
            name: "Steps today",
            group: .device,
            symbol: "figure.walk",
            source: "Core Motion, pedometer",
            channels: [
                ReadingChannel("Steps", .count(symbol: "steps")),
                ReadingChannel("Distance", .distance),
                ReadingChannel("Floors", .count(symbol: "floors")),
            ],
            permissions: [.motionFitness],
            tile: .channel(0),
            explainer: Explainer(
                what: "Steps, distance and floors climbed since midnight, counted by the phone's motion coprocessor whether or not Readout is open.",
                precision: "Step counts are usually within a few per cent over a walk. Distance is estimated from your stride, so it is rougher. Floors come from the barometer, and a lift counts too.",
                tryThis: "Compare the figure with the Health app — they come from the same place, so they should agree."
            ),
            comparisons: ComparisonScale(
                references: [
                    .init(2_000, "A short walk"),
                    .init(7_500, "An ordinary day"),
                    .init(10_000, "The usual target"),
                ],
                span: 0...15_000
            ),
            recordingCadence: .free
        ),

        ReadingDescriptor(
            id: .cadence,
            name: "Cadence & pace",
            group: .device,
            symbol: "metronome",
            source: "Core Motion, pedometer",
            channels: [
                ReadingChannel("Cadence", .cadence),
                ReadingChannel("Pace", .pace),
            ],
            permissions: [.motionFitness],
            tile: .channel(0),
            explainer: Explainer(
                what: "How often your feet are hitting the ground, and how long it would take you to cover a kilometre at this rate. Both are live, and both need you to be moving.",
                precision: "Averaged over the last few seconds, so it takes a moment to catch up when you speed up or stop. It reports nothing while you stand still.",
                tryThis: "Walk normally, then deliberately take smaller, quicker steps — cadence climbs while pace barely changes."
            ),
            comparisons: ComparisonScale(
                references: [
                    .init(100, "Strolling"),
                    .init(120, "Walking briskly"),
                    .init(160, "Running"),
                    .init(180, "Running fast"),
                ],
                span: 0...200
            ),
            recordingCadence: .free
        ),

        ReadingDescriptor(
            id: .movement,
            name: "Movement",
            group: .device,
            symbol: "figure.walk.motion",
            source: "Core Motion, motion activity",
            channels: [ReadingChannel("State", .none)],
            kind: .discrete,
            permissions: [.motionFitness],
            tile: .state,
            explainer: Explainer(
                what: "What iOS thinks you are doing: still, walking, running, cycling or in a vehicle. The phone's motion chip works it out from the pattern of the movement.",
                precision: "A judgement and not a measurement, and it takes several seconds to change its mind. A smooth train can pass for standing still, and iOS does not tell one vehicle from another.",
                tryThis: "Walk for half a minute, then stop, and see how long it takes to notice."
            )
        ),

        ReadingDescriptor(
            id: .proximity,
            name: "Proximity",
            group: .device,
            symbol: "sensor.tag.radiowaves.forward",
            source: "UIKit, proximity sensor",
            channels: [ReadingChannel("State", .none)],
            kind: .discrete,
            activation: .onDemand,
            tile: .state,
            explainer: Explainer(
                what: "The infrared sensor by the earpiece that notices when the phone is against your face, so iOS can switch the screen off during a call.",
                precision: "Near or far, nothing in between — iOS does not expose a distance. Running it blanks the screen when something covers the sensor, so Readout only turns it on while you are testing it.",
                tryThis: "Start the test and move your palm towards the top of the screen; it usually flips to Near at about 5 centimetres."
            )
        ),

        ReadingDescriptor(
            id: .battery,
            name: "Battery",
            group: .device,
            symbol: "battery.75percent",
            source: "UIKit, battery monitoring",
            channels: [ReadingChannel("Charge", .percentage)],
            tile: .channel(0),
            explainer: Explainer(
                what: "How much charge is left, and whether the phone is plugged in. It is not a sensor reading as such — iOS reports it from the battery's own management chip.",
                precision: "Reported in steps of about 5%, which is why it can appear to sit still for a while and then jump.",
                tryThis: "Plug the phone in and watch the state change to charging within a second or two."
            ),
            comparisons: ComparisonScale(
                references: [
                    .init(20, "Low Power Mode prompt"),
                    .init(80, "Optimised charging pause"),
                    .init(100, "Full"),
                ],
                span: 0...100
            )
        ),

        ReadingDescriptor(
            id: .thermalState,
            name: "Phone heat",
            group: .device,
            symbol: "thermometer.medium",
            source: "ProcessInfo",
            channels: [ReadingChannel("State", .none)],
            kind: .discrete,
            tile: .state,
            explainer: Explainer(
                what: "How hot the phone itself is running, in four steps: nominal, fair, serious and critical. iOS throttles performance as it climbs.",
                precision: "This is about the phone, not the room. iOS gives four steps and no degrees, and iPhones do not let apps read a thermometer. On a climb, the Air temperature reading can work out the air outside from its pressure.",
                tryThis: "Run a demanding game or charge in sunlight for a few minutes and watch it leave nominal."
            )
        ),
    ]

    private static let index: [ReadingID: ReadingDescriptor] = Dictionary(
        uniqueKeysWithValues: all.map { ($0.id, $0) }
    )

    static func descriptor(_ id: ReadingID) -> ReadingDescriptor {
        guard let descriptor = index[id] else {
            preconditionFailure("ReadingCatalog is missing a descriptor for \(id.rawValue)")
        }
        return descriptor
    }

    static func readings(in group: ReadingGroup) -> [ReadingDescriptor] {
        all.filter { $0.group == group }
    }
}
