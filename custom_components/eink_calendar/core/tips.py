"""Food safety and cooking reminders shown beside a recipe.

The rules read the ingredient lines, not the title, because "chicken broth" isn't chicken and
"cooked chicken" is already safe. When a line is unclear, the reminder shows: one too many is
harmless, one too few isn't.

Temperatures and times are the ones CDC, FDA and USDA publish (foodsafety.gov): poultry 165 °F,
ground meat 160 °F, whole cuts 145 °F and a 3-minute rest, fish 145 °F, egg dishes 160 °F,
leftovers chilled within 2 hours, eaten within 4 days and reheated to 165 °F.
"""

from __future__ import annotations

import re
from dataclasses import dataclass

from .recipe import Recipe

MAX_COOK_TIPS = 2
CELSIUS = {165: 74, 160: 71, 145: 63, 110: 43, 105: 41}


@dataclass(frozen=True)
class Tip:
    kind: str  # "temp", "safety" or "cook"
    title: str
    text: str
    temp: str = ""  # drawn large, such as "165°F"

    def as_dict(self) -> dict[str, str]:
        return {"kind": self.kind, "title": self.title, "text": self.text, "temp": self.temp}


def _re(pattern: str) -> re.Pattern[str]:
    return re.compile(pattern, re.IGNORECASE)


_POULTRY = r"chicken|turkey|duck|goose|cornish hens?|game hens?|quail|poultry"
_RED = r"beef|pork|lamb|veal|venison|bison"
# "chicken stock", "chicken or vegetable broth", "duck sauce", "beef bouillon"
_FLAVOR = _re(
    rf"\b(?:{_POULTRY}|{_RED}|fish|ham|bacon)(?:[ -](?:bone|or|and|vegetable|veggie|beef|chicken|turkey|"
    r"low[ -]sodium|reduced[ -]sodium|unsalted)){0,3}[ -]"
    r"(?:broth|stock|bouillon|base|gravy|sauce|soup|seasoning|flavou?r\w*|consomm\w*|granules|powder|fat|eggs?)\b"
)
_NOT_MEAT = _re(r"\b(?:vegan|vegetarian|veggie|plant[- ]based|meatless|meat[- ]free|impossible|beyond|tofu|soy)\b")
_READY = _re(
    r"\b(?:cooked|precooked|pre-cooked|rotisserie|canned|cans?|tins?|tinned|deli|leftover|smoked|cured|lunch ?meat|jerky)\b"
)
# In a sentence, "cook until cooked through" must not hide the chicken, so there the word has to belong to the meat.
_ANY_MEAT = rf"(?:{_POULTRY}|{_RED}|sausages?|meatballs?|salmon|tuna|fish|shrimps?|crab|clams?)"
_READY_IN_TEXT = _re(
    r"\b(?:cooked|precooked|pre-cooked|rotisserie|canned|deli|leftover|smoked|cured)\s+(?:[\w-]+\s+){0,2}" + _ANY_MEAT + r"\b"
    r"|\b(?:cans?|tins?)\s+(?:\([^)]*\)\s+)?(?:of\s+)?(?:\w+\s+)?" + _ANY_MEAT + r"\b"
)
_IS_POULTRY = _re(rf"\b(?:{_POULTRY})\b")
_IS_GROUND = _re(
    rf"\b(?:ground|minced)\s+(?:\S+\s+){{0,2}}?(?:{_RED}|meat|chuck|sirloin|round)\b|\bhamburger(?: meat)?\b(?! buns?)"
    r"|\b(?:beef|pork|lamb) mince\b|\bsausages?\b|\bmeatballs?\b|\bmeatloaf mix\b|\bbratwursts?\b"
)
_IS_WHOLE = _re(
    rf"\b(?:{_RED}|steaks?|brisket|ribeye|rib-eye|sirloin|tenderloins?|(?:short|spare|baby back|back) ?ribs|chuck roast)\b"
)
_NOT_WHOLE = _re(r"\b(?:cauliflower|cabbage|eggplant|mushroom|tuna|salmon|swordfish|halibut|ahi|ham|seasoning|rub)\b")
_IS_FISH = _re(
    r"\b(?:salmon|cod|halibut|tilapia|trout|tuna|ahi|mahi[- ]mahi|swordfish|snapper|sea bass|haddock|catfish|flounder"
    r"|grouper|branzino|(?:white )?fish)\b"
)
_IS_SHRIMP = _re(r"\b(?:shrimps?|prawns?|scallops?|lobsters?|crabs?)\b")
_IS_SHELL = _re(r"\b(?:clams?|mussels?|oysters?)\b(?! (?:sauce|juice))")
_IS_EGG = _re(r"\beggs?\b(?![ -](?:noodles?|rolls?|substitutes?|replacers?|free))")
_IS_FLOUR = _re(r"\bflour\b")
_IS_HONEY = _re(r"\bhoney\b")
_IS_KIDNEY = _re(r"\bkidney beans?\b|\bcannellini\b")
_CANNED_BEAN = _re(r"\b(?:cans?|canned|tins?|tinned|jars?|drained|cooked)\b")

