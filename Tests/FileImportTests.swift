import XCTest

@MainActor
final class FileImportTests: XCTestCase {
    func testMissingPresenterFinishesWithoutOpeningAPicker() {
        var cancellations = 0
        TunnelFileImporter.beginImport(
            on: nil as Int?,
            present: { _ in XCTFail("No active presenter") },
            cancel: { cancellations += 1 }
        )
        XCTAssertEqual(cancellations, 1)
    }

    func testAvailablePresenterOpensThePickerOnce() {
        var presentations = 0
        TunnelFileImporter.beginImport(
            on: 1,
            present: { presentations += $0 },
            cancel: { XCTFail("The presenter is available") }
        )
        XCTAssertEqual(presentations, 1)
    }
}
