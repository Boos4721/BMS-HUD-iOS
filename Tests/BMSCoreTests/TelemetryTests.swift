import Foundation
import Testing
@testable import BMSCore

struct TelemetryTests {
    @Test @MainActor func settingsStorePersistsVersionedSettingsAndDefaultsMissingKeys() {
        let suite = "BMSCoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        var settings = SettingsStore(defaults: defaults).value
        #expect(settings.keepAwake && settings.autoStartRide)
        #expect(settings.dashboardKeys == ["speedKmh", "voltageV", "currentA", "powerW"])
        settings.vehicleName = "Test Vehicle"
        settings.keepAwake = false
        SettingsStore(defaults: defaults).value = settings
        let restored = SettingsStore(defaults: defaults).value
        #expect(restored.vehicleName == "Test Vehicle" && !restored.keepAwake)
        #expect(restored == settings)
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func aliasesShareUnitsAndMissingCellsStayMissing() {
        let reading = Reading(values: ["deltaV": 0.016, "temperatureC": 31.4, "mosTemperatureC": 40, "powerW": 600],
                              cells: [3.6, .nan, -1, 3.8])
        #expect(reading.measurement("cellDeltaMv") == 16)
        #expect(reading.measurement("batteryTemperatureC") == 31.4)
        #expect(reading.measurement("batteryMosC") == 40)
        #expect(reading.measurement("controllerPowerW") == 600)
        #expect(reading.measurement("highCellV") == 3.8)
        #expect(reading.measurement("lowCellV") == 3.6)
        #expect(abs((reading.measurement("averageCellV") ?? 0) - 3.7) < 1e-9)
        #expect(Reading().measurement("averageCellV") == nil)
        #expect(Reading(values: ["voltageV": .infinity]).measurement("voltageV") == nil)
        #expect(Reading(values: ["busVoltageV": 72], uncalibrated: true).measurement("busVoltageV") == nil)
    }

    @Test @MainActor func independentChannelsSurviveOneDeviceDisconnecting() {
        let hub = TelemetryHub()
        let batteryID = UUID(), motorID = UUID()
        var changes: [Role] = []
        hub.changed = { changes.append($0) }
        hub.update(DeviceSample(role: .battery, peripheralID: batteryID, name: "battery", reading: Reading(values: ["voltageV": 72])))
        hub.update(DeviceSample(role: .motor, peripheralID: motorID, name: "controller", reading: Reading(values: ["busVoltageV": 71])))
        #expect(hub.batteryID == batteryID && hub.controllerID == motorID)
        #expect(hub.batteryAt != nil && hub.controllerAt != nil)
        hub.clear(.battery)
        #expect(hub.battery == nil && hub.batteryAt == nil && hub.batteryID == nil && hub.batteryName.isEmpty)
        #expect(hub.controller?.values["busVoltageV"] == 71 && hub.controllerName == "controller")
        hub.clear(.motor)
        #expect(hub.controller == nil && hub.controllerAt == nil && hub.controllerID == nil && hub.controllerName.isEmpty)
        #expect(changes == [.battery, .motor, .battery, .motor])
    }

    @Test @MainActor func dashboardHidesUncalibratedAndNonfiniteReadings() {
        let state = HUDState()
        state.controller = Reading(values: ["powerW": 900, "busVoltageV": 72, "controllerSpeedKmh": 45], uncalibrated: true)
        #expect(state.display("powerW") == "--")
        #expect(state.display("busVoltageV") == "--")
        #expect(state.speedKmh == nil)
        state.locationSpeedKmh = 25
        #expect(state.speedKmh == 25)
        state.locationSpeedKmh = .nan
        #expect(state.speedKmh == nil)
        state.battery = Reading(values: ["powerW": .nan, "voltageV": .infinity])
        #expect(state.display("powerW") == "--")
        #expect(state.display("voltageV") == "--")
        state.battery = Reading(values: ["powerW": -520, "soc": 80, "deltaV": 0.02, "temperatureC": 30])
        #expect(state.display("powerW") == "-520")
        #expect(state.display("batteryRemainingPercent") == "80%")
        #expect(state.display("cellDeltaMv") == "20.0")
        #expect(state.display("batteryTemperatureC") == "30.0")
        state.battery = nil
        state.controller = Reading(values: ["powerW": 300], text: ["gearText": "2"])
        #expect(state.display("powerW") == "300")
        #expect(state.display("voltageV") == "--")
        #expect(state.display("gearText") == "2")
    }
}
