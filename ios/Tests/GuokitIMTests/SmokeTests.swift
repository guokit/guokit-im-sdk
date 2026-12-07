import XCTest
@testable import GuokitIM

final class SmokeTests: XCTestCase {
    func testVersion() {
        XCTAssertEqual(GuokitIMInfo.version, "0.31.0")
    }
}
