// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import CryptoKit
import Foundation

/// Un modèle OCR téléchargeable (jamais dans l'app ni dans le dépôt : l'utilisateur le télécharge).
public struct ModelSpec: Identifiable, Sendable, Equatable {
    public struct File: Sendable, Equatable {
        public let name: String
        public let url: URL
        public let size: Int64
        /// SHA-256 publié par la source (vérifié après téléchargement), si connu.
        public let sha256: String?
    }

    public let id: String
    public let title: String
    public let summary: String
    public let license: String
    public let files: [File]

    public var totalSize: Int64 { files.reduce(0) { $0 + $1.size } }

    /// Page du projet d'origine (affichée sous le modèle).
    public var homepage: URL? {
        switch id {
        case "ppocr5": return URL(string: "https://github.com/PaddlePaddle/PaddleOCR")
        case "ndlocr": return URL(string: "https://github.com/ndl-lab/ndlocr-lite")
        case "glmocr": return URL(string: "https://huggingface.co/zai-org/GLM-OCR")
        case "ovisocr2": return URL(string: "https://huggingface.co/ATH-MaaS/OvisOCR2")
        case "hymt3": return URL(string: "https://huggingface.co/netprojects/Hy-MT3-7B-MLX-4bit")
        case "qwen35chat4b": return URL(string: "https://huggingface.co/Qwen/Qwen3.5-4B")
        case "gemma4e4bheretic": return URL(string: "https://huggingface.co/coder3101/gemma-4-E4B-it-heretic")
        case "ovisocr3": return URL(string: "https://huggingface.co/ATH-MaaS/OvisOCR3")
        case "paddleocrvl": return URL(string: "https://huggingface.co/PaddlePaddle/PaddleOCR-VL-1.8")
        case "supertonic": return URL(string: "https://huggingface.co/Supertone/supertonic-3")
        case "ppdoclayout": return URL(string: "https://github.com/PaddlePaddle/PaddleOCR")
        case "doclayoutyolo": return URL(string: "https://github.com/opendatalab/DocLayout-YOLO")
        default: return nil
        }
    }

    /// Modèles qui discutent, avec le réglage `enable_thinking` de leur gabarit : Qwen3.5, les modèles importés
    /// (PLAN-MODLOC-001, E3 ; `LocalModels.supportedTypes` = qwen3_5) et Gemma 4.
    public static func isQwen35Family(_ id: String) -> Bool { id == "qwen35chat4b" || id == "gemma4e4bheretic" || LocalModels.isLocal(id) }

    /// Fichier principal téléchargé (le plus gros), pour afficher son adresse.
    public var mainDownload: URL? { files.max { $0.size < $1.size }?.url }
}

public extension ModelSpec {
    /// PP-OCRv5 mobile (PaddleOCR, Apache-2.0), version ONNX de RapidOCR. Chinois, japonais, anglais.
    static let ppocr5 = ModelSpec(
        id: "ppocr5", title: String(localized: "PP-OCRv5 (PaddleOCR)", bundle: .main),
        summary: String(localized: "Petit et rapide. Japonais, chinois, anglais, horizontal et vertical.", bundle: .main),
        license: String(localized: "Apache-2.0 (PaddlePaddle, RapidAI)", bundle: .main),
        files: [
            File(name: "det.onnx",
                 url: URL(string: "https://www.modelscope.cn/models/RapidAI/RapidOCR/resolve/v3.10.0/onnx/PP-OCRv5/det/ch_PP-OCRv5_det_mobile.onnx")!,
                 size: 4_819_576, sha256: "4d97c44a20d30a81aad087d6a396b08f786c4635742afc391f6621f5c6ae78ae"),
            File(name: "rec.onnx",
                 url: URL(string: "https://www.modelscope.cn/models/RapidAI/RapidOCR/resolve/v3.10.0/onnx/PP-OCRv5/rec/ch_PP-OCRv5_rec_mobile.onnx")!,
                 size: 16_631_306, sha256: "5825fc7ebf84ae7a412be049820b4d86d77620f204a041697b0494669b1742c5"),
            File(name: "dict.txt",
                 url: URL(string: "https://raw.githubusercontent.com/PaddlePaddle/PaddleOCR/a38c087bcb2579f9ccc2068aea02ec893b1c2311/ppocr/utils/dict/ppocrv5_dict.txt")!,
                 size: 74_012, sha256: "d1979e9f794c464c0d2e0b70a7fe14dd978e9dc644c0e71f14158cdf8342af1b"),
        ])

