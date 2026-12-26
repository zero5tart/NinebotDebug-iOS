import Foundation
import CoreBluetooth
import NinebotDebugCore

/// 1:1 port of `com.reawork.tftpatcher.VehicleBleClient`.
///
/// Same responsibilities as the Android class: GATT connection, Encryption2
/// handshake, pairing, authentication, DIS/TFT IAP flashing and the handle-light
/// command. `CompletableFuture` became completion handlers; everything else
/// (frame layout, counters, timeouts, retry rules) is copied verbatim.
public final class VehicleBleClient: NSObject {
    // MARK: - Listener contracts (Android inner interfaces)

    public protocol Listener: AnyObject {
        func onStatus(_ message: String)
        func onLog(_ message: String)
        func onIdentity(_ identity: Identity)
        func onAuthenticated()
        func onDisconnected(_ reason: String)
    }

    public protocol DisOtaListener: AnyObject {
        func onStage(_ message: String)
        func onProgress(percent: Int, packetIndex: Int, packetCount: Int)
    }

    public protocol TftOtaListener: AnyObject {
        func onStage(_ message: String)
        func onProgress(percent: Int, packetIndex: Int, packetCount: Int)
    }

    /// Experimental DIS firmware-readback probe (spike; not part of the
    /// Android original). Stage messages carry the raw frame hex so the
    /// report can be shared for analysis.
    public protocol ReadbackProbeListener: AnyObject {
        func onProbeStage(_ message: String)
        func onProbeProgress(stepIndex: Int, stepCount: Int)
    }

    public struct Identity {
        public let savedKey: Bool
        public let authParameter: [UInt8]
        public let serialBytes: [UInt8]
        public let serial: String
    }

    public enum Failure: Error, LocalizedError {
        case message(String)
        case timeout
        case bluetoothUnavailable

        public var errorDescription: String? {
            switch self {
            case .message(let text): return text
            case .timeout: return "车辆响应超时"
            case .bluetoothUnavailable: return "蓝牙不可用"
            }
        }
    }

    // MARK: - Constants (Android fields)

    private static let serviceNordic = CBUUID(string: "6e400001-b5a3-f393-e0a9-e50e24dcca9e")
    private static let txNordic = CBUUID(string: "6e400002-b5a3-f393-e0a9-e50e24dcca9e")
    private static let rxNordic = CBUUID(string: "6e400003-b5a3-f393-e0a9-e50e24dcca9e")
    private static let serviceNinebot = CBUUID(string: "6e400001-0000-0000-006e-696e65626f74")
    private static let txNinebot = CBUUID(string: "6e400002-0000-0000-006e-696e65626f74")
    private static let rxNinebot = CBUUID(string: "6e400003-0000-0000-006e-696e65626f74")
    private static let cccd = CBUUID(string: "00002902-0000-1000-8000-00805f9b34fb")

    private weak var listener: Listener?

    private let stateQueue = DispatchQueue(label: "vehicle-ble.state")
    private let workQueue = DispatchQueue(label: "vehicle-ble.work", qos: .userInitiated)
    private let cbQueue = DispatchQueue(label: "vehicle-ble.cb")
    private let writeQueue = DispatchQueue(label: "vehicle-ble.write")

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var tx: CBCharacteristic?
    private var rx: CBCharacteristic?
    private var writeType: CBCharacteristicWriteType = .withResponse

    private var encryption: NinebotEncryption2?
    private var counter = 2
    private var highestReceived = -1
    private var pending: Pending?
    private var nextPendingID = 1
    private var parser = NinebotFrameBuffer()
    private var authenticated = false
    private var otaInProgress = false
    private let writeLock = NSLock()
    private var writeCompletion: (() -> Void)?
    private var poweredOn = false
    private var connectingName: String?
    private var connectCompletion: ((Error?) -> Void)?
    /// 正在被淘汰的残留系统连接；非空期间的重连属于链路重建，不向 UI 报断开。
    private var rebuildingPeripheral: CBPeripheral?
    /// 本 App 亲自建立的链路。用于区分「系统已连接」是本 App 的残留链路，
    /// 还是被九号出行等其它 App 占用：iOS 会共享同一条物理链路，但车机只维护
    /// 一个 Encryption2 会话，写入不会被应答，还会被车机主动断开。
    private var ownedLinkIdentifier: UUID?
    static let linkBusyMessage = "该车机正被其他 App（通常是九号出行）连接，请先在其中断开连接或关闭其蓝牙；重新扫描后再次点击该设备可强制接管连接"
    private var rebuildReconnectScheduled = false

    private var savedKey = false
    private var authParameter: [UInt8]?
    private var serialBytes: [UInt8]?
    private var serial: String?
    private var deviceName: String = ""

    public init(listener: Listener) {
        self.listener = listener
        super.init()
        central = CBCentralManager(delegate: self, queue: cbQueue)
    }

    // MARK: - Public state (Android getters)

    public var isAuthenticated: Bool { stateQueue.sync { authenticated } }
    public var isOtaInProgress: Bool { stateQueue.sync { otaInProgress } }
    public var hasSavedKey: Bool { stateQueue.sync { savedKey } }
    public var maskedSerial: String {
        stateQueue.sync {
            guard let serial, serial.count >= 4 else { return "****" }
            return "****" + serial.suffix(4)
        }
    }

    public var currentIdentity: Identity? {
        stateQueue.sync { cachedIdentityLocked }
    }

    // MARK: - Connect / disconnect

