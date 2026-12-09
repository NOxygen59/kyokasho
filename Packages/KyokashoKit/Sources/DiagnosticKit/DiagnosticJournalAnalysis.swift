// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Analyse d'une coupure, à construire hors du fil principal. Une page ne relit ni ne reparcourt le journal.
public struct DiagnosticJournalAnalysis: Sendable {
    public enum Window: Hashable, Sendable {
        case hour, day
        var duration: TimeInterval { self == .hour ? 3_600 : 86_400 }
    }

    public enum Zone: Hashable, Sendable {
        case known(DiagnosticZone), unrecognized
        private var code: String? {
            if case .known(let zone) = self { return zone.rawValue }
            return nil
        }
        fileprivate static func ordered(_ lhs: Self, _ rhs: Self) -> Bool {
            guard let left = lhs.code else { return false }
            guard let right = rhs.code else { return true }
            return left < right
        }
    }

    public struct Filter: Hashable, Sendable {
        public var level: DiagnosticLevel?
        public var zone: Zone?
        public init(level: DiagnosticLevel? = nil, zone: Zone? = nil) {
            self.level = level
            self.zone = zone
        }
    }

    public struct Row: Identifiable, Sendable {
        public struct ID: Hashable, Sendable {
            public let source: DiagnosticJournalCapture.Source
            public let offset: Int64
        }
        public let id: ID
        public let text: String
        public let previewTruncated: Bool
    }

    public struct Page: Sendable {
        public let rows: [Row]
        public let index: Int
        public let pageCount: Int
    }

    public struct ErrorCount: Identifiable, Equatable, Sendable {
        public let id: Zone
        public let count: Int
    }

    public struct Summary: Sendable {
        public let errors: [ErrorCount]
        public let incomplete: Bool
        /// Lignes retenues dont la date est inconnue : impossibles à situer dans l'une ou l'autre fenêtre.
        public let undated: Int
        /// Lignes datées dans la fenêtre : UTF-8 invalide, niveau manquant ou zone non reconnue.
        public let unclassified: Int
    }

    public struct SessionEvidence: Equatable, Sendable {
        public let detectedAt: Date?
        public let ageSeconds: Int?
        public let memoryMB: Int?
    }

    public enum Session: Equatable, Sendable {
        case none, unknown, launch(SessionEvidence), retained(SessionEvidence)

        /// E2 en mémoire est la seule autorité sur le lancement. Un marqueur illisible n'est pas une interruption.
        public init(launchReport: DiagnosticPreviousSession, retained: SessionEvidence?) {
            switch launchReport {
            case .none: self = retained.map(Self.retained) ?? .none
            case .unknown: self = .unknown
            case .notClosed(let age, let memory, _):
                self = .launch(.init(detectedAt: nil, ageSeconds: age, memoryMB: memory))
            }
        }
    }

    // Bornent l'index sur un fichier fait de lignes minuscules et le coût d'un Text sur une seule ligne gigantesque.
    static let lineLimit = 65_536
    private static let previewBytes = 4_096
    public let revision: UUID
    public let asOf: Date
    public let currentStatus: DiagnosticJournalCapture.Status
    public let previousStatus: DiagnosticJournalCapture.Status
    public let latestSession: SessionEvidence?
    private let all: [Row]
    private let matching: [Filter: [Int]]
    private let hour: Summary
    private let day: Summary

    /// L'ordre physique des fichiers est conservé, même si l'horloge est revenue en arrière.
    public init(_ capture: DiagnosticJournalCapture) throws {
        try self.init(capture, lineLimit: Self.lineLimit)
    }

