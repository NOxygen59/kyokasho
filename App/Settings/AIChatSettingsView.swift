// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import GLMOCRKit
import OCRKit
import ReaderCore
import SwiftUI

/// Réglages du chat gardés par modèle dans les préférences (`ai.chat.<modèle>`, donc dans la sauvegarde). Les chats
/// généraux ont les leurs (`ai.chat.general.<modèle>`) : une consigne faite pour les livres ne s'y applique pas.
enum AIChatSettingsStore {
    /// Modèles officiels puis modèles importés (PLAN-MODLOC-001, E3).
    static var models: [ModelSpec] { [.qwen35chat4b] + LocalModels.specs() + [.gemma4e4bheretic] }

    private static func key(_ modelID: String, _ general: Bool) -> String { "ai.chat.\(general ? "general." : "")\(modelID)" }

    static func load(_ modelID: String, general: Bool = false) -> AIChatSettings {
        guard let data = UserDefaults.standard.data(forKey: key(modelID, general)),
              let settings = try? JSONDecoder().decode(AIChatSettings.self, from: data) else { return AIChatSettings() }
        return settings
    }

    static func save(_ settings: AIChatSettings, for modelID: String, general: Bool = false) {
        if settings == AIChatSettings() {
            UserDefaults.standard.removeObject(forKey: key(modelID, general))
        } else if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: key(modelID, general))
        }
    }

    static func name(_ modelID: String) -> String {
        LocalModels.name(modelID) ?? (modelID == ModelSpec.gemma4e4bheretic.id ? "Gemma 4 E4B Heretic" : String(localized: "Qwen3.5 4B"))
    }
}

/// Consigne générale et paramètres de chaque modèle de chat (#37, #45), à la manière de Locally : tout est modifiable,
/// chaque réglage est expliqué, et « Revenir aux réglages de l'app » remet le comportement d'origine.
struct AIChatSettingsView: View {
    @State var modelID: String = ModelSpec.qwen35chat4b.id
    /// Modèle imposé (ouvert depuis un chat) : pas de sélecteur.
    var fixedModel = false
    /// Réglages des chats généraux, sans livre.
    var general = false
    @State private var settings = AIChatSettings()
    @State private var draft = ""
    /// Voix de lecture à voix haute, commune à tous les modèles (PLAN-VOIX-001) ; vide : la meilleure installée.
    @AppStorage(ChatSpeech.voiceKey) private var voiceID = ""
    @ObservedObject private var speech = ChatSpeech.shared