    /// NDLOCR-Lite v2 (Bibliothèque nationale de la Diète, CC-BY-4.0) : livres japonais, vertical. Les fichiers changés
    /// portent `-v2` : la version 1 déjà installée (`ndlocrV1Files`) sert jusqu'à ce que la v2 soit complète.
    static let ndlocr = ModelSpec(
        id: "ndlocr", title: String(localized: "NDLOCR-Lite (Bibliothèque nationale du Japon)", bundle: .main),
        summary: String(localized: "Fait pour les livres japonais : mise en page, colonnes verticales, furigana.", bundle: .main),
        license: String(localized: "CC-BY-4.0 (National Diet Library, Japon)", bundle: .main),
        files: [
            File(name: "deim-v2.onnx", url: ndlV2("deim-s-1024x1024-261124.onnx"),
                 size: 40_280_965, sha256: "f9a41c8453dd687f370bee199fd6d47ecf583cc14f1d839a0b416db39b356e8c"),
            File(name: "parseq30-v2.onnx", url: ndlV2("parseq-ndl-24x256-30-tiny-499epoch-261124.onnx"),
                 size: 36_738_502, sha256: "063ec5b3201bce79d56c3ad73b5726cf76ec6a82f42e11a89466ae683755296c"),
            File(name: "parseq50-v2.onnx", url: ndlV2("parseq-ndl-24x384-50-tiny-278epoch-261124.onnx"),
                 size: 37_808_553, sha256: "d3dd9e7733aeff5c9f50687c7da6e8d01915a0bf07cfbefe1d9ac58241c61471"),
            File(name: "parseq100.onnx", url: ndl("src/model/parseq-ndl-24x768-100-tiny-153epoch-tegaki3-r8data-202604.onnx"),
                 size: 42_588_187, sha256: "06462b0dbd5b0b8508545c8c3d485cf20dbf4ffa652fe145e69c9e7457080602"),
            File(name: "NDLmoji.yaml", url: ndl("src/config/NDLmoji.yaml"),
                 size: 42_434, sha256: "f6ad5a2de444b495155866af811cf1a98309dcae3225db802767ea531a2dc529"),
        ])

    /// GLM-OCR (Zhipu AI, MIT), version MLX 4 bits : modèle IA qui relit les lignes (lent, précis).
    static let glmocr = ModelSpec(
        id: "glmocr", title: String(localized: "GLM-OCR (IA, précis et lent)", bundle: .main),
        summary: String(localized: "Petit modèle IA (0,9 milliard de paramètres). Relit les lignes douteuses en fond ; peut aussi lire une page entière (lent : plusieurs secondes par page).", bundle: .main),
        license: String(localized: "MIT (Zhipu AI) — conversion MLX : mlx-community", bundle: .main),
        files: ["config.json", "generation_config.json", "model.safetensors.index.json", "preprocessor_config.json",
                "processor_config.json", "tokenizer.json", "tokenizer_config.json", "chat_template.jinja"]
            .map { File(name: $0, url: glm($0), size: 0, sha256: nil) }
            + [File(name: "model.safetensors", url: glm("model.safetensors"),
                    size: 1_247_191_941, sha256: "089e0339fcbc0fbf2225c3bd1cd94c6b4d49fdb3b1adfbb35ea22eb60b2afc95")])

    /// OvisOCR2 (ATH-MaaS, Apache-2.0, 0,9 milliard de paramètres, famille Qwen3.5), conversion MLX 8 bits
    /// par tokimoa (vérifiée sur des documents japonais). Lit une page entière en Markdown, dans l'ordre de lecture.
    /// Seulement à la demande (« Vérifier la double page ») : lent et ≈ 1,5 Go de mémoire pendant la lecture.
    static let ovisocr2 = ModelSpec(
        id: "ovisocr2", title: String(localized: "OvisOCR2 (IA, vérification de page)", bundle: .main),
        summary: String(localized: "Modèle IA spécialisé japonais (0,9 milliard de paramètres) qui relit une page entière. Sert à vérifier le texte de la double page, à la demande : compte quelques dizaines de secondes par page.", bundle: .main),
        license: String(localized: "Apache-2.0 (ATH-MaaS) — conversion MLX 8 bits : tokimoa", bundle: .main),
        files: ["config.json", "model.safetensors.index.json", "preprocessor_config.json", "processor_config.json",
                "video_preprocessor_config.json", "tokenizer_config.json", "chat_template.jinja", "vocab.json", "LICENSE"]
            .map { File(name: $0, url: ovis($0), size: 0, sha256: nil) }
            + [File(name: "tokenizer.json", url: ovis("tokenizer.json"), size: 19_989_325,
                    sha256: "06b9509352d2af50381ab2247e083b80d32d5c0aba91c272ca9ff729b6a0e523"),
               File(name: "model.safetensors", url: ovis("model.safetensors"), size: 1_001_176_400,
                    sha256: "30971210227e1f0f2af39c59f569a2defbf85c5aa112e8eb5abb6f4ef1e33cec")])