    init(_ capture: DiagnosticJournalCapture, lineLimit: Int) throws {
        precondition(lineLimit > 0)
        var rows: [Row] = []
        var index: [Filter: [Int]] = [:]
        var latest: SessionEvidence?
        var short = WindowTally(asOf: capture.asOf, duration: Window.hour.duration)
        var long = WindowTally(asOf: capture.asOf, duration: Window.day.duration)
        var lastEventDate: Date?
        let dates = JournalDateParser()

        func consume(_ section: DiagnosticJournalCapture.Section, source: DiagnosticJournalCapture.Source) throws
            -> DiagnosticJournalCapture.Status {
            try Task.checkCancellation()
            guard !section.bytes.isEmpty else { return section.status }
            let bytes = section.bytes
            // Les octets du premier fragment et du dernier append incomplet ne sont jamais analysés.
            guard let lastLF = bytes.lastIndex(of: 10) else { return .truncated }
            let first: Int
            if section.offset == 0 { first = bytes.startIndex }
            else if let firstLF = bytes.firstIndex(of: 10) { first = firstLF + 1 }
            else { return .truncated }
            let end = lastLF + 1
            guard first < end else { return .truncated }

            // Coupe également à une frontière de ligne lorsque le nombre de lignes dépasse le budget d'index.
            var remaining = lineLimit
            var start = first
            for position in (first..<lastLF).reversed() where bytes[position] == 10 {
                remaining -= 1
                if remaining == 0 { start = position + 1; break }
            }
            let truncated = section.status == .truncated || start != first || end != bytes.endIndex
            while start < end {
                try Task.checkCancellation()
                guard let lf = bytes[start..<end].firstIndex(of: 10) else { break }
                let contentEnd = lf > start && bytes[lf - 1] == 13 ? lf - 1 : lf
                let lineBytes = bytes[start..<contentEnd]
                // Validation complète UTF-8 ; n'envoyer à SwiftUI qu'un aperçu borné d'une ligne trop longue.
                let valid = String(bytes: lineBytes, encoding: .utf8)
                let clipped = lineBytes.count > Self.previewBytes
                let text: String
                if let valid, !clipped { text = valid }
                else { text = String(decoding: lineBytes.prefix(Self.previewBytes), as: UTF8.self) }
                let head = JournalHeader(text, dates: dates, validUTF8: valid != nil, previewTruncated: clipped)
                short.add(head, damaged: valid == nil, lastEventDate: lastEventDate)
                long.add(head, damaged: valid == nil, lastEventDate: lastEventDate)
                // Rotation/pertes sont horodatées à l'écriture, alors que l'événement suivant a déjà été émis.
                if !head.controlNote, let date = head.date { lastEventDate = date }
                if let evidence = head.session { latest = evidence }
                let position = rows.count
                rows.append(.init(id: .init(source: source, offset: section.offset + Int64(start)),
                                  text: text, previewTruncated: clipped))
                if let level = head.level, let zone = head.zone {
                    index[.init(level: level), default: []].append(position)
                    index[.init(zone: zone), default: []].append(position)
                    index[.init(level: level, zone: zone), default: []].append(position)
                }
                start = lf + 1
            }
            return truncated ? .truncated : .available
        }

        previousStatus = try consume(capture.previous, source: .previous)
        currentStatus = try consume(capture.current, source: .current)
        func hasGap(_ status: DiagnosticJournalCapture.Status) -> Bool {
            status == .unreadable || status == .truncated || status == .blocked
        }
        let fileGap = hasGap(previousStatus) || hasGap(currentStatus) || currentStatus == .absent
        hour = short.summary(fileGap: fileGap, previousAbsent: previousStatus == .absent || previousStatus == .empty)
        day = long.summary(fileGap: fileGap, previousAbsent: previousStatus == .absent || previousStatus == .empty)
        all = rows
        matching = index
        latestSession = latest
        revision = capture.revision
        asOf = capture.asOf
    }

    public func summary(_ window: Window) -> Summary { window == .hour ? hour : day }

