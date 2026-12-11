import XCTest
@testable import NinebotDebugCore

final class Mz3SpeedToggleProtocolTests: XCTestCase {
    func testReadFrame() {
        XCTAssertEqual(Mz3SpeedToggleProtocol.readRequest(),
                       [0x5A, 0xA5, 1, 0x3E, 0x01, 0x01, 0xFE, 0x02])
    }

    func testWriteFrames() {
        XCTAssertEqual(Mz3SpeedToggleProtocol.writeRequest(unlock: true),
                       [0x5A, 0xA5, 2, 0x3E, 0x01, 0x02, 0xFE, 0x01, 0x5A])
        XCTAssertEqual(Mz3SpeedToggleProtocol.writeRequest(unlock: false),
                       [0x5A, 0xA5, 2, 0x3E, 0x01, 0x02, 0xFE, 0x00, 0x5A])
    }

    func testReadReplyAndState() throws {
        let unlocked: [UInt8] = [0x5A, 0xA5, 2, 0x01, 0x3E, 0x04, 0xFE, 0x01, 0x5A]
        XCTAssertTrue(Mz3SpeedToggleProtocol.isReadReply(unlocked))
        let state = try Mz3SpeedToggleProtocol.readState(unlocked)
        XCTAssertTrue(state.unlocked)
        XCTAssertEqual(state.rawValue, 0x5A01)

        let locked: [UInt8] = [0x5A, 0xA5, 2, 0x01, 0x3E, 0x04, 0xFE, 0x00, 0x5A]
        XCTAssertFalse(try Mz3SpeedToggleProtocol.readState(locked).unlocked)
    }

    func testWriteAckPredicate() {
        XCTAssertTrue(Mz3SpeedToggleProtocol.isWriteAck(
            [0x5A, 0xA5, 0, 0x01, 0x3E, 0x05, 0xFE]
        ))
        XCTAssertTrue(Mz3SpeedToggleProtocol.isWriteAck(
            [0x5A, 0xA5, 1, 0x01, 0x3E, 0x05, 0x00, 0xFE]
        ))
        XCTAssertFalse(Mz3SpeedToggleProtocol.isWriteAck(
            [0x5A, 0xA5, 0, 0x01, 0x3E, 0x04, 0xFE]
        ))
    }

    func testRejectsInvalidReply() {
        XCTAssertFalse(Mz3SpeedToggleProtocol.isReadReply(
            [0x5A, 0xA5, 2, 0x01, 0x3E, 0x04, 0xFD, 0x01, 0x5A]
        ))
        XCTAssertThrowsError(try Mz3SpeedToggleProtocol.readState(
            [0x5A, 0xA5, 2, 0x01, 0x3E, 0x04, 0xFD, 0x01, 0x5A]
        ))
    }
}
