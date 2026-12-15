import Foundation

final class BaolianBattery: BatteryWire {
    private let commandIDs: [Int]
    init(commandIDs: [Int] = [0x50, 0x1e, 0x1f, 0x20]) { self.commandIDs = commandIDs }
    var requests: [[UInt8]] { commandIDs.map { command in
        BatteryBytes.framedAdditive([0x3a, 0x7e, 1, 1, UInt8(command), 0, 0])
    } }
    private var reportedCells = 0

    func decode(_ frame: BatteryBytes) -> Reading? {
        let payload = frame.slice(6..<(frame.count - 1))
        switch frame[4] {
        case 0x1e: return realtime(payload)
        case 0x1f: return temperatures(payload)
        case 0x20: return cellList(payload)
        case 0x50, 0x09: return aggregate(payload)
        default: return nil
        }
    }

    private func realtime(_ data: BatteryBytes) -> Reading? {
        guard data.count >= 26 else { return nil }
        let voltage = Double(data.le(0)) / 100
        guard (5...300).contains(voltage) else { return nil }
        let high = Double(data.le(8)) / 1000
        let low = Double(data.le(12)) / 1000
        let therm = [18, 22].compactMap { (Double(data.le($0) - 2731) / 10).batteryRange(-80...200) }
        let soc = Double(data.le(4)) / 50
        var result = Reading(values: ["voltageV": voltage, "currentA": Double(data.signedLE(2)) / 100,
            "soc": soc, "soh": Double(data.le(6)).batteryRange(0...100),
            "highCellV": high.batteryRange(0.5...6), "lowCellV": low.batteryRange(0.5...6),
            "deltaV": (Double(data.le(16)) / 1000).batteryRange(0...5)].compactMapValues { $0 }, temperatures: therm)
        result.values["temperatureC"] = therm.first
        return result
    }

    private func temperatures(_ data: BatteryBytes) -> Reading? {
        guard data.count >= 2 else { return nil }
        let n = min(data.le(0), 16)
        let list = (0..<n).compactMap { (Double(data.le(2 + $0 * 2)) / 10 - 273.1).batteryRange(-80...200) }
        return Reading(values: ["temperatureC": list.first ?? 0], temperatures: list)
    }

    private func cellList(_ data: BatteryBytes) -> Reading? {
        guard data.count >= 2 else { return nil }
        reportedCells = min(data.le(0), 64)
        let start = 2 + (reportedCells + 7) / 8
        guard start <= data.count else { return nil }
        return Reading(values: ["seriesCount": Double(reportedCells)], cells: data.cells(start, reportedCells, little: true))
    }

    private func aggregate(_ data: BatteryBytes) -> Reading? {
        guard data.count >= 3 else { return nil }
        var offset = 3
        for _ in 0..<3 {
            guard offset < data.count else { return nil }
            offset += 1 + data[offset]
            guard offset <= data.count else { return nil }
        }
        guard offset + 8 <= data.count else { return nil }
        let cycles = data.le(offset)
        let actual = Double(data.le(offset + 2)) / 100
        let rated = Double(data.le(offset + 4)) / 100
        let capacity = [rated, actual].first { (0.01...5000).contains($0) }
        offset += 19
        var list: [Double] = []
        if offset < data.count {
            let n = min(data[offset], 16)
            offset += 1
            for _ in 0..<n where offset + 2 <= data.count {
                if let value = (Double(data.le(offset)) / 10).batteryRange(-80...200) { list.append(value) }
                offset += 2
            }
        }
        var cells: [Double] = []
        if offset < data.count {
            let n = min(data[offset], 64)
            offset += 1
            for _ in 0..<n where offset + 2 <= data.count {
                if let value = (Double(data.le(offset)) / 1000).batteryRange(0.5...6) { cells.append(value) }
                offset += 2
            }
        }
        var result = Reading(values: ["cycleCount": Double(cycles)], cells: cells, temperatures: list)
        result.values["capacityAh"] = capacity
        guard offset + 8 <= data.count else { return result }
        let voltage = Double(data.le(offset)) / 100
        let soc = Double(data.le(offset + 4)) / 10
        if (5...300).contains(voltage) { result.values["voltageV"] = voltage }
        result.values["currentA"] = Double(data.signedLE(offset + 2)) / 100
        result.values["soc"] = soc.batteryRange(0...100)
        result.batteryCapacity(capacity)
        return result
    }
}