    /// La première page est la plus récente ; les lignes d'une page restent ordonnées d'ancien à récent.
    public func page(filter: Filter = .init(), index: Int = 0, size: Int = 200) -> Page {
        precondition(size > 0)
        let positions = filter == Filter() ? nil : matching[filter, default: []]
        let count = positions?.count ?? all.count
        let pageCount = count == 0 ? 0 : 1 + (count - 1) / size
        let page = max(0, min(index, pageCount - 1))
        let end = count - page * size
        let start = max(0, end - size)
        let rows = positions.map { $0[start..<end].map { all[$0] } } ?? Array(all[start..<end])
        return .init(rows: rows, index: page, pageCount: pageCount)
    }
}

private struct WindowTally {
    typealias Analysis = DiagnosticJournalAnalysis
    let asOf: Date
    let start: Date
    var errors: [Analysis.Zone: Int] = [:]
    var undated = 0
    var unclassified = 0
    var reachesStart = false
    var uncertain = false
    var rotatedInWindow = false

    init(asOf: Date, duration: TimeInterval) {
        self.asOf = asOf
        start = asOf.addingTimeInterval(-duration)
    }

    mutating func add(_ head: JournalHeader, damaged: Bool, lastEventDate: Date?) {
        guard let date = head.date else { undated += 1; uncertain = true; return }
        if date > asOf { uncertain = true }
        if !head.controlNote, let lastEventDate, date < lastEventDate, lastEventDate >= start, date <= asOf {
            uncertain = true
        }
        if date <= start, head.level != nil, head.zone != .unrecognized, !damaged { reachesStart = true }
        guard (start...asOf).contains(date) else { return }
        if head.loss || damaged || head.level == nil { uncertain = true }
        if head.rotation { rotatedInWindow = true }
        if head.level == nil || head.zone == .unrecognized { unclassified += 1 }
        if head.level == .erreur, let zone = head.zone {
            errors[zone, default: 0] += 1
            if zone == .unrecognized { uncertain = true }
        }
    }

    func summary(fileGap: Bool, previousAbsent: Bool) -> Analysis.Summary {
        let counts = errors.keys.sorted(by: Analysis.Zone.ordered).map { Analysis.ErrorCount(id: $0, count: errors[$0, default: 0]) }
        return .init(errors: counts, incomplete: fileGap || uncertain || !reachesStart || (rotatedInWindow && previousAbsent),
                     undated: undated, unclassified: unclassified)
    }
}

private struct JournalHeader {
    typealias Analysis = DiagnosticJournalAnalysis
    var date: Date?
    var level: DiagnosticLevel?
    var zone: Analysis.Zone?
    var session: Analysis.SessionEvidence?
    var loss = false
    var rotation = false
    var controlNote: Bool { loss || rotation }

    init(_ line: String, dates: JournalDateParser, validUTF8: Bool, previewTruncated: Bool) {
        var rest = line[...]
        let stamp = rest.prefix { $0 != " " && $0 != "\t" }
        date = dates.parse(stamp)
        // L'aperçu de remplacement permet de situer la ligne, mais ne peut fournir ni classement ni constat.
        guard let date, validUTF8 else { return }
        rest = rest.dropFirst(stamp.count).drop(while: Self.space)
        guard let token = Self.bracket(&rest), let level = DiagnosticLevel(rawValue: token) else { return }
        self.level = level
        let zoneToken = Self.bracket(&rest)
        let known = zoneToken.flatMap { DiagnosticZone(rawValue: $0) ?? DiagnosticZone.legacyAliases[$0] }
        zone = known.map(Analysis.Zone.known) ?? .unrecognized
        // Deux exceptions fermées à l'analyse de la tête : marqueurs de couverture et constat structuré E2.
        guard level == .alerte else { return }
        if known == .journal {
            loss = rest.hasPrefix("Lignes perdues : ")
            rotation = rest.hasPrefix("Rotation du journal : l'ancien (") && rest.hasSuffix(" est dans journal.1.txt")
        } else if known == .diagnostic, !previewTruncated {
            session = Self.sessionEvidence(rest, date: date)
        }
    }

    private static func space(_ character: Character) -> Bool { character == " " || character == "\t" }

