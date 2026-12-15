import Foundation
import Testing
@testable import BMSCore

struct MotorDecoderTests {
    func hex(_ data: String) -> [UInt8] {
        data.split(separator: " ").map { UInt8($0, radix: 16)! }
    }
    func split(_ decoder: MotorDecoder, _ bytes: [UInt8]) throws -> Reading {
        let results = bytes.flatMap { decoder.ingest([$0]) }
        #expect(results.count == 1)
        return try #require(results.first)
    }
    private func putLE(_ value: Int, at offset: Int, in bytes: inout [UInt8]) {
        let raw = UInt32(truncatingIfNeeded: value)
        for index in 0..<4 { bytes[offset + index] = UInt8((raw >> (index * 8)) & 0xff) }
    }
    private func putWordLE(_ value: Int, at offset: Int, in bytes: inout [UInt8]) {
        let raw = UInt16(truncatingIfNeeded: value)
        bytes[offset] = UInt8(raw & 0xff)
        bytes[offset + 1] = UInt8(raw >> 8)
    }
    private func putWordBE(_ value: Int, at offset: Int, in bytes: inout [UInt8]) {
        let raw = UInt16(truncatingIfNeeded: value)
        bytes[offset] = UInt8(raw >> 8)
        bytes[offset + 1] = UInt8(raw & 0xff)
    }
    private func yanxinFrame(_ payload: [UInt8]) -> [UInt8] {
        var frame = [0xaa, UInt8(payload.count + 4), 0, 0x31] + payload
        let crc = MotorFrame.crc(frame.dropFirst())
        frame += [UInt8(crc & 0xff), UInt8(crc >> 8)]
        return frame
    }
    private func outerFramePayload(_ frame: [UInt8]) -> [UInt8] { Array(frame.dropFirst(4).dropLast(2)) }
    private func ausiFrames(_ payload: [UInt8]) -> [[UInt8]] {
        payload.chunked(into: 18).enumerated().map { index, part in
            var frame = [0xaa, UInt8(part.count + 4), UInt8(index), UInt8((index + 1) * 18 < payload.count ? 0x33 : 0x31)] + part
            let crc = MotorFrame.crc(frame.dropFirst())
            frame += [UInt8(crc & 0xff), UInt8(crc >> 8)]
            return frame
        }
    }
    private func ausiPayload(currentIsValid: Bool) -> [UInt8] {
        var payload = [UInt8](repeating: 0, count: 44)
        payload[1] = 1
        putWordLE(14_900, at: 10, in: &payload)
        putWordLE(19_000, at: 12, in: &payload)
        putWordLE(31_000, at: 14, in: &payload)
        putWordLE(31_000, at: 16, in: &payload)
        putWordLE(720, at: 8, in: &payload)
        putLE(6, at: 24, in: &payload)
        putLE(currentIsValid ? 1 << 22 : 0, at: 28, in: &payload)
        return payload
    }
    private func aptResponse(dataLength: Int, historicalFault: Int?, checksumSeed: [UInt8]) -> [UInt8] {
        var frame = [0xa8, 2, 1, 0x24, 1, UInt8(dataLength)] + [UInt8](repeating: 0, count: dataLength)
        if let historicalFault {
            frame[33] = UInt8(historicalFault & 0xff)
            frame[34] = UInt8((historicalFault >> 8) & 0xff)
        }
        let targetSum = checksumSeed.dropFirst().dropLast(2).reduce(0, +)
        let currentSum = frame.dropFirst().reduce(0, +)
        frame[6] = UInt8(targetSum - currentSum)
        frame += checksumSeed.suffix(2)
        return frame
    }
    private func yuanquLegacyFrame(voltage: Int, current: Int) -> [UInt8] {
        var frame = [0xaa, 0x01] + [UInt8](repeating: 0, count: 12)
        putWordBE(voltage, at: 2, in: &frame)
        putWordBE(current, at: 4, in: &frame)
        let checksum = frame.prefix(14).reduce(0) { ($0 + Int($1)) & 0xffff }
        frame += [UInt8(checksum >> 8), UInt8(checksum & 0xff)]
        return frame
    }
    private func yuanquModernFrame(voltage: Int, current: Int) -> [UInt8] {
        var frame = [0xaa, 0x81] + [UInt8](repeating: 0, count: 12)
        putWordLE(voltage, at: 2, in: &frame)
        putWordLE(current, at: 6, in: &frame)
        let crc = MotorFrame.crc(frame, seed: 0x7f3c)
        frame += [UInt8(crc & 0xff), UInt8(crc >> 8)]
        return frame
    }
    private func geruiteRealtimeFrame() -> [UInt8] {
        var frame = [UInt8](repeating: 0, count: 25)
        frame[0] = 0xec; frame[1] = 0x9f; frame[2] = 0x10; frame[3] = 75
        putWordBE(7_245, at: 4, in: &frame)
        putWordBE(-123, at: 6, in: &frame)
        putWordBE(3_000, at: 8, in: &frame)
        putWordBE(1_200, at: 10, in: &frame)
        frame[12] = 2; frame[13] = 0x09; frame[14] = 3; frame[15] = 80; frame[16] = 45; frame[17] = 7
        return frame
    }

