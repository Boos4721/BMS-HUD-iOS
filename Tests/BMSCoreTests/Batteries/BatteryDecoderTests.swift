import Foundation
import Testing
@testable import BMSCore

struct BatteryDecoderTests {
    @Test func allProfilesHaveReadPollingAndNoRegisterWriteCommands() {
        let profiles = Role.battery.profiles.keys.sorted()
        #expect(profiles.count == 12)
        for profile in profiles {
            let decoder = BatteryDecoder(profile: profile, matchCode: "123456", deviceName: profile == "huajiyuan" ? "LJA-1" : "")
            let commands = decoder.initialCommands() + decoder.poll()
            #expect(!commands.isEmpty, "\(profile) should expose its read commands")
            #expect(!commands.contains { $0.count > 1 && $0[1] == 0x06 }, "\(profile) must never write BMS registers")
        }
    }

    @Test func antBackupChannelUsesOnlyNewProtocolAndLanbaoRequiresUserCode() {
        let backup = BatteryDecoder(profile: "ant", channel: "fff3-fff4")
        #expect(backup.poll().count == 1)
        #expect(backup.poll().count == 1)
        let invalid = BatteryDecoder(profile: "lanbao", matchCode: "")
        #expect(invalid.poll().isEmpty)
        #expect(invalid.notice?.contains("匹配码") == true)
        let valid = BatteryDecoder(profile: "lanbao", matchCode: "123456")
        #expect(valid.poll().first?.dropFirst(7).prefix(6).elementsEqual([1, 2, 3, 4, 5, 6]) == true)
    }

    @Test func antLegacyAndQueryFramesRetainCellsCapacityAndSignedCurrent() throws {
        func setBE(_ value: UInt32, at offset: Int, in bytes: inout [UInt8]) {
            bytes[offset] = UInt8(value >> 24); bytes[offset + 1] = UInt8(truncatingIfNeeded: value >> 16)
            bytes[offset + 2] = UInt8(truncatingIfNeeded: value >> 8); bytes[offset + 3] = UInt8(truncatingIfNeeded: value)
        }
        var legacy = [UInt8](repeating: 0, count: 140)
        legacy[0] = 0xaa; legacy[1] = 0x55; legacy[123] = 4
        legacy[4] = 0; legacy[5] = 144
        for cell in 0..<4 { legacy[6 + cell * 2] = 0x0e; legacy[7 + cell * 2] = 0x10 }
        legacy[72] = 0xff; legacy[73] = 0xce; legacy[74] = 60
        legacy[95] = 0; legacy[96] = 31
        setBE(1234, at: 87, in: &legacy); legacy[91] = 0x01; legacy[92] = 0x18
        setBE(100_000_000, at: 75, in: &legacy); setBE(80_000_000, at: 79, in: &legacy)
        let sum = legacy[4..<138].reduce(0) { $0 + Int($1) }
        legacy[138] = UInt8(truncatingIfNeeded: sum >> 8); legacy[139] = UInt8(truncatingIfNeeded: sum)
        let ant = BatteryDecoder(profile: "ant")
        let oldReading = try #require(ant.ingest(legacy).first)
        #expect(oldReading.values["voltageV"] == 14.4 && oldReading.values["currentA"] == -5)
        #expect(oldReading.values["capacityAh"] == 100 && oldReading.values["remainingAh"] == 80)
        #expect(oldReading.cells.count == 4 && oldReading.values["temperatureC"] == 31)
        #expect(ant.poll().count == 1)

        var query = [UInt8](repeating: 0, count: 100)
        query[0] = 0x7e; query[1] = 0xa1; query[2] = 0x11; query[5] = 90
        query[8] = 0; query[9] = 4
        for cell in 0..<4 { query[34 + cell * 2] = 0x10; query[35 + cell * 2] = 0x0e }
        query[46] = 0xa0; query[47] = 0x05 // 14.4 V
        query[48] = 100; query[49] = 0 // 10 A at the standard 0.1 scale
        query[50] = 85; query[52] = 95
        query[58] = 0x00; query[59] = 0xe1; query[60] = 0xf5; query[61] = 0x05 // 100 Ah
        query[62] = 0x80; query[63] = 0x1d; query[64] = 0x2c; query[65] = 0x04 // 70 Ah
        query[70] = 144
        query[96] = 0; query[97] = 0; query[98] = 0xaa; query[99] = 0x55
        let crc = BatteryBytes.crc(query[1..<96])
        query[96] = UInt8(truncatingIfNeeded: crc); query[97] = UInt8(crc >> 8)
        let fresh = try #require(ant.ingest(query).first)
        #expect(fresh.values["voltageV"] == 14.4 && fresh.values["soc"] == 85)
        #expect(fresh.values["currentA"] == 10 && fresh.cells.count == 4)
        #expect(fresh.values["capacityAh"] == 100 && fresh.values["remainingAh"] == 70)
        #expect(fresh.values["soh"] == 95)
        var corrupt = query; corrupt[35] ^= 1
        #expect(ant.ingest(corrupt).isEmpty)
    }

