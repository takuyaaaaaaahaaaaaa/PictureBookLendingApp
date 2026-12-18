import CoreBluetooth
import Observation
import UIKit

@Observable @MainActor
final class Radio: NSObject {
    private(set) var status = "" {
        didSet {
            #if DEBUG
            print("[TransferLab]", status)
            #endif
        }
    }
    private(set) var code: String?
    private(set) var progress = 0.0
    var onBooks: (([SampleBook]) -> Void)?
    private(set) var running = false

    private static let channel = CBUUID(string: "BE266475-856A-4887-9B5B-B18A729FE800")
    private var ticket = Ticket()
    private var serviceID: CBUUID { CBUUID(nsuuid: ticket.service) }
    private var server: CBPeripheralManager?
    private var output: CBMutableCharacteristic?
    private var sharing = SharingWindow<CBCentral>()
    private var encrypted = Data()
    private var client: CBCentralManager?
    private var source: CBPeripheral?
    private var buffer = TransferBuffer()
    private var stream = BookStream()
    private(set) var batches: [BookBatch] = []
    private var timeout: Task<Void, Never>?
    private(set) var started = ContinuousClock.now
    private var result = ""
    var receiverNotice: String { status == result ? "" : status }
    private var awaitingStartResponse = false

    func send(_ books: [SampleBook], using token: Ticket = Ticket()) {
        begin()
        ticket = token
        do {
            encrypted = try ticket.seal(books)
            server = CBPeripheralManager(delegate: self, queue: .main)
        } catch {
            finish("絵本まとめの準備に失敗しました。")
        }
    }

    func receive(_ token: Ticket) {
        begin()
        ticket = token
        client = CBCentralManager(delegate: self, queue: .main)
    }

    private func begin() {
        finish("Bluetoothを準備中…")
        batches = []
        result = ""
        awaitingStartResponse = false
        progress = 0
        running = true
        setDeadline(seconds: 120)
    }

    private func setDeadline(seconds: Int) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            self?.finish("時間切れです。新しいQRコードでやり直してください。")
        }
    }

    func finish(_ message: String) {
        timeout?.cancel()
        running = false
        code = nil
        server?.delegate = nil
        if server?.state == .poweredOn {
            server?.stopAdvertising()
            server?.removeAllServices()
        }
        server = nil
        output = nil
        sharing = SharingWindow()
        encrypted = Data()
        client?.delegate = nil
        source?.delegate = nil
        if client?.state == .poweredOn {
            client?.stopScan()
            if let source { client?.cancelPeripheralConnection(source) }
        }
        source = nil
        client = nil
        buffer = TransferBuffer()
        stream = BookStream()
        if result.isEmpty { batches = [] }
        ticket = Ticket()
        status = message
    }

    private func ready(_ state: CBManagerState) -> Bool {
        switch state {
        case .poweredOn: return true
        case .unknown: break
        case .unauthorized: finish("設定でBluetoothの使用を許可してください。")
        case .unsupported: finish("Bluetoothに対応した実機を使ってください。")
        default: finish("Bluetoothをオンにして、やり直してください。")
        }
        return false
    }

    private func report(_ bytes: Int) -> String {
        let elapsed = started.duration(to: .now)
        let seconds =
            Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        return String(
            format: "%.1f KB ・ %.2f 秒 ・ %.1f KB/秒", Double(bytes) / 1000, seconds,
            Double(bytes) / 1000 / seconds)
    }
}

