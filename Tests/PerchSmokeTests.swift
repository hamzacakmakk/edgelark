import XCTest
@testable import Perch

/// Test hedefinin ayakta olduğunu doğrulayan asgari test. Gerçek testler
/// alt sistem başına ayrı dosyalarda yaşar.
final class PerchSmokeTests: XCTestCase {
    func testZoneCatalogHasEightEntries() {
        XCTAssertEqual(Zone.all.count, 8)
    }

    func testZoneIDsAreUnique() {
        XCTAssertEqual(Set(Zone.all.map(\.id)).count, Zone.all.count)
    }
}