    @Test func unknownProfilesFailClearlyWithoutSendingBytes() {
        let decoder = BatteryDecoder(profile: "made-up")
        #expect(decoder.notice?.contains("不支持") == true)
        #expect(decoder.poll().isEmpty)
        #expect(decoder.ingest([0xdd, 0x03]).isEmpty)
    }

    @Test func dalyA5FrameIsReassembledAndDecodesSignedCurrent() {
        var frame: [UInt8] = [0xa5, 0x80, 0x90, 8, 0x02, 0x08, 0, 0, 0x75, 0x3a, 0x03, 0x34, 0]
        frame[12] = frame.dropLast().reduce(0, &+)
        let decoder = BatteryDecoder(profile: "daly")
        #expect(decoder.ingest(Array(frame.prefix(5))).isEmpty)
        let result = decoder.ingest(Array(frame.dropFirst(5))).first
        #expect(result?.values["voltageV"] == 52)
        #expect(result?.values["currentA"] == 1)
        #expect(result?.values["soc"] == 82)
        #expect(decoder.ingest(frame).count == 1)
    }

    @Test func dalyD2FrameAndResetKeepNegotiatedTransportIndependent() throws {
        var frame = [UInt8](repeating: 0, count: 129)
        frame[0] = 0xd2; frame[1] = 3; frame[2] = 124
        frame[83] = 2; frame[84] = 8 // 52 V
        frame[85] = 0x75; frame[86] = 0x3a // +1 A after offset
        frame[87] = 3; frame[88] = 0x20 // 80% SOC
        for cell in 0..<4 { frame[3 + cell * 2] = 0x0c; frame[4 + cell * 2] = 0xe4 }
        frame[99] = 0x02; frame[100] = 0xee
        frame[101] = 0; frame[102] = 4
        frame[103] = 0; frame[104] = 1
        frame[109] = 1; frame[111] = 1
        let crc = BatteryBytes.crc(frame.dropLast(2))
        frame[127] = UInt8(crc >> 8); frame[128] = UInt8(truncatingIfNeeded: crc)
        let decoder = BatteryDecoder(profile: "daly")
        #expect(decoder.ingest(Array(frame.prefix(40))).isEmpty)
        let reading = try #require(decoder.ingest(Array(frame.dropFirst(40))).first)
        #expect(reading.values["voltageV"] == 52 && reading.values["soc"] == 80)
        #expect(reading.cells.count == 4 && reading.values["remainingAh"] == 75)
        #expect(reading.values["chargeMosState"] == 1 && reading.values["dischargeMosState"] == 1)
        decoder.reset()
        let resetCommands = (0..<9).compactMap { _ in decoder.poll().first }
        #expect(resetCommands.count == 9)
        #expect(Set(resetCommands.map(String.init(describing:))).count == 9)
        var corrupt = frame; corrupt[87] ^= 1
        #expect(decoder.ingest(corrupt).isEmpty)
    }

    @Test func jbdPacketIsReassembledAndApplicationCurrentSignIsNormalized() {
        var data = [UInt8](repeating: 0, count: 23)
        data[0] = 0x14; data[1] = 0x50 // 52 V
        data[2] = 0x03; data[3] = 0xe8 // raw +1000 means charging
        data[19] = 80
        data[22] = 0
        var frame: [UInt8] = [0xdd, 3, 0, 23] + data + [0, 0, 0x77]
        let checksum = (-frame[2..<(frame.count - 3)].reduce(0) { $0 + Int($1) }) & 0xffff
        frame[frame.count - 3] = UInt8(checksum >> 8)
        frame[frame.count - 2] = UInt8(truncatingIfNeeded: checksum)
        let decoder = BatteryDecoder(profile: "jbd")
        #expect(decoder.ingest(Array(frame.prefix(9))).isEmpty)
        let result = decoder.ingest(Array(frame.dropFirst(9))).first
        #expect(result?.values["voltageV"] == 52)
        #expect(result?.values["currentA"] == -10)
        #expect(result?.values["powerW"] == -520)
        var corrupt = frame
        corrupt[27] ^= 1
        #expect(decoder.ingest(corrupt).isEmpty)
    }

