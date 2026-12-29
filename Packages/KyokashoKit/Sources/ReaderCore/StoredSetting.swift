// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Combine
import Foundation

/// Un réglage gardé, suivi par toutes les vues qui le lisent : il ne prévient que si **sa** valeur change.
///
/// Raison d'être (mesures du 29/12/2026) : dès que le nom d'un réglage contient un point, `@AppStorage` de SwiftUI refait la vue à chaque
/// écriture de n'importe quel réglage. Presque tous les nôtres en ont un : tourner une page du Dictionnaire, qui retient l'endroit,
/// redessinait plusieurs fois l'accueil caché dessous (0,3 s à chaque fois). Voir `AppStorage` dans l'app.
///
/// À créer et à lire sur le fil principal. Une écriture faite sur un autre fil est annoncée ensuite, sur le fil principal.
public final class StoredSetting: ObservableObject {
    private static var known: [String: StoredSetting] = [:]
    private static let listener = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { _ in
        if Thread.isMainThread { refreshAll() } else { DispatchQueue.main.async(execute: refreshAll) }
    }

    private static func refreshAll() { known.values.forEach { $0.refresh() } }

    /// Le même objet pour toutes les vues d'un réglage ; gardé jusqu'à la fin, il n'y en a que quelques dizaines.
    public static func named(_ key: String) -> StoredSetting {
        assert(Thread.isMainThread)
        _ = listener
        if let setting = known[key] { return setting }
        let setting = StoredSetting(key)
        known[key] = setting
        return setting
    }

    private let key: String
    private var announced: NSObject?

    private init(_ key: String) {
        self.key = key
        announced = UserDefaults.standard.object(forKey: key) as? NSObject
    }

    /// Toujours relu : jamais une valeur d'avance ni de retard sur `UserDefaults`.
    public var value: Any? {
        get { UserDefaults.standard.object(forKey: key) }
        set {
            UserDefaults.standard.set(newValue, forKey: key)
            // Sur un autre fil, `listener` s'en charge, sur le fil principal : une vue ne se prévient pas d'ailleurs.
            if Thread.isMainThread { refresh() }
        }
    }

    private func refresh() {
        let current = UserDefaults.standard.object(forKey: key) as? NSObject
        guard current != announced else { return }
        announced = current
        objectWillChange.send()
    }
}