# (what to look for, what it says). Order matters: the first two that fit are shown.
_COOKING: tuple[tuple[str, re.Pattern[str], str, str], ...] = (
    ("title", _re(r"\b(?:muffins?|pancakes?|waffles?|(?:banana|zucchini|corn|quick) ?bread|scones?|biscuits?)\b"),
     "Stir gently", "Mix only until the flour disappears. A few lumps are fine, and overmixing makes it tough."),
    ("title", _re(r"\bcookies?\b"), "Chill the dough", "Thirty minutes in the fridge keeps cookies thick."),
    ("lines", _re(r"\b(?:yeast)\b"), "Warm, not hot", "Water for yeast should be {105} to {110}. Hotter can kill it."),
    ("lines", _re(r"\b(?:steaks?|ribeye|rib-eye)\b"), "Pat it dry", "A dry steak browns; a wet one steams. Let it rest before you slice it."),
    ("lines", _re(r"\bchicken breasts?\b"), "Rest it", "Five minutes off the heat before you slice keeps chicken breast juicy."),
    ("lines", _re(r"\b(?:pasta|spaghetti|penne|linguine|fettuccine|rigatoni|macaroni|bucatini|orecchiette)\b(?! sauce)"),
     "Save some pasta water", "Scoop out a cup before you drain. It helps the sauce cling."),
    ("lines", _re(r"\bmushrooms?\b"), "Give mushrooms room", "In a crowded pan they steam. Leave them alone until they brown."),
    ("steps", _re(r"\bmash"), "Start potatoes cold", "Put them in cold salted water, then heat it, so they cook evenly."),
    ("lines", _re(r"\bgarlic\b(?! (?:powder|salt))"), "Watch the garlic", "It burns quickly and turns bitter. Thirty seconds to a minute is plenty."),
    ("lines", _re(r"\b(?:fresh |chopped )(?:basil|cilantro|parsley|dill|mint|chives)\b"), "Herbs last", "Stir in soft herbs at the end so they stay bright."),
)  # fmt: skip