    @Test func jkFrameUsesDecodedCellVoltagesAndNormalizesDischarge() {
        var frame = [UInt8](repeating: 0, count: 300)
        frame.replaceSubrange(0..<5, with: [0x55, 0xaa, 0xeb, 0x90, 0x02])
        for index in 0..<4 { frame[6 + index * 2] = 0xe4; frame[7 + index * 2] = 0x0c }
        frame[150] = 0x90; frame[151] = 0x33 // 13.2 V
        frame[158] = 0x18; frame[159] = 0xfc; frame[160] = 0xff; frame[161] = 0xff // -1 A raw
        frame[173] = 80
        let result = BatteryDecoder(profile: "jk").ingest(frame).first
        #expect(result?.cells.count == 4)
        #expect(result?.values["voltageV"] == 13.2)
        #expect(result?.values["currentA"] == 1)
        #expect(result?.values["powerW"] == 13)
    }

    @Test func baolianReadCommandAndTelemetryChecksumAreValidated() {
        let decoder = BatteryDecoder(profile: "baolian")
        #expect(decoder.poll().first == [0x3a, 0x7e, 1, 1, 0x50, 0, 0x0a])
        var payload = [UInt8](repeating: 0, count: 26)
        payload[0] = 0x50; payload[1] = 0x14 // 52 V, little endian
        payload[2] = 0x64
        payload[3] = 0 // 1 A
        payload[4] = 0x00; payload[5] = 0x10 // 32% SOC
        var frame: [UInt8] = [0x3b, 0x7e, 1, 1, 0x1e, UInt8(payload.count)] + payload + [0]
        frame[frame.count - 1] = frame.dropLast().reduce(0, &+)
        let result = decoder.ingest(frame).first
        #expect(result?.values["voltageV"] == 52)
        #expect(result?.values["currentA"] == 1)
        var bad = frame
        bad[10] ^= 1
        #expect(decoder.ingest(bad).isEmpty)
    }

    @Test func huajiyuanLJBParsesRealtimeAndRetainsVariantAcrossReset() {
        let decoder = BatteryDecoder(profile: "huajiyuan", deviceName: "LJB-1")
        #expect(decoder.poll().count == 1)
        var data = [UInt8](repeating: 0, count: 32)
        data[0] = 20
        data[2] = 0x14; data[3] = 0x50
        data[10] = 0; data[11] = 0x64
        data[12] = 0x13; data[13] = 0x88
        data[14] = 0x27; data[15] = 0x10
        data[24] = 12
        data[30] = 100
        var frame: [UInt8] = [0x7b, 1, UInt8(data.count)] + data + [0x7d]
        let result = decoder.ingest(frame).first
        #expect(result?.values["voltageV"] == 52)
        #expect(result?.values["currentA"] == 1)
        #expect(result?.values["capacityAh"] == 100)
        #expect(result?.values["powerW"] == 52)
        decoder.reset()
        #expect(decoder.poll().count == 1)
        frame[frame.count - 1] = 0
        #expect(decoder.ingest(frame).isEmpty)
    }

    @Test func mtXnyD1MessageIsSplitAtEndMarkerAndMapsSignMagnitudeVoltage() {
        func tlv(_ tag: UInt16, _ bytes: [UInt8]) -> [UInt8] {
            [UInt8(tag >> 8), UInt8(tag), UInt8(bytes.count)] + bytes
        }
        let message: [UInt8] = [0xd1] + tlv(3, [0x14, 0x50]) + tlv(0x12, [80]) + [0x5b, 0x45, 0x4e, 0x44, 0x5d]
        let decoder = BatteryDecoder(profile: "mtxny")
        #expect(decoder.ingest(Array(message.prefix(5))).isEmpty)
        let result = decoder.ingest(Array(message.dropFirst(5))).first
        #expect(result?.values["voltageV"] == 52)
        #expect(result?.values["soc"] == 80)
    }