    public func connect(identifier: UUID, advertisedName: String?, forceTakeover: Bool = false) {
        stateQueue.sync {
            parser.reset()
            counter = 2
            highestReceived = -1
            authenticated = false
            pending = nil
            deviceName = advertisedName ?? ""
            // 身份缓存只对本次连接有效，避免换车后复用上一台车的序列号。
            savedKey = false
            authParameter = nil
            serialBytes = nil
            serial = nil
        }

        guard !deviceName.isEmpty else {
            dispatchFailure("蓝牙广播名称不可用，无法派生 Encryption2 初始密钥")
            return
        }
        listener?.onLog("selected_device_name=\(VehicleModelCatalog.visibleDeviceName(deviceName))")
        listener?.onStatus("正在建立 GATT 连接…")

        cbQueue.async {
            guard self.poweredOn else {
                self.dispatchFailure("请先开启系统蓝牙")
                return
            }
            guard let target = self.central.retrievePeripherals(withIdentifiers: [identifier]).first else {
                self.dispatchFailure("找不到该 BLE 设备，请重新扫描")
                return
            }
            self.peripheral = target
            target.delegate = self
            guard target.state == .connected else {
                self.central.connect(target, options: nil)
                return
            }
            // 「系统已连接」可能是本 App 的残留链路，也可能是九号出行正在占用。
            // 只有前者才适合断开重建；后者断开等于抢线，车机只会立刻把我们踢掉。
            guard forceTakeover || self.ownedLinkIdentifier == identifier else {
                self.listener?.onLog("link_busy_other_app=\(identifier.uuidString)")
                self.dispatchFailure(Self.linkBusyMessage)
                return
            }
            // 刷机或 App 异常退出后，iOS 仍会保留旧的 GATT 链路（扫描列表显示
            // 「系统已连接」）。旧链路上的 Encryption2 会话与通知均已失效，车机
            // 不会应答，直接 connect 只能等到请求超时；因此先在系统层断开，再
            // 重新建立一条干净的链路（issue #2）。
            self.listener?.onStatus("检测到系统残留连接，正在重建蓝牙链路…")
            self.listener?.onLog("reset_stale_link=\(identifier.uuidString)")
            self.rebuildingPeripheral = target
            self.central.cancelPeripheralConnection(target)
            self.cbQueue.asyncAfter(deadline: .now() + 0.6) {
                // cancel 未回调 didDisconnect 时的兜底重连。
                guard self.rebuildingPeripheral === target else { return }
                self.rebuildingPeripheral = nil
                self.peripheral = target
                self.central.connect(target, options: nil)
            }
        }
    }

    public func disconnect() {
        stateQueue.async {
            self.authenticated = false
            self.failPendingLocked(Failure.message("Bluetooth disconnected"))
            self.parser.reset()
        }
        cbQueue.async {
            // 用户主动断开时取消链路重建，避免 didDisconnect 又把连接接回去。
            self.rebuildingPeripheral = nil
            self.rebuildReconnectScheduled = false
            if let peripheral = self.peripheral {
                self.central.cancelPeripheralConnection(peripheral)
            }
            self.tx = nil
            self.rx = nil
        }
        listener?.onDisconnected("已断开车辆连接")
    }

    /// 放弃当前在途请求。自动认证迟迟得不到响应时，用户可以改走临时配对，
    /// 不必再等超时或看到「上一条 BLE 请求尚未完成」。
    public func cancelInFlightRequest() {
        stateQueue.async {
            self.failPendingLocked(Failure.message("请求已被新的操作取代"))
        }
    }

    public func close() {
        disconnect()
    }

    // MARK: - Pre-communication (0x5B)

