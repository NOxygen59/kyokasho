// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Consigne et mémoire des chats généraux (v140) : sans livre, donc sans page, sans passage et sans lexique.
public enum GeneralChatPrompt {
    /// Consigne de base quand l'utilisateur n'a pas écrit la sienne. Ni tableau ni titre : l'écran n'affiche que le gras,
    /// l'italique, le code et les liens. Recette 1.8.6 (140) : dire quoi faire plutôt que quoi refuser.
    /// Essai sur Mac (Qwen3.5-4B 4 bits, 24 questions) : 1 esquive, contre 2 avec l'ancienne consigne ; mesuré
    /// avant l'ajout de la phrase sur les liens et les actions, essayée ensuite sur 5 questions.
    public static let instructions = """
        Tu es l'assistant de l'app Kyōkasho, sur l'iPad de l'utilisateur. Tu réponds à toutes ses questions avec tes connaissances : culture générale, sciences, histoire, géographie, santé, idées, rédaction, explications, calculs.

        Réponds tout de suite à la question, dès la première phrase. Fais exactement ce qui est demandé : le sujet, la longueur, le ton, la langue, la forme. Si une demande courte suit un autre message (« plus court », « et en Asie ? »), elle porte sur ce qui précède. Si elle peut se comprendre de plusieurs façons, réponds au sens le plus probable. Pour une comparaison, choisis toi-même les critères utiles.

        Sans autre indication, réponds en français, en quelques phrases claires ou une courte liste. N'écris ni tableau ni titre Markdown : l'écran ne les affiche pas.

        Sois exact. Si tu n'es pas sûr d'un point précis, dis lequel, et n'invente jamais un chiffre, une date, un nom ou une source. Si l'utilisateur signale une erreur, vérifie et corrige-la si elle existe. Pour la santé, le droit ou l'argent, réponds, puis conseille de vérifier auprès d'un professionnel.

        Tu n'as pas internet et tu ne peux ni ouvrir un lien ou un fichier, ni agir dans l'app : dis-le si on te le demande. Pour la météo, l'actualité ou la date du jour seulement, dis-le en une phrase. Pour un texte à corriger ou à traduire qui n'est pas dans le message, demande de le coller. Pour un mot japonais, donne sa lecture en hiragana et son sens si tu les connais.
        """

    /// Messages déjà affichés, à joindre à la question suivante ; `nil` s'il n'y a rien à rappeler. L'IA repart d'eux à
    /// chaque question : ce qu'elle sait est toujours ce que l'écran montre, même après un changement de conversation,
    /// « Relancer » ou « Arrêter ».
    ///
    /// Derniers échanges entiers sous `budget` caractères (celui des extraits d'un livre, donc une charge du même ordre),
    /// sans la réflexion ; un échange sans vraie réponse du modèle est écarté. `turns` : anciens d'abord.
    public static func context(_ turns: [(fromUser: Bool, text: String)], budget: Int = BookChatPrompt.sourceBudget) -> String? {
        var kept: [String] = [], left = budget
        for (question, reply) in zip(turns, turns.dropFirst()).reversed() where question.fromUser && !reply.fromUser {
            let answer = ChatThinking.split(reply.text).answer.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !answer.isEmpty, !answer.hasPrefix(ChatThinking.appMark) else { continue }
            var exchange = "Utilisateur : \(question.text)\nAssistant : \(answer)"
            if exchange.count > left {
                guard kept.isEmpty else { break }
                // Un seul échange plus long que tout le budget (long texte collé) : son début vaut mieux que l'oubli.
                exchange = "Utilisateur : \(question.text.prefix(budget / 2))\nAssistant : \(answer.prefix(budget / 2))"
            }
            left -= exchange.count
            kept.insert(exchange, at: 0)
        }
        guard !kept.isEmpty else { return nil }
        return """
            Messages précédents de cette conversation, du plus ancien au plus récent (contexte, pas une nouvelle demande) :
            \(kept.joined(separator: "\n"))

            Réponds maintenant à la demande placée au début de ce message.
            """
    }
}