    @Test func yybmsDiscoversAddressAndParsesBothWireVariants() {
        let addressDecoder = BatteryDecoder(profile: "yybms")
        let found = addressDecoder.ingest(modbus([7, 3, 2, 0, 7])).first
        #expect(found == nil)
        #expect(addressDecoder.poll().first?[0] == 7)

        let a = BatteryDecoder(profile: "yybms")
        _ = a.ingest(modbus([1, 3, 8, 1, 2, 3, 4, 0, 0, 0, 0]))
        var aData = [UInt8](repeating: 0, count: 94)
        aData[12] = 4; aData[13] = 2
        aData[22] = 0xcb; aData[23] = 0x20 // Word swapped 52 V
        aData[26] = 0; aData[27] = 100
        aData[38] = 0; aData[39] = 200
        aData[40] = 3; aData[41] = 0xe8
        aData[42] = 3; aData[43] = 0xe8
        for i in 0..<4 { aData[44 + i * 2] = 0x0c; aData[45 + i * 2] = 0xe4 }
        let aReading = a.ingest(modbus([1, 3, 94] + aData)).first
        #expect(aReading?.values["voltageV"] == 52)
        #expect(aReading?.values["currentA"] == 1)
        #expect(aReading?.values["soc"] == 80)
        #expect(aReading?.cells.count == 4)

        let b = BatteryDecoder(profile: "yybms")
        _ = b.ingest(modbus([1, 3, 8, 0x53, 0x42, 0x44, 0x4d, 0, 0, 0, 0]))
        var b1 = [UInt8](repeating: 0, count: 158)
        b1[148] = 4
        b1[150] = 0xd0; b1[151] = 0x7f // 32720 mV, ignored below by range check
        b1[150] = 0x20; b1[151] = 0xcb // 52000 mV
        b1[154] = 100
        #expect(b.ingest(modbus([1, 3, 158] + b1)).first?.values["voltageV"] == 52)

        var b2 = [UInt8](repeating: 0, count: 160)
        b2[0] = 0x9c; b2[1] = 0xff // -100 W
        for i in 0..<4 { b2[2 + i * 2] = 0xe4; b2[3 + i * 2] = 0x0c }
        b2[76] = 0xe8; b2[77] = 3
        b2[78] = 0x84; b2[79] = 3
        b2[80] = 80
        let bReading = b.ingest(modbus([1, 3, 160] + b2)).first
        #expect(bReading?.values["soc"] == 80)
        #expect(bReading?.values["capacityAh"] == 100)
        #expect(bReading?.values["currentA"] == nil)
        #expect(bReading?.values["powerW"] == -100)
        #expect(bReading?.cells.count == 4)
    }

    @Test func fengruiAndLuxingMeasurementFramesDecodeWithChecksum() {
        let fengrui = BatteryDecoder(profile: "fengrui")
        var regs = [UInt8](repeating: 0, count: 74)
        func setBE(_ value: UInt16, at index: Int, in bytes: inout [UInt8]) {
            bytes[index] = UInt8(value >> 8); bytes[index + 1] = UInt8(truncatingIfNeeded: value)
        }
        setBE(80, at: 0, in: &regs)
        setBE(5200, at: 2, in: &regs)
        setBE(2500, at: 4, in: &regs)
        setBE(20, at: 6, in: &regs)
        setBE(10000, at: 8, in: &regs)
        setBE(1000, at: 18, in: &regs)
        let fReading = fengrui.ingest(modbus([0x55, 3, 74] + regs, lowCRCFirst: true)).first
        #expect(fReading?.values["voltageV"] == 52)
        #expect(fReading?.values["soc"] == 80)
        #expect(fReading?.values["capacityAh"] == 100)
        #expect(fReading?.values["currentA"] == 10)

        let luxing = BatteryDecoder(profile: "luxing")
        var snapshot = [UInt8](repeating: 0, count: 108)
        snapshot[0] = 4
        snapshot[18] = 60
        snapshot[22] = 0x20; snapshot[23] = 0xcb // 52,000 little endian
        snapshot[26] = 0xe8; snapshot[27] = 3 // 10 A
        for i in 0..<4 { snapshot[30 + i * 2] = 0xe4; snapshot[31 + i * 2] = 0x0c }
        snapshot[102] = 0xe8; snapshot[103] = 3
        snapshot[106] = 80
        let lReading = luxing.ingest(modbus([1, 3, 108] + snapshot)).first
        #expect(lReading?.values["voltageV"] == 52)
        #expect(lReading?.values["currentA"] == 10)
        #expect(lReading?.values["soc"] == 80)
        #expect(lReading?.cells.count == 4)
    }

