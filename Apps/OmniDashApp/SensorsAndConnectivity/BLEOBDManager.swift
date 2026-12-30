import Foundation
import Combine
import CoreBluetooth
import OmniDashCore

/// Full Bluetooth LE 4.0+ ELM327 OBD-II manager (disabled by default per pure-sensor preference).
/// Supports real BLE GATT adapters (Vgate iCar Pro BLE, vLinker, LELink) plus a built-in
/// simulator toggle for UI testing without hardware.
final class BLEOBDManager: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published private(set) var telemetry = OBDTelemetry()
    @Published private(set) var statusText: String = "未啟用（目前為純 iPhone 感測器模式）"
    @Published var isEnabled: Bool = false {
        didSet {
            if isEnabled {
                startScanning()
            } else {
                disconnect()
            }
        }
    }
    @Published var isSimulationEnabled: Bool = false {
        didSet {
            if isSimulationEnabled {
                startSimulation()
            } else {
                simTimer?.invalidate()
                simTimer = nil
                if !isPeripheralConnected {
                    telemetry = OBDTelemetry()
                }
            }
        }
    }

    private let knownServiceUUIDs: [CBUUID] = [
        CBUUID(string: "FFF0"),
        CBUUID(string: "FFE0"),
        CBUUID(string: "18F0"),
        CBUUID(string: "E7810A71-73AE-499D-8C15-FAA9AEF0C3F2")
    ]

    private var centralManager: CBCentralManager?
    private var activePeripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var rxBuffer: String = ""
    private var pendingCommand: String = ""
    private var initQueue: [String] = []
    private var pollIndex: Int = 0
    private var pollTimer: Timer?
    private var simTimer: Timer?
    private var isPeripheralConnected = false

    func startScanning() {
        statusText = "正在搜尋 BLE 4.0 ELM327 轉接器..."
        if centralManager == nil {
            centralManager = CBCentralManager(delegate: self, queue: .main)
        } else if centralManager?.state == .poweredOn {
            centralManager?.scanForPeripherals(withServices: knownServiceUUIDs, options: nil)
        }
    }

    func disconnect() {
        pollTimer?.invalidate()
        pollTimer = nil
        if let p = activePeripheral {
            centralManager?.cancelPeripheralConnection(p)
        }
        centralManager?.stopScan()
        activePeripheral = nil
        writeCharacteristic = nil
        isPeripheralConnected = false
        if !isSimulationEnabled {
            telemetry = OBDTelemetry()
            statusText = "未啟用（目前為純 iPhone 感測器模式）"
        }
    }

    func requestDTCCodes() {
        if isSimulationEnabled {
            telemetry.dtcCodes = ["P0171", "P0420"]
            return
        }
        sendCommand(ELM327Protocol.PIDCommand.dtcCodes.rawValue)
    }

    private func startSimulation() {
        statusText = "OBD 模擬器連線中（展示用途）"
        simTimer?.invalidate()
        telemetry.isConnected = true
        telemetry.isSimulated = true
        telemetry.coolantTempC = 88.0
        telemetry.batteryVoltage = 14.1
        telemetry.dtcCodes = []
        simTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            let phase = Date().timeIntervalSince1970
            self.telemetry.rpm = 1850 + sin(phase * 0.7) * 650
            self.telemetry.speedKmh = max(0, 56 + sin(phase * 0.4) * 18)
            self.telemetry.throttlePercent = max(5, 28 + sin(phase * 0.9) * 20)
            self.telemetry.coolantTempC = 89.5 + sin(phase * 0.1) * 1.5
            self.telemetry.batteryVoltage = 14.0 + sin(phase * 0.2) * 0.15
        }
    }

    private func sendCommand(_ cmd: String) {
        guard let peripheral = activePeripheral, let char = writeCharacteristic else { return }
        pendingCommand = cmd
        rxBuffer = ""
        guard let data = (cmd + "\r").data(using: .ascii) else { return }
        let writeType: CBCharacteristicWriteType = char.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        peripheral.writeValue(data, for: char, type: writeType)
    }

    private func startPolling() {
        pollTimer?.invalidate()
        let cmds: [String] = [
            ELM327Protocol.PIDCommand.rpm.rawValue,
            ELM327Protocol.PIDCommand.speed.rawValue,
            ELM327Protocol.PIDCommand.coolantTemp.rawValue,
            ELM327Protocol.PIDCommand.throttle.rawValue,
            ELM327Protocol.PIDCommand.batteryVoltage.rawValue
        ]
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, self.isPeripheralConnected, self.initQueue.isEmpty else { return }
            let cmd = cmds[self.pollIndex % cmds.count]
            self.pollIndex += 1
            self.sendCommand(cmd)
        }
    }

    // MARK: - CBCentralManagerDelegate
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn && isEnabled {
            central.scanForPeripherals(withServices: knownServiceUUIDs, options: nil)
        } else if central.state == .poweredOff {
            statusText = "藍牙未開啟"
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        central.stopScan()
        activePeripheral = peripheral
        peripheral.delegate = self
        statusText = "正在連線 \(peripheral.name ?? "OBD-II")..."
        central.connect(peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        isPeripheralConnected = true
        telemetry.isConnected = true
        telemetry.isSimulated = false
        statusText = "已連線 \(peripheral.name ?? "ELM327")，初始化協定中..."
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        isPeripheralConnected = false
        telemetry.isConnected = false
        pollTimer?.invalidate()
        statusText = "OBD-II 已斷線"
    }

    // MARK: - CBPeripheralDelegate
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let services = peripheral.services else { return }
        for svc in services {
            peripheral.discoverCharacteristics(nil, for: svc)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let chars = service.characteristics else { return }
        for ch in chars {
            if ch.properties.contains(.notify) {
                peripheral.setNotifyValue(true, for: ch)
            }
            if ch.properties.contains(.write) || ch.properties.contains(.writeWithoutResponse) {
                writeCharacteristic = ch
            }
        }
        if writeCharacteristic != nil && initQueue.isEmpty {
            initQueue = ELM327Protocol.initializationCommands
            sendCommand(initQueue.removeFirst())
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value, let str = String(data: data, encoding: .ascii) else { return }
        rxBuffer += str
        guard rxBuffer.contains(">") else { return }
        let frame = rxBuffer
        rxBuffer = ""

        if !initQueue.isEmpty {
            sendCommand(initQueue.removeFirst())
            if initQueue.isEmpty {
                statusText = "OBD-II 連線就緒"
                startPolling()
            }
            return
        }

        switch pendingCommand {
        case ELM327Protocol.PIDCommand.rpm.rawValue:
            if let v = ELM327Protocol.parseRPM(frame) { telemetry.rpm = v }
        case ELM327Protocol.PIDCommand.speed.rawValue:
            if let v = ELM327Protocol.parseSpeedKmh(frame) { telemetry.speedKmh = v }
        case ELM327Protocol.PIDCommand.coolantTemp.rawValue:
            if let v = ELM327Protocol.parseCoolantTempC(frame) { telemetry.coolantTempC = v }
        case ELM327Protocol.PIDCommand.throttle.rawValue:
            if let v = ELM327Protocol.parsePercent(frame, pidHex: "11") { telemetry.throttlePercent = v }
        case ELM327Protocol.PIDCommand.batteryVoltage.rawValue:
            if let v = ELM327Protocol.parseBatteryVoltage(frame) { telemetry.batteryVoltage = v }
        case ELM327Protocol.PIDCommand.dtcCodes.rawValue:
            telemetry.dtcCodes = ELM327Protocol.parseDTCCodes(frame)
        default:
            break
        }
    }
}
