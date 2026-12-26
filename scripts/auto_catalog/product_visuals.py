"""Deterministic Romanian product-visual taxonomy for PromoMAPS first-party WebP assets.

Maps every deal title + category to one of 36 unbranded first-party studio visuals
hosted at https://promomaps.web.app/assets/products/<slug>.webp.

Priority ordering guarantees non-food scents ("Fairy Lămâie", "Săpun cu lapte"),
high-ABV gift packs ("Carpathian Fetească Neagră 46% alc. + 2 Pahare"),
and prepared sweets ("Ciocolată cu lapte") never misclassify as raw ingredients
or tableware.
"""
from __future__ import annotations

import re
import unicodedata
from pathlib import Path

PRODUCT_VISUAL_BASE_URL = "https://promomaps.web.app/assets/products"

ALL_VISUAL_SLUGS: tuple[str, ...] = (
    # Household, cleaning, personal care, baby, pet, electronics
    "detergent-rufe",
    "detergent-vase",
    "curatenie-casa",
    "hartie-igienica",
    "ingrijire-piele",
    "igiena-personala",
    "bebelusi-scutece",
    "hrana-animale",
    "electrocasnice-casa",
    # Beverages, alcohol, tableware
    "cafea-boabe",
    "cafea-capsule",
    "ceai",
    "spirtoase",
    "vin",
    "bere",
    "suc-racoritoare",
    "apa-minerala",
    "bucatarie-vesela",
    # Sweets, bakery, snacks
    "ciocolata",
    "tort-prajituri",
    "biscuiti-dulciuri",
    "chipsuri-snacks",
    "paine-brutarie",
    # Meat, fish, dairy, produce
    "carne-porc-vita",
    "carne-pui",
    "mezeluri-carnati",
    "peste-fructe-mare",
    "lapte-vegetal",
    "iaurt-desert-lactat",
    "branza-cascaval",
    "fructe-proaspete",
    "legume-proaspete",
    # Pantry & fallbacks
    "paste-orez-faina",
    "ulei-conserve-sosuri",
    "cos-alimente",
    "cos-casa-ingrijire",
)


def normalize_ro(text: str) -> str:
    """Lowercase and strip Romanian diacritics for reliable keyword matching."""
    decomposed = unicodedata.normalize("NFD", str(text or ""))
    stripped = "".join(ch for ch in decomposed if unicodedata.category(ch) != "Mn")
    return re.sub(r"\s+", " ", stripped.lower()).strip()


def _kw_pattern(terms: tuple[str, ...]) -> re.Pattern[str]:
    parts = [rf"(?<![a-z0-9]){re.escape(normalize_ro(t))}(?![a-z0-9])" for t in terms]
    return re.compile("|".join(parts))


# Explicit guards against cross-category ingredient/packaging collisions
_DRINK_SYRUP_GUARD = _kw_pattern(("capri-sun", "fairy berry", "sirop", "bautura"))
_VANILLA_GUARD = _kw_pattern(("vanilla", "vanilie", "pastai"))
_CHOCO_FLAVOR_GUARD = _kw_pattern(("ciocolata", "praline", "aroma de vin", "bomboane"))
_RED_MEAT_GUARD = _kw_pattern(("porc", "vita", "manzat", "vitel", "miel", "oaie"))
_EGG_CRAFT_GUARD = _kw_pattern(("vopsit", "ornament", "vopsea", "hartie", "decor"))

# High-ABV spirit detector requiring explicit alcohol cue (e.g. "46% alc.", "40% alcool", "42% vol")
_HIGH_ABV_RE = re.compile(r"\b(?:3[5-9]|4\d|5\d|6\d)(?:[.,]\d+)?\s*%\s*(?:alc|alcool|vol)\b")