    public func precomm(completion: @escaping (Result<Identity, Error>) -> Void) {
        let plain: [UInt8] = [0x5A, 0xA5, 0x00, 0x3E, 0x04, 0x5B, 0x00]
        performRequest(
            plain: plain,
            initial: true,
            predicate: { $0.count >= 37 && $0[3] == 0x04 && $0[5] == 0x5B },
            timeout: 6
        ) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let frame):
                guard frame.count >= 37 else {
                    completion(.failure(Failure.message("车辆未返回有效的 14 字节序列号")))
                    return
                }
                let saved = frame[6] != 0
                let auth = Array(frame[7..<23])
                let serialBytes = Array(frame[23..<37])
                let serial = String(bytes: serialBytes, encoding: .ascii)?
                    .replacingOccurrences(of: "\0", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .uppercased() ?? ""
                guard VehicleModelCatalog.isValidVehicleSerial(serial) else {
                    completion(.failure(Failure.message("车辆未返回有效的 14 字节序列号")))
                    return
                }
                // 该 completion 由 performRequest 在 stateQueue 上回调，
                // 不能再对同一串行队列 sync（否则 libdispatch 会直接 SIGTRAP）。
                self.savedKey = saved
                self.authParameter = auth
                self.serialBytes = serialBytes
                self.serial = serial
                let identity = Identity(savedKey: saved, authParameter: auth, serialBytes: serialBytes, serial: serial)
                self.listener?.onIdentity(identity)
                completion(.success(identity))
            }
        }
    }

    // MARK: - Login / pair

    public func login(key16: [UInt8], completion: @escaping (Result<Void, Error>) -> Void) {
        resolveIdentity { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let identity):
                guard identity.savedKey else {
                    completion(.failure(Failure.message("车辆没有已保存的 BLE 密码，请先临时配对")))
                    return
                }
                self.listener?.onStatus("正在使用本机保存的密钥认证…")
                do {
                    // resolveIdentity 的 completion 已在 stateQueue 上，直接修改状态。
                    try self.encryption?.establish(password16: key16, auth16: identity.authParameter)
                    self.counter = 2
                    self.highestReceived = -1
                } catch {
                    completion(.failure(error))
                    return
                }
                self.authenticate(serialBytes: identity.serialBytes, completion: completion)
            }
        }
    }

    public func pair(completion: @escaping (Result<[UInt8], Error>) -> Void) {
        resolveIdentity { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let identity):
                self.pair(identity: identity, completion: completion)
            }
        }
    }

    /// 连接时已经通过 0x5B 读到过身份；部分车型（Dz110P MK2、F2z 110 Max 等）
    /// 在同一连接里不会再回应第二次 0x5B，重复 precomm 会让配对还没开始就超时。
    /// 因此优先复用本次连接缓存的身份，只有没有缓存时才重新读取。
    private func resolveIdentity(_ completion: @escaping (Result<Identity, Error>) -> Void) {
        stateQueue.async {
            if let identity = self.cachedIdentityLocked {
                completion(.success(identity))
                return
            }
            self.precomm(completion: completion)
        }
    }

    private var cachedIdentityLocked: Identity? {
        guard let authParameter, let serialBytes, let serial else { return nil }
        return Identity(savedKey: savedKey, authParameter: authParameter, serialBytes: serialBytes, serial: serial)
    }

    private func pair(identity: Identity, completion: @escaping (Result<[UInt8], Error>) -> Void) {
        workQueue.async {
            var secret = NinebotEncryption2.randomBytes(32)
            do {
                try self.stateQueue.sync {
                    try self.encryption?.establish(password16: Array(secret[0..<16]), auth16: identity.authParameter)
                    self.counter = 2
                    self.highestReceived = -1
                }
            } catch {
                completion(.failure(error))
                return
            }

            self.listener?.onStatus("正在准备临时配对…")
            for _ in 0..<3 {
                do {
                    try self.sendEncryptedNoWait(
                        NinebotFrames.boardPlainFrame(
                            board: 0x04,
                            command: 0x5D,
                            index: 0,
                            data: identity.serialBytes
                        ),
                        wait: NinebotFrames.iapGattCallbackWait
                    )
                } catch {
                    completion(.failure(error))
                    return
                }
                Thread.sleep(forTimeInterval: 0.510)
            }

            do {
                try self.stateQueue.sync {
                    try self.encryption?.establishPairing(auth16: identity.authParameter)
                    self.highestReceived = -1
                }
            } catch {
                completion(.failure(error))
                return
            }

            var request = StateRequest(
                plain: NinebotFrames.boardPlainFrame(
                    board: 0x04,
                    command: 0x5C,
                    index: 0,
                    data: secret
                ),
                initial: false,
                predicate: { $0.count >= 7 && $0[3] == 0x04 && $0[5] == 0x5C && $0[6] != 0 },
                timeout: 60
            )
            request.interim = { [weak self] frame in
                if frame.count >= 7, frame[6] == 0 {
                    self?.listener?.onStatus("请在车辆按键上确认配对，最多等待 60 秒…")
                }
            }
            self.listener?.onStatus("配对请求已发送，请在车辆按键上确认…")

            do {
                let reply = try self.perform(request)
                guard reply.count >= 7, reply[6] == 1 else {
                    completion(.failure(Failure.message("车辆拒绝临时配对")))
                    return
                }
                try self.stateQueue.sync {
                    try self.encryption?.establish(password16: Array(secret[0..<16]), auth16: identity.authParameter)
                }
                self.authenticate(serialBytes: identity.serialBytes) { result in
                    switch result {
                    case .success:
                        let key = Array(secret[0..<16])
                        for index in 0..<secret.count { secret[index] = 0 }
                        completion(.success(key))
                    case .failure(let error):
                        completion(.failure(error))
                    }
                }
            } catch {
                completion(.failure(error))
            }
        }
    }

    private func authenticate(serialBytes: [UInt8], completion: @escaping (Result<Void, Error>) -> Void) {
        performRequest(
            plain: NinebotFrames.boardPlainFrame(board: 0x04, command: 0x5D, index: 0, data: serialBytes),
            initial: false,
            predicate: { $0.count >= 7 && $0[3] == 0x04 && $0[5] == 0x5D },
            timeout: 6
        ) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let frame):
                guard frame.count >= 7, frame[6] == 1 else {
                    completion(.failure(Failure.message("车辆拒绝认证")))
                    return
                }
                // 同上：performRequest 的 completion 运行在 stateQueue 上。
                self.authenticated = true
                self.listener?.onAuthenticated()
                completion(.success(()))
            }
        }
    }

    // MARK: - Handle light

    public func setHandleRgbColors(
        rgb1: [UInt8],
        rgb2: [UInt8],
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        guard isAuthenticated else {
            completion(.failure(Failure.message("车辆尚未完成 Encryption2 认证")))
            return
        }
        guard !isOtaInProgress else {
            completion(.failure(Failure.message("已有 OTA 或诊断操作正在执行")))
            return
        }
        guard rgb1.count == 4, rgb2.count == 4 else {
            completion(.failure(Failure.message("灯条颜色必须为 4 字节 RGBA/RGBW 数据")))
            return
        }
        stateQueue.async {
            self.otaInProgress = true
        }
        workQueue.async {
            do {
                try self.sendEncryptedNoWait(
                    NinebotFrames.boardPlainFrame(
                        board: NinebotFrames.boardDIS,
                        command: NinebotFrames.cmdWriteNR,
                        index: NinebotFrames.disHandleRGB1Index,
                        data: rgb1
                    ),
                    wait: NinebotFrames.iapGattCallbackWait
                )
                Thread.sleep(forTimeInterval: NinebotFrames.handleRGBWriteInterval)
                try self.sendEncryptedNoWait(
                    NinebotFrames.boardPlainFrame(
                        board: NinebotFrames.boardDIS,
                        command: NinebotFrames.cmdWriteNR,
                        index: NinebotFrames.disHandleRGB2Index,
                        data: rgb2
                    ),
                    wait: NinebotFrames.iapGattCallbackWait
                )
                self.stateQueue.async { self.otaInProgress = false }
                completion(.success(()))
            } catch {
                self.stateQueue.async { self.otaInProgress = false }
                completion(.failure(error))
            }
        }
    }

    // MARK: - OTA

    // MARK: - Independent lighting (DIS v601, index 0xF1)

    public func readLighting(completion: @escaping (Result<LightingProtocol.Settings, Error>) -> Void) {
        exchangeLighting(changed: nil, completion: completion)
    }

    public func setLighting(_ state: LightingProtocol.State,
                            completion: @escaping (Result<LightingProtocol.Settings, Error>) -> Void) {
        exchangeLighting(changed: state, completion: completion)
    }

    public func resetLighting(zone: Int,
                              completion: @escaping (Result<LightingProtocol.Settings, Error>) -> Void) {
        exchangeLighting(changed: LightingProtocol.defaultState(zone), completion: completion)
    }

    /// 先读整车灯效，再按“单区域替换”写回，保证 P 档灯与行车灯同时生效。
    private func exchangeLighting(changed: LightingProtocol.State?,
                                  completion: @escaping (Result<LightingProtocol.Settings, Error>) -> Void) {
        stateQueue.async {
            guard self.authenticated else {
                completion(.failure(Failure.message("车辆尚未完成 Encryption2 认证")))
                return
            }
            guard !self.otaInProgress, self.pending == nil else {
                completion(.failure(Failure.message("已有固件或诊断操作正在执行")))
                return
            }
            self.performRequest(
                plain: LightingProtocol.readRequest(),
                initial: false,
                predicate: LightingProtocol.isReply,
                timeout: 5
            ) { readResult in
                switch readResult {
                case .failure(let error):
                    completion(.failure(error))
                case .success(let reply):
                    let current: LightingProtocol.Settings
                    do {
                        current = try LightingProtocol.readSettings(reply)
                    } catch {
                        completion(.failure(error))
                        return
                    }
                    guard let changed else {
                        completion(.success(current))
                        return
                    }
                    let expected = current.with(changed)
                    self.performRequest(
                        plain: LightingProtocol.setRequest(expected),
                        initial: false,
                        predicate: LightingProtocol.isReply,
                        timeout: 5
                    ) { writeResult in
                        switch writeResult {
                        case .failure(let error):
                            completion(.failure(error))
                        case .success(let ack):
                            do {
                                let applied = try LightingProtocol.readSettings(ack)
                                guard expected.sameSetting(applied) else {
                                    completion(.failure(Failure.message("固件回执的模式或颜色与请求不一致")))
                                    return
                                }
                                completion(.success(applied))
                            } catch {
                                completion(.failure(error))
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - MZMIX2024 display cap (DIS 0xF7)

    public func readDisplayCap(completion: @escaping (Result<Bool, Error>) -> Void) {
        exchangeDisplayCap(target: nil, completion: completion)
    }

    public func setDisplayCap(_ enabled: Bool, completion: @escaping (Result<Bool, Error>) -> Void) {
        exchangeDisplayCap(target: enabled, completion: completion)
    }

    /// 写入成功后发送一条独立读取请求，以车端实际状态作为最终结果。
    private func exchangeDisplayCap(target: Bool?, completion: @escaping (Result<Bool, Error>) -> Void) {
        stateQueue.async {
            guard self.authenticated else {
                completion(.failure(Failure.message("车辆尚未完成 Encryption2 认证")))
                return
            }
            guard !self.otaInProgress, self.pending == nil else {
                completion(.failure(Failure.message("已有固件或诊断操作正在执行")))
                return
            }
            let readStep = {
                self.performRequest(
                    plain: DisplayCapProtocol.readRequest(),
                    initial: false,
                    predicate: DisplayCapProtocol.isReply,
                    timeout: 2
                ) { result in
                    switch result {
                    case .success(let reply):
                        do {
                            let enabled = try DisplayCapProtocol.readEnabled(reply)
                            if let target, enabled != target {
                                completion(.failure(Failure.message("显示上限回读状态与请求不一致")))
                                return
                            }
                            completion(.success(enabled))
                        } catch {
                            completion(.failure(error))
                        }
                    case .failure(let error):
                        completion(.failure(error))
                    }
                }
            }
            guard let target else {
                readStep()
                return
            }
            self.performRequest(
                plain: DisplayCapProtocol.setRequest(target),
                initial: false,
                predicate: DisplayCapProtocol.isReply,
                timeout: 2
            ) { result in
                switch result {
                case .success:
                    readStep()
                case .failure(let error):
                    completion(.failure(error))
                }
            }
        }
    }

    // MARK: - Generic board register read (TFT Wi-Fi info: board 0x23)

    /// `5A A5 <len> 3E <board> 01 <reg> <len>` → response `cmd 0x04` echoing
    /// the register, payload after byte 7. Used for the TFT Wi-Fi credentials
    /// (0xE3 SSID / 0xEB password / 0xEF IP / 0xF3 port).
    public func readBoardRegister(
        board: UInt8,
        register: UInt8,
        length: Int,
        timeout: TimeInterval,
        completion: @escaping (Result<[UInt8], Error>) -> Void
    ) {
        stateQueue.async {
            guard self.authenticated else {
                completion(.failure(Failure.message("车辆尚未完成 Encryption2 认证")))
                return
            }
            guard !self.otaInProgress, self.pending == nil else {
                completion(.failure(Failure.message("已有固件或诊断操作正在执行")))
                return
            }
            self.performRequest(
                plain: NinebotFrames.boardPlainFrame(
                    board: board,
                    command: NinebotFrames.cmdRead,
                    index: register,
                    data: [UInt8(length & 0xFF)]
                ),
                initial: false,
                predicate: { frame in
                    frame.count >= 7
                        && frame[3] == board
                        && frame[4] == NinebotFrames.protocol2BTID
                        && frame[5] == NinebotFrames.cmdReadResponse
                        && frame[6] == register
                },
                timeout: timeout
            ) { result in
                completion(result.map { NinebotFrames.iapPayload($0) })
            }
        }
    }

    // MARK: - MZ3 30 speed display toggle (DIS 0xFE)

    public func readMz3SpeedToggle(
        completion: @escaping (Result<Mz3SpeedToggleProtocol.State, Error>) -> Void
    ) {
        exchangeMz3SpeedToggle(target: nil, completion: completion)
    }

    public func setMz3SpeedToggle(
        unlocked: Bool,
        completion: @escaping (Result<Mz3SpeedToggleProtocol.State, Error>) -> Void
    ) {
        exchangeMz3SpeedToggle(target: unlocked, completion: completion)
    }

    /// 写入后等待 150 ms 再回读确认，与上游 `exchangeMz3SpeedUnlock` 一致。
    private func exchangeMz3SpeedToggle(
        target: Bool?,
        completion: @escaping (Result<Mz3SpeedToggleProtocol.State, Error>) -> Void
    ) {
        stateQueue.async {
            guard self.authenticated else {
                completion(.failure(Failure.message("车辆尚未完成 Encryption2 认证")))
                return
            }
            guard !self.otaInProgress, self.pending == nil else {
                completion(.failure(Failure.message("已有固件或诊断操作正在执行")))
                return
            }
            let readStep = {
                self.performRequest(
                    plain: Mz3SpeedToggleProtocol.readRequest(),
                    initial: false,
                    predicate: Mz3SpeedToggleProtocol.isReadReply,
                    timeout: 3
                ) { result in
                    switch result {
                    case .success(let reply):
                        do {
                            completion(.success(try Mz3SpeedToggleProtocol.readState(reply)))
                        } catch {
                            completion(.failure(error))
                        }
                    case .failure(let error):
                        completion(.failure(error))
                    }
                }
            }
            guard let target else {
                readStep()
                return
            }
            self.performRequest(
                plain: Mz3SpeedToggleProtocol.writeRequest(unlock: target),
                initial: false,
                predicate: Mz3SpeedToggleProtocol.isWriteAck,
                timeout: 3
            ) { result in
                switch result {
                case .failure(let error):
                    completion(.failure(error))
                case .success:
                    self.stateQueue.asyncAfter(deadline: .now() + 0.15, execute: readStep)
                }
            }
        }
    }

    public func startDisOta(
        firmware: [UInt8],
        f90mProfile: Bool = false,
        listener otaListener: DisOtaListener,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        guard isAuthenticated else {
            completion(.failure(Failure.message("车辆尚未完成 Encryption2 认证")))
            return
        }
        guard !isOtaInProgress else {
            completion(.failure(Failure.message("已有 OTA 或诊断操作正在执行")))
            return
        }
        guard !firmware.isEmpty else {
            completion(.failure(Failure.message("DIS 固件为空")))
            return
        }
        let mtu = currentMtu()
        let serialValue = stateQueue.sync { self.serial }
        stateQueue.async { self.otaInProgress = true }
        workQueue.async {
            do {
                try self.runDisOta(firmware: firmware,
                                   plan: DisOtaPlan(firmware: firmware, mtu: mtu,
                                                    f90mProfile: f90mProfile, serial: serialValue),
                                   listener: otaListener)
                self.stateQueue.async { self.otaInProgress = false }
                completion(.success(()))
            } catch {
                self.stateQueue.async { self.otaInProgress = false }
                completion(.failure(error))
            }
        }
    }

    /// 协商后的 ATT MTU。iOS 只能从写长度反推：写长度 + 3。
    private func currentMtu() -> Int {
        guard let peripheral else { return 23 }
        return max(23, peripheral.maximumWriteValueLength(for: writeType) + 3)
    }

    public func startTftOta(
        firmware: [UInt8],
        listener otaListener: TftOtaListener,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        guard isAuthenticated else {
            completion(.failure(Failure.message("车辆尚未完成 Encryption2 认证")))
            return
        }
        guard !isOtaInProgress else {
            completion(.failure(Failure.message("已有固件操作正在执行")))
            return
        }
        guard !firmware.isEmpty else {
            completion(.failure(Failure.message("TFT 固件为空")))
            return
        }
        stateQueue.async { self.otaInProgress = true }
        workQueue.async {
            do {
                try self.runTftOta(firmware: firmware, listener: otaListener)
                self.stateQueue.async { self.otaInProgress = false }
                completion(.success(()))
            } catch {
                self.stateQueue.async { self.otaInProgress = false }
                completion(.failure(error))
            }
        }
    }

    private func runDisOta(firmware: [UInt8], plan: DisOtaPlan, listener: DisOtaListener) throws {
        let crc = NinebotFrames.iapCRC(firmware)
        let packetCount = plan.packetCount
        listener.onStage("DIS OTA：\(plan.modeLabel)，size=\(firmware.count)，packets=\(packetCount)")

        let begin = try iapRequest(
            board: NinebotFrames.boardDIS,
            command: NinebotFrames.cmdIAPBegin,
            index: 0,
            data: NinebotFrames.intLE(firmware.count),
            timeout: NinebotFrames.disBeginTimeout,
            stage: "DIS IAP BEGIN",
            minimumAckIndex: -1
        )
        try requireIapSuccess(begin, stage: "DIS IAP BEGIN")

        var packetIndex = 0
        var retryCount = 0
        while packetIndex < packetCount {
            let chunk = plan.packet(packetIndex)

            let response = try iapRequest(
                board: NinebotFrames.boardDIS,
                command: NinebotFrames.cmdIAPWrite,
                index: UInt8(packetIndex & 0xFF),
                data: chunk,
                timeout: NinebotFrames.disWriteTimeout,
                stage: "DIS IAP WRITE \(packetIndex + 1)",
                minimumAckIndex: -1
            )
            let status = response[6]
            if status == 5, retryCount < 3 {
                retryCount += 1
                listener.onStage("DIS 请求重传，第 \(packetIndex + 1) 包，重试 \(retryCount)/3")
                continue
            }
            if status != 0 {
                throw Failure.message("DIS IAP WRITE 失败，status=\(status)，packet=\(packetIndex + 1)/\(packetCount)")
            }
            retryCount = 0
            let completed = packetIndex + 1
            let percent = min(99, completed * 100 / packetCount)
            listener.onProgress(percent: percent, packetIndex: completed, packetCount: packetCount)
            packetIndex += 1
        }

        listener.onStage(String(format: "DIS 分包完成，发送 IAP CRC 0x%08X", crc))
        let crcResponse = try iapRequest(
            board: NinebotFrames.boardDIS,
            command: NinebotFrames.cmdIAPCRC,
            index: 0,
            data: NinebotFrames.crcBytes(crc),
            timeout: NinebotFrames.disCRCTimeout,
            stage: "DIS IAP CRC",
            minimumAckIndex: -1
        )
        try requireIapSuccess(crcResponse, stage: "DIS IAP CRC")

        listener.onStage("DIS IAP CRC 成功，发送 IAP RESET")
        try sendNoWait(NinebotFrames.boardPlainFrame(
            board: NinebotFrames.boardDIS,
            command: NinebotFrames.cmdIAPReset,
            index: 0,
            data: []
        ))
        Thread.sleep(forTimeInterval: NinebotFrames.iapResetSettle)
        listener.onProgress(percent: 100, packetIndex: packetCount, packetCount: packetCount)
        listener.onStage("DIS OTA 完成；若蓝牙断开，等待仪表重启")
    }

    private func runTftOta(firmware: [UInt8], listener: TftOtaListener) throws {
        let crc = NinebotFrames.iapCRC(firmware)
        let beginPayload = NinebotFrames.intLE(firmware.count) + MD5Bridge.hash(firmware)
        let packetCount = (firmware.count + NinebotFrames.tftIAPLength - 1) / NinebotFrames.tftIAPLength

        listener.onStage("TFT OTA：trans_mode=5，IAP BEGIN，size=\(firmware.count)")
        let beginResponse = try iapRequest(
            board: NinebotFrames.boardTFT,
            command: NinebotFrames.cmdIAPBegin,
            index: 0,
            data: beginPayload,
            timeout: NinebotFrames.tftBeginTimeout,
            stage: "TFT IAP BEGIN",
            minimumAckIndex: -1
        )
        try requireIapSuccess(beginResponse, stage: "TFT IAP BEGIN")

        let beginData = NinebotFrames.iapPayload(beginResponse)
        let newProtocol = beginData.count >= 3
        let responsePacketCount = newProtocol ? NinebotFrames.readUnsignedShortLE(beginData, 1) : 0
        var resumeIndex = 0
        if newProtocol, beginData.count >= 7, (beginData[6] & 0x80) == 0 {
            resumeIndex = NinebotFrames.readIntLE(beginData, 3)
        }

        var packetIndex = resumeIndex > 0 ? resumeIndex + 1 : 0
        guard packetIndex >= 0, packetIndex <= packetCount else {
            throw Failure.message("TFT 断点索引非法：\(resumeIndex)/\(packetCount)")
        }
        listener.onStage("TFT IAP BEGIN 成功；responsePackCount=\(responsePacketCount)，resumeIndex=\(resumeIndex)，共 \(packetCount) 包")

        var retryCount = 0
        var lastPercent = -1
        while packetIndex < packetCount {
            let offset = packetIndex * NinebotFrames.tftIAPLength
            let length = min(NinebotFrames.tftIAPLength, firmware.count - offset)
            let chunk = Array(firmware[offset..<(offset + length)])

            let needResponse = !newProtocol
                || responsePacketCount == 0
                || (packetIndex + 1) % responsePacketCount == 0
                || packetIndex == packetCount - 1
            let indexField: UInt8 = !newProtocol
                ? UInt8(packetIndex & 0xFF)
                : (responsePacketCount > 0 ? UInt8(packetIndex % responsePacketCount) : 0)

            var ackStatus: UInt8 = 0
            var acknowledgedIndex = packetIndex

            if needResponse {
                let minimumAckIndex = newProtocol && responsePacketCount > 0
                    ? max(0, packetIndex - responsePacketCount + 1)
                    : packetIndex
                let response = try iapRequest(
                    board: NinebotFrames.boardTFT,
                    command: NinebotFrames.cmdIAPWrite,
                    index: indexField,
                    data: chunk,
                    timeout: NinebotFrames.tftWriteTimeout,
                    stage: "TFT IAP WRITE \(packetIndex)",
                    minimumAckIndex: minimumAckIndex
                )
                ackStatus = response[6]
                let responseData = NinebotFrames.iapPayload(response)
                if responseData.count >= 4 {
                    acknowledgedIndex = NinebotFrames.readIntLE(responseData, 0)
                }
            } else {
                try sendNoWait(NinebotFrames.boardPlainFrame(
                    board: NinebotFrames.boardTFT,
                    command: NinebotFrames.cmdIAPWrite,
                    index: indexField,
                    data: chunk
                ))
            }

            if ackStatus == 5, retryCount < 3 {
                retryCount += 1
                packetIndex = (acknowledgedIndex >= 0 && acknowledgedIndex < packetCount)
                    ? acknowledgedIndex + 1
                    : packetIndex + 1
                listener.onStage("TFT 请求重传；已重试 \(retryCount)/3，从包 \(packetIndex) 继续")
                continue
            }
            if ackStatus != 0 {
                throw Failure.message("TFT IAP WRITE 失败，status=\(ackStatus)，packet=\(packetIndex)")
            }
            retryCount = 0
            packetIndex += 1
            let percent = min(99, packetIndex * 100 / packetCount)
            if percent != lastPercent || packetIndex == packetCount {
                listener.onProgress(percent: percent, packetIndex: packetIndex, packetCount: packetCount)
                lastPercent = percent
            }
            if packetIndex < packetCount {
                Thread.sleep(forTimeInterval: NinebotFrames.tftSmallPacketInterval)
            }
        }

        listener.onStage(String(format: "TFT 分包完成，发送 IAP CRC 0x%08X", crc))
        let crcResponse = try iapRequest(
            board: NinebotFrames.boardTFT,
            command: NinebotFrames.cmdIAPCRC,
            index: 0,
            data: NinebotFrames.crcBytes(crc),
            timeout: NinebotFrames.tftCRCTimeout,
            stage: "TFT IAP CRC",
            minimumAckIndex: -1
        )
        try requireIapSuccess(crcResponse, stage: "TFT IAP CRC")

        listener.onStage("TFT IAP CRC 成功，发送 IAP RESET")
        try sendNoWait(NinebotFrames.boardPlainFrame(
            board: NinebotFrames.boardTFT,
            command: NinebotFrames.cmdIAPReset,
            index: 0,
            data: []
        ))
        Thread.sleep(forTimeInterval: NinebotFrames.iapResetSettle)
        listener.onProgress(percent: 100, packetIndex: packetCount, packetCount: packetCount)
        listener.onStage("TFT OTA 完成；若蓝牙断开，等待仪表重启")
    }

    // MARK: - Experimental firmware readback probe (spike)

    /// Iteration 2 of the experimental probe: register reads only (positive
    /// controls 0x33/0xB1 + 0x00–0x3F sweep). Never sends IAP BEGIN/WRITE/
    /// CRC/RESET (BEGIN may erase the flash app region); 0x0B proven ignored
    /// in app mode. A step timeout is an expected outcome and does not drop
    /// the connection.
    public func probeDisFirmwareReadback(
        listener probeListener: ReadbackProbeListener,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        guard isAuthenticated else {
            completion(.failure(Failure.message("车辆尚未完成 Encryption2 认证")))
            return
        }
        guard !isOtaInProgress else {
            completion(.failure(Failure.message("已有 OTA 或诊断操作正在执行")))
            return
        }
        stateQueue.async { self.otaInProgress = true }
        workQueue.async {
            let steps = NinebotFrames.disReadbackProbeSteps()
            probeListener.onProbeStage("DIS 固件读回探测（实验·迭代2）：共 \(steps.count) 步寄存器读（含阳性对照 0x33/0xB1），只发读形态帧，不发送 IAP BEGIN/WRITE/CRC/RESET")
            var responded = 0
            var withData = [String]()
            for (index, step) in steps.enumerated() {
                guard self.isAuthenticated else {
                    probeListener.onProbeStage("连接已断开，探测中止（完成 \(index)/\(steps.count) 步）")
                    break
                }
                probeListener.onProbeStage("步骤 \(index + 1)/\(steps.count) \(step.name) 发送 \(Self.hexDump(step.plain))")
                do {
                    let response = try self.perform(StateRequest(
                        plain: step.plain,
                        initial: false,
                        predicate: { NinebotFrames.isReadbackProbeResponse($0, index: step.index) },
                        timeout: NinebotFrames.probeTimeout,
                        interim: { frame in
                            probeListener.onProbeStage("步骤 \(index + 1) 收到非匹配帧 \(Self.hexDump(frame))")
                        },
                        timeoutDisconnects: false
                    ))
                    responded += 1
                    let payload = NinebotFrames.iapPayload(response)
                    if !payload.isEmpty {
                        withData.append(String(format: "0x%02X(%dB)", step.index, payload.count))
                    }
                    probeListener.onProbeStage("步骤 \(index + 1) 响应 cmd=\(response[5]) payload=\(payload.count)B 原始帧 \(Self.hexDump(response))")
                } catch {
                    probeListener.onProbeStage("步骤 \(index + 1) 无有效响应：\(error.localizedDescription)")
                }
                probeListener.onProbeProgress(stepIndex: index + 1, stepCount: steps.count)
                Thread.sleep(forTimeInterval: 0.15)
            }
            let dataSummary = withData.isEmpty ? "无" : withData.joined(separator: " ")
            probeListener.onProbeStage("探测结束：\(responded)/\(steps.count) 步有响应；有载荷寄存器：\(dataSummary)；原始帧已写入报告，可分享用于分析")
            self.stateQueue.async { self.otaInProgress = false }
            completion(.success(()))
        }
    }

    private static func hexDump(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Request machinery

    private struct StateRequest {
        let plain: [UInt8]
        let initial: Bool
        let predicate: ([UInt8]) -> Bool
        let timeout: TimeInterval
        var interim: (([UInt8]) -> Void)?
        /// OTA/handshake timeouts are fatal (disconnect); the experimental
        /// readback probe treats a timeout as a normal "no response" result.
        var timeoutDisconnects = true
    }

    private final class PendingBox {
        let completion: (Result<[UInt8], Error>) -> Void
        let predicate: ([UInt8]) -> Bool
        var interim: (([UInt8]) -> Void)?

        init(completion: @escaping (Result<[UInt8], Error>) -> Void, predicate: @escaping ([UInt8]) -> Bool) {
            self.completion = completion
            self.predicate = predicate
        }
    }

    private func performRequest(
        plain: [UInt8],
        initial: Bool,
        predicate: @escaping ([UInt8]) -> Bool,
        timeout: TimeInterval,
        interim: (([UInt8]) -> Void)? = nil,
        timeoutDisconnects: Bool = true,
        completion: @escaping (Result<[UInt8], Error>) -> Void
    ) {
        stateQueue.async {
            guard self.pending == nil else {
                completion(.failure(Failure.message("上一条 BLE 请求尚未完成")))
                return
            }
            let id = self.nextPendingID
            self.nextPendingID += 1
            let box = PendingBox(completion: completion, predicate: predicate)
            box.interim = interim
            self.pending = Pending(id: id, initial: initial, box: box)

            do {
                if initial {
                    try self.sendInitialLocked(plain)
                } else {
                    try self.sendEncryptedLocked(plain)
                }
            } catch {
                self.pending = nil
                completion(.failure(error))
                return
            }

            self.stateQueue.asyncAfter(deadline: .now() + timeout) {
                guard let pending = self.pending, pending.id == id else { return }
                self.pending = nil
                pending.box.completion(.failure(Failure.timeout))
                guard timeoutDisconnects else { return }
                self.authenticated = false
                self.dispatchFailure("车辆响应超时，已断开连接")
            }
        }
    }

    private func perform(_ request: StateRequest) throws -> [UInt8] {
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResultBox()
        performRequest(
            plain: request.plain,
            initial: request.initial,
            predicate: request.predicate,
            timeout: request.timeout,
            interim: request.interim,
            timeoutDisconnects: request.timeoutDisconnects
        ) { result in
            box.set(result)
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + request.timeout + 2) == .timedOut {
            throw Failure.timeout
        }
        guard let result = box.get() else { throw Failure.timeout }
        return try result.get()
    }

    private struct Pending {
        let id: Int
        let initial: Bool
        let box: PendingBox
    }

    private func dispatchLocked(_ wire: [UInt8]) {
        guard let pending, let encryption else { return }
        do {
            let plain: [UInt8]
            if pending.initial {
                plain = try encryption.decryptInitial(wire)
            } else {
                let decoded = try encryption.decryptFrame(wire)
                guard decoded.valid else {
                    throw Failure.message("车辆响应 MAC 校验失败")
                }
                guard decoded.counter > highestReceived else { return }
                highestReceived = decoded.counter
                counter = max(counter, decoded.counter + 1)
                plain = decoded.plain
            }
            guard plain.count >= 7, plain.count == Int(plain[2]) + 7 else {
                throw Failure.message("车辆响应长度字段不一致")
            }
            if pending.box.predicate(plain) {
                self.pending = nil
                pending.box.completion(.success(plain))
            } else if let interim = pending.box.interim {
                interim(plain)
            }
        } catch {
            self.pending = nil
            pending.box.completion(.failure(error))
        }
    }

    private func failPendingLocked(_ error: Error) {
        guard let pending else { return }
        self.pending = nil
        pending.box.completion(.failure(error))
    }

    // MARK: - Sending

    private func sendInitialLocked(_ plain: [UInt8]) throws {
        guard let encryption else { throw Failure.message("Encryption2 未初始化") }
        let wire = try encryption.encryptInitial(plain)
        try writeWire(wire, wait: 1.5)
    }

    private func sendEncryptedLocked(_ plain: [UInt8]) throws {
        guard let encryption else { throw Failure.message("Encryption2 未初始化") }
        let value = counter
        guard value <= 0xFFFF else { throw Failure.message("Encryption2 计数器已用尽") }
        counter += 1
        let wire = try encryption.encryptFrame(counter: value, plainFrame: plain)
        try writeWire(wire, wait: 1.5)
    }

    private func sendEncryptedNoWait(_ plain: [UInt8], wait: TimeInterval) throws {
        try stateQueue.sync {
            guard let encryption else { throw Failure.message("Encryption2 未初始化") }
            let value = counter
            guard value <= 0xFFFF else { throw Failure.message("Encryption2 计数器已用尽") }
            counter += 1
            let wire = try encryption.encryptFrame(counter: value, plainFrame: plain)
            try self.writeWire(wire, wait: wait)
        }
    }

    private func sendNoWait(_ plain: [UInt8]) throws {
        try sendEncryptedNoWait(plain, wait: NinebotFrames.iapGattCallbackWait)
    }

    /// Chunked write on `writeQueue`; the CoreBluetooth callbacks arrive on
    /// `cbQueue`, so the semaphores below cannot deadlock.
    private func writeWire(_ wire: [UInt8], wait: TimeInterval) throws {
        try writeQueue.sync {
            guard let peripheral, let tx else {
                throw Failure.message("蓝牙写入通道不可用")
            }
            let maxLength = max(1, peripheral.maximumWriteValueLength(for: writeType))
            var offset = 0
            while offset < wire.count {
                let count = min(maxLength, wire.count - offset)
                let chunk = Data(wire[offset..<(offset + count)])
                offset += count

                let semaphore = DispatchSemaphore(value: 0)
                writeLock.lock()
                writeCompletion = { semaphore.signal() }
                writeLock.unlock()
                peripheral.writeValue(chunk, for: tx, type: writeType)
                let timeout = writeType == .withoutResponse ? NinebotFrames.iapGattCallbackWait : max(wait, 1.5)
                if semaphore.wait(timeout: .now() + timeout) == .timedOut, writeType == .withResponse {
                    writeLock.lock(); writeCompletion = nil; writeLock.unlock()
                    throw Failure.timeout
                }
                writeLock.lock(); writeCompletion = nil; writeLock.unlock()
            }
        }
    }

    // MARK: - Helpers

    private func iapRequest(
        board: UInt8,
        command: UInt8,
        index: UInt8,
        data: [UInt8],
        timeout: TimeInterval,
        stage: String,
        minimumAckIndex: Int
    ) throws -> [UInt8] {
        let plain = NinebotFrames.boardPlainFrame(board: board, command: command, index: index, data: data)
        do {
            return try perform(StateRequest(
                plain: plain,
                initial: false,
                predicate: { frame in
                    guard frame.count >= 7 else { return false }
                    return frame[3] == board
                        && frame[4] == NinebotFrames.protocol2BTID
                        && NinebotFrames.isIAPAckCommand(frame[5])
                        && NinebotFrames.isMatchingIAPAck(frame, minimumAckIndex: minimumAckIndex)
                },
                timeout: timeout
            ))
        } catch {
            throw Failure.message("\(stage) 失败：\(error.localizedDescription)")
        }
    }

    private func requireIapSuccess(_ response: [UInt8], stage: String) throws {
        guard response.count >= 7 else { throw Failure.message("\(stage) 应答过短") }
        let status = response[6]
        guard status == 0 else {
            throw Failure.message("\(stage) 被设备拒绝，status=\(status)")
        }
    }

    private func dispatchFailure(_ message: String) {
        listener?.onLog(message)
        disconnect()
        listener?.onDisconnected(message)
    }

    private final class ResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Result<[UInt8], Error>?

        func set(_ result: Result<[UInt8], Error>) {
            lock.lock(); value = result; lock.unlock()
        }

        func get() -> Result<[UInt8], Error>? {
            lock.lock(); defer { lock.unlock() }; return value
        }
    }
}

// MARK: - CoreBluetooth

extension VehicleBleClient: CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        poweredOn = central.state == .poweredOn
        switch central.state {
        case .poweredOn: listener?.onLog("蓝牙已就绪")
        case .unauthorized: listener?.onStatus("蓝牙权限被拒绝，请在系统设置中允许")
        case .poweredOff: listener?.onStatus("请先开启系统蓝牙")
        case .unsupported: listener?.onStatus("此设备不支持 BLE")
        default: listener?.onStatus("蓝牙状态异常")
        }
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        rebuildingPeripheral = nil
        rebuildReconnectScheduled = false
        ownedLinkIdentifier = peripheral.identifier
        listener?.onStatus("GATT 已连接，正在发现服务…")
        peripheral.delegate = self
        peripheral.discoverServices([
            VehicleBleClient.serviceNordic,
            VehicleBleClient.serviceNinebot
        ])
    }

    public func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        dispatchFailure("GATT 连接失败：\(error?.localizedDescription ?? "未知错误")")
    }

    public func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        tx = nil
        rx = nil
        self.peripheral = nil
        ownedLinkIdentifier = nil
        let reason = error?.localizedDescription ?? "车辆蓝牙已断开"
        // 无论主动还是被动断开，都必须结束在途请求并清空解析器。否则 pending
        // 会一直残留，之后所有操作只会得到「上一条 BLE 请求尚未完成」（issue #2）。
        stateQueue.async {
            self.authenticated = false
            self.failPendingLocked(Failure.message("蓝牙连接已断开：\(reason)"))
            self.parser.reset()
        }
        if rebuildingPeripheral === peripheral {
            // 这次断开是为淘汰残留链路主动发起的，稍后重连，不向 UI 报断开。
            self.peripheral = peripheral
            guard !rebuildReconnectScheduled else { return }
            rebuildReconnectScheduled = true
            cbQueue.asyncAfter(deadline: .now() + 0.6) {
                self.rebuildReconnectScheduled = false
                guard self.rebuildingPeripheral === peripheral else { return }
                self.peripheral = peripheral
                self.central.connect(peripheral, options: nil)
            }
            return
        }
        listener?.onDisconnected(reason)
    }
}

extension VehicleBleClient: CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error {
            dispatchFailure("服务发现失败：\(error.localizedDescription)")
            return
        }
        let services = peripheral.services ?? []
        if let service = services.first(where: { $0.uuid == VehicleBleClient.serviceNordic }) {
            listener?.onLog("匹配 Ninebot service=nordic")
            peripheral.discoverCharacteristics(nil, for: service)
            return
        }
        if let service = services.first(where: { $0.uuid == VehicleBleClient.serviceNinebot }) {
            listener?.onLog("匹配 Ninebot service=vendor")
            peripheral.discoverCharacteristics(nil, for: service)
            return
        }
        dispatchFailure("该设备没有官方 Ninebot GATT 服务；可能是选错 BLE 设备，未发送握手")
    }

    public func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        if let error {
            dispatchFailure("特征发现失败：\(error.localizedDescription)")
            return
        }
        for characteristic in service.characteristics ?? [] {
            if characteristic.uuid == VehicleBleClient.txNordic
                || characteristic.uuid == VehicleBleClient.txNinebot {
                tx = characteristic
                writeType = characteristic.properties.contains(.write) ? .withResponse : .withoutResponse
            }
            if characteristic.uuid == VehicleBleClient.rxNordic
                || characteristic.uuid == VehicleBleClient.rxNinebot {
                rx = characteristic
            }
        }
        guard let rx else {
            dispatchFailure("Ninebot GATT 服务存在，但没有预期的写入/通知特征")
            return
        }
        peripheral.setNotifyValue(true, for: rx)
    }

    public func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        if let error {
            dispatchFailure("启用车辆通知失败：\(error.localizedDescription)")
            return
        }
        guard characteristic.isNotifying else { return }
        listener?.onStatus("蓝牙通道已连接，正在识别车辆…")
        do {
            encryption = try NinebotEncryption2(bluetoothName: deviceName)
        } catch {
            dispatchFailure("Encryption2 初始化失败")
            return
        }
        precomm { result in
            if case .failure(let error) = result {
                self.dispatchFailure(error.localizedDescription)
            }
        }
    }

    public func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard error == nil, let value = characteristic.value else { return }
        let bytes = [UInt8](value)
        stateQueue.async {
            let frames = self.parser.append(bytes)
            for frame in frames {
                self.dispatchLocked(frame)
            }
        }
    }

    public func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        writeLock.lock()
        let completion = writeCompletion
        writeCompletion = nil
        writeLock.unlock()
        completion?()
    }
}

/// Bridges the app's MD5 (see `MD5` below) into the TFT begin payload.
private enum MD5Bridge {
    static func hash(_ data: [UInt8]) -> [UInt8] {
        MD5.hash(data)
    }
}
