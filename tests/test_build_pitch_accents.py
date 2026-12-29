# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Accents d'UniDic complétés par Kanjium : jamais un accent inventé, crédit en tête, mauvaise source refusée."""

from pathlib import Path
import struct
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools"))
from build_pitch_accents import build, features, merge  # noqa: E402


def row(orth, kana, accent, pos="名詞", detail="普通名詞", place="一般", base=None):
    fields = ["*"] * 26
    fields[0:4] = [pos, detail, place, "*"]
    fields[8], fields[10], fields[18], fields[23] = orth, base or orth, kana, accent
    return ",".join(f'"{field}"' if "," in field else field for field in fields)


class BuildPitchAccentsTests(unittest.TestCase):
    def merged(self, rows, kanjium=""):
        return dict((tuple(line.split("\t")[:2]), line.split("\t")[2]) for line in merge(rows, kanjium))

    def test_unidic_first_then_kanjium(self):
        found = self.merged([row("部屋", "ヘヤ", "2"), row("食べ", "タベル", "9", "動詞", base="食べる"), row("食べる", "タベル", "2", "動詞")],
                            "部屋\tへや\t2,0\n日本語\tにほんご\t0\nスーパー\t\t1\n")
        self.assertEqual(found, {("部屋", "へや"): "2", ("食べる", "たべる"): "2", ("日本語", "にほんご"): "0",
                                 ("スーパー", "すーぱー"): "1"})

    def test_an_accent_that_depends_on_the_use_is_not_mixed(self):
        # 多分 : 1 pour « peut-être » (adverbe), 0 pour « beaucoup » (nom) ; l'app ne sait pas lequel est lu.
        rows = [row("多分", "タブン", "0,1"), row("大体", "ダイタイ", "3"), row("大事", "ダイジ", "1,3")]
        kanjium = "多分\tたぶん\t(名;形動)0,(副)1\n大事\tだいじ\t(名)1,3,(形動)0,3\n大体\tだいたい\t(副)0,(名)0,2\n結構\tけっこう\t(名)0,3,(副)1\n案外\tあんがい\t(名)0,(副)9\n"
        self.assertEqual(self.merged(rows, kanjium), {("大事", "だいじ"): "3"})

    def test_two_words_written_alike_are_not_guessed(self):
        rows = [row("ボタン", "ボタン", "0"), row("ボタン", "ボタン", "1"), row("それ", "ソレ", "0"), row("それ", "ソレ", "1"),
                row("案外", "アンガイ", "0,1"), row("案外", "アンガイ", "1,0")]
        rows += [row("大事", "ダイジ", "1,3"), row("大事", "ダイジ", "0,3", "形状詞")]
        # Kanjium tranche pour un mot en kanjis ; en kana, son « それ » (1) est l'interjection, pas le pronom (0).
        self.assertEqual(self.merged(rows, "それ\t\t1\n大事\tだいじ\t1,3,0\n"), {("大事", "だいじ"): "1,3,0", ("案外", "あんがい"): "0,1"})

    def test_contradicting_sources_show_nothing(self):
        self.assertEqual(self.merged([row("病虫害", "ビョウチュウガイ", "0")], "病虫害\tびょうちゅうがい\t3\n"), {})

    def test_the_accents_of_two_halves_are_not_those_of_the_word(self):
        # 内閣総理大臣 se dit en deux groupes, ないかく [1] puis そうりだいじん [4] : Kanjium écrit « 1,4 », comme deux accents au choix.
        halves = "内閣\tないかく\t1\n一\tひと\t2\n万世\tばんせい\t1\n電子\tでんし\t1\nブッ\tぶっ\t1\n"
        found = self.merged([row("相変わらず", "アイカワラズ", "0"), row("相", "アイ", "1")], halves
                            + "内閣総理大臣\tないかくそうりだいじん\t1,4\n万世一系\tばんせいいっけい\t1\n一休み\tひとやすみ\t2\n電子辞書\tでんしじしょ\t4\nブッシュマン\t\t1\n")
        words = {word for word, _ in found}
        self.assertEqual(words, {"内閣", "一", "万世", "電子", "ブッ", "相", "相変わらず", "一休み", "電子辞書", "ブッシュマン"})

    def test_only_words_and_places(self):
        rows = [row("橋", "ハシ", "2"), row("橋", "ハシ", "1", detail="固有名詞", place="人名"), row("京都", "キョウト", "1", detail="固有名詞", place="地名"),
                row("田中", "タナカ", "0", detail="固有名詞", place="人名"), row("的", "テキ", "0", "接尾辞"), row("空", "カラ", "*")]
        self.assertEqual(self.merged(rows), {("橋", "はし"): "2", ("京都", "きょうと"): "1"})

    def test_an_accent_beyond_the_word_is_dropped(self):
        self.assertEqual(self.merged([row("客", "キャク", "0,3")], "駅\tえき\t5\n"), {("客", "きゃく"): "0"})

    def test_lines_are_sorted_by_bytes_and_sources_checked(self):
        names = "".join(row(word, "カ", "0") + "\0" for word in ("蚊", "か", "香")).encode()
        header = struct.pack("<10I", 0, 102, 0, 3, 1, 1, 4, 16, len(names), 0) + b"utf8".ljust(32, b"\0")
        with tempfile.TemporaryDirectory() as folder:
            unidic, kanjium = Path(folder) / "sys.dic", Path(folder) / "accents.txt"
            unidic.write_bytes(header + b"d" * 4 + b"t" * 16 + names)
            kanjium.write_text("香\tか\t0\n", encoding="utf-8")
            self.assertEqual(len(features(unidic.read_bytes())), 3)
            with self.assertRaises(ValueError):
                build(unidic, kanjium)
            credit, *lines = build(unidic, kanjium, None, None).splitlines()
        self.assertIn("CC BY-SA 4.0", credit)
        self.assertEqual(lines, sorted(lines, key=str.encode))


if __name__ == "__main__":
    unittest.main()
