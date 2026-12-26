import XCTest
@testable import NinebotDebugCore

final class DisOtaPlanTests: XCTestCase {
    func testStandardModePadsLastPacket() {
        let plan = DisOtaPlan(firmware: [UInt8](repeating: 0xAB, count: 300),
                              mtu: 100,
                              f90mProfile: false,
                              serial: "0WDA00000000000")
        XCTAssertFalse(plan.isFast)
        XCTAssertFalse(plan.locked)
        XCTAssertEqual(plan.packetCount, 3)
        XCTAssertEqual(plan.packet(0).count, 128)
        XCTAssertEqual(plan.packet(2).count, 128)
        // 末包补零，但原始 44 字节仍在包首。
        XCTAssertEqual(Array(plan.packet(2).prefix(44)), [UInt8](repeating: 0xAB, count: 44))
        XCTAssertEqual(Array(plan.packet(2).suffix(84)), [UInt8](repeating: 0, count: 84))
        XCTAssertEqual(plan.modeLabel, "128B 标准模式")
    }

    func testF90mForcesLockedProfile() {
        let plan = DisOtaPlan(firmware: [UInt8](repeating: 0, count: 512),
                              mtu: 500,
                              f90mProfile: true,
                              serial: nil)
        XCTAssertTrue(plan.locked)
        XCTAssertFalse(plan.isFast)
        XCTAssertEqual(plan.packetCount, 4)
        XCTAssertEqual(plan.modeLabel, "128B 标准模式（F90M 兼容锁定）")
    }

    func testF90mSerialAlsoLocks() {
        let plan = DisOtaPlan(firmware: [UInt8](repeating: 0, count: 512),
                              mtu: 500,
                              f90mProfile: false,
                              serial: "N9DF00000000000")
        XCTAssertTrue(plan.locked)
        XCTAssertFalse(plan.isFast)
    }

    func testFastModeAlignsToSector() {
        // 300 字节在 MTU 充足时走 224 B 快传，且不跨 4096 扇区。
        let plan = DisOtaPlan(firmware: [UInt8](repeating: 0, count: 300),
                              mtu: 247,
                              f90mProfile: false,
                              serial: nil)
        XCTAssertTrue(plan.isFast)
        XCTAssertEqual(plan.packetCount, 2)
        XCTAssertEqual(plan.packet(0).count, 224)
        XCTAssertEqual(plan.packet(1).count, 76)
        XCTAssertEqual(plan.modeLabel, "224B 扇区对齐模式")
    }

    func testFastModeNeverCrossesSector() {
        let plan = DisOtaPlan(firmware: [UInt8](repeating: 0, count: 4096 + 200),
                              mtu: 500,
                              f90mProfile: false,
                              serial: nil)
        var offset = 0
        for index in 0..<plan.packetCount {
            let length = plan.packet(index).count
            XCTAssertEqual(offset % DisOtaPlan.sector + length <= DisOtaPlan.sector, true)
            offset += length
        }
        XCTAssertEqual(offset, 4296)
    }

    func testEmptyFirmwareHasNoPackets() {
        let plan = DisOtaPlan(firmware: [], mtu: 500, f90mProfile: false, serial: nil)
        XCTAssertEqual(plan.packetCount, 0)
    }
}

final class F2ZFirmwareGeneratorTests: XCTestCase {
    private func loadBase() throws -> [UInt8] {
        let path = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ios/NinebotDebug/Resources/\(F2ZFirmwareGenerator.baseAsset)")
        guard let data = try? Data(contentsOf: path) else {
            throw XCTSkip("缺少 F2Z 底包资源：\(path.path)")
        }
        return [UInt8](data)
    }

    func testDefaultConfigMatchesUpstream() throws {
        let base = try loadBase()
        let result = try F2ZFirmwareGenerator.generate(base: base, config: .init())
        XCTAssertEqual(result.bytes.count, F2ZFirmwareGenerator.baseSize + 4)
        XCTAssertEqual(result.sha256, F2ZFirmwareGenerator.defaultEncryptedSha256)
        XCTAssertEqual(result.fileName, "F2Z110MAX_DIS2401_P档呼吸_行车呼吸_单色_版本六.bin")
        XCTAssertEqual(result.summary, "P 档 呼吸 · 行车 呼吸")
    }

    func testParkingSolidChangesHash() throws {
        let base = try loadBase()
        var config = F2ZFirmwareGenerator.Config()
        config.parkingMode = 0
        config.parkingShift = 5
        config.parkingColor = 0x112233
        let result = try F2ZFirmwareGenerator.generate(base: base, config: config)
        XCTAssertNotEqual(result.sha256, F2ZFirmwareGenerator.defaultEncryptedSha256)
        XCTAssertEqual(result.summary, "P 档 常亮 · 行车 呼吸")
    }

    func testRunningDisabled() throws {
        let base = try loadBase()
        var config = F2ZFirmwareGenerator.Config()
        config.runningEnabled = false
        let result = try F2ZFirmwareGenerator.generate(base: base, config: config)
        XCTAssertEqual(result.summary, "P 档 呼吸 · 行车 已关闭")
        XCTAssertEqual(result.fileName, "F2Z110MAX_DIS2401_P档呼吸_行车已关闭_单色_版本六.bin")
    }

    func testRejectsInvalidConfig() throws {
        let base = try loadBase()
        var badMode = F2ZFirmwareGenerator.Config()
        badMode.parkingMode = 1
        XCTAssertThrowsError(try F2ZFirmwareGenerator.generate(base: base, config: badMode))

        var badShift = F2ZFirmwareGenerator.Config()
        badShift.runningShift = 9
        XCTAssertThrowsError(try F2ZFirmwareGenerator.generate(base: base, config: badShift))

        var badColor = F2ZFirmwareGenerator.Config()
        badColor.parkingColor = 0x1FF_0000
        XCTAssertThrowsError(try F2ZFirmwareGenerator.generate(base: base, config: badColor))
    }

    func testRejectsWrongBase() {
        XCTAssertThrowsError(try F2ZFirmwareGenerator.generate(base: [0, 1, 2], config: .init()))
        let fake = [UInt8](repeating: 0, count: F2ZFirmwareGenerator.baseSize)
        XCTAssertThrowsError(try F2ZFirmwareGenerator.generate(base: fake, config: .init()))
    }
}