def tips_for(recipe: Recipe, unit: str = "F") -> list[Tip]:
    def deg(f: int) -> str:
        return f"{CELSIUS[f]}°C" if unit == "C" else f"{f}°F"

    lines = recipe.ingredients or [s for s in re.split(r"[\n.;]+", recipe.text) if s.strip()] or recipe.steps
    lines = lines or [recipe.title]  # only pictures: the name is all there is
    steps = "\n".join([*recipe.steps, recipe.text])

    ready = _READY if recipe.ingredients else _READY_IN_TEXT
    raw = [x for x in (_FLAVOR.sub(" ", line) for line in lines) if not _NOT_MEAT.search(x) and not ready.search(x)]
    poultry = [x for x in raw if _IS_POULTRY.search(x)]
    red = [x for x in raw if x not in poultry]
    ground = [x for x in red if _IS_GROUND.search(x)]
    whole = [x for x in red if x not in ground and _IS_WHOLE.search(x) and not _NOT_WHOLE.search(x)]
    fish = any(_IS_FISH.search(x) for x in raw)
    # Cans of beans say "can", and so do clams, so shellfish looks at uncanned lines too.
    shrimp, shell = any(_IS_SHRIMP.search(x) for x in raw), any(_IS_SHELL.search(x) for x in raw)
    egg = any(_IS_EGG.search(x) and not _NOT_MEAT.search(x) for x in lines)
    flour = any(_IS_FLOUR.search(x) for x in lines)

    out: list[Tip] = []
    if poultry:
        names = " ".join(poultry).lower()
        what = "Turkey" if "turkey" in names and "chicken" not in names else "Chicken" if "chicken" in names else "Poultry"
        out.append(Tip("temp", what, "Check the thickest part, away from the bone. Don't rinse it raw: that spreads germs.", deg(165)))
    if ground:
        out.append(Tip("temp", "Ground meat", "Check the middle. Color isn't a reliable sign that it's done.", deg(160)))
    if whole:
        out.append(Tip("temp", "Steaks, chops and roasts", "Then let it rest 3 minutes before you cut it.", deg(145)))
    if fish:
        out.append(Tip("temp", "Fish", "Or until it's opaque and flakes easily with a fork.", deg(145)))
    if shrimp:
        out.append(Tip("safety", "Shrimp, scallops and crab", "Cook until the flesh is opaque all the way through."))
    if shell:
        out.append(Tip("safety", "Clams, mussels and oysters", "Cook until the shells open. Throw out any that stay shut."))
    if egg and flour:
        out.append(Tip("safety", "No tasting the batter", "Raw flour and raw eggs can both carry germs. Wash up after handling them."))
    elif egg:
        out.append(Tip("temp", "Eggs", "For casseroles and quiche. Cook other eggs until the white and yolk are firm.", deg(160)))
    if any(_IS_KIDNEY.search(x) and not _CANNED_BEAN.search(x) for x in lines):
        out.append(Tip("safety", "Dried kidney beans", "Soak them at least 5 hours, then boil them 30 minutes in fresh water. "
                       "A slow cooker alone doesn't get hot enough. Canned beans are ready to use."))  # fmt: skip
    if any(_IS_HONEY.search(x) for x in lines):
        out.append(Tip("safety", "Honey", "Not for babies under 1 year old. It can cause infant botulism."))
    meat = bool(poultry or ground or whole or fish or shrimp or shell)
    if meat and re.search(r"marinad|marinat", steps, re.IGNORECASE):
        out.append(Tip("safety", "Marinade", "Marinate in the fridge. Don't use it as a sauce unless you boil it first."))
    if (poultry or ground or whole) and re.search(r"slow[ -]cooker|crock[ -]?pot", f"{recipe.title}\n{steps}", re.IGNORECASE):
        out.append(Tip("safety", "Slow cooker", "Thaw meat all the way before it goes in."))
    if meat or egg or any(re.search(r"\brice\b(?! (?:vinegar|paper|wine|noodles?|flour))", x, re.IGNORECASE) for x in lines):
        out.append(Tip("safety", "Leftovers", f"In the fridge within 2 hours. Eat within 4 days, reheated to {deg(165)}."))

    where = {"title": recipe.title, "lines": "\n".join(lines), "steps": steps}
    cook = [Tip("cook", title, text.replace("{105}", deg(105)).replace("{110}", deg(110)))
            for place, pattern, title, text in _COOKING if pattern.search(where[place])]  # fmt: skip
    return out + cook[:MAX_COOK_TIPS]
