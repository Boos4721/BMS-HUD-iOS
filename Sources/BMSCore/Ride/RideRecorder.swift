import Foundation

/// One tick of the recording clock. Supply only calibrated electrical measurements.
public struct RideInput: Codable, Sendable {
  public let timestamp: Int64
  public let online: Bool
  public let speedKmh: Double
  public let gpsSpeedKmh: Double?
  public let accelerationStdDev: Double?
  public let voltageV: Double?
  public let currentA: Double?
  public let point: TrackPoint?
  public let autoStart: Bool

  public init(
    timestamp: Int64, online: Bool, speedKmh: Double = 0, gpsSpeedKmh: Double? = nil,
    accelerationStdDev: Double? = nil, voltageV: Double? = nil, currentA: Double? = nil,
    point: TrackPoint? = nil, autoStart: Bool = true
  ) {
    self.timestamp = timestamp
    self.online = online
    self.speedKmh = speedKmh.isFinite ? max(0, speedKmh) : 0
    self.gpsSpeedKmh = gpsSpeedKmh.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    self.accelerationStdDev = accelerationStdDev.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    self.voltageV = voltageV.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    self.currentA = currentA.flatMap { $0.isFinite ? $0 : nil }
    self.point = point
    self.autoStart = autoStart
  }

  var power: Double? {
    guard let voltageV, let currentA, (voltageV * currentA).isFinite else { return nil }
    return voltageV * currentA
  }
}

public struct RideRecorder: Sendable {
  public private(set) var current: RideRecord?
  public private(set) var isManual = false
  public var isRiding: Bool { current != nil }

  private var candidates: [RideInput] = []
  private var recentTrack: [TrackPoint] = []
  private var lastActiveRide: RideRecord?
  private var stationarySince: Int64?
  private var lastTick: Int64?
  private var lastInput: RideInput?
  private var measuredMs: Int64 = 0
  private var signedWattMs = 0.0

  public init() {}

  public mutating func start(at timestamp: Int64) {
    guard !isRiding, timestamp >= 0 else { return }
    self = RideRecorder()
    current = RideRecord(startTime: timestamp, endTime: timestamp)
    isManual = true
  }

  /// A manual ride remains active during a Bluetooth outage. Automatic rides
  /// end when both devices go offline, or after three minutes of stillness.
  @discardableResult
  public mutating func update(_ input: RideInput) -> RideRecord? {
    let now = input.timestamp
    guard now >= 0, now >= (current?.startTime ?? 0), now >= (lastTick ?? 0) else { return nil }
    if !input.online && !isManual {
      if let lastActiveRide { current = lastActiveRide }
      let record = finish()
      return record
    }
    if let lastTick, now - lastTick < 1_000 { return nil }
    lastTick = now
    let moved = movedRecently(input)
    if !isRiding {
      detectStart(input, moved: moved)
      return nil
    }
    if !isManual && stationary(input, moved: moved) {
      if stationarySince == nil {
        stationarySince = now
      }
      if let stationarySince, now - stationarySince >= 180_000 {
        current = lastActiveRide ?? current
        return finish()
      }
    } else {
      stationarySince = nil
    }
    accumulate(input)
    return nil
  }

  @discardableResult
  public mutating func stop(at timestamp: Int64) -> RideRecord? {
    guard let end = current?.endTime else { return nil }
    if timestamp > end {
      let previous = lastInput
      let fresh = timestamp - end <= 5_000
      let final = RideInput(
        timestamp: timestamp, online: false,
        speedKmh: fresh ? previous?.speedKmh ?? 0 : 0,
        voltageV: fresh ? previous?.voltageV : nil,
        currentA: fresh ? previous?.currentA : nil)
      accumulate(final)
    }
    return finish()
  }

  private mutating func movedRecently(_ input: RideInput) -> Double {
    recentTrack.removeAll { $0.timestamp < input.timestamp - 30_000 }
    if let point = input.point, point.validCoordinate, point.timestamp <= input.timestamp,
      point.timestamp > (recentTrack.last?.timestamp ?? input.timestamp - 30_001),
      (point.accuracyM ?? 0) <= 35
    {
      recentTrack.append(point)
    }
    guard let start = recentTrack.first, let end = recentTrack.last else { return 0 }
    return start.distance(to: end)
  }