    private static func bracket(_ rest: inout Substring) -> String? {
        guard rest.first == "[", let close = rest.prefix(64).firstIndex(of: "]") else { return nil }
        let suffix = rest[rest.index(after: close)...]
        guard suffix.isEmpty || suffix.first.map(space) == true else { return nil }
        let token = String(rest[rest.index(after: rest.startIndex)..<close])
        rest = suffix.drop(while: space)
        return token
    }

    private static func sessionEvidence(_ body: Substring, date: Date) -> Analysis.SessionEvidence? {
        // E2 ne lie pas les lignes « travail_en_cours… » à ce constat ; elles ne sont jamais rapprochées par voisinage.
        let prefix = "étape=session_precedente_non_cloturee issue=etape "
        guard body.hasPrefix(prefix) else { return nil }
        var fields = body.dropFirst(prefix.count).split(separator: " ")[...]
        var memory: Int?
        if let field = fields.first, field.hasPrefix("mem="), field.hasSuffix("Mo") {
            memory = unsigned(field.dropFirst(4).dropLast(2)).flatMap { $0 > 0 ? $0 : nil }
            fields = fields.dropFirst()
        }
        guard let field = fields.first, field.hasPrefix("generation="),
              let generation = unsigned(field.dropFirst(11)), generation > 0 else { return nil }
        fields = fields.dropFirst()
        if fields.isEmpty { return .init(detectedAt: date, ageSeconds: nil, memoryMB: memory) }
        guard fields.count == 1, let age = fields.first, age.hasPrefix("age_s=") else { return nil }
        return .init(detectedAt: date, ageSeconds: unsigned(age.dropFirst(6)), memoryMB: memory)
    }

    private static func unsigned(_ token: Substring) -> Int? {
        guard !token.isEmpty, token.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int(token)
    }
}

/// L'ISO des écrivains contient un fuseau : on compare en temps absolu, sans dépendre de la langue ou du fuseau du Mac.
private struct JournalDateParser {
    private let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }()

    func parse(_ stamp: Substring) -> Date? {
        let bytes = Array(stamp.utf8.prefix(36))
        guard (20..<36).contains(bytes.count), bytes[4] == 45, bytes[7] == 45, bytes[10] == 84,
              bytes[13] == 58, bytes[16] == 58 else { return nil }
        func number(_ range: Range<Int>) -> Int? {
            var value = 0
            for i in range {
                guard (48...57).contains(bytes[i]) else { return nil }
                value = value * 10 + Int(bytes[i] - 48)
            }
            return value
        }
        guard let year = number(0..<4), year > 0, let month = number(5..<7), (1...12).contains(month),
              let day = number(8..<10), let hour = number(11..<13), hour < 24,
              let minute = number(14..<16), minute < 60, let second = number(17..<19), second < 60 else { return nil }
        let leap = year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400))
        let days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard (1...days[month - 1]).contains(day) else { return nil }
        var end = 19
        var fraction = 0.0
        if bytes[end] == 46 {
            end += 1
            var scale = 0.1
            let firstDigit = end
            while end < bytes.count, (48...57).contains(bytes[end]) {
                fraction += Double(bytes[end] - 48) * scale
                scale *= 0.1
                end += 1
            }
            guard end > firstDigit, end < bytes.count else { return nil }
        }
        let offset: Int
        if bytes[end] == 90, end + 1 == bytes.count { offset = 0 }
        else {
            guard bytes[end] == 43 || bytes[end] == 45 else { return nil }
            let remaining = bytes.count - end
            guard remaining == 5 || (remaining == 6 && bytes[end + 3] == 58),
                  let hours = number(end + 1..<end + 3), hours < 24,
                  let minutes = number(bytes.count - 2..<bytes.count), minutes < 60 else { return nil }
            offset = (bytes[end] == 43 ? 1 : -1) * (hours * 3_600 + minutes * 60)
        }
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour,
                                                   minute: minute, second: second))?
            .addingTimeInterval(fraction - Double(offset))
    }
}
