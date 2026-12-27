import XCTest
@testable import Edgelark

/// Test hedefinin ayakta olduğunu doğrulayan asgari test. Gerçek testler
/// alt sistem başına ayrı dosyalarda yaşar.
///
/// Sınıf `nonisolated`: varsayılan MainActor izolasyonu `XCTestCase`'in
/// nonisolated init'leriyle çakışıyor. Üyeler tek tek `@MainActor` işaretlenir.
nonisolated final class EdgelarkSmokeTests: XCTestCase {
    @MainActor
    func testZoneCatalogHasEightEntries() {
        XCTAssertEqual(Zone.all.count, 8)
    }

    @MainActor
    func testZoneIDsAreUnique() {
        XCTAssertEqual(Set(Zone.all.map(\.id)).count, Zone.all.count)
    }
}
