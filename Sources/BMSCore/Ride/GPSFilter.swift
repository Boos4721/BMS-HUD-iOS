import Foundation

/// A conservative, bounded GPS filter that avoids accepting implausible jumps.
public struct GPSFilter: Sendable {
  private var last: TrackPoint?
  private var acceptedSpeed = 0.0

  public init() {}
  public mutating func reset() {
    last = nil
    acceptedSpeed = 0
  }

  public mutating func update(
    _ point: TrackPoint, reportedSpeedMps: Double? = nil,
    speedAccuracyMps: Double? = nil
  ) -> TrackPoint? {
    guard point.validCoordinate, point.timestamp >= 0,
      point.speedKmh.isFinite, point.speedKmh >= 0,
      point.accuracyM.map({ $0.isFinite && $0 >= 0 && $0 <= 80 }) ?? true
    else { return nil }
    let reported = reportedSpeedMps.flatMap { $0.isFinite && (0...70).contains($0) ? $0 : nil }
    let previous = last
    var distanceSpeed: Double?
    if let previous {
      let elapsed = Double(point.timestamp - previous.timestamp) / 1_000
      guard elapsed > 0 else { return nil }
      if elapsed < 0.65 { return nil }
      if elapsed <= 10 {
        let distance = previous.distance(to: point)
        let accuracy = max(previous.accuracyM ?? 0, point.accuracyM ?? 0)
        let maximum = max(
          25,
          min(70, max(18, max(acceptedSpeed, reported ?? 0) + elapsed * 8 + 6)) * elapsed
            + min(18, accuracy * 0.3))
        guard distance <= maximum, (point.accuracyM ?? 0) <= 50 else { return nil }
        distanceSpeed = distance / elapsed
      }
    }
    let reportedUsable = reported.flatMap {
      (speedAccuracyMps ?? 0) <= 8 ? $0 : nil
    }.map { $0 * 3.6 }
    let derived = distanceSpeed.map { $0 * 3.6 }
    var resultSpeed = reportedUsable ?? derived ?? point.speedKmh
    if let old = last, point.timestamp - old.timestamp < 12_000,
      abs(resultSpeed - acceptedSpeed) > 30
    {
      return nil
    }
    if let reportedUsable, let derived, abs(reportedUsable - derived) < max(9, reportedUsable * 0.3)
    {
      resultSpeed = reportedUsable * 0.92 + derived * 0.08
    } else if previous != nil {
      resultSpeed = acceptedSpeed + (resultSpeed - acceptedSpeed) * 0.85
    }
    resultSpeed = min(250, max(0, resultSpeed))
    acceptedSpeed = resultSpeed
    last = point
    return TrackPoint(
      latitude: point.latitude, longitude: point.longitude, timestamp: point.timestamp,
      speedKmh: resultSpeed, accuracyM: point.accuracyM)
  }
}

public enum SpeedMath {
  public static func correct(_ speed: Double, percent: Double) -> Double {
    guard speed.isFinite else { return 0 }
    let correction = percent.isFinite ? min(30, max(-30, percent)) : 0
    return max(0, speed) * (1 + correction / 100)
  }
  public static func correction(instrument: Double, gps: Double) -> Double? {
    guard instrument.isFinite, instrument >= 0, gps.isFinite, gps > 0 else { return nil }
    return min(30, max(-30, ((instrument / gps - 1) * 100 / 0.5).rounded() * 0.5))
  }
}

public enum VehicleSpeed {
  public static func controller(
    directKmh: Double? = nil, rpm: Double? = nil, circumferenceMm: Double,
    reductionRatio: Double = 1, polePairs: Double? = nil
  ) -> Double? {
    guard circumferenceMm.isFinite, (300...4_000).contains(circumferenceMm),
      reductionRatio.isFinite, (0.1...100).contains(reductionRatio)
    else { return nil }
    if let directKmh { return valid(directKmh) }
    guard var rpm, rpm.isFinite else { return nil }
    if let polePairs {
      guard polePairs.isFinite, (1...100).contains(polePairs) else { return nil }
      rpm /= polePairs
    }
    return valid(abs(rpm) / reductionRatio * circumferenceMm * 60 / 1_000_000)
  }

  public static func resolve(
    source: String, gps: Double?, controller: Double?, correctionPercent: Double = 0
  ) -> Double? {
    let gps = gps.flatMap(valid).map { SpeedMath.correct($0, percent: correctionPercent) }
    let controller = controller.flatMap(valid)
    switch source {
    case "controller": return controller
    case "auto": return controller ?? gps
    default: return gps
    }
  }

  private static func valid(_ value: Double) -> Double? {
    value.isFinite ? min(250, abs(value)) : nil
  }
}

public struct SpeedSession: Sendable {
  public private(set) var running = false
  public private(set) var current: SpeedRecord?
  private var lastTick: Int64?
  private var rawSpeed = 0.0
  private var rawMax = 0.0
  private var correctionPercent = 0.0

  public init() {}
  public mutating func start(at timestamp: Int64) {
    guard timestamp >= 0 else { return }
    running = true
    lastTick = timestamp
    rawMax = rawSpeed
    current = SpeedRecord(
      name: "车辆", startTime: timestamp, endTime: timestamp,
      maxSpeedKmh: SpeedMath.correct(rawMax, percent: correctionPercent))
  }

  public mutating func update(
    timestamp: Int64, speedKmh: Double, powerW: Double? = nil,
    accuracyM: Double? = nil, altitudeM: Double? = nil,
    correctionPercent: Double? = nil
  ) {
    if let correctionPercent {
      self.correctionPercent = correctionPercent.isFinite ? correctionPercent : 0
    }
    rawSpeed = speedKmh.isFinite ? max(0, speedKmh) : 0
    guard running, var record = current, timestamp >= (lastTick ?? timestamp),
      timestamp >= record.startTime
    else { return }
    let elapsed = timestamp - (lastTick ?? timestamp)
    let hours = Double(elapsed <= 5_000 ? elapsed : 0) / 3_600_000
    record.distanceKm += rawSpeed * hours
    record.energyWh =
      (record.energyWh ?? 0) + max(0, powerW.flatMap { $0.isFinite ? $0 : nil } ?? 0) * hours
    record.endTime = timestamp
    record.elapsedMs = timestamp - record.startTime
    rawMax = max(rawMax, rawSpeed)
    record.maxSpeedKmh = SpeedMath.correct(rawMax, percent: self.correctionPercent)
    record.averageSpeedKmh =
      record.elapsedMs > 0
      ? SpeedMath.correct(
        record.distanceKm * 3_600_000 / Double(record.elapsedMs), percent: self.correctionPercent)
      : 0
    record.accuracyM = accuracyM.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? record.accuracyM
    record.altitudeM = altitudeM.flatMap { $0.isFinite ? $0 : nil } ?? record.altitudeM
    current = record
    lastTick = timestamp
  }

  @discardableResult public mutating func stop(name: String = "车辆", at timestamp: Int64)
    -> SpeedRecord?
  {
    guard var record = current else {
      running = false
      return nil
    }
    guard timestamp >= record.startTime else { return nil }
    record.endTime = timestamp
    record.elapsedMs = timestamp - record.startTime
    record.averageSpeedKmh =
      record.elapsedMs > 0
      ? SpeedMath.correct(
        record.distanceKm * 3_600_000 / Double(record.elapsedMs), percent: correctionPercent) : 0
    record.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "车辆" : name
    running = false
    current = record
    return record.elapsedMs > 0 ? record : nil
  }

  public mutating func reset() { self = SpeedSession() }
}