    /// Qwen3.5-4B : modèle de conversation optionnel, et traducteur plus léger que Hy-MT3 (`PageTranslator`) ;
    /// aucun poids n'est inclus dans l'app. Conversion MLX 4 bits épinglée et vérifiée.
    static let qwen35chat4b = ModelSpec(
        id: "qwen35chat4b", title: String(localized: "Qwen3.5-4B (chat et traduction)", bundle: .main),
        summary: String(localized: "Discute des pages lues par l'IA et les traduit. Un seul modèle IA est chargé à la fois.", bundle: .main),
        license: String(localized: "Apache-2.0 (Alibaba Qwen) — conversion MLX 4 bits : mlx-community", bundle: .main),
        files: ["chat_template.jinja", "config.json", "model.safetensors.index.json", "preprocessor_config.json",
                "processor_config.json", "tokenizer_config.json", "video_preprocessor_config.json", "vocab.json"]
            .map { File(name: $0, url: qwen35($0), size: 0, sha256: nil) }
            + [File(name: "tokenizer.json", url: qwen35("tokenizer.json"), size: 19_989_343,
                    sha256: "87a7830d63fcf43bf241c3c5242e96e62dd3fdc29224ca26fed8ea333db72de4"),
               File(name: "model.safetensors", url: qwen35("model.safetensors"), size: 3_034_300_695,
                    sha256: "5fb9acd0246866381cf8c5c354c6db1019f6498eec4ccb4f5edcc71ffeacb2db")])

    /// Gemma 4 E4B sans refus (« Heretic »), choisi par NOxygen59 le 02/01/2027 en plus de Qwen3.5, pour le chat seulement. Examen sur Mac,
    /// 332 questions de japonais, de manuel et d'agent : 93,6 contre 80,8. Sa mémoire n'est pas encore mesurée sur l'iPad.
    static let gemma4e4bheretic = ModelSpec(
        id: "gemma4e4bheretic", title: String(localized: "Gemma 4 E4B Heretic (chat)", bundle: .main),
        summary: String(localized: "Discute, en plus de Qwen. Meilleur en japonais aux essais, mais plus lourd. Cette version refuse rarement de répondre : vérifie ce qu'elle affirme.", bundle: .main),
        license: String(localized: "Apache-2.0 (Google), modifié par coder3101 — conversion MLX 4 bits : McG-221", bundle: .main),
        files: [
            File(name: "chat_template.jinja", url: gemma("chat_template.jinja"), size: 16_303,
                 sha256: "4ebef94c9a26e0f1968a039b883259be52fa09e909cf544344e326507a6d2f36"),
            File(name: "config.json", url: gemma("config.json"), size: 4_968,
                 sha256: "1ad7faa840f2a3a6de90b79cc77637ede58bd95d9550795a46392eb2d13f981f"),
            File(name: "generation_config.json", url: gemma("generation_config.json"), size: 208,
                 sha256: "d4226bbe3117d2d253ba4609720ba82c6c4ce4627a9a6ae05387c78983ac03de"),
            File(name: "tokenizer_config.json", url: gemma("tokenizer_config.json"), size: 2_744,
                 sha256: "bb2981f7996db023f7f650d1b413df9f517490487050c87217355e479822e743"),
            File(name: "tokenizer.json", url: gemma("tokenizer.json"), size: 32_169_626,
                 sha256: "cc8d3a0ce36466ccc1278bf987df5f71db1719b9ca6b4118264f45cb627bfe0f"),
            File(name: "model.safetensors", url: gemma("model.safetensors"), size: 4_229_919_385,
                 sha256: "2207975e2a4551398bedeb189763f780fd9150241cdb65a43caa6d5b5bfe3816"),
        ])

