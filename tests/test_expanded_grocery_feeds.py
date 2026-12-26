import unittest


class TestOsmStoreHarvestFilters(unittest.TestCase):
    def test_carrefour_excludes_express_and_keeps_hypermarket_and_market(self):
        from scripts.auto_catalog.harvest_osm_carrefour_penny import (
            filter_carrefour_osm_store,
        )

        # Express convenience stores must ALWAYS be excluded
        self.assertFalse(
            filter_carrefour_osm_store({"name": "Carrefour Express", "shop": "convenience"})
        )
        self.assertFalse(
            filter_carrefour_osm_store({"name": "Carrefour Express Unirii", "shop": "supermarket"})
        )
        self.assertFalse(
            filter_carrefour_osm_store({"brand": "Carrefour Express", "name": "Carrefour", "shop": "convenience"})
        )
        self.assertFalse(
            filter_carrefour_osm_store({"name": "Carrefour Contact", "shop": "convenience"})
        )
        self.assertFalse(
            filter_carrefour_osm_store({"name": "Șantier Carrefour", "shop": "supermarket"})
        )

        # Hypermarkets & Markets must be accepted
        self.assertTrue(
            filter_carrefour_osm_store({"name": "Carrefour", "shop": "supermarket"})
        )
        self.assertTrue(
            filter_carrefour_osm_store({"name": "Carrefour Hypermarket Orhideea", "shop": "supermarket"})
        )
        self.assertTrue(
            filter_carrefour_osm_store({"name": "Carrefour Market", "shop": "supermarket"})
        )
        self.assertTrue(
            filter_carrefour_osm_store({"brand": "Carrefour", "name": "Carrefour Băneasa", "shop": "department_store"})
        )

    def test_penny_filter_accepts_penny_supermarkets_and_excludes_non_stores(self):
        from scripts.auto_catalog.harvest_osm_carrefour_penny import (
            filter_penny_osm_store,
        )

        self.assertTrue(
            filter_penny_osm_store({"name": "Penny", "shop": "supermarket"})
        )
        self.assertTrue(
            filter_penny_osm_store({"name": "PENNY Market", "shop": "supermarket"})
        )
        self.assertTrue(
            filter_penny_osm_store({"brand": "Penny", "name": "PENNY.", "shop": "supermarket"})
        )
        self.assertFalse(
            filter_penny_osm_store({"name": "Penny Cafe", "amenity": "cafe"})
        )
        self.assertFalse(
            filter_penny_osm_store({"name": "Depozit Penny Logistic", "building": "warehouse"})
        )


class TestDeepenedChainExtractors(unittest.TestCase):
    def test_auchan_grocery_focus_and_non_grocery_filter(self):
        from scripts.auto_catalog.fetch_live_sales import (
            is_non_grocery_clutter,
            select_grocery_focused_auchan,
        )

        self.assertTrue(is_non_grocery_clutter("Glob de Crăciun sticlă roșu 8cm"))
        self.assertTrue(is_non_grocery_clutter("Jucărie de pluș ursuleț 30cm"))
        self.assertTrue(is_non_grocery_clutter("Cablu HDMI High Speed 2m"))
        self.assertFalse(is_non_grocery_clutter("Cafea boabe Jacobs Kronung 1kg"))
        self.assertFalse(is_non_grocery_clutter("Detergent lichid Ariel Mountain Spring 2.5L"))

        mixed = [
            {"title": f"Cafea Jacobs {i}", "category": "groceries", "discount_pct": 30, "promo_price": 20.0}
            for i in range(10)
        ] + [
            {"title": f"Glob brad Craciun {i}", "category": "other", "discount_pct": 50, "promo_price": 5.0}
            for i in range(10)
        ] + [
            {"title": f"Tigaie Tefal {i}", "category": "home_diy", "discount_pct": 40, "promo_price": 45.0}
            for i in range(4)
        ]
        selected = select_grocery_focused_auchan(mixed, limit=12)
        self.assertTrue(all("Glob brad" not in x["title"] for x in selected))
        grocery_count = sum(1 for x in selected if x["category"] in ("groceries", "pharmacy", "home_diy"))
        self.assertGreaterEqual(grocery_count / len(selected), 0.75)

    def test_loyalty_tag_formatting(self):
        from scripts.auto_catalog.fetch_live_sales import append_loyalty_tag

        self.assertEqual(
            append_loyalty_tag("Cafea Jacobs 500g", "Kaufland Card"),
            "Cafea Jacobs 500g (cu Kaufland Card)",
        )
        # Never duplicates existing tag
        self.assertEqual(
            append_loyalty_tag("Cafea Jacobs 500g (cu Kaufland Card)", "Kaufland Card"),
            "Cafea Jacobs 500g (cu Kaufland Card)",
        )
        self.assertEqual(
            append_loyalty_tag("Lapte Zuzu 1L", None),
            "Lapte Zuzu 1L",
        )


