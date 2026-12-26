import Foundation
import GhosttyTheme
import XCTest
@testable import Fantasma

final class ThemeCatalogTests: XCTestCase {
    func testEngineShipsItsThemes() {
        XCTAssertGreaterThan(GhosttyThemeCatalog.allThemes.count, 400)
    }
}