    var body: some View {
        ThemedForm {
            if !fixedModel {
                Section {
                    Picker("Modèle", selection: $modelID) {
                        ForEach(AIChatSettingsStore.models, id: \.id) { Text(AIChatSettingsStore.name($0.id)).tag($0.id) }
                    }
                }
            }
            Section {
                Menu {
                    ForEach(presets) { preset in
                        Button { settings = preset.applied(to: settings); draft = settings.instructions ?? "" } label: {
                            Text(preset.title)
                        }
                    }
                } label: { Label("Choisir un préréglage", systemImage: "wand.and.stars") }
                ForEach(presets) { preset in
                    Text("**\(preset.title)** : \(summary(preset))").font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text("Préréglages")
            } footer: {
                Text("Un préréglage remplit la consigne et règle la température et la longueur ; tout reste modifiable ensuite.")
            }
            Section {
                TextEditor(text: $draft)
                    .frame(minHeight: 140)
                    .font(Atelier.font(14))
                    .onChange(of: draft) { settings.instructions = $0 }
                if settings.instructions == nil {
                    Text("Consigne de l'app (vide ci-dessus) :\n\(general ? GeneralChatPrompt.instructions : BookChatPrompt.instructions)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text("Consigne générale (prompt système)")
            } footer: {
                Text("Ce que le modèle doit être et faire à chaque réponse : rôle, langue, format, limites. Laisse vide pour la consigne de l'app. Dans un livre, les extraits des pages et la règle « ne rien inventer » sont toujours ajoutés.")
            }
            Section {
                Toggle("Température automatique", isOn: Binding(
                    get: { settings.temperature == nil },
                    set: { settings.temperature = $0 ? nil : settings.effectiveTemperature(grounded: false) }))
                if let t = settings.temperature {
                    slider(String(localized: "Température"), value: Binding(get: { t }, set: { settings.temperature = $0 }),
                           range: AIChatSettings.temperatureRange, format: "%.2f")
                }
                Text("Créativité. 0 : toujours la réponse la plus probable (fiable, répétitive) ; 0,7 et plus : plus varié mais plus d'erreurs. Automatique : 0 sur un livre, 0,3 en discussion libre.")
                    .font(.caption).foregroundStyle(.secondary)
                slider(String(localized: "Top-p"), value: $settings.topP, range: AIChatSettings.topPRange, format: "%.2f")
                Text("Ne garde que les mots les plus probables dont la somme atteint cette part. 1 : aucun filtre ; 0,9 : écarte les choix improbables.")
                    .font(.caption).foregroundStyle(.secondary)
                Stepper("Top-k : \(settings.topK == 0 ? String(localized: "sans limite") : "\(settings.topK)")", value: $settings.topK,
                        in: AIChatSettings.topKRange, step: 10)
                Text("Nombre de mots candidats à chaque pas. 0 : sans limite ; 40 : réponses plus sages.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("Génération")
            }
            Section {
                Stepper("Longueur maximale : \(settings.maxTokens) jetons", value: $settings.maxTokens,
                        in: AIChatSettings.maxTokensRange, step: 128)
                Text("Environ 1 jeton = 1 caractère japonais ou ¾ de mot français. Plus long = plus de mémoire et de batterie ; au-delà de 2 048, risque de manque de mémoire sur l'iPad.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Pénalité de répétition", isOn: Binding(
                    get: { settings.repetitionPenalty != nil },
                    set: { settings.repetitionPenalty = $0 ? 1.1 : nil }))
                if let r = settings.repetitionPenalty {
                    slider(String(localized: "Force"), value: Binding(get: { r }, set: { settings.repetitionPenalty = $0 }),
                           range: AIChatSettings.repetitionRange, format: "%.2f")
                }
                Text("Évite qu'il boucle sur la même phrase. 1,1 suffit en général ; trop fort, il évite aussi les mots utiles.")
                    .font(.caption).foregroundStyle(.secondary)
                if ModelSpec.isQwen35Family(modelID) {
                    Toggle("Réflexion avant de répondre", isOn: $settings.thinking)
                    Text("Qwen3.5 réfléchit d'abord (sa réflexion s'affiche à part, dans un bloc repliable). Souvent plus juste en maths, mais 2 à 5 fois plus long.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text("Longueur et répétitions")
            }
            voiceSection
            OCRModelsSection(group: .voice)
            Section {
                Button("Revenir aux réglages de l'app", role: .destructive) { settings = AIChatSettings(); draft = "" }
                    .disabled(settings == AIChatSettings())
            } footer: {
                Text("Appliqué à la prochaine conversation ou au prochain chargement du modèle. Tout reste sur l'iPad.")
            }
        }
        .navigationTitle("Chat \(AIChatSettingsStore.name(modelID))")
        .onAppear(perform: load)
        .stopsSpeechOnClose("essai-voix")
        .onChange(of: modelID) { _ in load() }
        .onChange(of: settings) { AIChatSettingsStore.save($0, for: modelID, general: general) }
    }

    /// Sans livre, les préréglages qui citent des pages n'ont pas d'objet.
    private var presets: [AIChatPreset] { general ? [.standard, .teacher, .translation] : AIChatPreset.allCases }

    private func summary(_ preset: AIChatPreset) -> String {
        general && preset == .standard ? String(localized: "Réponses simples sur tous les sujets, sans invention.") : preset.summary
    }

    /// Voix de lecture : la meilleure voix française installée par défaut, et où en télécharger une plus naturelle.
    private var voiceSection: some View {
        let voices = ChatSpeech.installedVoices()
        let appVoices = ChatSpeech.appVoices()
        let sample = String(localized: "Bonjour. Voici la voix qui lit les réponses du chat.")
        return Section {
            // Voix gardée puis supprimée d'iPadOS : le sélecteur montre « Automatique », comme la lecture (revue Codex).
            Picker("Voix", selection: Binding(get: { voices.contains { $0.id == voiceID } || appVoices.contains(voiceID) ? voiceID : "" },
                                              set: { voiceID = $0 })) {
                Text("Automatique : la meilleure installée").tag("")
                ForEach(appVoices, id: \.self) { id in Text(Self.appLabel(id)).tag(id) }
                ForEach(voices, id: \.id) { voice in Text(Self.label(voice)).tag(voice.id) }
            }
            Button {
                speech.toggle(sample, key: "essai-voix")
            } label: {
                Label {
                    speech.speakingKey == "essai-voix" ? Text("Arrêter l'essai") : Text("Écouter cette voix")
                } icon: {
                    Image(systemName: speech.speakingKey == "essai-voix" ? "stop.fill" : "speaker.wave.2")
                }
            }
        } header: {
            Text("Lecture à voix haute")
        } footer: {
            Text("Pour une voix plus naturelle, qui marche aussi en avion : Réglages de l'iPad › Accessibilité › Contenu énoncé › Voix › Français, puis télécharge une voix « Améliorée » ou « Premium ». Elle apparaît ensuite ici.")
        }
    }

    /// « Supertonic 3 · Femme 1 » pour `supertonic.F1`.
    private static func appLabel(_ id: String) -> String {
        let style = id.dropFirst(ChatSpeech.appVoicePrefix.count)
        let kind = style.hasPrefix("F") ? String(localized: "Femme") : String(localized: "Homme")
        return "Supertonic 3 · \(kind) \(style.dropFirst())"
    }

    private static func label(_ voice: SpeechVoicePick.Voice) -> String {
        let quality: String
        switch voice.quality {
        case 3: quality = String(localized: "Premium")
        case 2: quality = String(localized: "Améliorée")
        default: quality = String(localized: "Compacte")
        }
        return "\(voice.name) · \(voice.language) · \(quality)"
    }

    private func load() {
        settings = AIChatSettingsStore.load(modelID, general: general)
        draft = settings.instructions ?? ""
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, format: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack { Text(title); Spacer(); Text(String(format: format, value.wrappedValue)).monospacedDigit().foregroundStyle(.secondary) }
            Slider(value: value, in: range)
        }
    }
}
