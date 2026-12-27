"""Recipe tips, meals and leftovers, and leave-by arithmetic. No Home Assistant needed."""

import sys
from datetime import date, datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "custom_components" / "eink_calendar"))

from core.kitchen import parse_kitchen
from core.model import CalEvent
from core.recipe import Recipe
from core.tips import tips_for
from core.travel import address_of, candidates, needs_check, plan, reminder

TZ = ZoneInfo("America/Los_Angeles")
NOW = datetime(2026, 12, 27, 12, 0, tzinfo=TZ)


def tips(*ingredients: str, title: str = "Dinner", steps: tuple[str, ...] = (), text: str = "", unit: str = "F") -> dict[str, str]:
    recipe = Recipe(title=title, received=NOW, ingredients=list(ingredients), steps=list(steps), text=text)
    return {t.title: t.temp for t in tips_for(recipe, unit) if t.kind != "cook"}


@pytest.mark.parametrize(
    ("line", "title", "temp"),
    [
        ("2 lb boneless chicken thighs, fat trimmed", "Chicken", "165°F"),
        ("1 whole turkey (12 lb)", "Turkey", "165°F"),
        ("2 pounds ground turkey", "Turkey", "165°F"),
        ("1 lb uncooked chicken breast", "Chicken", "165°F"),
        ("1 lb ground beef (80/20)", "Ground meat", "160°F"),
        ("1 pound lean ground pork", "Ground meat", "160°F"),
        ("4 Italian sausages", "Ground meat", "160°F"),
        ("2 ribeye steaks", "Steaks, chops and roasts", "145°F"),
        ("4 bone-in pork chops", "Steaks, chops and roasts", "145°F"),
        ("3 lb chuck roast", "Steaks, chops and roasts", "145°F"),
        ("4 salmon fillets", "Fish", "145°F"),
        ("6 eggs", "Eggs", "160°F"),
    ],
)
def test_temperatures(line: str, title: str, temp: str) -> None:
    assert tips(line)[title] == temp


@pytest.mark.parametrize(
    "line",
    [
        "4 cups chicken broth", "2 cups low-sodium chicken stock", "1 quart chicken or vegetable broth", "1 cup chicken bone broth",
        "2 cups cooked shredded chicken", "1 rotisserie chicken", "3 celery ribs", "1 onion, chopped", "12 oz egg noodles",
        "1 large eggplant", "2 beefsteak tomatoes", "1 lb vegan ground beef", "1 lb plant-based chicken", "2 tbsp fish sauce",
        "1 can tuna", "1 tsp ground cumin", "4 hamburger buns", "2 cauliflower steaks", "1 tbsp duck sauce", "1 beef bouillon cube",
        "1 honeydew melon", "2 cans kidney beans, drained", "1 tbsp chicken seasoning", "1 cup clam juice", "8 oz smoked salmon",
    ],
)  # fmt: skip
def test_no_false_alarms(line: str) -> None:
    assert not {k for k in tips(line) if k != "Leftovers"}


def test_tips_that_depend_on_more_than_one_line() -> None:
    cookies = tips("2 cups flour", "2 eggs", "1 cup sugar", title="Sugar Cookies")
    assert "No tasting the batter" in cookies and "Eggs" not in cookies
    assert "Honey" in tips("2 tbsp honey")
    assert "Dried kidney beans" in tips("1 lb dried kidney beans") and not tips("1 can cannellini beans")
    steps = ("Marinate the chicken for 2 hours.", "Cook in a slow cooker on low.")
    both = tips("2 lb chicken thighs", steps=steps)
    assert {"Marinade", "Slow cooker", "Leftovers"} <= set(both)
    assert "Marinade" not in tips("2 zucchini", steps=steps[:1])
    # "chicken broth" in one line doesn't hide the chicken in another
    assert tips("1 lb chicken breasts", "2 cups chicken broth")["Chicken"] == "165°F"
    # broth and meat written on one line
    assert "Chicken" in tips("1 lb chicken thighs and 2 cups stock")


def test_tips_without_an_ingredient_list() -> None:
    assert tips(text="Brown the ground beef. Add 2 cups beef broth and simmer.") == {"Ground meat": "160°F", "Leftovers": ""}
    assert "Chicken" in tips(text="Open a can of tomatoes, add the chicken and cook until cooked through.")
    assert not tips(text="Stir in the cooked shredded chicken and a can of tuna. Serve")
    assert "Chicken" in tips(title="Grandma's Roast Chicken")  # only a photo of the card
    assert tips("1 lb chicken", unit="C")["Chicken"] == "74°C"


def test_cooking_tips_are_few() -> None:
    recipe = Recipe("Garlic Mushroom Pasta", NOW, ["8 oz spaghetti", "1 lb mushrooms", "4 cloves garlic", "fresh basil"])
    assert [t.title for t in tips_for(recipe) if t.kind == "cook"] == ["Save some pasta water", "Give mushrooms room"]


# --- meals, leftovers and shopping ---------------------------------------------------------


