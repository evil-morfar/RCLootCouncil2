"""Tests for extract_bis.py. Run with: python3 tools/bis/test_extract_bis.py"""

import unittest

import extract_bis as bis

SPEC_PAGE = """WOW FOREVER             /       TIER 1                           ‹ ÍNDICE


Druid / Feral Tank
3 piezas recomendadas                •    Pulsa un objeto para consultar el reparto de botín.



 RANURA                     OBJETO / MEJORA                                     ZONA / JEFE O REQUISITO


                            Testing Crown, Hat of Tests                         Hyjal Summit
 Cabeza
                            Lesser Arcanum of Testing                           The Test King

                            Tester's Signet                                     Barrow Deeps
 Anillo 1
                            —                                                   Trash

                            Card: Test                                          125 Tarnished Undermine Real
 Abalorio 2
                            —                                                   Quest Giver

— Sin dato en la guía                                                    Abrir guía original ↗

WOWTBC.GG       /   22 DIC 2026                                                               03
"""

LOOT_PAGE = """WOW FOREVER          /   TIER 1                                      ‹ ÍNDICE


Hyjal Summit
Botín T1   /   El número indica cuántas especializaciones tienen el objeto como BiS.



OBJETO Y ESPECIALIZACIONES                                  JEFE O PROCEDENCIA           SPECS


Testing Crown, Hat of Tests                                 The Test King                  01
Druid · Feral Tank


Tester's Signet                                             Trash                          03
Druid · Feral Tank / Hunter · Beast Mastery (BM) / Rogue ·
Assassination


Card: Test                                                  World drop ·                   01
Druid · Feral Tank


WOWTBC.GG      /   22 DIC 2026                                                            32
"""


class ParseSpecPages(unittest.TestCase):
    def test_reads_class_spec_and_items(self):
        self.assertEqual(
            bis.parse_spec_pages([SPEC_PAGE]),
            {("DRUID", "Feral Tank"): ["Testing Crown, Hat of Tests", "Tester's Signet", "Card: Test"]},
        )

    def test_fails_when_announced_count_differs(self):
        broken = SPEC_PAGE.replace("3 piezas", "4 piezas")
        with self.assertRaisesRegex(ValueError, "Feral Tank.*4.*3"):
            bis.parse_spec_pages([broken])

    def test_ignores_other_pages(self):
        self.assertEqual(bis.parse_spec_pages([LOOT_PAGE]), {})

    def test_removes_abbreviation_from_spec(self):
        page = SPEC_PAGE.replace("Druid / Feral Tank", "Hunter / Marksmanship (MM)")
        self.assertIn(("HUNTER", "Marksmanship"), bis.parse_spec_pages([page]))


class ParseLootPages(unittest.TestCase):
    def test_reads_items_with_wrapped_specs(self):
        self.assertEqual(
            bis.parse_loot_pages([LOOT_PAGE]),
            {
                "Testing Crown, Hat of Tests": {("DRUID", "Feral Tank")},
                "Tester's Signet": {
                    ("DRUID", "Feral Tank"),
                    ("HUNTER", "Beast Mastery"),
                    ("ROGUE", "Assassination"),
                },
                "Card: Test": {("DRUID", "Feral Tank")},
            },
        )

    def test_fails_when_announced_count_differs(self):
        broken = LOOT_PAGE.replace("Trash                          03", "Trash                          02")
        with self.assertRaisesRegex(ValueError, "Tester's Signet"):
            bis.parse_loot_pages([broken])

    def test_ignores_other_pages(self):
        self.assertEqual(bis.parse_loot_pages([SPEC_PAGE]), {})


class CrossCheck(unittest.TestCase):
    specs = {("DRUID", "Balance"): ["A", "B"], ("MAGE", "Fire"): ["A"]}

    def test_no_differences(self):
        loot = {"A": {("DRUID", "Balance"), ("MAGE", "Fire")}, "B": {("DRUID", "Balance")}}
        self.assertEqual(bis.cross_check(self.specs, loot), [])

    def test_reports_differences_both_ways(self):
        loot = {"A": {("DRUID", "Balance")}, "C": {("MAGE", "Fire")}}
        problems = "\n".join(bis.cross_check(self.specs, loot))
        for item in ("A", "B", "C"):
            self.assertIn(item, problems)


class ToLua(unittest.TestCase):
    def test_output(self):
        lua = bis.to_lua({("DRUID", "Feral Tank"): ["Tester's Signet", 'Say "Hi"\\']}, "test.pdf")
        self.assertIn('["Feral Tank"] = {', lua)
        self.assertIn('["Tester\'s Signet"] = true,', lua)
        self.assertIn('["Say \\"Hi\\"\\\\"] = true,', lua)

    def test_is_deterministic(self):
        first = bis.to_lua({("MAGE", "Fire"): ["B", "A"], ("DRUID", "Balance"): ["C"]}, "x")
        second = bis.to_lua({("DRUID", "Balance"): ["C"], ("MAGE", "Fire"): ["A", "B"]}, "x")
        self.assertEqual(first, second)


if __name__ == "__main__":
    unittest.main()