    /// Hy-MT3 7B (Tencent, Apache-2.0), conversion MLX 4 bits : fait pour traduire, texte seul. Le plus fiable des traducteurs
    /// essayés qui puissent tenir sur l'iPad ; sa mémoire n'y est pas encore mesurée.
    static let hymt3 = ModelSpec(
        id: "hymt3", title: String(localized: "Hy-MT3 7B (traduction)", bundle: .main),
        summary: String(localized: "Traduit les pages du japonais vers le français ou l'anglais. Le plus fiable des deux traducteurs, mais le plus lourd : branche l'iPad et ferme les autres apps.", bundle: .main),
        license: String(localized: "Apache-2.0 (Tencent) — conversion MLX 4 bits : netprojects", bundle: .main),
        files: [
            File(name: "config.json", url: hymt("config.json"), size: 1_721,
                 sha256: "be19177093a8e49915052d463e28d78cc14b4124731a17b3549bc608bfdeb9d0"),
            File(name: "generation_config.json", url: hymt("generation_config.json"), size: 217,
                 sha256: "f786ed6734246caf78549360455c8bd56f6a8dae891a8e276235edb4a02bef47"),
            File(name: "model.safetensors.index.json", url: hymt("model.safetensors.index.json"), size: 57_380,
                 sha256: "20976f5c66c1dd333a2877f7d253b0ceb5188bad283b001cd6248f3e054bb82d"),
            File(name: "tokenizer_config.json", url: hymt("tokenizer_config.json"), size: 277,
                 sha256: "c22cbe91c8a483be0947552bc45505f4f5d32b1d5ad6bdaa38e49f5aac6d8e7a"),
            File(name: "chat_template.jinja", url: hymt("chat_template.jinja"), size: 662,
                 sha256: "788ac16c5d7bfefc28655928ad524c8f378a44cb24d24fb125d6a5859b167677"),
            File(name: "LICENSE.txt", url: hymt("LICENSE.txt"), size: 9_673,
                 sha256: "974b62424d5627567283a4808181293e3ea53894cea7e75341d8e9f5f1b874cc"),
            File(name: "tokenizer.json", url: hymt("tokenizer.json"), size: 16_388_221,
                 sha256: "4185389a69284fdd3ebf737c6120bbeee36cbed9763151fa5bac5986a39e05d4"),
            File(name: "model.safetensors", url: hymt("model.safetensors"), size: 4_221_806_239,
                 sha256: "81176df138f651ced6f827956d8c767dcbf8a99399f3a2040ad3dbfb2ef7ccc1"),
        ])

    static let all: [ModelSpec] = [.ndlocr, .ppocr5, .glmocr, .ovisocr2, .qwen35chat4b, .gemma4e4bheretic, .hymt3] + duoModels

    /// OvisOCR3 (ATH-MaaS, Apache-2.0, famille Qwen3.5), conversion MLX 8 bits : repère les zones d'une page et les lit.
    /// Première IA de la lecture à deux (LECTURE-DUO-001). Téléchargée par le kit de lecture (`ReadingKit`).
    static let ovisocr3 = ModelSpec(
        id: "ovisocr3", title: "OvisOCR3", summary: String(localized: "Lit la page entière : texte, tableaux et images.", bundle: .main), license: "Apache-2.0 (ATH-MaaS) — MLX : fwgpiyawudk",
        files: [
            File(name: "config.json", url: ovis3("config.json"), size: 3_474,
                 sha256: "c32e6b4ab71be2ba91d78feaa8f0daee1368740186f58a68d18e9948b6f4cb22"),
            File(name: "generation_config.json", url: ovis3("generation_config.json"), size: 147,
                 sha256: "c3ff3171724248f377efaf37197cce6f7bf1f4918a1ed3f31ef2ce53be91ecc1"),
            File(name: "model.safetensors.index.json", url: ovis3("model.safetensors.index.json"), size: 71_474,
                 sha256: "a4aa698b7a4d68b8f40974a94b8767a069b2cf7b9e2a82c597b7c5687402a2eb"),
            File(name: "preprocessor_config.json", url: ovis3("preprocessor_config.json"), size: 390,
                 sha256: "27225450ac9c6529872ee1924fcb0962ff5634834f817040f444118116f4e516"),
            File(name: "processor_config.json", url: ovis3("processor_config.json"), size: 991,
                 sha256: "45fc17c8dd2474af6b493b52483c26c0584b0082d368c480f9fa611e73070040"),
            File(name: "video_preprocessor_config.json", url: ovis3("video_preprocessor_config.json"), size: 385,
                 sha256: "7768af27c1fafa9cc9011c1dc20067e03f8915e03b63504550e11d5066986d13"),
            File(name: "tokenizer_config.json", url: ovis3("tokenizer_config.json"), size: 1_165,
                 sha256: "792fa3f0cb88b111e54ef3134c873531008c4df471d108da17903426e308aa7b"),
            File(name: "chat_template.jinja", url: ovis3("chat_template.jinja"), size: 7_755,
                 sha256: "273d8e0e683b885071fb17e08d71e5f2a5ddfb5309756181681de4f5a1822d80"),
            File(name: "vocab.json", url: ovis3("vocab.json"), size: 6_722_759,
                 sha256: "ce99b4cb2983d118806ce0a8b777a35b093e2000a503ebde25853284c9dfa003"),
            File(name: "tokenizer.json", url: ovis3("tokenizer.json"), size: 12_809_321,
                 sha256: "64267fb0ff932779d9d86768096cdddd05c24e31c23efc5b5a6feb2bd21e04e4"),
            File(name: "model.safetensors", url: ovis3("model.safetensors"), size: 1_001_176_400,
                 sha256: "9fd155c8fbd83af37007e736099a60e927de72e52b6634758d0e4b0d97391fd8"),
        ])

