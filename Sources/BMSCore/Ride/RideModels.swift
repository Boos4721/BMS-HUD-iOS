import Foundation

/// Coordinates stay in WGS-84 until an Android backup crosses the boundary.
public struct TrackPoint: Codable, Sendable, Equatable, Identifiable {
  public var id: Int64 { timestamp }
  public var latitude: Double
  public var longitude: Double
  public var timestamp: Int64
  public var speedKmh: Double
  public var accuracyM: Double?

  public init(
    latitude: Double, longitude: Double, timestamp: Int64,
    speedKmh: Double = 0, accuracyM: Double? = nil
  ) {
    self.latitude = latitude
    self.longitude = longitude
    self.timestamp = timestamp
    self.speedKmh = speedKmh
    self.accuracyM = accuracyM
  }

  var validCoordinate: Bool {
    (-90...90).contains(latitude) && (-180...180).contains(longitude)
      && (latitude != 0 || longitude != 0)
  }

  func distance(to next: TrackPoint) -> Double {
    let radians = Double.pi / 180
    let dy = (next.latitude - latitude) * radians
    let dx = (next.longitude - longitude) * radians
    let a =
      pow(sin(dy / 2), 2) + cos(latitude * radians) * cos(next.latitude * radians)
      * pow(sin(dx / 2), 2)
    return 12_742_000 * atan2(sqrt(a), sqrt(max(0, 1 - a)))
  }
}

public struct RideTelemetryPoint: Codable, Sendable, Equatable, Identifiable {
  public var id: Int64 { timestamp }
  public var timestamp: Int64
  public var speedKmh: Double
  public var voltageV: Double?
  public var currentA: Double?

  public init(timestamp: Int64, speedKmh: Double, voltageV: Double? = nil, currentA: Double? = nil)
  {
    self.timestamp = timestamp
    self.speedKmh = speedKmh
    self.voltageV = voltageV
    self.currentA = currentA
  }
}

/// All times and durations are milliseconds, as in the Android history format.
public struct RideRecord: Codable, Sendable, Equatable, Identifiable {
  public var id: String { "\(startTime)-\(endTime)" }
  public var startTime: Int64
  public var endTime: Int64
  public var ridingDurationMs: Int64
  public var distanceKm: Double
  public var maxSpeedKmh: Double
  public var averageSpeedKmh: Double
  public var maxPowerW: Double?
  public var averagePowerW: Double?
  public var consumedWh: Double?
  public var track: [TrackPoint]
  public var telemetry: [RideTelemetryPoint]

  public init(
    startTime: Int64, endTime: Int64, ridingDurationMs: Int64? = nil,
    distanceKm: Double = 0, maxSpeedKmh: Double = 0, averageSpeedKmh: Double = 0,
    maxPowerW: Double? = nil, averagePowerW: Double? = nil, consumedWh: Double? = nil,
    track: [TrackPoint] = [], telemetry: [RideTelemetryPoint] = []
  ) {
    self.startTime = startTime
    self.endTime = endTime
    self.ridingDurationMs = ridingDurationMs ?? max(0, endTime - max(startTime, 0))
    self.distanceKm = distanceKm
    self.maxSpeedKmh = maxSpeedKmh
    self.averageSpeedKmh = averageSpeedKmh
    self.maxPowerW = maxPowerW
    self.averagePowerW = averagePowerW
    self.consumedWh = consumedWh
    self.track = track
    self.telemetry = telemetry
  }
}

public struct SpeedRecord: Codable, Sendable, Equatable, Identifiable {
  public var id: String
  public var name: String
  public var startTime: Int64
  public var endTime: Int64
  public var elapsedMs: Int64
  public var maxSpeedKmh: Double
  public var averageSpeedKmh: Double
  public var distanceKm: Double
  public var energyWh: Double?
  public var accuracyM: Double?
  public var altitudeM: Double?

  public init(
    id: String = UUID().uuidString, name: String = "车辆", startTime: Int64, endTime: Int64,
    elapsedMs: Int64? = nil, maxSpeedKmh: Double = 0, averageSpeedKmh: Double = 0,
    distanceKm: Double = 0, energyWh: Double? = nil, accuracyM: Double? = nil,
    altitudeM: Double? = nil
  ) {
    self.id = id
    self.name = name
    self.startTime = startTime
    self.endTime = endTime
    self.elapsedMs = elapsedMs ?? max(0, endTime - max(startTime, 0))
    self.maxSpeedKmh = maxSpeedKmh
    self.averageSpeedKmh = averageSpeedKmh
    self.distanceKm = distanceKm
    self.energyWh = energyWh
    self.accuracyM = accuracyM
    self.altitudeM = altitudeM
  }
}

extension Array {
  /// Keep both endpoints, including the true end of a ride that exceeded the sample budget.
  func sampled(limit: Int) -> Self {
    guard count > limit, limit > 1 else { return self }
    let step = Double(count - 1) / Double(limit - 1)
    return (0..<limit).map { self[Int((Double($0) * step).rounded())] }
  }
}
