// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// Valeur qu'un réglage peut garder telle quelle.
protocol PlainSetting {}
extension Bool: PlainSetting {}
extension Int: PlainSetting {}
extension Double: PlainSetting {}
extension String: PlainSetting {}

/// `@AppStorage` de l'app : même nom exprès (dans ce module, c'est lui que Swift prend) et même usage que celui de SwiftUI, qui refait la
/// vue à chaque réglage écrit, n'importe lequel (voir `StoredSetting`). Ici, elle ne se refait que si sa valeur change.
@propertyWrapper
struct AppStorage<Value>: DynamicProperty {
    @ObservedObject private var setting: StoredSetting
    private let fallback: Value
    private let read: (Any) -> Value?
    private let plain: (Value) -> Any

    var wrappedValue: Value {
        get { setting.value.flatMap(read) ?? fallback }
        nonmutating set { setting.value = plain(newValue) }
    }

    var projectedValue: Binding<Value> {
        Binding(get: { wrappedValue }, set: { value, transaction in withTransaction(transaction) { wrappedValue = value } })
    }
}

extension AppStorage where Value: PlainSetting {
    init(wrappedValue: Value, _ key: String) {
        self.init(setting: .named(key), fallback: wrappedValue, read: { $0 as? Value }, plain: { $0 })
    }
}

extension AppStorage where Value: RawRepresentable, Value.RawValue: PlainSetting {
    init(wrappedValue: Value, _ key: String) {
        self.init(setting: .named(key), fallback: wrappedValue, read: { ($0 as? Value.RawValue).flatMap(Value.init(rawValue:)) }, plain: { $0.rawValue })
    }
}
