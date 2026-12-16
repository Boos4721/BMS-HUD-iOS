import Foundation

/// Synthetic samples never enter the live telemetry hub or saved history.
public enum DemoData {
    public static func history(at date: Date = .now) -> HistoryArchive {
        let end = Int64(date.timeIntervalSince1970 * 1_000) - 3_600_000
        let start = end - 300_000
        let points = (0...60).map { index in
            let fraction = Double(index) / 60
            return TrackPoint(latitude: 39.90 + fraction * 0.006, longitude: 116.39 + sin(fraction * .pi) * 0.004,
                              timestamp: start + Int64(index) * 5_000,
                              speedKmh: 24 + 8 * sin(fraction * .pi), accuracyM: 4)
        }
        let telemetry = points.map {
            RideTelemetryPoint(timestamp: $0.timestamp, speedKmh: $0.speedKmh, voltageV: 72.4, currentA: 8.2)
        }
        let ride = RideRecord(startTime: start, endTime: end, distanceKm: 2.4, maxSpeedKmh: 32,
                              averageSpeedKmh: 28.8, maxPowerW: 760, averagePowerW: 594, consumedWh: 49.5,
                              track: points, telemetry: telemetry)
        let speed = SpeedRecord(id: "demo-speed", name: "演示车辆", startTime: start, endTime: end,
                                maxSpeedKmh: 42.8, averageSpeedKmh: 28.8, distanceKm: 2.4, energyWh: 49.5,
                                accuracyM: 4)
        return HistoryArchive(rides: [ride], speeds: [speed])
    }
}
