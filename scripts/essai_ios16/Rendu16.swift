// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

// Copié par `scripts/essai_ios16.sh` dans une copie jetable, jamais compilé avec l'app. Sous iOS 16, ces outils de Foundation rendent des
// textes d'Objective-C, rangés en UTF-16 ; depuis iOS 17, des textes Swift. Une position prise dans un autre texte y tombe alors
// ailleurs, ou après la fin (arrêt de l'app). Aucun iOS 16 simulé n'existe pour ce Mac : ce fichier en tient lieu.
import Foundation
func rendu16(_ s: String) -> String {
    if s.utf8.allSatisfy({ $0 < 0x80 }) { return s }
    let u = Array(s.utf16)
    return NSString(characters: u, length: u.count) as String
}
extension StringProtocol {
    func components(separatedBy separator: String) -> [String] { (String(self) as NSString).components(separatedBy: separator).map(rendu16) }
    func components(separatedBy set: CharacterSet) -> [String] { (String(self) as NSString).components(separatedBy: set).map(rendu16) }
    func trimmingCharacters(in set: CharacterSet) -> String { rendu16((String(self) as NSString).trimmingCharacters(in: set)) }
    func replacingOccurrences(of target: String, with replacement: String, options: String.CompareOptions = []) -> String {
        rendu16((String(self) as NSString).replacingOccurrences(of: target, with: replacement, options: options, range: NSRange(location: 0, length: (String(self) as NSString).length)))
    }
    func folding(options: String.CompareOptions = [], locale: Locale?) -> String { rendu16((String(self) as NSString).folding(options: options, locale: locale)) }
    func applyingTransform(_ transform: StringTransform, reverse: Bool) -> String? { (String(self) as NSString).applyingTransform(transform, reverse: reverse).map(rendu16) }
    var precomposedStringWithCompatibilityMapping: String { rendu16((String(self) as NSString).precomposedStringWithCompatibilityMapping) }
    var precomposedStringWithCanonicalMapping: String { rendu16((String(self) as NSString).precomposedStringWithCanonicalMapping) }
    var decomposedStringWithCanonicalMapping: String { rendu16((String(self) as NSString).decomposedStringWithCanonicalMapping) }
}

// Avant iOS 17, une adresse qui contient un caractère non codé (du japonais, une espace) est refusée au lieu d'être codée. Le script
// met ces fonctions à la place de `URL(string:)` et `URLComponents(string:)`.
func adresse16(_ text: String) -> URL? { URL(string: text, encodingInvalidCharacters: false) }
func parties16(_ text: String) -> URLComponents? { URLComponents(string: text, encodingInvalidCharacters: false) }
