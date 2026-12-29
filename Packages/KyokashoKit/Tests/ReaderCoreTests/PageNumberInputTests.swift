// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import XCTest

final class PageNumberInputTests: XCTestCase {
    func testTypedPageNumber() {
        XCTAssertEqual(PageNumberInput.value("12", in: 1...300), 12)
        XCTAssertEqual(PageNumberInput.value(" １２ ", in: 1...300), 12)
        XCTAssertEqual(PageNumberInput.value("0", in: 1...300), 1)
        XCTAssertEqual(PageNumberInput.value("999", in: 5...300), 300)
        XCTAssertEqual(PageNumberInput.value("2", in: 5...300), 5)
        XCTAssertEqual(PageNumberInput.value("99999999999999999999999", in: 1...300), 300)
        for text in ["", " ", "-3", "1.5", "a", "十二"] { XCTAssertNil(PageNumberInput.value(text, in: 1...300), text) }
    }
}