class TestPennyAndCarrefourParsers(unittest.TestCase):
    def test_parse_penny_nuxt_offers_resolves_loyalty_and_regular_discounts(self):
        import json
        from scripts.auto_catalog.fetch_penny_offers import parse_penny_nuxt_offers

        # Minimal authentic Nuxt 3 indexed hydration payload matching penny.ro/oferte
        nuxt_array = [
            ["ShallowReactive", 1],
            {"products": 2},
            [3, 12],
            # Product 1: loyalty discount (459 bani = 4.59 RON vs regular 715 bani = 7.15 RON)
            {"name": 4, "amount": 5, "images": 6, "price": 8, "category": 11},
            "DR.OETKER CACAO PUDRA",
            "50 g",
            [7],
            "https://images.cdn.europe-west1.gcp.commercetools.com/test/cacao.jpg",
            {"loyalty": 9, "regular": 10, "validityStart": 20, "validityEnd": 21},
            {"value": 22},
            {"value": 23},
            "Ingrediente patiserie",
            # Product 2: non-discounted item (regular == lowest, no loyalty) -> must be skipped
            {"name": 13, "amount": 14, "images": 15, "price": 17, "category": 11},
            "SARE FINA 1KG",
            "1 kg",
            [16],
            "https://images.cdn.europe-west1.gcp.commercetools.com/test/sare.jpg",
            {"regular": 18, "validityStart": 20, "validityEnd": 21},
            {"value": 19},
            250,
            "2026-12-16",
            "2026-12-22",
            459,
            715,
        ]
        html = f'<html><script id="__NUXT_DATA__" type="application/json">{json.dumps(nuxt_array)}</script></html>'
        offers = parse_penny_nuxt_offers(html, "https://www.penny.ro/oferte")
        self.assertEqual(len(offers), 1)
        o = offers[0]
        self.assertIn("PENNY Card", o["title"])
        self.assertAlmostEqual(o["promo_price"], 4.59, places=2)
        self.assertAlmostEqual(o["regular_price"], 7.15, places=2)
        self.assertEqual(o["valid_from"], "2026-12-16")
        self.assertEqual(o["valid_to"], "2026-12-22")
        self.assertEqual(
            o["image_url"],
            "https://images.cdn.europe-west1.gcp.commercetools.com/test/cacao.jpg",
        )

    def test_parse_carrefour_category_offers_extracts_discounted_cards_only(self):
        from scripts.auto_catalog.fetch_carrefour_offers import (
            parse_carrefour_category_offers,
        )

        html = """
        <div class="productItem">
          <div class="productItem-features"><span class="badge badge-discount"> -34% </span></div>
          <a href="https://carrefour.ro/produse/melitta-cafea-250g" class="productItem-image">
            <img class="Carrefour-lazy" src="https://cdn-media.carrefour.ro/AjaxLoader_1.gif"
                 data-src="https://cdn-media.carrefour.ro/media/catalog/product/melitta.webp"
                 alt="Melitta Original Excelent Cafea Macinata 250G">
          </a>
          <div class="productItem-name">
            <a href="https://carrefour.ro/produse/melitta-cafea-250g" title="Melitta Original Excelent Cafea Macinata 250G">
              Melitta Original Excelent Cafea Macinata 250G
            </a>
          </div>
          <div class="productItem-price">
            <div class="price-box" data-product-id="1348617">
              <div id="old-price-1348617" class="price price-old"><span>30</span><span><span>45</span><span>Lei</span></span></div>
              <div id="product-price-1348617" data-price-amount="19,99" class="price price-final"><span>19</span><span><span>99</span><span>Lei</span></span></div>
            </div>
          </div>
        </div>
        <div class="productItem">
          <a href="https://carrefour.ro/produse/normal-item" class="productItem-image">
            <img data-src="https://cdn-media.carrefour.ro/media/catalog/product/normal.webp" alt="Produs Fara Reducere">
          </a>
          <div class="productItem-name">
            <a href="https://carrefour.ro/produse/normal-item" title="Produs Fara Reducere">Produs Fara Reducere</a>
          </div>
          <div class="productItem-price">
            <div class="price-box" data-product-id="999">
              <div id="product-price-999" data-price-amount="24,49" class="price price-final"><span>24</span><span><span>49</span><span>Lei</span></span></div>
            </div>
          </div>
        </div>
        """
        offers = parse_carrefour_category_offers(
            html, "https://carrefour.ro/bacanie-carrefour/alimente/cafea"
        )
        self.assertEqual(len(offers), 1)
        o = offers[0]
        self.assertEqual(o["title"], "Melitta Original Excelent Cafea Macinata 250G")
        self.assertAlmostEqual(o["promo_price"], 19.99, places=2)
        self.assertAlmostEqual(o["regular_price"], 30.45, places=2)
        self.assertEqual(
            o["image_url"],
            "https://cdn-media.carrefour.ro/media/catalog/product/melitta.webp",
        )
        self.assertEqual(o["source_url"], "https://carrefour.ro/produse/melitta-cafea-250g")


