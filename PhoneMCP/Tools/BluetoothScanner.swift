import CoreBluetooth

@MainActor
final class BluetoothScanner: NSObject, CBCentralManagerDelegate {
    static let shared = BluetoothScanner()

    static let tools: [Tool] = [
        Tool(name: "scan_bluetooth", group: .bluetooth,
             description: "Lists Bluetooth Low Energy devices nearby, strongest signal first. It cannot connect to them.",
             schema: object(["seconds": number("2 to 20, default 6")]),
             run: { args in try await shared.scan(seconds: args.int("seconds", default: 6, in: 2...20)) }),
    ]

    private var manager: CBCentralManager?
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var found: [UUID: (name: String, signal: Int)] = [:]
    private var isScanning = false

    func requestAccess() async -> Bool {
        await prepare()
        return CBCentralManager.authorization == .allowedAlways
    }

    /// The first use makes iOS ask the owner; the state is unknown until they answer.
    private func prepare() async {
        if let manager, manager.state != .unknown { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiting.append(continuation)
            if manager == nil { manager = CBCentralManager(delegate: self, queue: .main) }
        }
    }

    private func scan(seconds: Int) async throws -> ToolOutput {
        await prepare()
        guard let manager, manager.state == .poweredOn else { throw ToolError("Bluetooth is off or not allowed.") }
        guard !isScanning else { throw ToolError("A scan is already running.") }
        isScanning = true
        found = [:]
        manager.scanForPeripherals(withServices: nil)
        try? await Task.sleep(for: .seconds(seconds))
        manager.stopScan()
        isScanning = false
        let devices = found.values.sorted { $0.signal > $1.signal }.prefix(50)
        return .json(devices.map { ["name": $0.name, "signal_dbm": $0.signal] as [String: Any] })
    }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            guard central.state != .unknown else { return }
            let ready = waiting
            waiting = []
            ready.forEach { $0.resume() }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? "(no name)"
        let id = peripheral.identifier
        let signal = RSSI.intValue
        MainActor.assumeIsolated { found[id] = (name, signal) }
    }
}
