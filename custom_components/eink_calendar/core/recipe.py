"""A recipe sent from another app (Coriander) to be cooked from the screen."""

from __future__ import annotations

import base64
import binascii
import secrets
from dataclasses import dataclass, field
from datetime import datetime, timedelta
from typing import Any

KEEP_FOR = timedelta(hours=12)
MAX_PAGES = 6


@dataclass(frozen=True)
class Recipe:
    title: str
    received: datetime
    ingredients: list[str] = field(default_factory=list)
    steps: list[str] = field(default_factory=list)
    text: str = ""  # shown when the recipe has no separate ingredients and steps
    note: str = ""  # such as "Double batch"
    pages: list[bytes] = field(default_factory=list)  # JPEG pictures of the original
    id: str = field(default_factory=lambda: secrets.token_hex(6))

    def as_dict(self) -> dict[str, Any]:
        return {
            "id": self.id,
            "title": self.title,
            "ingredients": self.ingredients,
            "steps": self.steps,
            "text": self.text,
            "note": self.note,
            "pages": len(self.pages),
        }


def _lines(value: Any, count: int, length: int) -> list[str]:
    if not isinstance(value, list):
        return []
    return [text[:length] for item in value[:count] if isinstance(item, str) and (text := item.strip())]


def parse_recipe(payload: Any, now: datetime) -> Recipe:
    """Check what an app sent. Raises ValueError with a message the app can show."""
    if not isinstance(payload, dict):
        raise ValueError("Expected a recipe")
    pages = []
    raw = payload.get("pages")
    for page in raw[:MAX_PAGES] if isinstance(raw, list) else []:
        try:
            data = base64.b64decode(page, validate=True)
        except (TypeError, ValueError, binascii.Error) as err:
            raise ValueError("A picture couldn't be read") from err
        if not data.startswith(b"\xff\xd8"):
            raise ValueError("Pictures must be JPEG")
        pages.append(data)
    recipe = Recipe(
        title=str(payload.get("title") or "").strip()[:200] or "Recipe",
        received=now,
        ingredients=_lines(payload.get("ingredients"), 150, 300),
        steps=_lines(payload.get("steps"), 100, 3000),
        text=str(payload.get("text") or "").strip()[:30000],
        note=str(payload.get("note") or "").strip()[:200],
        pages=pages,
    )
    if not (recipe.ingredients or recipe.steps or recipe.text or recipe.pages):
        raise ValueError("The recipe is empty")
    return recipe