    /// PaddleOCR-VL 1.8 (PaddlePaddle, Apache-2.0), conversion MLX 8 bits : relit les tableaux, furigana et textes verticaux.
    static let paddleocrvl = ModelSpec(
        id: "paddleocrvl", title: "PaddleOCR-VL 1.8", summary: String(localized: "Relit les tableaux, les furigana et le texte vertical.", bundle: .main), license: "Apache-2.0 (PaddlePaddle) — MLX : mlx-community",
        files: [
            File(name: "config.json", url: paddle("config.json"), size: 2_701,
                 sha256: "63d6979def77caac26a6cbf9798764d06a534878723c8e84681dbeb29a520cc5"),
            File(name: "generation_config.json", url: paddle("generation_config.json"), size: 133,
                 sha256: "f688e88f7f102d267e2d4b774b521f019f92ad279ad4b9cfbf7d1fd9f6abd28c"),
            File(name: "model.safetensors.index.json", url: paddle("model.safetensors.index.json"), size: 69_880,
                 sha256: "6b27d4a81b0461e6d65431072ad6d617d83c95213de7ba9684abf1e79c2fe095"),
            File(name: "preprocessor_config.json", url: paddle("preprocessor_config.json"), size: 641,
                 sha256: "111872ab1e8bb7fd040ac5087bfced7ab8f011f02139b088cba294964c3b1d0e"),
            File(name: "processor_config.json", url: paddle("processor_config.json"), size: 609,
                 sha256: "37e0b148483ccbd862ec95e5a4ccd9d5a6a8e79e8b49db95eeefcb94fcb436e2"),
            File(name: "special_tokens_map.json", url: paddle("special_tokens_map.json"), size: 1_152,
                 sha256: "215bf3a1b155fafe3497f8790bedf280af92d29c2f0286c2f87a5c78baff8f7c"),
            File(name: "added_tokens.json", url: paddle("added_tokens.json"), size: 25_435,
                 sha256: "d6c4f5455c5a5f4fe27fc12fcb48e1823829ace3cf43c64fd9f08199e0c91a73"),
            File(name: "tokenizer_config.json", url: paddle("tokenizer_config.json"), size: 950,
                 sha256: "166973d1c25b8362213b2c8959327308bb9f013e884ee50ebf268c34ab15120e"),
            File(name: "chat_template.jinja", url: paddle("chat_template.jinja"), size: 1_474,
                 sha256: "2f27812dab7f333e471884e0c803d807f11953d5453140dfb1aaba234f872bc8"),
            File(name: "LICENSE", url: paddle("LICENSE"), size: 11_376,
                 sha256: "b8c4d7deccd236af023af1c88c4d4e8f0fc2f41914e0fb23a3ec9678fb5a8456"),
            File(name: "tokenizer.json", url: paddle("tokenizer.json"), size: 11_189_060,
                 sha256: "c8a215a59183d0d0781adc33bacd3ce6162716f7fd568fb30234a74d69803a7d"),
            File(name: "model.safetensors", url: paddle("model.safetensors"), size: 1_088_866_630,
                 sha256: "c20ee2be998256854822389cc1e0876b9e316b7df058197ee49de44cc03535e1"),
        ])

    /// Les deux IA de la lecture à deux, dans l'ordre où elles passent.
    static let duoModels: [ModelSpec] = [.ovisocr3, .paddleocrvl]

    /// Kit de base (PLAN-KITS-OCR-001), installé et supprimé d'un bloc : NDLOCR-Lite lit, PP-OCRv5 place chaque caractère.
    static let baseKit: [ModelSpec] = [.ndlocr, .ppocr5]

    /// PP-DocLayout v3 (PaddleOCR / PP-Structure, Apache-2.0), version ONNX de RapidLayout :
    /// zones de la page (titre, texte, tableau, légende…) **et ordre de lecture**.
    static let ppdoclayout = ModelSpec(
        id: "ppdoclayout", title: String(localized: "PP-DocLayout v3 (mise en page)", bundle: .main),
        summary: String(localized: "Repère titres, paragraphes, colonnes, tableaux et légendes, avec l'ordre de lecture. Pour le texte mis en forme.", bundle: .main),
        license: String(localized: "Apache-2.0 (PaddlePaddle) — conversion ONNX : RapidAI/RapidLayout", bundle: .main),
        files: [File(name: "layout.onnx", url: URL(string: "https://www.modelscope.cn/models/RapidAI/RapidLayout/resolve/v1.2.0/onnx/pp_doc_layout/pp_doc_layoutv3.onnx")!,
                     size: 130_502_330, sha256: "250dbad1dfb9e4983fab75e1bf5085cd56ec3f41d5c7d0f8623ec74856e7aa67")])