    @Test func everyCatalogControllerProfileIsRoutedAndCanPoll() {
        let profiles = [
            "jiazhou", "apt", "ausi", "yuanqu", "dunen", "zhike", "lingbo", "lande",
            "lanshi", "datai", "yanxin", "suniu", "xiaohao", "metis", "geruite", "jinghui"
        ]
        #expect(Set(profiles) == Set(Role.motor.profiles.keys))

        for profile in profiles {
            let password = ["yanxin": "1234", "xiaohao": "123456", "geruite": "123456"][profile] ?? ""
            let decoder = MotorDecoder(profile: profile, password: password)
            #expect(profile == "jiazhou" ? decoder.notice?.contains("甲胄") == true : decoder.notice == nil, "\(profile) should be recognized")
            #expect(decoder.pollInterval > 0, "\(profile) should have a positive polling interval")
            #expect(!decoder.initialCommands().isEmpty || !decoder.poll().isEmpty, "\(profile) should expose startup or polling commands")
        }
    }

    @Test func jiazhouProfileUsesItsNegotiatedReadOnlyDecoder() throws {
        let decoder = MotorDecoder(profile: "JIAZHOU")
        let probe: [UInt8] = [96, 162, 0, 5, 146, 162, 68, 83, 12]
        let setup: [UInt8] = [96, 160, 0, 1, 0, 96, 163, 0, 1, 0]
        let reply: [UInt8] = [96, 164, 0, 13, 152, 72, 0xd0, 0xab, 0xcd, 3, 232, 45, 0xcc, 245, 37, 0, 2]

        #expect(decoder.notice == "正在寻找甲胄节点")
        #expect(decoder.pollInterval == 0.5)
        #expect(decoder.initialCommands().isEmpty)
        #expect(decoder.poll() == [[96, 162, 0, 2, 1, 244]])
        #expect(decoder.ingest(probe).isEmpty)
        #expect(decoder.poll() == [[96, 160, 0, 2, 0, 12]])
        _ = decoder.ingest(setup)
        #expect(decoder.poll().first?.count == 36)
        let reading = try #require(decoder.ingest(reply).first)
        #expect(reading.values["busCurrentA"] == -85)
        #expect(reading.values["motorRpm"] == 1000)
        #expect(reading.uncalibrated)
        decoder.reset()
        #expect(decoder.poll() == [[96, 162, 0, 2, 1, 244]])
    }

    @Test func unknownControllerProfilesDoNotSendCommands() {
        let decoder = MotorDecoder(profile: "unknown")
        #expect(decoder.notice?.contains("未选择") == true)
        #expect(decoder.initialCommands().isEmpty)
        #expect(decoder.poll().isEmpty)
        #expect(decoder.ingest([0xaa, 0x55]).isEmpty)
    }

