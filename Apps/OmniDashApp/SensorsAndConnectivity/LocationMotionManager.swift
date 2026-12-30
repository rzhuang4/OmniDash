import Foundation
import CoreLocation
import CoreMotion
import Combine
import OmniDashCore

/// Aggregates GPS, CoreMotion IMU (G-meter, shake spike for Sentry), CMAltimeter
/// (relative barometric altitude for Taiwan elevated/surface classification),
/// automatic 0–100 km/h & 0–60 mph timer, dual trip computers, and maintenance reminders.
final class LocationMotionManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var currentLocation: CLLocation?
    @Published private(set) var speedKmh: Double = 0.0
    @Published private(set) var courseDeg: Double = 0.0
    @Published private(set) var altitudeMeters: Double = 10.0
    @Published private(set) var relativeAltitudeMeters: Double = 0.0
    @Published private(set) var lateralG: Double = 0.0
    @Published private(set) var longitudinalG: Double = 0.0
    @Published private(set) var totalG: Double = 1.0
    @Published private(set) var egoRollDeg: Double = 0.0

    @Published var accelState = AccelerationRunState()
    @Published var tripA: TripRecord
    @Published var tripB: TripRecord
    @Published var odometerKm: Double
    @Published var maintenanceItems: [MaintenanceItem]

    var onLocationStep: ((CLLocation, Double) -> Void)?
    var onMotionSpike: ((Double, TimeInterval) -> Void)?

    private let locationManager = CLLocationManager()
    private let motionManager = CMMotionManager()
    private let altimeter = CMAltimeter()
    private var lastLocation: CLLocation?
    private var accelStartTime: TimeInterval?

    override init() {
        let savedOdo = UserDefaults.standard.double(forKey: "omnidash_odometer_km")
        self.odometerKm = savedOdo > 0 ? savedOdo : 12_450.0
        self.tripA = TripRecord(id: "trip_a", label: "行程 A")
        self.tripB = TripRecord(id: "trip_b", label: "行程 B")
        if let data = UserDefaults.standard.data(forKey: "omnidash_maintenance"),
           let decoded = try? JSONDecoder().decode([MaintenanceItem].self, from: data),
           !decoded.isEmpty {
            self.maintenanceItems = decoded
        } else {
            self.maintenanceItems = [
                MaintenanceItem(titleZH: "機油更換", intervalKm: 5000, lastServiceOdometerKm: 10000),
                MaintenanceItem(titleZH: "輪胎調位", intervalKm: 10000, lastServiceOdometerKm: 8000),
                MaintenanceItem(titleZH: "煞車來令片檢查", intervalKm: 20000, lastServiceOdometerKm: 5000)
            ]
        }
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.activityType = .automotiveNavigation
        locationManager.distanceFilter = 2.0
        locationManager.allowsBackgroundLocationUpdates = true
        locationManager.pausesLocationUpdatesAutomatically = false
    }

    func start() {
        locationManager.requestWhenInUseAuthorization()
        locationManager.startUpdatingLocation()
        locationManager.startUpdatingHeading()

        if motionManager.isDeviceMotionAvailable {
            motionManager.deviceMotionUpdateInterval = 0.05
            motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
                guard let self, let motion else { return }
                let ua = motion.userAcceleration
                let grav = motion.gravity
                self.lateralG = ua.x
                self.longitudinalG = ua.z
                self.totalG = sqrt(
                    pow(ua.x + grav.x, 2) +
                    pow(ua.y + grav.y, 2) +
                    pow(ua.z + grav.z, 2)
                )
                self.egoRollDeg = max(-18.0, min(18.0, motion.userAcceleration.x * 16.0))
                self.onMotionSpike?(self.totalG, CFAbsoluteTimeGetCurrent())
            }
        }

        if CMAltimeter.isRelativeAltitudeAvailable() {
            altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
                guard let self, let data else { return }
                self.relativeAltitudeMeters = data.relativeAltitude.doubleValue
            }
        }
    }

    func stop() {
        locationManager.stopUpdatingLocation()
        locationManager.stopUpdatingHeading()
        motionManager.stopDeviceMotionUpdates()
        altimeter.stopRelativeAltitudeUpdates()
        persist()
    }

    func resetTripA() { tripA = TripRecord(id: "trip_a", label: "行程 A") }
    func resetTripB() { tripB = TripRecord(id: "trip_b", label: "行程 B") }

    func armAccelerationTimer() {
        accelStartTime = nil
        accelState = AccelerationRunState(phase: .armed, targetKmh: 100.0, elapsedSeconds: 0, bestSeconds: accelState.bestSeconds)
    }

    func updateAccelerationTimer(speedKmh: Double, timestamp: TimeInterval) {
        switch accelState.phase {
        case .armed:
            if speedKmh >= 2.0 {
                accelStartTime = timestamp
                accelState.phase = .running
                accelState.elapsedSeconds = 0
                accelState.zeroToSixtyMphSeconds = nil
            }
        case .running:
            guard let start = accelStartTime else { return }
            let elapsed = max(0.0, timestamp - start)
            accelState.elapsedSeconds = elapsed
            if speedKmh >= 96.56 && accelState.zeroToSixtyMphSeconds == nil {
                accelState.zeroToSixtyMphSeconds = elapsed
            }
            if speedKmh >= accelState.targetKmh {
                accelState.phase = .finished
                if let best = accelState.bestSeconds {
                    accelState.bestSeconds = min(best, elapsed)
                } else {
                    accelState.bestSeconds = elapsed
                }
            }
        case .finished:
            if speedKmh < 1.0 {
                armAccelerationTimer()
            }
        }
    }

    func markServiced(itemId: String) {
        if let idx = maintenanceItems.firstIndex(where: { $0.id == itemId }) {
            maintenanceItems[idx].lastServiceOdometerKm = odometerKm
            persist()
        }
    }

    private func persist() {
        UserDefaults.standard.set(odometerKm, forKey: "omnidash_odometer_km")
        if let data = try? JSONEncoder().encode(maintenanceItems) {
            UserDefaults.standard.set(data, forKey: "omnidash_maintenance")
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last, loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 65 else { return }
        let deltaDist = lastLocation.map { loc.distance(from: $0) } ?? 0.0
        let deltaTime = lastLocation.map { max(0.0, loc.timestamp.timeIntervalSince($0.timestamp)) } ?? 0.0
        lastLocation = loc
        currentLocation = loc
        altitudeMeters = loc.altitude

        let kph = loc.speed >= 0 ? loc.speed * 3.6 : 0.0
        speedKmh = kph < 1.2 ? 0.0 : kph
        if loc.course >= 0 {
            courseDeg = loc.course
        }

        if deltaDist > 0.5 && deltaDist < 500.0 {
            let km = deltaDist / 1000.0
            odometerKm += km
            tripA.distanceKm += km
            tripA.durationSeconds += deltaTime
            tripA.maxSpeedKmh = max(tripA.maxSpeedKmh, speedKmh)
            tripB.distanceKm += km
            tripB.durationSeconds += deltaTime
            tripB.maxSpeedKmh = max(tripB.maxSpeedKmh, speedKmh)
        }

        updateAccelerationTimer(speedKmh: speedKmh, timestamp: CFAbsoluteTimeGetCurrent())
        onLocationStep?(loc, deltaDist)
    }
}
