import Foundation

/// Android 1.1.x stores tracks in GCJ-02. The iOS app stores WGS-84 internally.
public enum AndroidCoordinate {
  public struct Coordinate: Sendable, Equatable {
    public let latitude: Double
    public let longitude: Double
    public init(latitude: Double, longitude: Double) {
      self.latitude = latitude
      self.longitude = longitude
    }
  }

  public static func toGCJ02(_ coordinate: Coordinate) -> Coordinate {
    guard coordinate.latitude.isFinite, coordinate.longitude.isFinite,
      (72.004...137.8347).contains(coordinate.longitude),
      (0.8293...55.8271).contains(coordinate.latitude)
    else { return coordinate }
    let pi = Double.pi
    let x = coordinate.longitude - 105
    let y = coordinate.latitude - 35
    var lat = -100 + 2 * x + 3 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
    lat +=
      (20 * sin(6 * x * pi) + 20 * sin(2 * x * pi)) * 2 / 3
      + (20 * sin(y * pi) + 40 * sin(y / 3 * pi)) * 2 / 3
    lat += (160 * sin(y / 12 * pi) + 320 * sin(y * pi / 30)) * 2 / 3
    var lng = 300 + x + 2 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
    lng +=
      (20 * sin(6 * x * pi) + 20 * sin(2 * x * pi)) * 2 / 3
      + (20 * sin(x * pi) + 40 * sin(x / 3 * pi)) * 2 / 3
    lng += (150 * sin(x / 12 * pi) + 300 * sin(x / 30 * pi)) * 2 / 3
    let radLat = coordinate.latitude / 180 * pi
    let eccentricity = 0.006693421622965943
    let magic = 1 - eccentricity * pow(sin(radLat), 2)
    let sqrtMagic = sqrt(magic)
    lat = lat * 180 / ((6_378_245 * (1 - eccentricity)) / (magic * sqrtMagic) * pi)
    lng = lng * 180 / (6_378_245 / sqrtMagic * cos(radLat) * pi)
    return Coordinate(latitude: coordinate.latitude + lat, longitude: coordinate.longitude + lng)
  }

  /// Inverse-transform the Android coordinate with converging fixed-point iteration.
  public static func toWGS84(_ coordinate: Coordinate) -> Coordinate {
    guard coordinate.latitude.isFinite, coordinate.longitude.isFinite,
      (72.004...137.8347).contains(coordinate.longitude),
      (0.8293...55.8271).contains(coordinate.latitude)
    else { return coordinate }
    var guess = coordinate
    for _ in 0..<8 {
      let projected = toGCJ02(guess)
      let dLat = projected.latitude - coordinate.latitude
      let dLng = projected.longitude - coordinate.longitude
      guess = Coordinate(latitude: guess.latitude - dLat, longitude: guess.longitude - dLng)
      if abs(dLat) + abs(dLng) < 1e-9 { break }
    }
    return guess
  }
}
