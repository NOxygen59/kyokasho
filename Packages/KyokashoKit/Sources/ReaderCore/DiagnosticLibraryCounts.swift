// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import GRDB

extension AppDatabase {
    /// Totaux de la base déjà ouverte, corbeille comprise. Aucun enregistrement ni texte ne sort de SQLite.
    public func diagnosticLibraryCounts(persistent: Bool) -> (documents: Int?, notes: Int?) {
        guard persistent else { return (nil, nil) }
        return (try? writer.read { db in
            (try? Int.fetchOne(db, sql: "SELECT COUNT(*) FROM document"),
             try? Int.fetchOne(db, sql: "SELECT COUNT(*) FROM pageComment"))
        }) ?? (nil, nil)
    }
}