class TestTwoTierCatalogBuilder(unittest.TestCase):
    def test_build_legacy_promotions_subset_respects_byte_cap_and_balances_cities_and_chains(self):
        import json
        from scripts.auto_catalog.build_and_verify_catalog import (
            build_legacy_promotions_subset,
        )

        chains = ("Kaufland", "Lidl", "Auchan", "Carrefour", "Penny")
        cities = [f"City{i:02d}" for i in range(42)]
        promos = []
        idx = 0
        for city in cities:
            for chain in chains:
                for k in range(15):
                    idx += 1
                    promos.append({
                        "id": f"30000000-0000-4000-8000-{idx:012x}",
                        "title": f"Produs {chain} {city} nr {k} extra padding text for realistic byte size",
                        "product": f"Produs {chain} nr {k}",
                        "brand": chain,
                        "description": f"Ofertă verificată {chain} România în {city} pentru testul de dimensiune.",
                        "discount": f"{20 + k}% off",
                        "promo_price": 9.99,
                        "regular_price": 14.99,
                        "discount_pct": 20.0 + k,
                        "chain_name": chain,
                        "city": city,
                        "valid_from": "2026-12-18",
                        "valid_to": "2026-12-25",
                        "store_id": f"40000000-0000-4000-8000-{idx:012x}",
                        "store_name": f"{chain} — {city}",
                        "store_address": f"Strada Principală 1, {city}",
                        "image_url": "https://example.com/img.jpg",
                        "source_url": "https://example.com/offer",
                    })
        # 3,150 promos -> well over 1.2 MB; cap tightly to 220_000 bytes to test trimming
        subset = build_legacy_promotions_subset(
            promos,
            meta_overhead_bytes=5_000,
            max_bytes=220_000,
        )
        raw_bytes = len(json.dumps(subset, ensure_ascii=False, separators=(",", ":")).encode("utf-8"))
        self.assertLessEqual(raw_bytes + 5_000, 220_000)
        self.assertGreater(len(subset), 100)
        # All 42 cities and all 5 chains must remain represented
        self.assertEqual(len({p["city"] for p in subset}), 42)
        self.assertEqual(len({p["chain_name"] for p in subset}), 5)

    def test_carry_forward_chain_deals_keeps_unexpired_and_drops_expired(self):
        from scripts.auto_catalog.build_and_verify_catalog import (
            carry_forward_chain_deals,
        )

        prev = [
            {
                "chain_name": "Penny",
                "title": "Lapte Penny 1L (cu PENNY Card)",
                "product": "Lapte Penny 1L",
                "promo_price": 4.99,
                "regular_price": 6.99,
                "discount_pct": 28.61,
                "valid_from": "2026-12-16",
                "valid_to": "2026-12-22",
                "image_url": "https://images.cdn.europe-west1.gcp.commercetools.com/lapte.jpg",
                "source_url": "https://www.penny.ro/oferte",
                "category": "groceries",
            },
            {
                "chain_name": "Penny",
                "title": "Expired Offer",
                "product": "Expired Offer",
                "promo_price": 3.0,
                "regular_price": 5.0,
                "discount_pct": 40.0,
                "valid_from": "2026-12-10",
                "valid_to": "2026-12-19",
                "image_url": "https://images.cdn.europe-west1.gcp.commercetools.com/old.jpg",
                "source_url": "https://www.penny.ro/oferte",
                "category": "groceries",
            },
            {
                "chain_name": "Lidl",
                "title": "Other Chain Deal",
                "product": "Other Chain Deal",
                "promo_price": 5.0,
                "regular_price": 8.0,
                "discount_pct": 37.5,
                "valid_from": "2026-12-16",
                "valid_to": "2026-12-23",
                "image_url": "https://www.lidl.ro/assets/test.png",
                "source_url": "https://www.lidl.ro/cataloage",
                "category": "groceries",
            },
        ]
        carried = carry_forward_chain_deals(
            "Penny", prev, today="2026-12-20", min_vf="2026-12-14"
        )
        self.assertEqual(len(carried), 1)
        self.assertEqual(carried[0]["title"], "Lapte Penny 1L (cu PENNY Card)")

    def test_infer_category_does_not_misclassify_food_creams_as_pharmacy(self):
        from scripts.auto_catalog.build_and_verify_catalog import infer_category

        # Food & coffee creams MUST classify as groceries, NEVER pharmacy
        self.assertEqual(infer_category("Melitta Originals Crema Cafea Boabe 1Kg"), "groceries")
        self.assertEqual(infer_category("Philadelphia Original Crema Branza Simpla 175g"), "groceries")
        self.assertEqual(infer_category("Milka Choco Croissant cu Crema de Cacao"), "groceries")
        self.assertEqual(infer_category("DELUXE Profiterol cu cremă cu fistic"), "groceries")
        # Skincare creams MUST still classify as pharmacy
        self.assertEqual(infer_category("Nivea Crema de fata hidratanta 50ml"), "pharmacy")
        self.assertEqual(infer_category("Crema de maini cu glicerina 100ml"), "pharmacy")

    def test_infer_category_does_not_misclassify_capri_sun_fairy_berry_as_home_diy(self):
        from scripts.auto_catalog.build_and_verify_catalog import infer_category

        self.assertEqual(
            infer_category("Sirop Capri-Sun Fairy Berry, fara zahar, 0.6 l"),
            "groceries",
        )
        self.assertEqual(
            infer_category("Fairy Maxpower Detergent de Vase Lamaie"),
            "home_diy",
        )

    def test_make_promo_emits_first_party_visual_and_illustrative_terms(self):
        from scripts.auto_catalog.build_and_verify_catalog import (
            is_local_first_party_visual,
            make_promo,
        )

        deal = {
            "title": "Semana Balsam Blue Whisper 75 Spalari (cu PENNY Card)",
            "product": "Semana Balsam",
            "brand": "Penny",
            "promo_price": 17.99,
            "regular_price": 25.39,
            "discount_pct": 29.15,
            "category": "home_diy",
            "image_url": "https://example.com/upstream.jpg",
            "source_url": "https://www.penny.ro/oferte",
            "valid_from": "2026-12-23",
            "valid_to": "2026-12-29",
        }
        store = {
            "store_id": "40000000-0000-4000-8000-000000000104",
            "osm_id": "way:1289583556",
            "city": "Satu Mare",
            "store_name": "Penny — Satu Mare (B-dul Cloșca 47)",
            "store_address": "Bulevardul Cloșca 47, Satu Mare",
            "latitude": 47.78,
            "longitude": 22.87,
            "opening_hours": {"mon-sat": "07:30-21:00"},
        }
        promo = make_promo("30000000-0000-4000-8000-111111111111", deal, store, "Penny")
        self.assertEqual(
            promo["image_url"],
            "https://promomaps.web.app/assets/products/detergent-rufe.webp",
        )
        self.assertIn("Imagine ilustrativă.", promo["terms"])
        self.assertTrue(is_local_first_party_visual(promo["image_url"]))
        self.assertFalse(is_local_first_party_visual("https://cdn.kaufland.ro/foo.jpg"))
        self.assertFalse(
            is_local_first_party_visual(
                "https://promomaps.web.app/assets/products/does-not-exist-xyz.webp"
            )
        )


if __name__ == "__main__":
    unittest.main()
