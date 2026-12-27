"""Meals, leftovers and the shopping list, sent by Coriander.

Coriander sends everything each time, so the newest message simply replaces the last one.
The one thing that starts here is "all gone", tapped on the screen for finished leftovers.
"""

from __future__ import annotations

from collections.abc import Iterable
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta, tzinfo
from typing import Any

from .recipe import Recipe, parse_recipe

KEEP_DAYS = 4  # USDA: use or freeze leftovers within four days of cooking them
REMIND_DAYS = 2  # and then this long to notice they should go
MAX_MEALS, MAX_COOKED, MAX_ITEMS = 100, 60, 300


@dataclass(frozen=True)
class Meal:
    id: str
    at: datetime
    title: str
    recipe: dict[str, Any] | None = None  # as Coriander sent it, so it can be opened from the screen


@dataclass(frozen=True)
class Item:
    name: str
    recipe: str = ""


@dataclass
class Kitchen:
    received: datetime
    meals: list[Meal] = field(default_factory=list)
    cooked: list[Meal] = field(default_factory=list)
    shopping: list[Item] = field(default_factory=list)
    gone: set[str] = field(default_factory=set)
    raw: dict[str, Any] = field(default_factory=dict)  # what arrived, to save

    def planned(self, today: date) -> list[Meal]:
        """From today on, without what has already been cooked."""
        made = {(c.at.date(), c.title.casefold()) for c in self.cooked}
        return [m for m in self.meals if m.at.date() >= today and (m.at.date(), m.title.casefold()) not in made]

    def leftovers(self, today: date) -> list[Meal]:
        """The latest batch of each dish still worth knowing about, soonest to go off first."""
        latest: dict[str, Meal] = {}
        for c in self.cooked:
            if 0 <= (today - c.at.date()).days <= KEEP_DAYS + REMIND_DAYS:
                kept = latest.get(c.title.casefold())
                if kept is None or c.at > kept.at:
                    latest[c.title.casefold()] = c
        return sorted((c for c in latest.values() if c.id not in self.gone), key=lambda c: c.at)

    def open_recipe(self, meal_id: str, now: datetime) -> Recipe | None:
        for m in self.meals:
            if m.id == meal_id and m.recipe:
                try:
                    return parse_recipe({**m.recipe, "title": m.title}, now)
                except ValueError:
                    return None
        return None

    def as_dict(self, today: date) -> dict[str, Any]:
        return {
            "meals": [
                {"id": m.id, "day": m.at.date().isoformat(), "at": m.at.isoformat(), "title": m.title, "open": bool(m.recipe)}
                for m in self.planned(today)
            ],
            "leftovers": [
                {
                    "id": c.id,
                    "title": c.title,
                    "made": c.at.date().isoformat(),
                    "by": (c.at.date() + timedelta(days=KEEP_DAYS)).isoformat(),
                }
                for c in self.leftovers(today)
            ],
            "shopping": [{"name": i.name, "recipe": i.recipe} for i in self.shopping],
            "received": self.received.isoformat(),
        }

    def saved(self) -> dict[str, Any]:
        return {"raw": self.raw, "received": self.received.isoformat(), "gone": sorted(self.gone)}


def _text(value: Any, length: int) -> str:
    return " ".join(value.split())[:length] if isinstance(value, str) else ""


def _meals(value: Any, tz: tzinfo, limit: int) -> Iterable[Meal]:
    for m in value[:limit] if isinstance(value, list) else []:
        if not isinstance(m, dict) or not (title := _text(m.get("title"), 200)) or not (key := _text(m.get("id"), 80)):
            continue
        try:
            at = datetime.fromisoformat(str(m.get("date")))
        except ValueError:
            continue
        if at.tzinfo is None:
            continue
        recipe = m.get("recipe")
        yield Meal(key, at.astimezone(tz), title, recipe if isinstance(recipe, dict) and recipe else None)


def parse_kitchen(payload: Any, now: datetime, gone: Iterable[str] = ()) -> Kitchen:
    """Check what an app sent. Raises ValueError with a message the app can show."""
    if not isinstance(payload, dict) or not any(isinstance(payload.get(k), list) for k in ("meals", "cooked", "shopping")):
        raise ValueError("Expected meals, cooked or shopping")
    assert now.tzinfo is not None
    items = []
    raw_items = payload.get("shopping")
    for i in raw_items[:MAX_ITEMS] if isinstance(raw_items, list) else []:
        if isinstance(i, dict) and (name := _text(i.get("name"), 200)):
            items.append(Item(name, _text(i.get("recipe"), 200)))
    kitchen = Kitchen(
        received=now,
        meals=sorted(_meals(payload.get("meals"), now.tzinfo, MAX_MEALS), key=lambda m: m.at),
        cooked=sorted(_meals(payload.get("cooked"), now.tzinfo, MAX_COOKED), key=lambda m: m.at),
        shopping=items,
        raw={k: payload.get(k) for k in ("meals", "cooked", "shopping")},
    )
    kitchen.gone = {g for g in gone if any(c.id == g for c in kitchen.cooked)}
    return kitchen