    /// DocLayout-YOLO DocStructBench (OpenDataLab, modèle de mise en page de MinerU), version ONNX de RapidLayout.
    static let doclayoutyolo = ModelSpec(
        id: "doclayoutyolo", title: String(localized: "DocLayout-YOLO (mise en page de MinerU)", bundle: .main),
        summary: String(localized: "Repère titres, texte, tableaux, figures et légendes ; écarte en-têtes et pieds de page. Pour le texte mis en forme.", bundle: .main),
        license: String(localized: "AGPL-3.0 (OpenDataLab) — conversion ONNX : RapidAI/RapidLayout", bundle: .main),
        files: [File(name: "layout.onnx", url: URL(string: "https://www.modelscope.cn/models/RapidAI/RapidLayout/resolve/v1.2.0/onnx/doclayout/doclayout_yolo_docstructbench_imgsz1024.onnx")!,
                     size: 75_324_621, sha256: "3b452baef10ecabd615491bc82cc4d49475fbc2cd7a8e535044f2c6bb28fb9fe")])

    static let layoutModels: [ModelSpec] = [.ppdoclayout, .doclayoutyolo]

    /// Supertonic 3 (Supertone, OpenRAIL-M) : voix de l'app pour lire les réponses du chat, hors ligne (PLAN-VOIX-001,
    /// option B). Révision Hugging Face épinglée ; tailles et SHA-256 relevés le 19/12/2026 (égaux à ceux publiés).
    static let supertonic = ModelSpec(
        id: "supertonic", title: String(localized: "Supertonic 3 (voix de lecture)", bundle: .main),
        summary: String(localized: "Voix naturelle qui lit les réponses du chat, hors ligne. 10 voix au choix (femmes et hommes) dans les réglages du chat.", bundle: .main),
        license: String(localized: "OpenRAIL-M (Supertone)", bundle: .main),
        files: [
            File(name: "duration_predictor.onnx", url: supertonic("onnx/duration_predictor.onnx"), size: 3_700_147,
                 sha256: "c3eb91414d5ff8a7a239b7fe9e34e7e2bf8a8140d8375ffb14718b1c639325db"),
            File(name: "text_encoder.onnx", url: supertonic("onnx/text_encoder.onnx"), size: 36_416_150,
                 sha256: "c7befd5ea8c3119769e8a6c1486c4edc6a3bc8365c67621c881bbb774b9902ff"),
            File(name: "vector_estimator.onnx", url: supertonic("onnx/vector_estimator.onnx"), size: 256_534_781,
                 sha256: "883ac868ea0275ef0e991524dc64f16b3c0376efd7c320af6b53f5b780d7c61c"),
            File(name: "vocoder.onnx", url: supertonic("onnx/vocoder.onnx"), size: 101_424_195,
                 sha256: "085de76dd8e8d5836d6ca66826601f615939218f90e519f70ee8a36ed2a4c4ba"),
            File(name: "tts.json", url: supertonic("onnx/tts.json"), size: 8_253,
                 sha256: "42078d3aef1cd43ab43021f3c54f47d2d75ceb4e75f627f118890128b06a0d09"),
            File(name: "unicode_indexer.json", url: supertonic("onnx/unicode_indexer.json"), size: 277_676,
                 sha256: "9bf7346e43883a81f8645c81224f786d43c5b57f3641f6e7671a7d6c493cb24f"),
            File(name: "voice-F1.json", url: supertonic("voice_styles/F1.json"), size: 292_046,
                 sha256: "bbdec6ee00231c2c742ad05483df5334cab3b52fda3ba38e6a07059c4563dbc2"),
            File(name: "voice-F2.json", url: supertonic("voice_styles/F2.json"), size: 292_423,
                 sha256: "7c722c6a72707b1a77f035d67f0d1351ba187738e06f7683e8c72b1df3477fc6"),
            File(name: "voice-F3.json", url: supertonic("voice_styles/F3.json"), size: 290_794,
                 sha256: "12f6ef2573baa2defa1128069cb59f203e3ab67c92af77b42df8a0e3a2f7c6ab"),
            File(name: "voice-F4.json", url: supertonic("voice_styles/F4.json"), size: 291_808,
                 sha256: "c2fa764c1225a76dfc3e2c73e8aa4f70d9ee48793860eb34c295fff01c2e032b"),
            File(name: "voice-F5.json", url: supertonic("voice_styles/F5.json"), size: 291_479,
                 sha256: "45966e73316415626cf41a7d1c6f3b4c70dbc1ba2bee5c1978ef0ce33244fc8d"),
            File(name: "voice-M1.json", url: supertonic("voice_styles/M1.json"), size: 291_748,
                 sha256: "e35604687f5d23694b8e91593a93eec0e4eca6c0b02bb8ed69139ab2ea6b0a5b"),
            File(name: "voice-M2.json", url: supertonic("voice_styles/M2.json"), size: 292_055,
                 sha256: "b76cbf62bac707c710cf0ae5aba5e31eea1a6339a9734bfae33ab98499534a50"),
            File(name: "voice-M3.json", url: supertonic("voice_styles/M3.json"), size: 290_198,
                 sha256: "ea1ac35ccb91b0d7ecad533a2fbd0eec10c91513d8951e3b25fbba99954e159b"),
            File(name: "voice-M4.json", url: supertonic("voice_styles/M4.json"), size: 291_522,
                 sha256: "ca8eefad4fcd989c9379032ff3e50738adc547eeb5e221b82593a6d7b3bac303"),
            File(name: "voice-M5.json", url: supertonic("voice_styles/M5.json"), size: 291_469,
                 sha256: "dd22b92740314321f8ae11c5e87f8dd60d060f15dd3a632b5adf77f471f77af2"),
        ])