# Priority-ordered rules: (slug, compiled_regex)
_PRIORITY_RULES: tuple[tuple[str, re.Pattern[str]], ...] = (
    # 1. Household, Cleaning, Personal Care, Baby, Pet, Electronics
    (
        "detergent-rufe",
        _kw_pattern((
            "detergent rufe", "detergent lichid", "detergent automat", "det. aut.",
            "det. automat", "detergent pudra", "capsule rufe", "balsam rufe",
            "balsam de rufe", "persil", "ariel", "dero", "omo", "perwoll",
            "semana", "lenor", "coccolino", "sano maxima", "spalari", "spalare rufe",
            "inalbitor", "vanish", "calgon",
        )),
    ),
    (
        "detergent-vase",
        _kw_pattern((
            "detergent vase", "detergent de vase", "masina de spalat vase",
            "capsule vase", "fairy", "somat", "finish", "pur balsam", "pur power",
        )),
    ),
    (
        "curatenie-casa",
        _kw_pattern((
            "cif", "domestos", "bref", "clin", "ajax", "mr proper", "pronto",
            "igienizant", "dezinfectant", "detartrant", "anticalcar",
            "solutie pentru geamuri", "solutie pentru suprafete", "solutie geamuri",
            "solutie pentru scos pete", "scos pete", "nufar",
            "odorizant", "glade", "air wick", "bureti", "lavete", "laveta", "saci menaj",
            "mop", "matura", "curatenie", "wc",
        )),
    ),
    (
        "hartie-igienica",
        _kw_pattern((
            "hartie igienica", "prosop de hartie", "prosop hartie",
            "prosoape hartie", "servetele nazale", "servetele masa",
            "zewa", "milde", "regina", "pufina", "role",
        )),
    ),
    (
        "bebelusi-scutece",
        _kw_pattern((
            "scutece", "scutece-chilotel", "pampers", "huggies",
            "servetele umede", "bebelus", "bebe", "lapte praf", "piure bebe",
        )),
    ),
    (
        "ingrijire-piele",
        _kw_pattern((
            "crema de fata", "crema fata", "crema de zi", "crema de noapte",
            "crema antirid", "crema anti-rid", "crema de maini", "crema de corp",
            "crema hidratanta", "crema solara", "ser regenerant", "serum",
            "ser multi collagen", "apa micelara", "lotiune corp", "balsam buze",
            "elmiplant", "loreal", "l'oreal", "garnier", "nivea q10", "nivea derma",
            "nivea crema", "masca fata", "scrub",
        )),
    ),
    (
        "igiena-personala",
        _kw_pattern((
            "pasta de dinti", "periuta de dinti", "apa de gura", "colgate",
            "listerine", "sensodyne", "oral-b", "deodorant", "deo", "antiperspirant",
            "gel de dus", "gel dus", "sampon", "balsam par", "sapun", "sapun lichid",
            "gel de ras", "spuma de ras", "after shave", "aparat ras", "rezerve ras",
            "gillette", "nivea", "dove", "rexona", "old spice", "axe", "fa",
            "absorbante", "tampoane", "bella", "always", "dischete demachiante",
            "betisoare urechi", "vopsea par",
        )),
    ),
    (
        "hrana-animale",
        _kw_pattern((
            "hrana caini", "hrana pisici", "hrana umeda", "hrana uscata",
            "whiskas", "pedigree", "purina", "felix", "friskies", "sheba",
            "chappi", "litiera", "nisip pisici", "recompense caini", "recompense pisici",
            "caini", "pisici",
        )),
    ),
    (
        "electrocasnice-casa",
        _kw_pattern((
            "boxa", "boxa portabila", "bluetooth", "telecomanda", "aspirator",
            "perie electrica", "fier de calcat", "masa de calcat", "ecran led",
            "bec led", "baterii", "cablu", "incarcator", "casti", "toaster",
            "blender", "mixer", "espressor", "friteuza", "cuptor", "ventilator",
            "philips", "parkside", "remington", "vileda", "akai", "qilive",
            "adblue", "aditiv", "lichid parbriz", "auto", "usb-a", "usb-c",
        )),
    ),
    # 2. Coffee, Tea & Alcohol (Matched BEFORE tableware & generic fruit/dairy words)
    (
        "cafea-capsule",
        _kw_pattern((
            "capsule cafea", "cafea capsule", "nespresso", "dolce gusto",
            "tassimo", "compatible nespresso", "compatibile nespresso",
            "colombia capsule", "capsule",
        )),
    ),
    (
        "cafea-boabe",
        _kw_pattern((
            "cafea", "espresso", "cappuccino", "latte", "nescafe", "jacobs",
            "lavazza", "doncafe", "tchibo", "julius meinl", "melitta",
            "amigo", "dallmayr", "illy", "segafredo", "sirop cafea",
        )),
    ),
    (
        "spirtoase",
        _kw_pattern((
            "vodka", "vodca", "whisky", "whiskey", "bourbon", "scotch",
            "coniac", "cognac", "brandy", "rom", "gin", "tequila", "lichior",
            "divin", "palinca", "tuica", "rachiu", "absint", "aperitiv",
            "vermut", "jagermeister", "absolut", "bacardi", "martell",
            "disaronno", "glenfiddich", "chivas", "jack daniel", "ballantine",
            "jameson", "captain morgan", "bombay", "citadelle", "carpathian",
            "vecchia romagna", "planteray", "plantation", "bardar", "crodino", "baileys",
            "aperol", "campari", "st-remy", "remy", "vsop", "hennessy", "courvoisier", "metaxa",
        )),
    ),
    (
        "ceai",
        _kw_pattern((
            "ceai", "infuzie", "musetel", "ceai menta", "ceai de menta",
            "ceai verde", "ceai negru", "ceai fructe", "lipton", "fares", "belin",
        )),
    ),
    (
        "vin",
        _kw_pattern((
            "vin", "prosecco", "spumant", "frizzante", "sampanie", "champagne",
            "lambrusco", "moscato", "riunite", "zebo",
            "feteasca", "cabernet", "merlot", "sauvignon", "chardonnay",
            "pinot", "tamaioasa", "busuioaca", "muscat", "rose dms", "vin rose",
            "budureasca", "cotnari", "cinzano", "purcari", "jidvei", "recas",
            "cramele", "castel mimi", "casa panciu", "caii de la letea", "flori de gheata",
        )),
    ),
    (
        "bere",
        _kw_pattern((
            "bere", "cidru", "radler", "lager", "pils", "ipa", "blonda", "bruna",
            "amstel", "birra moretti", "moretti", "ciucas", "ciuc", "ursus",
            "timisoreana", "heineken", "leffe", "kronenbourg", "desperados",
            "stella artois", "becks", "tuborg", "carlsberg", "kozel", "peroni",
            "bergenbier", "neumarkt", "somersby", "strongbow",
        )),
    ),
    (
        "suc-racoritoare",
        _kw_pattern((
            "suc", "nectar", "sirop", "cola", "coca-cola", "pepsi", "fanta",
            "sprite", "mirinda", "7up", "schweppes", "mountain dew", "apa tonica",
            "double dutch", "energizant", "red bull", "monster", "hell",
            "electroliti", "capri-sun", "bautura carbogazoasa", "bautura racoritoare",
            "bautura necarbo", "pfanner", "ice tea", "fuzetea", "santal", "prigat",
            "tymbarc", "tymbark", "cappy", "agros", "limonada", "must",
        )),
    ),
    (
        "apa-minerala",
        _kw_pattern((
            "apa minerala", "apa plata", "apa izvor", "apa de izvor",
            "borsec", "dorna", "bucovina", "aqua carpatica", "zizin", "perla harghitei",
            "izvorul minunilor", "evian", "san pellegrino",
        )),
    ),
    (
        "bucatarie-vesela",
        _kw_pattern((
            "serviciu de masa", "farfurii", "farfurie", "boluri", "pahare", "pahar",
            "cana", "cani", "tigaie", "oala", "cratita", "tava copt", "tava cuptor",
            "tava servire", "cutit", "tacamuri",
            "caserola", "termos", "luminarc", "tefal", "pyrex", "folie aluminiu",
            "hartie copt", "pungi", "lumanare", "decor",
        )),
    ),
    # 3. Sweets, Bakery & Snacks (Cakes/pastries/biscuits BEFORE chocolate so "Tort cu ciocolată" shows cake!)
    (
        "tort-prajituri",
        _kw_pattern((
            "tort", "prajitura", "prajituri", "briose", "briosa", "muffin",
            "croissant", "placinta", "bougatsa", "cozonac", "panettone",
            "profiterol", "tiramisu", "ecler", "tarta", "chec", "rulada",
            "gogosi", "donuts", "inghetata", "desert congelat", "blat de tort",
            "aluat", "foitaj", "strudel", "clatite", "vafe", "goffre", "almondy",
            "7 days", "magura", "barni",
        )),
    ),
    (
        "biscuiti-dulciuri",
        _kw_pattern((
            "biscuiti", "napolitane", "napolitana", "fursecuri", "piscoturi",
            "jeleuri", "jeleu", "gumate", "acadele", "dropsuri",
            "caramele", "halva", "rahat", "nuga", "bezele", "oreo", "belvita",
            "jaffa", "tempo", "eugenia", "roshen", "trolli", "haribo",
            "lolly", "laura", "joe", "tuc", "crackers", "grisine",
        )),
    ),
    (
        "ciocolata",
        _kw_pattern((
            "ciocolata", "chocolate", "choco", "milka", "lindt", "heidi",
            "poiana", "africana", "rom baton", "kinder", "ferrero", "raffaello",
            "praline", "trufe", "bomboane", "toblerone", "snickers", "mars",
            "twix", "bounty", "kitkat", "lion", "merci", "mon cheri", "cacao drops",
        )),
    ),
    (
        "chipsuri-snacks",
        _kw_pattern((
            "chipsuri", "chips", "lay's", "lays", "chio", "pringles", "doritos",
            "pufuleti", "covrigei", "covrigi", "toortitzi", "grand papa", "popcorn",
            "arahide", "alune", "fistic", "migdale", "caju", "nuci", "seminte",
            "crochete", "snacks", "nachos", "elmas", "alesto", "crasssh", "nutline",
        )),
    ),
    (
        "paine-brutarie",
        _kw_pattern((
            "paine", "bagheta", "chifle", "chifla", "lipie", "lipii", "franzela",
            "toast", "pesmet", "crutoane", "vel pitar", "feliata integral",
            "paine cu seminte", "paine neagra", "paine alba",
        )),
    ),
    # 4. Meat, Fish, Dairy & Produce
    (
        "mezeluri-carnati",
        _kw_pattern((
            "carnati", "salam", "sunca", "cabanos", "crenvursti", "crenwursti",
            "bacon", "kaizer", "kaiser afumat", "muschi file", "muschi tiganesc",
            "parizer", "pate", "pateu", "toba", "lebar", "caltabos", "pastrama",
            "prosciutto", "jambon", "mortadella", "chorizo", "caroli", "cristim",
            "cris-tim", "meda", "fox", "aldiss", "aldis", "agricola salam",
            "salam de sibiu", "salam sasesc", "salam banatean", "mici", "mititei",
        )),
    ),
    (
        "carne-pui",
        _kw_pattern((
            "pui", "piept de pui", "pulpe", "pulpa", "aripi", "aripioare",
            "curcan", "piept de curcan", "rata", "gasca", "gaina", "fragedo",
            "coco rico", "cocorico", "agricola pui",
        )),
    ),
    (
        "carne-porc-vita",
        _kw_pattern((
            "porc", "ceafa", "spata", "cotlet", "muschiulet", "costita", "coaste",
            "fleica", "carne tocata", "vita", "manzat", "vitel", "burta de vita",
            "ficat", "rinichi", "miel", "oaie", "comtim", "carne proaspata",
            "piept porc", "pulpa porc", "rasol", "ciolan", "slanina", "jumari",
        )),
    ),
    (
        "peste-fructe-mare",
        _kw_pattern((
            "peste", "somon", "macrou", "hering", "pastrav", "ton", "crap",
            "dorada", "biban", "merluciu", "cod", "sardine", "sprot", "ansoa",
            "icre", "salata icre", "salata cu icre", "creveti", "calamar",
            "caracatita", "midii", "fructe de mare", "surimi", "bonito", "ocean fish",
        )),
    ),
    (
        "branza-cascaval",
        _kw_pattern((
            "branza", "cascaval", "telemea", "mozzarella", "parmezan", "parmigiano",
            "grana padano", "cheddar", "gouda", "emmental", "edam", "brie",
            "camembert", "gorgonzola", "feta", "ricotta", "mascarpone", "halloumi",
            "crema de branza", "crema branza", "branza fagaras", "branza topita",
            "philadelphia", "hochland", "delaco", "unt", "margarina", "lurpak",
            "pilos unt", "president", "rama", "unirea", "covalact branza",
        )),
    ),
    (
        "iaurt-desert-lactat",
        _kw_pattern((
            "iaurt", "chefir", "kefir", "sana", "ayran", "lapte batut",
            "danone", "activia", "danonino", "muller", "olympus iaurt", "zuzu iaurt",
            "budinca", "orez cu lapte", "crema desert", "desert lactat",
        )),
    ),
    (
        "lapte-vegetal",
        _kw_pattern((
            "lapte", "bautura din ovaz", "bautura din soia", "bautura din migdale",
            "bautura vegetala", "bautura eco cu orez", "oatly", "alpro", "riso scotti",
            "frisca", "smantana", "crema pentru desert", "crema vegetala",
            "hulala", "meggle", "zuzu", "napolact", "pilos", "olympus", "la dorna",
            "covalact", "oua", "ou",
        )),
    ),
    (
        "fructe-proaspete",
        _kw_pattern((
            "mere", "mar", "pere", "para", "banane", "portocale", "clementine",
            "mandarine", "lamai", "lamaie", "lime", "grapefruit", "pomelo",
            "struguri", "capsuni", "zmeura", "afine", "mure", "cirese", "visine",
            "caise", "piersici", "nectarine", "prune", "pepene", "kiwi", "rodii",
            "rodie", "avocado", "curmale", "smochine", "ananas", "mango",
            "fructe", "fructe uscate", "stafide", "merisoare",
        )),
    ),
    (
        "legume-proaspete",
        _kw_pattern((
            "rosii", "tomate", "castraveti", "ardei", "cartofi", "ceapa",
            "usturoi", "morcovi", "morcov", "varza", "salata", "spanac",
            "rucola", "ciuperci", "champignon", "dovlecei", "vinete", "fasole",
            "mazare", "porumb", "broccoli", "conopida", "telina", "patrunjel",
            "marar", "ridichi", "sfecla", "praz", "legume", "ghimbir",
        )),
    ),
    # 5. Pantry Staples
    (
        "paste-orez-faina",
        _kw_pattern((
            "paste", "spaghetti", "spaghete", "penne", "fusilli", "farfalle",
            "macaroane", "tagliatelle", "lasagna", "taitei", "fidea", "cuscus",
            "barilla", "baneasa", "monte banato", "orez", "faina", "malai",
            "zahar", "cereale", "musli", "muesli", "ovaz", "fulgi de ovaz",
            "gris", "linte", "naut", "quinoa", "hrisca", "drojdii", "drojdie",
            "praf de copt", "amidon", "sare",
        )),
    ),
    (
        "ulei-conserve-sosuri",
        _kw_pattern((
            "ulei", "otet", "conserve", "conserva", "bulion", "pasta de tomate",
            "sos", "pesto", "ketchup", "maioneza", "mustar", "masline", "muraturi",
            "castraveti murati", "gogosari", "zacusca", "humus", "hummus",
            "condimente", "piper", "boia", "cimbru", "oregano", "scortisoara",
            "miere", "dulceata", "gem", "marmelada", "nutella", "crema tartinabila",
            "unt de arahide", "cacao", "esenta", "vanilie", "vanilla", "vegeta", "delikat",
            "knorr", "maggi", "bunica", "spornic", "floriol", "monini", "costa d'oro",
            "heinz", "hellmann", "olympia", "raureni", "dr.oetker", "dr oetker", "galeo",
        )),
    ),
)