  private mutating func detectStart(_ input: RideInput, moved: Double) {
    guard input.autoStart else {
      candidates.removeAll()
      return
    }
    candidates.removeAll { $0.timestamp < input.timestamp - 8_000 }
    let moving = max(input.gpsSpeedKmh ?? 0, input.speedKmh) > 5
    let motion = (input.accelerationStdDev ?? 0) > 0.025
    let powered = (input.power ?? 0) > 100
    guard
      (moving && (motion || powered)) || (moved > 30 && (moving || motion || powered))
        || (powered && motion)
    else { return }
    candidates.append(input)
    guard candidates.count >= 5, let first = candidates.first,
      input.timestamp - first.timestamp >= 5_000
    else { return }
    current = RideRecord(startTime: first.timestamp, endTime: first.timestamp)
    for tick in candidates { accumulate(tick) }
    candidates.removeAll()
  }

  private func stationary(_ input: RideInput, moved: Double) -> Bool {
    let quiet = (input.accelerationStdDev ?? .infinity) < 0.015
    let lowPower = input.power.map { abs($0) < 50 || abs(input.currentA ?? 0) < 1 } ?? false
    guard let gps = input.gpsSpeedKmh else {
      let hasBms = input.voltageV != nil || input.currentA != nil
      return max(input.gpsSpeedKmh ?? 0, input.speedKmh) < 1.5 && quiet && (lowPower || !hasBms)
    }
    return max(gps, input.speedKmh) < 1.5 && moved < 15
      && (quiet || lowPower || (input.accelerationStdDev == nil && input.power == nil))
  }

  private func movementIsActive(_ input: RideInput) -> Bool {
    let gpsMoving = max(input.gpsSpeedKmh ?? 0, input.speedKmh) >= 1.5
    let power = input.power ?? 0
    let powered = input.power != nil && power >= 50
    let supportedMotion =
      (input.accelerationStdDev ?? 0) > 0.025
      && (max(input.gpsSpeedKmh ?? 0, input.speedKmh) >= 0.5 || (input.power != nil && power >= 20))
    return gpsMoving || powered || supportedMotion
  }

  private mutating func accumulate(_ input: RideInput) {
    guard let start = current?.startTime, let previous = current?.endTime else { return }
    let elapsed = input.timestamp - previous
    // A suspended app has no trustworthy samples between ticks.
    let validMs = elapsed <= 5_000 ? elapsed : 0
    let hours = Double(validMs) / 3_600_000
    current?.endTime = input.timestamp
    current?.ridingDurationMs = input.timestamp - start
    current?.distanceKm += input.speedKmh * hours
    let peak = max(current?.maxSpeedKmh ?? 0, input.speedKmh)
    current?.maxSpeedKmh = peak
    if input.timestamp > start {
      let distance = current?.distanceKm ?? 0
      current?.averageSpeedKmh = distance * 3_600_000 / Double(input.timestamp - start)
    }
    if let power = input.power {
      let peakPower = max(current?.maxPowerW ?? 0, power)
      let consumption = (current?.consumedWh ?? 0) + max(0, power) * hours
      measuredMs += validMs
      signedWattMs += power * Double(validMs)
      current?.maxPowerW = peakPower
      current?.averagePowerW = measuredMs > 0 ? signedWattMs / Double(measuredMs) : power
      current?.consumedWh = consumption
    }
    if let point = input.point, point.timestamp >= start, point.timestamp <= input.timestamp,
      point.validCoordinate, point.speedKmh.isFinite, (0...50).contains(point.accuracyM ?? 0),
      shouldAppend(point)
    {
      current?.track.append(point)
      if let track = current?.track, track.count > 5_000 {
        current?.track = track.sampled(limit: 3_500)
      }
    }
    current?.telemetry.append(
      RideTelemetryPoint(
        timestamp: input.timestamp, speedKmh: input.speedKmh,
        voltageV: input.voltageV, currentA: input.currentA))
    if let data = current?.telemetry, data.count > 24_000 {
      current?.telemetry = data.sampled(limit: 12_000)
    }
    if movementIsActive(input) { lastActiveRide = current }
    lastInput = input
  }

  private func shouldAppend(_ point: TrackPoint) -> Bool {
    guard let last = current?.track.last else { return true }
    let elapsedMs = point.timestamp - last.timestamp
    guard elapsedMs >= 1_200 else { return false }
    let floor = min(12, max(last.accuracyM ?? 0, point.accuracyM ?? 0) * 0.4)
    let distance = point.distance(to: last)
    return distance >= max(4, floor) && distance <= max(30, Double(elapsedMs) * 0.07)
  }

  private mutating func finish() -> RideRecord? {
    defer { self = RideRecorder() }
    guard var record = current, record.ridingDurationMs > 0 else { return nil }
    record.track = record.track.sampled(limit: 360)
    record.telemetry = record.telemetry.sampled(limit: 12_000)
    return record
  }
}