    private static func ndlV2(_ name: String) -> URL {
        URL(string: "https://raw.githubusercontent.com/ndl-lab/ndlocr-lite/339d8e458774f8f63b833135df16ccae500eb04a/src/model/" + name)!
    }

    /// Fichiers de la version 1 remplacés par la v2 (mêmes noms sans `-v2`).
    static let ndlocrV1Files = ["deim.onnx", "parseq30.onnx", "parseq50.onnx"]

    private static func ndl(_ path: String) -> URL {
        URL(string: "https://raw.githubusercontent.com/ndl-lab/ndlocr-lite/d001dad2013ceabb5736ff8d637474e443eb73c2/" + path)!
    }

    private static func hymt(_ name: String) -> URL {
        URL(string: "https://huggingface.co/netprojects/Hy-MT3-7B-MLX-4bit/resolve/d0c36a26586a4d2eccd8bf68aff5be1f079a9865/" + name)!
    }

    private static func gemma(_ name: String) -> URL {
        URL(string: "https://huggingface.co/McG-221/gemma-4-E4B-it-heretic-mlx-4Bit/resolve/b0caa71ef36eabebafb01e23904195e751c5f8c4/" + name)!
    }

    private static func qwen35(_ name: String) -> URL {
        URL(string: "https://huggingface.co/mlx-community/Qwen3.5-4B-4bit/resolve/0e7ffd5c629ef7719d4cbc04069232580bfa9d9c/" + name)!
    }

    private static func ovis(_ name: String) -> URL {
        URL(string: "https://huggingface.co/tokimoa/ovisocr2-mlx-8bit/resolve/3f339323b95c61ab2c2ee77023d2cfa66b150aaa/" + name)!
    }

    private static func ovis3(_ name: String) -> URL {
        URL(string: "https://huggingface.co/fwgpiyawudk/OvisOCR3-mlx-8bit/resolve/702a71f233a208be050b12779ee29fdd1eb2dab3/" + name)!
    }

    private static func paddle(_ name: String) -> URL {
        URL(string: "https://huggingface.co/mlx-community/PaddleOCR-VL-1.8-8bit/resolve/4c7db27f2445ca044fd9fca33096ad1e1733e166/" + name)!
    }

    private static func supertonic(_ path: String) -> URL {
        URL(string: "https://huggingface.co/Supertone/supertonic-3/resolve/3cadd1ee6394adea1bd021217a0e650ede09a323/" + path)!
    }

    private static func glm(_ name: String) -> URL {
        URL(string: "https://huggingface.co/mlx-community/GLM-OCR-4bit/resolve/97f587506984cc92fa69b2694b4128e53db6b081/" + name)!
    }
}

