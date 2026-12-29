import XCTest

final class OwnInputTests: XCTestCase {
    private let keyboard = OwnInput.Device(name: "Keyboard", transport: "USB", usages: [[1, 6], [12, 1]])
    private let mouse = OwnInput.Device(name: "Mouse", transport: "Bluetooth Low Energy", usages: [[1, 2]])
    private let powerButton = OwnInput.Device(name: "?", transport: nil, usages: [[1, 6]])
    private let virtual = OwnInput.Device(name: "Virtual", transport: "Virtual", usages: [[1, 6]])
    private let headset = OwnInput.Device(name: "Headset", transport: "Audio", usages: [[12, 1]])

    func testHeadlessMac() {
        XCTAssertTrue(OwnInput.isMissing(kind: "Mac mini", devices: []))
        XCTAssertTrue(OwnInput.isMissing(kind: "Mac mini", devices: [powerButton, virtual, headset]))
    }

    func testMacWithItsOwn() {
        XCTAssertFalse(OwnInput.isMissing(kind: "Mac mini", devices: [powerButton, keyboard]))
        XCTAssertFalse(OwnInput.isMissing(kind: "Mac mini", devices: [mouse]))
        XCTAssertFalse(OwnInput.isMissing(kind: "MacBook Pro", devices: []))
    }

    /// The bit older Macs ignore, among the ones they read.
    func testNoInputCapability() {
        let sent = Wire.Capabilities([.files, .swap, .backups, .noInput])
        XCTAssertEqual(sent.rawValue, 64 | 8 | 512 | 2048)
        XCTAssertFalse(Wire.Capabilities([.files, .swap, .backups]).contains(.noInput))
    }
}
