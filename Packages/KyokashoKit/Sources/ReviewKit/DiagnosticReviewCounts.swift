// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import GRDB

extension ReviewStore {
    /// Toutes les cartes, même suspendues. Un repli en mémoire ou un échec de lecture n'atteste aucun total.
    public func diagnosticCardCount(persistent: Bool) -> Int? {
        guard persistent else { return nil }
        return try? writer.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM card") }
    }
}