    @Test func registerDevicesResynchronizeAndPreserveCurrentSign() throws {
        let decoder = MotorDecoder(profile: "jinghui")
        #expect(decoder.poll() == [hex("04 03 A1 00 00 07 27 A1")])
        let body = hex("04 03 0E 80 1F FB 2E 02 D3 FF 85 01 C8 00 41 00 48")
        let valid = MotorFrame.modbus(body)
        let results = decoder.ingest([0xff, 4, 3, 0xff] + body + [0, 0] + valid + valid)
        #expect(results.count == 2)
        let r = try #require(results.first)
        #expect(r.values["busVoltageV"] == 72.3)
        #expect(r.values["busCurrentA"] == -12.3)
        #expect(r.values["motorRpm"] == -1234)
        #expect(r.text["runtimeStateText"] == "堵转")
        #expect(r.text["faultText"]?.contains("霍尔故障") == true)
        let dunen = MotorDecoder(profile: "dunen")
        var bytes = [UInt8](repeating: 0, count: 59)
        bytes[0...2] = [1, 3, 56]
        bytes[5...6] = [0xff, 0x38]
        bytes[11...14] = [0, 4, 0, 72]
        bytes[41...42] = [0xff, 0xf6]
        bytes[56] = 12
        let sample = try split(dunen, MotorFrame.modbus(bytes))
        #expect(sample.values["powerW"] == -720)
        #expect(sample.text["gearText"] == "R 档")
        #expect(sample.text["faultText"] == "电机过温")
    }

    @Test func landeAndDataiReadOnlyMonitors() throws {
        let lande = MotorDecoder(profile: "lande")
        #expect(lande.poll() == [hex("C9 14 02 53 48 4F 57 00 00 00 00 00 AA 00 00 00 00 00 00 00 00 00 76 0D")])
        var frame = hex("C0 14 0D 59 42 02 D0 FF 88 00 00 00 00 08 04 B0 5A 64 00 00 12 03")
        frame += [frame.reduce(0, ^), 13]
        let data = try split(lande, frame)
        #expect(data.values["busCurrentA"] == -12 && data.values["motorRpm"] == 1200)
        #expect(data.text["directionText"] == "倒车")
        #expect(data.text["faultText"] == "欠压")
        let datai = MotorDecoder(profile: "datai")
        var body = [UInt8](repeating: 0, count: 34)
        body[0...11] = [1, 5, 2, 0, 0, 28, 36, 0, 208, 2, 156, 255]
        body[26] = 4
        body[30] = 99
        let row = try split(datai, MotorFrame.addingSum(body))
        #expect(row.values["controllerSpeedKmh"] == 36 && row.values["powerW"] == -720)
        #expect(row.text["runtimeStateText"] == "制动")
        _ = datai.ingest(MotorFrame.addingSum([1, 5, 3, 0, 0, 4, 0, 1, 0, 0x45]))
        #expect(datai.notice != nil && datai.poll().isEmpty)
        datai.reset()
        #expect(datai.poll() == [[5, 1, 1, 0, 0, 0, 7]])
    }

