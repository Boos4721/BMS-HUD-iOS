import CoreLocation
import CoreMotion
import BMSCore

@MainActor @Observable final class LocationService: NSObject, @preconcurrency CLLocationManagerDelegate {
    private(set) var authorization = CLAuthorizationStatus.notDetermined
    private(set) var speedKmh: Double?
    private(set) var accuracyM: Double?
    private(set) var lastPoint: TrackPoint?
    private(set) var points: [TrackPoint] = []
    private(set) var accelerationStdDev: Double?
    var recording = false
    private let location = CLLocationManager()
    private let motion = CMMotionManager()
    private var filter = GPSFilter()
    private var acceleration = [Double]()

    override init() {
        super.init()
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyBest
        location.distanceFilter = kCLDistanceFilterNone
        location.activityType = .automotiveNavigation
        motion.deviceMotionUpdateInterval = 0.2
    }
    func start() {
        authorization = location.authorizationStatus
        if authorization == .notDetermined { location.requestWhenInUseAuthorization() }
        location.startUpdatingLocation()
        if motion.isDeviceMotionAvailable {
            motion.startDeviceMotionUpdates(to: .main) { [weak self] sample, _ in
                guard let sample else { return }
                Task { @MainActor in self?.recordAcceleration(sample.userAcceleration) }
            }
        }
    }
    func startRecording() {
        points.removeAll()
        recording = true
        if location.authorizationStatus == .authorizedWhenInUse { location.requestAlwaysAuthorization() }
        location.allowsBackgroundLocationUpdates = location.authorizationStatus == .authorizedAlways
        location.pausesLocationUpdatesAutomatically = false
        if location.authorizationStatus == .notDetermined { location.requestWhenInUseAuthorization() }
        location.startUpdatingLocation()
    }
    func stopRecording() {
        recording = false
        location.allowsBackgroundLocationUpdates = false
        location.pausesLocationUpdatesAutomatically = true
    }
    func resetTrack() { points.removeAll(); filter.reset(); lastPoint = nil; speedKmh = nil }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        if authorization == .authorizedAlways || authorization == .authorizedWhenInUse { manager.startUpdatingLocation() }
        manager.allowsBackgroundLocationUpdates = recording && authorization == .authorizedAlways
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let fix = locations.last, fix.horizontalAccuracy >= 0,
              Date.now.timeIntervalSince(fix.timestamp) < 15,
              fix.coordinate.latitude.isFinite, fix.coordinate.longitude.isFinite else { return }
        let time = Int64(fix.timestamp.timeIntervalSince1970 * 1000)
        let candidate = TrackPoint(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude,
                                   timestamp: time, accuracyM: fix.horizontalAccuracy)
        guard let accepted = filter.update(candidate, reportedSpeedMps: fix.speed >= 0 ? fix.speed : nil,
                                           speedAccuracyMps: fix.speedAccuracy >= 0 ? fix.speedAccuracy : nil) else { return }
        lastPoint = accepted
        speedKmh = accepted.speedKmh
        accuracyM = accepted.accuracyM
        if recording {
            points.append(accepted)
            if points.count > 12_000 { points.removeFirst(points.count - 12_000) }
        }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code != .locationUnknown { accuracyM = nil }
    }
    private func recordAcceleration(_ sample: CMAcceleration) {
        let magnitude = sqrt(sample.x * sample.x + sample.y * sample.y + sample.z * sample.z)
        guard magnitude.isFinite else { return }
        acceleration.append(magnitude)
        if acceleration.count > 25 { acceleration.removeFirst(acceleration.count - 25) }
        guard acceleration.count > 1 else { return }
        let mean = acceleration.reduce(0, +) / Double(acceleration.count)
        accelerationStdDev = sqrt(acceleration.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(acceleration.count))
    }
}
