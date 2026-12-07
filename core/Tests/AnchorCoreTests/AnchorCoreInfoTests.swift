import XCTest
@testable import AnchorCore

final class AnchorCoreInfoTests: XCTestCase {
    func testVersionIsSet() {
        XCTAssertFalse(AnchorCoreInfo.version.isEmpty)
    }
}