    @Test func tiannengAddressAndRealtimeReadingsAreDecoded() {
        let decoder = BatteryDecoder(profile: "tianneng")
        var data = [UInt8](repeating: 0, count: 96)
        data[2] = 0; data[3] = 100 // discharge current 1 A
        data[4] = 80
        data[14] = 0x14; data[15] = 0x50 // 52 V
        data[16] = 0; data[17] = 4
        for i in 0..<4 { data[20 + i * 2] = 0x0c; data[21 + i * 2] = 0xe4 }
        let response = tianneng(register: 0x0095, count: 0x0030, data: data)
        let result = decoder.ingest(Array(response.prefix(23))).first
        #expect(result == nil)
        let reading = decoder.ingest(Array(response.dropFirst(23))).first
        #expect(reading?.values["voltageV"] == 52)
        #expect(reading?.values["currentA"] == 1)
        #expect(reading?.cells.count == 4)
        #expect(decoder.poll().first?[2] == 0x00)
        #expect(decoder.poll().first?[3] == 0x39)
    }

    @Test func huajiyuanLJAAndGattSelectedLK8625VariantsAreSupported() {
        let lja = BatteryDecoder(profile: "huajiyuan", deviceName: "LJA-1")
        #expect(lja.initialCommands() == [Array(repeating: 0xff, count: 17)])
        var payload = [UInt8](repeating: 0, count: 50)
        payload[0] = 0; payload[1] = 20
        payload[6] = 0x14; payload[7] = 0x50
        payload[8] = 0; payload[9] = 100
        payload[22] = 0; payload[23] = 80
        payload[24] = 0; payload[25] = 95
        payload[38] = 0x0c; payload[39] = 0xe4
        payload[40] = 0x0c; payload[41] = 0xe4
        payload[42] = 0x0c; payload[43] = 0xe4
        payload[44] = 0x0c; payload[45] = 0xe4
        var frame = [UInt8(0x7d), 0, 55, 0, 3, 50] + payload + [0, 0, 0x0d]
        let crc = BatteryBytes.crc(frame[3..<(frame.count - 3)])
        frame[frame.count - 3] = UInt8(truncatingIfNeeded: crc)
        frame[frame.count - 2] = UInt8(crc >> 8)
        let result = lja.ingest(frame).first
        #expect(result?.values["voltageV"] == 52)
        #expect(result?.values["currentA"] == 1)
        #expect(result?.cells.isEmpty == true)

        var cellPayload = [UInt8](repeating: 0, count: 64)
        for i in 0..<4 { cellPayload[i * 2] = 0x0c; cellPayload[i * 2 + 1] = 0xe4 }
        var cellFrame = [UInt8(0x7d), 0, 69, 0, 3, 64] + cellPayload + [0, 0, 0x0d]
        let cellCRC = BatteryBytes.crc(cellFrame[3..<(cellFrame.count - 3)])
        cellFrame[cellFrame.count - 3] = UInt8(truncatingIfNeeded: cellCRC)
        cellFrame[cellFrame.count - 2] = UInt8(cellCRC >> 8)
        #expect(lja.ingest(cellFrame).first?.cells.count == 4)

        let lk = BatteryDecoder(profile: "huajiyuan")
        lk.configureGatt(service: "00010203-0405-0607-0809-0a0b0c0dffe0", notify: [], write: "")
        let lkCommand = lk.poll()
        #expect(lkCommand.count == 1)
        #expect(lkCommand.first?[4] == 0x1e)
    }

    private func modbus(_ bytes: [UInt8], lowCRCFirst: Bool = true) -> [UInt8] {
        let crc = BatteryBytes.crc(bytes)
        let low = UInt8(truncatingIfNeeded: crc), high = UInt8(crc >> 8)
        return bytes + (lowCRCFirst ? [low, high] : [high, low])
    }

    private func tianneng(register: UInt16, count: UInt16, data: [UInt8]) -> [UInt8] {
        let bytes: [UInt8] = [1, 3, UInt8(register >> 8), UInt8(register), UInt8(count >> 8), UInt8(count),
                              0, 0, 0, 0, UInt8(data.count)] + data
        let crc = BatteryBytes.crc(bytes)
        return bytes + [UInt8(truncatingIfNeeded: crc), UInt8(crc >> 8)]
    }
}