// Both Core Bluetooth managers deliver callbacks on the main queue.
extension Radio: @preconcurrency CBPeripheralManagerDelegate {
    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        guard peripheral === server, ready(peripheral.state) else { return }
        let service = CBMutableService(type: serviceID, primary: true)
        let characteristic = CBMutableCharacteristic(
            type: Self.channel, properties: [.notify, .write],
            value: nil, permissions: [.writeable])
        output = characteristic
        service.characteristics = [characteristic]
        peripheral.add(service)
    }

    func peripheralManager(
        _ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?
    ) {
        guard peripheral === server else { return }
        guard error == nil else { return finish("送信の準備に失敗しました。") }
        peripheral.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [serviceID]])
    }

    func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        guard peripheral === server else { return }
        guard error == nil else { return finish("送信端末の公開に失敗しました。") }
        code = ticket.invocationString
        sharing.open(at: .now)
        updateSharing()
    }

    private func updateSharing() {
        timeout?.cancel()
        sharing.expire(at: .now)
        if sharing.closes == nil, code != nil {
            server?.stopAdvertising()
            code = nil
        }
        let count = "受け取り完了 \(sharing.completed)回"
        let active = "送信中 \(sharing.readers.count)台"
        guard let next = sharing.nextDeadline else { return finish("QRコードの有効期限が切れました。\n" + count) }
        status = active + " ・ " + count
        if sharing.closes != nil {
            status += "\n表示から2分間、近くでQRを読んだ方は何度でも受け取れます。"
        }
        timeout = Task { [weak self] in
            do { try await Task.sleep(until: next, clock: .continuous) } catch { return }
            self?.updateSharing()
        }
    }

    func peripheralManager(
        _ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]
    ) {
        guard peripheral === server, let request = requests.first else { return }
        guard requests.count == 1, request.offset == 0, request.characteristic.uuid == Self.channel,
            let value = request.value
        else {
            return peripheral.respond(to: request, withResult: .invalidPdu)
        }
        let id = request.central.identifier
        let now = ContinuousClock.now
        sharing.expire(at: now)
        if value == ticket.request,
            output?.subscribedCentrals?.contains(where: { $0.identifier == id }) == true,
            sharing.admit(request.central, id: id, at: now)
        {
            peripheral.respond(to: request, withResult: .success)
            pump()
        } else if sharing.readers.contains(where: { $0.id == id }),
                  value == ticket.receipt(for: encrypted),
                  sharing.acknowledge(id, length: encrypted.count) {
            peripheral.respond(to: request, withResult: .success)
        } else {
            peripheral.respond(to: request, withResult: .insufficientAuthorization)
        }
        updateSharing()
    }

    func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        if peripheral === server { pump() }
    }

    func peripheralManager(
        _ peripheral: CBPeripheralManager, central: CBCentral,
        didUnsubscribeFrom characteristic: CBCharacteristic
    ) {
        guard peripheral === server, sharing.readers.contains(where: { $0.id == central.identifier }) else { return }
        sharing.disconnect(central.identifier)
        updateSharing()
        pump()
    }

    private func pump() {
        guard let server, let output else { return }
        sharing.pump(encrypted, mtu: { $0.maximumUpdateValueLength }) { reader, packet in
            server.updateValue(packet, for: output, onSubscribedCentrals: [reader])
        }
        progress = Double(sharing.readers.map(\.offset).min() ?? encrypted.count) / Double(encrypted.count)
    }
}

extension Radio: @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === client, ready(central.state) else { return }
        status = "送信端末を探しています…"
        central.scanForPeripherals(withServices: [serviceID])
    }

    func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any], rssi RSSI: NSNumber
    ) {
        guard central === client, source == nil else { return }
        central.stopScan()
        source = peripheral
        peripheral.delegate = self
        status = "接続中…"
        central.connect(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        if source === peripheral { peripheral.discoverServices([serviceID]) }
    }

    func centralManager(
        _ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?
    ) {
        if source === peripheral { finish("接続できませんでした。") }
    }

    func centralManager(
        _ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?
    ) {
        if source === peripheral {
            finish(result.isEmpty ? "転送中に切断されました。" : result + "\n送信側の確認は未完了です。")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === source else { return }
        guard let service = peripheral.services?.first(where: { $0.uuid == serviceID }) else {
            return finish("送信サービスが見つかりません。")
        }
        peripheral.discoverCharacteristics([Self.channel], for: service)
    }

    func peripheral(
        _ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?
    ) {
        guard peripheral === source else { return }
        guard let channel = service.characteristics?.first(where: { $0.uuid == Self.channel })
        else {
            return finish("転送先が見つかりません。")
        }
        peripheral.setNotifyValue(true, for: channel)
    }

    func peripheral(
        _ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard peripheral === source else { return }
        guard error == nil, characteristic.isNotifying else { return finish("受信を開始できませんでした。") }
        status = "受信中…"
        setDeadline(seconds: 120)
        started = .now
        awaitingStartResponse = true
        peripheral.writeValue(ticket.request, for: characteristic, type: .withResponse)
    }

    func peripheral(
        _ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?
    ) {
        guard peripheral === source else { return }
        if error != nil { return finish("受信の確認に失敗しました。") }
        if awaitingStartResponse {
            awaitingStartResponse = false
        } else {
            finish(result)
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard peripheral === source, result.isEmpty else { return }
        guard error == nil, let frame = characteristic.value else { return finish("受信できませんでした。") }
        do {
            try buffer.append(frame)
            progress = Double(buffer.bytes.count) / Double(buffer.total)
            while let batch = try stream.next(buffer.bytes, totalBytes: buffer.total, ticket: ticket) {
                guard batch.books.allSatisfy({ UIImage(data: $0.cover)?.preparingForDisplay() != nil })
                else { throw TransferError.malformed }
                batches.append(batch)
                #if DEBUG
                if batch.offset == 0 { print("[TransferLab] 表紙を受信しました。", report(buffer.bytes.count)) }
                #endif
            }
            guard buffer.bytes.count == buffer.total else { return }
            let books = try stream.complete()
            onBooks?(books)
            result = "受け取りました。"
            #if DEBUG
            print("[TransferLab]", report(buffer.total))
            #endif
            peripheral.writeValue(
                ticket.receipt(for: buffer.bytes), for: characteristic, type: .withResponse)
        } catch {
            finish("データの欠落または認証エラーです。新しいQRコードで再試行してください。")
        }
    }
}
