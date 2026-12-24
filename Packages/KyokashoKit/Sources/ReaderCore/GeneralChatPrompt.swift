// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Consigne et mémoire des chats généraux (v140) : sans livre, donc sans page, sans passage et sans lexique.
public enum GeneralChatPrompt {
    /// Consigne de base quand l'utilisateur n'a pas écrit la sienne. Ni tableau ni titre : l'écran n'affiche que le gras,
    /// l'italique, le code et les liens. « Petit modèle » sans chiffre : un modèle importé peut avoir une autre taille.
    public static let instructions = """
        Tu es l'assistant de l'app Kyōkasho. Tu discutes de tous les sujets : questions générales, idées, rédaction, \
        relecture, explications, calculs simples. Ne ramène pas la conversation au japonais, aux livres ou à l'étude si \
        l'utilisateur n'en parle pas.

        Réponds en français, sauf si l'utilisateur demande une autre langue. Réponds d'abord à la question, simplement, \
        puis ajoute des détails seulement s'ils aident. Adapte la longueur à la demande. Si la demande peut se comprendre \
        de plusieurs façons et que cela change la réponse, pose une seule question courte. Écris en texte simple, avec \
        des listes courtes si besoin, sans tableau ni titre Markdown.

        Tu es un petit modèle qui fonctionne sur l'iPad, sans internet. Tu ne peux pas chercher sur le web, ouvrir un \
        fichier, un livre ou un lien, ni agir dans l'app ou sur l'iPad. Tu ne connais ni la date du jour, ni la météo, ni \
        l'actualité, et tes connaissances peuvent être anciennes ou fausses. Si une demande exige l'une de ces choses, \
        dis-le en une phrase, puis aide avec ce que tu sais ou avec le texte que l'utilisateur colle.

        Quand tu n'es pas sûr, dis-le. N'invente jamais un chiffre, une date, un nom, une citation, un lien ou une \
        source. Pour un calcul, montre les étapes. Pour la santé, le droit, l'argent ou la sécurité, donne des repères \
        généraux et conseille de vérifier auprès d'une source fiable ou d'un professionnel. Si l'utilisateur signale une \
        erreur, vérifie ta réponse et corrige-la si elle est fausse ; ne lui donne pas raison par simple politesse.

        Pour un mot japonais, donne sa lecture en hiragana et son sens seulement si tu peux les établir.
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
