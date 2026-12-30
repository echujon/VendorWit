import CoreBluetooth
import Foundation
import Observation

/// Bluetooth LE connection to a Phomemo M1xx label printer.
///
/// The printer exposes service `FF00` with a write characteristic `FF02` (print data) and a
/// notify characteristic `FF01` (status). If those exact UUIDs aren't found, the first writable /
/// notifying characteristic in the service is used instead.
@MainActor @Observable
final class PhomemoPrinter: NSObject {
    enum State: Equatable {
        case unavailable(String)
        case idle
        case scanning
        case connecting(name: String)
        case connected(name: String)
        case printing(name: String, progress: Double)
    }

    struct DiscoveredPrinter: Identifiable, Equatable {
        let id: UUID
        let name: String
        let rssi: Int
        let looksLikePhomemo: Bool
    }

    enum PrinterError: LocalizedError {
        case notConnected, busy, disconnected

        var errorDescription: String? {
            switch self {
            case .notConnected: "No printer is connected."
            case .busy: "The printer is already printing."
            case .disconnected: "The printer disconnected while printing."
            }
        }
    }

    static let serviceUUID = CBUUID(string: "FF00")
    static let writeUUID = CBUUID(string: "FF02")
    static let notifyUUID = CBUUID(string: "FF01")
    /// Chunk size used by known-working Phomemo clients; larger writes can overrun the printer.
    static let maxChunkSize = 128

    private(set) var state: State = .unavailable("Starting Bluetooth…")
    private(set) var discovered: [DiscoveredPrinter] = []
    /// Last status packet received from the printer, as hex.
    private(set) var lastStatus: String?
    var lastError: String?

    var isConnected: Bool {
        switch state {
        case .connected, .printing: true
        default: false
        }
    }

    @ObservationIgnored private var central: CBCentralManager!
    @ObservationIgnored private var seenPeripherals: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var writeCharacteristic: CBCharacteristic?
    @ObservationIgnored private var writeType: CBCharacteristicWriteType = .withoutResponse
    @ObservationIgnored private var pendingServices = 0

    @ObservationIgnored private var chunks: [Data] = []
    @ObservationIgnored private var nextChunk = 0
    @ObservationIgnored private var awaitingWriteAck = false
    @ObservationIgnored private var printContinuation: CheckedContinuation<Void, Error>?

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    // MARK: - Public API

    func startScan() {
        guard central.state == .poweredOn else { return }
        discovered = []
        seenPeripherals = [:]
        state = .scanning
        // Phomemo printers don't reliably advertise FF00, so scan for everything and rank by name.
        central.scanForPeripherals(withServices: nil, options: nil)
    }

    func stopScan() {
        central.stopScan()
        if state == .scanning { state = .idle }
    }

    func connect(to printer: DiscoveredPrinter) {
        guard let target = seenPeripherals[printer.id] else { return }
        central.stopScan()
        disconnect()
        peripheral = target
        target.delegate = self
        state = .connecting(name: printer.name)
        central.connect(target, options: nil)
    }

    func disconnect() {
        if let peripheral { central.cancelPeripheralConnection(peripheral) }
        resetConnection()
        if central.state == .poweredOn { state = .idle }
    }

    /// Sends raw printer commands (e.g. from `M120.printJob`) and returns once every byte is written.
    func send(_ data: Data) async throws {
        guard let peripheral, writeCharacteristic != nil, peripheral.state == .connected else {
            throw PrinterError.notConnected
        }
        guard printContinuation == nil else { throw PrinterError.busy }

        let chunkSize = max(1, min(peripheral.maximumWriteValueLength(for: writeType), Self.maxChunkSize))
        chunks = stride(from: 0, to: data.count, by: chunkSize).map {
            data.subdata(in: $0..<min($0 + chunkSize, data.count))
        }
        nextChunk = 0
        state = .printing(name: peripheral.displayName, progress: 0)

        try await withCheckedThrowingContinuation { continuation in
            printContinuation = continuation
            pump()
        }
    }

    // MARK: - Write pump

    private func pump() {
        guard let peripheral, let characteristic = writeCharacteristic, printContinuation != nil else { return }

        while nextChunk < chunks.count {
            if writeType == .withoutResponse && !peripheral.canSendWriteWithoutResponse {
                return // resumes in peripheralIsReady(toSendWriteWithoutResponse:)
            }
            if awaitingWriteAck { return } // resumes in didWriteValueFor

            peripheral.writeValue(chunks[nextChunk], for: characteristic, type: writeType)
            nextChunk += 1
            state = .printing(name: peripheral.displayName, progress: Double(nextChunk) / Double(chunks.count))
            if writeType == .withResponse { awaitingWriteAck = true }
        }
        if !awaitingWriteAck { finishPrint(error: nil) }
    }