def cooked(key: str, title: str, days_ago: int) -> dict:
    return {"id": key, "title": title, "date": (NOW - timedelta(days=days_ago)).isoformat()}


def test_leftovers_last_four_days_and_then_ask_to_go() -> None:
    log = [cooked(f"c{n}", f"Dish {n}", n) for n in range(9)] + [cooked("old", "Chili", 4), cooked("new", "chili", 1)]
    kitchen = parse_kitchen({"cooked": log}, NOW)
    kitchen.gone.add("c2")
    left = {x["id"]: x["by"] for x in kitchen.as_dict(NOW.date())["leftovers"]}
    assert set(left) == {"c0", "c1", "c3", "c4", "c5", "c6", "new"}  # the newest chili only, and nothing past 6 days
    assert left["c1"] == "2026-12-30"
    # what's gone stays gone when Coriander sends again, and is forgotten with the log entry
    assert parse_kitchen({"cooked": log}, NOW, kitchen.gone).gone == {"c2"}
    assert parse_kitchen({"cooked": log[:1]}, NOW, kitchen.gone).gone == set()


def test_meals_are_local_days_and_drop_out_once_cooked() -> None:
    meals = [
        {"id": "a", "title": "Tacos", "date": "2026-12-28T02:00:00Z", "recipe": {"ingredients": ["8 tortillas"], "steps": ["Fill."]}},
        {"id": "b", "title": "Soup", "date": "2026-12-29T02:00:00Z", "recipe": {}},
        {"id": "z", "title": "Yesterday", "date": "2026-12-27T02:00:00Z"},
    ]
    kitchen = parse_kitchen({"meals": meals}, NOW)
    assert [(m["id"], m["day"], m["open"]) for m in kitchen.as_dict(NOW.date())["meals"]] == [
        ("a", "2026-12-27", True), ("b", "2026-12-28", False)]  # fmt: skip
    assert kitchen.open_recipe("a", NOW).title == "Tacos" and kitchen.open_recipe("b", NOW) is None
    kitchen = parse_kitchen({"meals": meals, "cooked": [cooked("c", "tacos", 0)]}, NOW)
    assert [m.id for m in kitchen.planned(NOW.date())] == ["b"]


def test_kitchen_ignores_nonsense() -> None:
    for bad in (None, [], {}, {"meals": "tacos"}):
        with pytest.raises(ValueError):
            parse_kitchen(bad, NOW)
    mixed = {"shopping": [{"name": " milk \n"}, {"name": ""}, 3, {"recipe": "x"}], "meals": [{"id": "1", "title": "A", "date": "soon"},
             {"id": "2", "title": "B", "date": "2026-12-28T18:00:00"}, {"title": "C", "date": NOW.isoformat()}]}  # fmt: skip
    kitchen = parse_kitchen(mixed, NOW)
    assert [i.name for i in kitchen.shopping] == ["milk"] and kitchen.meals == []


# --- leave by --------------------------------------------------------------------------------


@pytest.mark.parametrize(
    ("location", "ok"),
    [
        ("200 Saxony Rd, Encinitas, CA 92024, USA", True),
        ("YMCA, 200 Saxony Road", True),
        ("1200 E Vista Way", True),
        ("Alga Norte Park, Carlsbad, CA 92009", True),
        ("33.2000, -117.2425", True),
        ("Ice rink, side door", False),
        ("Room 204", False),
        ("", False),
        ("https://zoom.us/j/123 Main St", False),
        ("Zoom", False),
        ("Conference Room 12 Way back", False),
    ],
)
def test_addresses(location: str, ok: bool) -> None:
    assert (address_of(location) is not None) is ok


def event(hours: float, location: str = "200 Saxony Rd, Encinitas, CA", **kw) -> CalEvent:
    start = NOW + timedelta(hours=hours)
    return CalEvent("Swim", start, start + timedelta(hours=1), False, location=location, **kw)


def test_leave_time_and_when_to_check_again() -> None:
    assert [round((e.start - NOW).total_seconds() / 3600) for e in candidates([event(-1), event(2), event(23), event(30), event(3, "Gym")], NOW)] == [2, 23]
    trip = plan(event(5).start, 21.6, 10, NOW)  # 5:00 PM - 22 - 10 = 4:28
    assert (trip.minutes, trip.leave.strftime("%H:%M")) == (22, "16:25")
    assert reminder(event(5), trip) == "Leave by 4:25 PM for Swim. It's a 22 minute drive."
    assert plan(event(5).start, 200, 10, NOW) is None and plan(event(5).start, 0, 10, NOW) is None
    e = event(5)
    assert needs_check(e, None, NOW)
    assert not needs_check(e, trip, NOW + timedelta(minutes=30))
    assert needs_check(e, trip, NOW + timedelta(minutes=60))
    late = NOW + timedelta(hours=3)
    assert needs_check(e, plan(e.start, 22, 10, late), late + timedelta(minutes=10))
    assert not needs_check(e, trip, trip.leave)
    assert date(2026, 12, 27) == trip.leave.date()