/// Modèles installés dans `Application Support/Kyokasho/Models/<id>`.
/// Téléchargement à la demande, reprise si coupé, empreinte SHA-256 vérifiée.
public final class ModelStore: @unchecked Sendable {
    public static let shared = ModelStore(root: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Kyokasho/Models", isDirectory: true))

    public let root: URL
    private let lock = NSLock()
    private var resumeData: [URL: Data] = [:]

    public enum StoreError: LocalizedError {
        case badChecksum(String), httpStatus(Int)
        public var errorDescription: String? {
            switch self {
            case .badChecksum(let name): return String(localized: "Fichier abîmé (\(name)) : empreinte différente. Relance le téléchargement.", bundle: .main)
            case .httpStatus(let code): return String(localized: "Le serveur a répondu \(code).", bundle: .main)
            }
        }
    }

    public init(root: URL) {
        self.root = root
    }

    public func directory(_ spec: ModelSpec) -> URL { root.appendingPathComponent(spec.id, isDirectory: true) }

    public func url(_ spec: ModelSpec, _ file: String) -> URL { directory(spec).appendingPathComponent(file) }

    /// Tous les fichiers sont là (un fichier n'est rangé qu'une fois vérifié).
    public func isInstalled(_ spec: ModelSpec) -> Bool {
        spec.files.allSatisfy { FileManager.default.fileExists(atPath: url(spec, $0.name).path) }
    }

    /// Version 1 de NDLOCR-Lite entière, quand la v2 ne l'est pas encore.
    public var hasNDLOCRv1: Bool {
        !isInstalled(.ndlocr) && (ModelSpec.ndlocrV1Files + ["parseq100.onnx", "NDLmoji.yaml"])
            .allSatisfy { FileManager.default.fileExists(atPath: url(.ndlocr, $0).path) }
    }

    /// Fichier à ouvrir pour `name` (nom de la version 1) : celui de la v2 dès qu'elle est entière, jamais un mélange.
    public func ndlocrURL(_ name: String) -> URL {
        let v2 = ModelSpec.ndlocrV1Files.contains(name) && isInstalled(.ndlocr)
        return url(.ndlocr, v2 ? name.replacingOccurrences(of: ".onnx", with: "-v2.onnx") : name)
    }

    /// Place occupée sur le disque.
    public func installedSize(_ spec: ModelSpec) -> Int64 {
        spec.files.reduce(0) { total, file in
            let attributes = try? FileManager.default.attributesOfItem(atPath: url(spec, file.name).path)
            return total + ((attributes?[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }

    /// Reste à télécharger : fichiers absents seulement, une installation interrompue garde ceux déjà reçus en entier.
    public func remainingSize(_ specs: [ModelSpec]) -> Int64 {
        specs.reduce(0) { total, spec in
            total + spec.files.filter { !FileManager.default.fileExists(atPath: url(spec, $0.name).path) }.reduce(0) { $0 + $1.size }
        }
    }

    public func delete(_ spec: ModelSpec) throws {
        let dir = directory(spec)
        if FileManager.default.fileExists(atPath: dir.path) { try FileManager.default.removeItem(at: dir) }
    }

    /// Télécharge les fichiers manquants. `progress(octets reçus, total)` ; annulable (la reprise est gardée).
    public func download(_ spec: ModelSpec, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        try FileManager.default.createDirectory(at: directory(spec), withIntermediateDirectories: true)
        let total = spec.totalSize
        var done: Int64 = 0
        for file in spec.files {
            let destination = url(spec, file.name)
            if FileManager.default.fileExists(atPath: destination.path) {
                done += file.size
                progress(done, total)
                continue
            }
            let base = done
            let temp = try await fetch(file.url) { received in progress(base + received, total) }
            if let expected = file.sha256 {
                guard try Self.sha256(of: temp) == expected else {
                    try? FileManager.default.removeItem(at: temp)
                    throw StoreError.badChecksum(file.name)
                }
            }
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: temp, to: destination)
            done += file.size
            progress(done, total)
        }
        // v2 entière : la version 1 ne sert plus. Un échec ne coûte que de la place ; retenté à la prochaine installation.
        if spec.id == ModelSpec.ndlocr.id { for name in ModelSpec.ndlocrV1Files { try? FileManager.default.removeItem(at: url(spec, name)) } }
    }

    /// Téléchargement d'un fichier vers un fichier temporaire à nous (reprise si une partie existe).
    private func fetch(_ remote: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        let delegate = DownloadDelegate(progress: progress)
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let previous = lock.withLock { resumeData.removeValue(forKey: remote) }
        let task = previous.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: remote)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                delegate.completion = { [weak self] result in
                    if case .failure(let error) = result,
                       let data = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                        self?.lock.withLock { self?.resumeData[remote] = data }
                    }
                    continuation.resume(with: result)
                }
                task.resume()
            }
        } onCancel: {
            task.cancel { [weak self] data in
                if let data { self?.lock.withLock { self?.resumeData[remote] = data } }
            }
        }
    }

    public static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        // Sans ce pool, chaque bloc lu reste en mémoire jusqu'à la fin : un modèle de 3 Go occupait 3,2 Go.
        while try autoreleasepool(invoking: {
            guard let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty else { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let progress: @Sendable (Int64) -> Void
    var completion: ((Result<URL, Error>) -> Void)?

    init(progress: @escaping @Sendable (Int64) -> Void) {
        self.progress = progress
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        progress(totalBytesWritten)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            finish(.failure(ModelStore.StoreError.httpStatus(http.statusCode)))
            return
        }
        // Le fichier du système disparaît à la sortie de cette méthode : on le déplace tout de suite.
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("model-" + UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: location, to: kept)
            finish(.success(kept))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }

    private func finish(_ result: Result<URL, Error>) {
        completion?(result)
        completion = nil
    }
}