    @Test func aptHistoricalFaultUsesOnlyDeclaredPayloadBytes() throws {
        let decoder = MotorDecoder(profile: "apt")
        var checksumSeed = [UInt8]()
        for _ in 0..<11 { checksumSeed = try #require(decoder.poll().first) }
        #expect(checksumSeed[3] == 0x24 && checksumSeed[4] == 1)

        let short = try split(decoder, aptResponse(dataLength: 28, historicalFault: nil, checksumSeed: checksumSeed))
        #expect(short.text["rawFaultCode"] == "")
        let complete = try split(decoder, aptResponse(dataLength: 29, historicalFault: 1, checksumSeed: checksumSeed))
        #expect(complete.text["rawFaultCode"] == "历史 0x0001")
    }

    @Test func ausiHeartbeatAndCurrentValidityMatchControllerFlags() throws {
        let decoder = MotorDecoder(profile: "ausi")
        #expect(!decoder.initialCommands().isEmpty)
        let firstHeartbeat = try #require(decoder.poll().first)
        let secondHeartbeat = try #require(decoder.poll().first)
        #expect(outerFramePayload(firstHeartbeat) == [1, 1, 0, 0, 0, 0, 0, 0])
        #expect(outerFramePayload(secondHeartbeat) == [1, 1, 1, 0, 0, 0, 0, 0])

        let validDecoder = MotorDecoder(profile: "ausi")
        let valid = try split(validDecoder, ausiFrames(ausiPayload(currentIsValid: true)).flatMap { $0 })
        #expect(valid.values["busVoltageV"] == 72)
        #expect(valid.values["busCurrentA"] == -10)
        #expect(valid.values["currentDataValid"] == 1)
        #expect(valid.values["phaseCurrentSingleA"] == 100)
        #expect(valid.values["motorRpm"] == 1000)
        #expect(valid.text["directionText"] == "倒车")

        let invalidDecoder = MotorDecoder(profile: "ausi")
        let invalid = try split(invalidDecoder, ausiFrames(ausiPayload(currentIsValid: false)).flatMap { $0 })
        #expect(invalid.values["busCurrentA"] == nil)
        #expect(invalid.values["currentDataValid"] == 0)
        #expect(invalid.values["decodedBusCurrentA"] == -10)
        #expect(invalid.values["phaseCurrentSingleA"] == nil)
    }

    @Test func yuanquLegacyAndModernCurrentScalesStaySigned() throws {
        let legacy = MotorDecoder(profile: "yuanqu")
        #expect(legacy.initialCommands() == [hex("AA 46 A0 A0 06 88 A0 D7")])
        #expect(legacy.poll() == [hex("AA 17 E8 F1 13 51 FE 01")])
        let oldReading = try split(legacy, yuanquLegacyFrame(voltage: 723, current: -49))
        #expect(oldReading.values["busVoltageV"] == 72.3)
        #expect(oldReading.values["busCurrentA"] == -12.25)
        #expect(legacy.poll() == [hex("AA 13 EC 07 5F 5F 6E 91")])

        let modern = MotorDecoder(profile: "yuanqu")
        let newReading = try split(modern, yuanquModernFrame(voltage: 723, current: -49))
        #expect(newReading.values["busVoltageV"] == 72.3)
        #expect(newReading.values["busCurrentA"] == -12.25)
        #expect(modern.poll().isEmpty)
    }

    @Test func yanxinCyclesHandshakeVariantsWithoutRequiringPassword() throws {
        let decoder = MotorDecoder(profile: "yanxin", password: "A\nB😀")
        let attempts = [(0, 0x1f), (0, 0x0f), (1, 0x1f), (1, 0x0f), (2, 0x1f), (2, 0x0f), (3, 0x1f), (3, 0x0f), (4, 0x1f), (4, 0x0f)]
        let initial = try #require(decoder.initialCommands().first)
        #expect(outerFramePayload(initial) == [1, 0x1f, 65, 66, 0, 0, 0, 0])

        for (index, attempt) in attempts.enumerated().dropFirst() {
            for _ in 0..<3 { #expect(decoder.poll().isEmpty) }
            let command = try #require(decoder.poll().first)
            #expect(outerFramePayload(command) == [1, UInt8(attempt.1), 65, 66, 0, 0, 0, UInt8(attempt.0)], "attempt \(index)")
        }

        for _ in 0..<3 { #expect(decoder.poll().isEmpty) }
        let wrapped = try #require(decoder.poll().first)
        #expect(outerFramePayload(wrapped) == [1, 0x1f, 65, 66, 0, 0, 0, 0])
        #expect(decoder.ingest(yanxinFrame([1, 0x1f])).isEmpty)
        let heartbeat = try #require(decoder.poll().first)
        #expect(outerFramePayload(heartbeat) == [1, 1, 1, 0, 0, 0, 0, 0])
    }

    @Test func geruitePasswordChallengeAndRealtimeFrame() throws {
        let decoder = MotorDecoder(profile: "geruite", password: "a1234567")
        #expect(decoder.initialCommands() == [[0x95]])
        #expect(decoder.ingest([0xf5, 0x04, 0x80]).isEmpty)
        #expect(decoder.notice?.contains("验证") == true)
        #expect(decoder.poll() == [[0x95, 6, 1, 2, 3, 4, 5, 6, 0x94]])
        #expect(decoder.ingest([0xf5, 0x04, 0x88]).isEmpty)
        #expect(decoder.poll() == [[0x96]])

        let reading = try split(decoder, geruiteRealtimeFrame())
        #expect(reading.values["busVoltageV"] == 72.45)
        #expect(reading.values["busCurrentA"] == -12.3)
        #expect(reading.values["motorRpm"] == 1000)
        #expect(reading.values["phaseCurrentSingleA"] == 1_200)
        #expect(reading.values["motorTemperatureC"] == 40)
        #expect(reading.text["gearText"] == "2 档")
        #expect(reading.text["runtimeStateText"] == "制动")
    }
}