def resolve_product_visual(title: str, category: str = "groceries") -> tuple[str, str]:
    """Return (slug, first_party_https_url) for a promotion title and category."""
    norm = normalize_ro(title)
    cat = (category or "groceries").strip().lower()

    if norm:
        is_drink_syrup = bool(_DRINK_SYRUP_GUARD.search(norm))
        is_vanilla_spice = bool(_VANILLA_GUARD.search(norm))
        is_choco_flavor = bool(_CHOCO_FLAVOR_GUARD.search(norm))
        is_red_meat = bool(_RED_MEAT_GUARD.search(norm))
        is_egg_craft = bool(_EGG_CRAFT_GUARD.search(norm))
        for slug, pattern in _PRIORITY_RULES:
            if slug == "detergent-vase" and is_drink_syrup:
                continue
            if slug == "spirtoase" and is_vanilla_spice:
                continue
            if slug == "vin" and is_choco_flavor:
                continue
            if slug == "carne-pui" and is_red_meat:
                continue
            if slug == "lapte-vegetal" and is_egg_craft:
                continue
            if slug == "spirtoase" and _HIGH_ABV_RE.search(norm):
                return slug, f"{PRODUCT_VISUAL_BASE_URL}/{slug}.webp"
            if pattern.search(norm):
                return slug, f"{PRODUCT_VISUAL_BASE_URL}/{slug}.webp"

    fallback_slug = (
        "cos-casa-ingrijire"
        if cat in ("home_diy", "pharmacy", "electronics", "clothing") or (norm and _EGG_CRAFT_GUARD.search(norm))
        else "cos-alimente"
    )
    return fallback_slug, f"{PRODUCT_VISUAL_BASE_URL}/{fallback_slug}.webp"


def missing_visual_slugs(products_dir: Path) -> list[str]:
    """Return any taxonomy slugs whose optimized .webp file is not yet present on disk."""
    return [slug for slug in ALL_VISUAL_SLUGS if not (products_dir / f"{slug}.webp").is_file()]