    private func finishPrint(error: Error?) {
        chunks = []
        nextChunk = 0
        awaitingWriteAck = false
        if let peripheral, peripheral.state == .connected {
            state = .connected(name: peripheral.displayName)
        }
        guard let continuation = printContinuation else { return }
        printContinuation = nil
        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
    }

    private func resetConnection() {
        finishPrint(error: PrinterError.disconnected)
        peripheral?.delegate = nil
        peripheral = nil
        writeCharacteristic = nil
        pendingServices = 0
        lastStatus = nil
    }

    private func connectionReady() {
        guard let peripheral else { return }
        if writeCharacteristic == nil {
            lastError = "Connected, but \(peripheral.displayName) has no writable characteristic. Is it a Phomemo printer?"
            disconnect()
        } else {
            state = .connected(name: peripheral.displayName)
        }
    }
}

// MARK: - CBCentralManagerDelegate

extension PhomemoPrinter: @MainActor CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: state = .idle
        case .poweredOff: resetConnection(); state = .unavailable("Bluetooth is turned off.")
        case .unauthorized: state = .unavailable("Bluetooth permission was denied. Enable it in Settings.")
        case .unsupported: state = .unavailable("Bluetooth LE isn't supported on this device (the Simulator can't use Bluetooth).")
        case .resetting: resetConnection(); state = .unavailable("Bluetooth is resetting…")
        case .unknown: state = .unavailable("Starting Bluetooth…")
        @unknown default: state = .unavailable("Bluetooth is unavailable.")
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
        guard let name, !name.isEmpty else { return }

        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let upper = name.uppercased()
        let looksLikePhomemo = services.contains(Self.serviceUUID)
            || upper.hasPrefix("M1") || upper.hasPrefix("M2") || upper.contains("PHOMEMO")

        seenPeripherals[peripheral.identifier] = peripheral
        let entry = DiscoveredPrinter(
            id: peripheral.identifier, name: name, rssi: RSSI.intValue, looksLikePhomemo: looksLikePhomemo
        )
        if let index = discovered.firstIndex(where: { $0.id == entry.id }) {
            discovered[index] = entry
        } else {
            discovered.append(entry)
        }
        discovered.sort { ($0.looksLikePhomemo ? 1 : 0, $0.rssi) > ($1.looksLikePhomemo ? 1 : 0, $1.rssi) }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        lastError = "Couldn't connect: \(error?.localizedDescription ?? "unknown error")"
        resetConnection()
        state = .idle
    }

    func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        guard peripheral == self.peripheral else { return }
        if let error { lastError = "Disconnected: \(error.localizedDescription)" }
        resetConnection()
        if central.state == .poweredOn { state = .idle }
    }
}

// MARK: - CBPeripheralDelegate

extension PhomemoPrinter: @MainActor CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let services = peripheral.services ?? []
        guard error == nil, !services.isEmpty else {
            lastError = "Service discovery failed: \(error?.localizedDescription ?? "no services")"
            disconnect()
            return
        }
        pendingServices = services.count
        for service in services { peripheral.discoverCharacteristics(nil, for: service) }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        let characteristics = service.characteristics ?? []
        let isPrinterService = service.uuid == Self.serviceUUID

        // Prefer the exact FF02 characteristic; otherwise the first writable one in FF00.
        let writable = characteristics.first { $0.uuid == Self.writeUUID }
            ?? (isPrinterService ? characteristics.first { $0.properties.contains(.writeWithoutResponse) || $0.properties.contains(.write) } : nil)
        if let writable, writeCharacteristic == nil || writable.uuid == Self.writeUUID {
            writeCharacteristic = writable
            writeType = writable.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        }

        let notifying = characteristics.first { $0.uuid == Self.notifyUUID }
            ?? (isPrinterService ? characteristics.first { $0.properties.contains(.notify) } : nil)
        if let notifying { peripheral.setNotifyValue(true, for: notifying) }

        pendingServices -= 1
        if pendingServices == 0 { connectionReady() }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let value = characteristic.value else { return }
        lastStatus = value.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        pump()
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        awaitingWriteAck = false
        if let error {
            finishPrint(error: error)
        } else {
            pump()
        }
    }
}

private extension CBPeripheral {
    var displayName: String { name ?? "Printer" }
}
