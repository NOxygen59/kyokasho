// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Combine
import XCTest
@testable import ReaderCore

final class StoredSettingTests: XCTestCase {
    private let key = "test.réglage-\(UUID().uuidString)", other = "test.autre-\(UUID().uuidString)"
    private var count = 0
    private var watch: AnyCancellable?

    override func setUp() { watch = StoredSetting.named(key).objectWillChange.sink { [unowned self] in count += 1 } }
    override func tearDown() { [key, other].forEach(UserDefaults.standard.removeObject) }

    private func settle() {
        let done = expectation(description: "fil principal")
        DispatchQueue.main.async { DispatchQueue.main.async { done.fulfill() } }
        wait(for: [done], timeout: 2)
    }

    /// Le défaut d'`@AppStorage` : un autre réglage écrit, et la vue se refaisait.
    func testAnotherSettingChangesNothing() {
        UserDefaults.standard.set(1, forKey: other)
        settle()
        XCTAssertEqual(count, 0)
    }

    func testOwnChangesAreToldOnce() {
        let setting = StoredSetting.named(key)
        setting.value = true
        settle()
        XCTAssertEqual(count, 1)
        UserDefaults.standard.set(true, forKey: key) // même valeur
        settle()
        XCTAssertEqual(count, 1)
        UserDefaults.standard.removeObject(forKey: key) // écrit ailleurs que par la vue
        settle()
        XCTAssertEqual(count, 2)
        XCTAssertNil(setting.value)
    }

    func testWriteFromAnotherThreadIsToldOnTheMainOne() {
        let written = expectation(description: "écrit")
        DispatchQueue.global().async { [key] in UserDefaults.standard.set("x", forKey: key); written.fulfill() }
        wait(for: [written], timeout: 2)
        settle()
        XCTAssertEqual(count, 1)
        XCTAssertEqual(StoredSetting.named(key).value as? String, "x")
    }
}
