import json
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
PRODUCTS_DIR = REPO_ROOT / "web/site/assets/products"


class TestProductVisualsTaxonomy(unittest.TestCase):
    def test_all_36_slugs_defined_and_generated_webps_valid(self):
        from scripts.auto_catalog.product_visuals import (
            ALL_VISUAL_SLUGS,
            PRODUCT_VISUAL_BASE_URL,
            missing_visual_slugs,
        )

        self.assertEqual(len(ALL_VISUAL_SLUGS), 36)
        self.assertEqual(len(set(ALL_VISUAL_SLUGS)), 36)
        self.assertEqual(
            PRODUCT_VISUAL_BASE_URL,
            "https://promomaps.web.app/assets/products",
        )
        # Verify all 36 WebP files exist on disk, are valid RIFF/WEBP, and <= 60 KB
        self.assertEqual(missing_visual_slugs(PRODUCTS_DIR), [])
        present = [PRODUCTS_DIR / f"{slug}.webp" for slug in ALL_VISUAL_SLUGS]
        self.assertEqual(len(present), 36)
        for path in present:
            raw = path.read_bytes()
            self.assertEqual(raw[:4], b"RIFF", f"{path.name} missing RIFF header")
            self.assertEqual(raw[8:12], b"WEBP", f"{path.name} missing WEBP signature")
            self.assertGreater(len(raw), 1024, f"{path.name} unexpectedly tiny")
            self.assertLessEqual(len(raw), 61_440, f"{path.name} exceeds 60 KB cap")

    def test_collision_priority_rules(self):
        from scripts.auto_catalog.product_visuals import (
            PRODUCT_VISUAL_BASE_URL,
            resolve_product_visual,
        )

        cases = [
            ("Fairy Maxpower Detergent de Vase Lamaie (cu PENNY Card)", "home_diy", "detergent-vase"),
            ("Sirop Capri-Sun Fairy Berry, fara zahar, 0.6 l", "groceries", "suc-racoritoare"),
            ("Ciocolata cu lapte Milka, 90 g", "groceries", "ciocolata"),
            ("Philadelphia Original Crema Branza Simpla 175g", "groceries", "branza-cascaval"),
            ("Crema anti-rid Nivea Q10 Collagen Expert, 50 ml", "pharmacy", "ingrijire-piele"),
            ("Carpathian Feteasca Neagra 46% alc., + 2 Pahare, 0.7L", "groceries", "spirtoase"),
            ("Budureasca Feteasca Neagra vin dms + Garantie sgr 0.5lei", "groceries", "vin"),
            ("Cafea boabe Julius Meinl Premium Espresso, 1 kg", "groceries", "cafea-boabe"),
            ("Capsule cafea Jacobs Lungo 06 Classico, 10 capsule", "groceries", "cafea-capsule"),
            ("Semana Balsam Blue Whisper 75 Spalari (cu PENNY Card)", "home_diy", "detergent-rufe"),
            ("Sapun lichid hidratant cu lapte de migdale 500 ml", "pharmacy", "igiena-personala"),
            ("Serviciu de masa Luminarc Cosy Milky, opal, 16 piese", "groceries", "bucatarie-vesela"),
            ("Coniac Martell VSOP, 40%, 0.7l + 2 pahare", "groceries", "spirtoase"),
            ("CHEF SELECT Tort cu ciocolată și aromă de vanilie", "groceries", "tort-prajituri"),
            ("Bautura din Ovaz, Barista Vegan Oatly, 1l", "groceries", "lapte-vegetal"),
            ("Fragedo Piept de pui Dezosat Fara Piele", "groceries", "carne-pui"),
            ("Fragedo Piept de pui Dezosat Fara Piele Tava kg (cu PENNY Card)", "groceries", "carne-pui"),
            ("Ceafă de porc cu os, feliată", "groceries", "carne-porc-vita"),
            ("Pulpă de porc fără os, 1 kg", "groceries", "carne-porc-vita"),
            ("Caroli Carnati Cabanos (cu PENNY Card)", "groceries", "mezeluri-carnati"),
            ("Bonito Salata cu Icre Crap Ceapa 70g", "groceries", "peste-fructe-mare"),
            ("Ton file Kaiser Franz Josef in ulei 170 g", "groceries", "peste-fructe-mare"),
            ("Zarea After Eight Lichior De Ciocolata Cu Menta 0.7L", "groceries", "spirtoase"),
            ("Selection Bourbon Vanilla Beans 4g (cu PENNY Card)", "groceries", "ulei-conserve-sosuri"),
            ("Praline de ciocolata cu lapte, crema de pere si aroma de vin Kandia, 110 g", "groceries", "ciocolata"),
            ("Ciocolată neagră 50% cacao 100g", "groceries", "ciocolata"),
            ("Smântână 35% grăsime 200g", "groceries", "lapte-vegetal"),
            ("Pfanner Băutură necarbo merisoare 2L", "groceries", "suc-racoritoare"),
            ("Riunite Lambrusco rosé 0,75 l", "groceries", "vin"),
            ("Zebo Moscato 0,75 l", "groceries", "vin"),
            ("Remy Vsop 0.7L", "groceries", "spirtoase"),
            ("Laveta Oti microfibra", "home_diy", "curatenie-casa"),
            ("Nufar Solutie Pentru Scos Pete 500 ml", "home_diy", "curatenie-casa"),
            ("Hartie ornament pentru vopsit oua, multicolor", "groceries", "cos-casa-ingrijire"),
            ("", "groceries", "cos-alimente"),
            ("", "home_diy", "cos-casa-ingrijire"),
            ("", "pharmacy", "cos-casa-ingrijire"),
        ]
        for title, cat, expected_slug in cases:
            slug, url = resolve_product_visual(title, cat)
            self.assertEqual(
                slug,
                expected_slug,
                f"Expected {expected_slug!r} for {title!r} (cat={cat!r}), got {slug!r}",
            )
            self.assertEqual(url, f"{PRODUCT_VISUAL_BASE_URL}/{expected_slug}.webp")

    def test_live_catalog_specific_visual_coverage_at_least_90_percent(self):
        from scripts.auto_catalog.product_visuals import resolve_product_visual

        full_path = REPO_ROOT / "web/site/catalog/promotions-full.json"
        if not full_path.exists():
            self.skipTest("promotions-full.json not built yet")
        data = json.loads(full_path.read_text("utf-8"))
        unique_items = sorted({(p.get("category") or "groceries", p["title"]) for p in data["promotions"]})
        self.assertGreater(len(unique_items), 50)
        generic = {"cos-alimente", "cos-casa-ingrijire"}
        specific_hits = 0
        fallbacks = []
        for cat, title in unique_items:
            slug, _ = resolve_product_visual(title, cat)
            if slug not in generic:
                specific_hits += 1
            else:
                fallbacks.append((cat, title))
        ratio = specific_hits / len(unique_items)
        self.assertGreaterEqual(
            ratio,
            0.90,
            f"Specific visual coverage {ratio:.1%} < 90% ({len(fallbacks)} fallbacks, sample: {fallbacks[:10]})",
        )


if __name__ == "__main__":
    unittest.main()
