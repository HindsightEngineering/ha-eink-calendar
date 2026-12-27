"""HTTP endpoints.

For the e-paper display (every wake):
  GET  /api/eink_calendar/<device>/status?token=&battery_v=&rssi=&hash=&wake=   -> JSON
  GET  /api/eink_calendar/<device>/image.png?token=                             -> 16-level PNG

For the iPad / Raspberry Pi page:
  GET  /eink_calendar/<device>?token=&view=touch|eink                           -> the page
  GET  /api/eink_calendar/<device>/data[?start=YYYY-MM-DD][&sync=1]             -> JSON
  POST /api/eink_calendar/<device>/event                                        -> add an event
  GET  /api/eink_calendar/<device>/photos                                       -> list of ids
  GET  /api/eink_calendar/<device>/photo/<id>?w=&h=                             -> JPEG
  GET  /api/eink_calendar/<device>/recipe/<id>/<page>                           -> JPEG
  POST /api/eink_calendar/<device>/recipe/<id>/done                             -> put the recipe away
  POST /api/eink_calendar/<device>/meal/<id>/cook                               -> open a planned meal's recipe
  GET  /api/eink_calendar/<device>/meal/<id>                                    -> that recipe, for this screen only
  POST /api/eink_calendar/<device>/leftover/<id>/gone                           -> stop showing these leftovers

For other apps, such as Coriander's "Make This Now" button. This one does use Home Assistant's
login: send a long-lived access token as "Authorization: Bearer <token>":
  GET  /api/eink_calendar/recipe                                                -> names of the screens
  POST /api/eink_calendar/recipe[?device=<device>]                              -> show a recipe on them
  POST /api/eink_calendar/kitchen[?device=<device>]                             -> meals, leftovers, shopping list
Their answers include "pair", a key that proves nothing by itself. An app that sends things on its
own uses it first, because the address of this Home Assistant (say 192.168.0.182) can belong to a
stranger's device on another network, and the token must not go there:
  GET  /api/eink_calendar/hello?nonce=<random>                                  -> HMAC-SHA256(pair, "hello:" + nonce)

The others don't use Home Assistant's login (an ESP32 can't do OAuth, and a wall
screen shouldn't hold an account). Each of those /api calls needs the random per-device
token instead, in the query or an X-Eink-Token header; anything else gets a 404.
"""

from __future__ import annotations

import hashlib
import hmac
import json
import random
import re
import secrets
from datetime import date
from http import HTTPStatus
from pathlib import Path
from typing import TYPE_CHECKING, Any

from aiohttp import web
from homeassistant.components.http import KEY_HASS, HomeAssistantView, StaticPathConfig
from homeassistant.config_entries import ConfigEntryState
from homeassistant.core import HomeAssistant
from homeassistant.helpers.storage import Store
from homeassistant.util import dt as dt_util

from .const import (
    API_BASE_PATH,
    CONF_DEVICE_ID,
    CONF_TOKEN,
    DOMAIN,
    PAGE_PATH,
    STATIC_PATH,
)

from .core.recipe import parse_recipe

if TYPE_CHECKING:
    from .coordinator import EinkCalendarCoordinator

HERE = Path(__file__).parent


def _float(value: str | None) -> float | None:
    try:
        return float(value) if value else None
    except ValueError:
        return None


def _int(value: str | None) -> int | None:
    number = _float(value)
    try:
        return None if number is None else int(number)
    except (OverflowError, ValueError):
        return None


class _DeviceView(HomeAssistantView):
    """Checks the token before anything else."""

    requires_auth = False

    def coordinator(self, request: web.Request, device_id: str) -> EinkCalendarCoordinator:
        token = request.headers.get("X-Eink-Token") or request.query.get("token") or ""
        for entry in request.app[KEY_HASS].config_entries.async_entries(DOMAIN):
            if entry.state is not ConfigEntryState.LOADED or entry.data.get(CONF_DEVICE_ID) != device_id:
                continue
            if token and secrets.compare_digest(str(entry.data[CONF_TOKEN]).encode(), token.encode()):
                return entry.runtime_data
        raise web.HTTPNotFound


class StatusView(_DeviceView):
    url = API_BASE_PATH + "/{device_id}/status"
    name = "api:eink_calendar:status"

    async def get(self, request: web.Request, device_id: str) -> web.Response:
        coordinator = self.coordinator(request, device_id)
        query = request.query
        wake = query.get("wake", "timer")
        return self.json(
            await coordinator.async_handle_checkin(
                battery_v=_float(query.get("battery_v")),
                rssi=_int(query.get("rssi")),
                shown_hash=query.get("hash", ""),
                wake=wake if wake in ("timer", "button", "boot", "awake") else "timer",
                simulated=query.get("sim") == "1",
            )
        )


class ImageView(_DeviceView):
    url = API_BASE_PATH + "/{device_id}/image.png"
    name = "api:eink_calendar:image"

    async def get(self, request: web.Request, device_id: str) -> web.Response:
        coordinator = self.coordinator(request, device_id)
        if not coordinator.png:
            return web.Response(status=HTTPStatus.SERVICE_UNAVAILABLE, text="No image published yet")
        etag = f'"{coordinator.image_hash}"'
        headers = {"ETag": etag, "Cache-Control": "no-cache"}
        if request.headers.get("If-None-Match") == etag:
            return web.Response(status=HTTPStatus.NOT_MODIFIED, headers=headers)
        return web.Response(body=coordinator.png, content_type="image/png", headers=headers)


class DataView(_DeviceView):
    url = API_BASE_PATH + "/{device_id}/data"
    name = "api:eink_calendar:data"

    async def get(self, request: web.Request, device_id: str) -> web.Response:
        coordinator = self.coordinator(request, device_id)
        try:
            start = date.fromisoformat(request.query["start"]) if request.query.get("start") else None
        except ValueError:
            return self.json_message("Bad start date", HTTPStatus.BAD_REQUEST)
        if request.query.get("sync") == "1":
            await coordinator.async_sync_now()
        return self.json(await coordinator.async_page_data(start), headers={"Cache-Control": "no-store"})


class EventView(_DeviceView):
    url = API_BASE_PATH + "/{device_id}/event"
    name = "api:eink_calendar:event"

    async def post(self, request: web.Request, device_id: str) -> web.Response:
        coordinator = self.coordinator(request, device_id)
        try:
            payload = await request.json()
            if not isinstance(payload, dict):
                raise ValueError("Expected an object")
            await coordinator.async_add_event(payload)
        except json.JSONDecodeError:
            return self.json_message("Bad request", HTTPStatus.BAD_REQUEST)
        except ValueError as err:
            return self.json_message(str(err), HTTPStatus.BAD_REQUEST)
        return self.json({"ok": True})


class PhotosView(_DeviceView):
    url = API_BASE_PATH + "/{device_id}/photos"
    name = "api:eink_calendar:photos"

    async def get(self, request: web.Request, device_id: str) -> web.Response:
        library = self.coordinator(request, device_id).photos
        ids = list(library.files) if library else []
        # A few hundred is hours of screensaver; the page asks again when it runs out.
        return self.json(random.sample(ids, min(len(ids), 400)), headers={"Cache-Control": "no-store"})


class PhotoView(_DeviceView):
    url = API_BASE_PATH + "/{device_id}/photo/{photo_id}"
    name = "api:eink_calendar:photo"

    async def get(self, request: web.Request, device_id: str, photo_id: str) -> web.Response:
        library = self.coordinator(request, device_id).photos
        if library is None:
            raise web.HTTPNotFound
        width = max(320, min(3840, _int(request.query.get("w")) or 1920))
        height = max(320, min(3840, _int(request.query.get("h")) or 1080))
        photo = await request.app[KEY_HASS].async_add_executor_job(library.load, photo_id, width, height)
        if photo is None:
            raise web.HTTPNotFound
        return web.Response(
            body=photo.data,
            content_type="image/jpeg",
            headers={"Cache-Control": "private, max-age=3600", "X-Photo-Date": photo.taken},
        )


class RecipePageView(_DeviceView):
    url = API_BASE_PATH + "/{device_id}/recipe/{recipe_id}/{page}"
    name = "api:eink_calendar:recipe_page"

    async def get(self, request: web.Request, device_id: str, recipe_id: str, page: str) -> web.Response:
        recipe = self.coordinator(request, device_id).recipe
        number = _int(page)
        if recipe is None or recipe.id != recipe_id or number is None or not 0 <= number < len(recipe.pages):
            raise web.HTTPNotFound
        return web.Response(
            body=recipe.pages[number], content_type="image/jpeg", headers={"Cache-Control": "private, max-age=3600"}
        )

    async def post(self, request: web.Request, device_id: str, recipe_id: str, page: str) -> web.Response:
        coordinator = self.coordinator(request, device_id)
        if page != "done":
            raise web.HTTPNotFound
        # A newer recipe may have arrived since this screen last looked. That one stays.
        if coordinator.recipe and coordinator.recipe.id == recipe_id:
            coordinator.recipe = None
        return self.json({"ok": True})


class KitchenActionView(_DeviceView):
    """Taps on the meals and leftovers."""

    url = API_BASE_PATH + "/{device_id}/{kind:meal|leftover}/{item_id}/{action:cook|gone}"
    name = "api:eink_calendar:kitchen_action"

    async def post(self, request: web.Request, device_id: str, kind: str, item_id: str, action: str) -> web.Response:
        coordinator = self.coordinator(request, device_id)
        if (kind, action) == ("meal", "cook"):
            if not coordinator.cook_planned(item_id):
                return self.json_message("That recipe isn't here any more", HTTPStatus.NOT_FOUND)
        elif (kind, action) == ("leftover", "gone"):
            await coordinator.async_leftover_gone(item_id)
        else:
            raise web.HTTPNotFound
        return self.json({"ok": True})


class MealView(_DeviceView):
    """A planned meal's recipe, without putting it on the other screens. The Apple TV app uses it."""

    url = API_BASE_PATH + "/{device_id}/meal/{item_id}"
    name = "api:eink_calendar:meal"

    async def get(self, request: web.Request, device_id: str, item_id: str) -> web.Response:
        recipe = self.coordinator(request, device_id).planned_recipe(item_id)
        if recipe is None:
            return self.json_message("That recipe isn't here any more", HTTPStatus.NOT_FOUND)
        return self.json(recipe)


async def _pair_key(hass: HomeAssistant) -> str:
    """Made once and kept, so an app that has it can recognize this Home Assistant."""
    data = hass.data.setdefault(DOMAIN, {})
    if "pair" not in data:
        store: Store[dict[str, Any]] = Store(hass, 1, f"{DOMAIN}.pair", private=True)
        saved = await store.async_load()
        if "pair" not in data:  # another request may have got here first
            if not saved:
                saved = {"key": secrets.token_hex(32)}
                await store.async_save(saved)
            data.setdefault("pair", saved["key"])
    return data["pair"]


class HelloView(HomeAssistantView):
    """Proves to an app which Home Assistant this is, before the app sends its token."""

    url = API_BASE_PATH + "/hello"
    name = "api:eink_calendar:hello"
    requires_auth = False

    async def get(self, request: web.Request) -> web.Response:
        nonce = request.query.get("nonce", "")
        if not re.fullmatch(r"[0-9a-zA-Z-]{16,64}", nonce):
            return self.json_message("Bad request", HTTPStatus.BAD_REQUEST)
        key = await _pair_key(request.app[KEY_HASS])
        return self.json({"proof": hmac.new(key.encode(), f"hello:{nonce}".encode(), hashlib.sha256).hexdigest()})


class _AppView(HomeAssistantView):
    """For apps signed in to Home Assistant."""

    def screens(self, request: web.Request) -> list[EinkCalendarCoordinator]:
        device = request.query.get("device")
        return [
            entry.runtime_data
            for entry in request.app[KEY_HASS].config_entries.async_entries(DOMAIN)
            if entry.state is ConfigEntryState.LOADED and device in (None, entry.data.get(CONF_DEVICE_ID))
        ]

    async def answer(self, request: web.Request, screens: list[EinkCalendarCoordinator]) -> web.Response:
        if not screens:
            return self.json_message("No wall calendar is set up", HTTPStatus.NOT_FOUND)
        names = [c.config_entry.title for c in screens]
        return self.json({"screens": names, "pair": await _pair_key(request.app[KEY_HASS])})


class KitchenView(_AppView):
    """Receives the meal plan, what was cooked, and the shopping list."""

    url = API_BASE_PATH + "/kitchen"
    name = "api:eink_calendar:kitchen"

    async def post(self, request: web.Request) -> web.Response:
        screens = self.screens(request)
        try:
            payload = await request.json()
            for coordinator in screens:
                await coordinator.async_set_kitchen(payload)
        except json.JSONDecodeError:
            return self.json_message("Bad request", HTTPStatus.BAD_REQUEST)
        except ValueError as err:
            return self.json_message(str(err), HTTPStatus.BAD_REQUEST)
        return await self.answer(request, screens)


class RecipeView(_AppView):
    """Receives a recipe."""

    url = API_BASE_PATH + "/recipe"
    name = "api:eink_calendar:recipe"

    async def get(self, request: web.Request) -> web.Response:
        screens = self.screens(request)
        return await self.answer(request, screens) if screens else self.json({"screens": []})

    async def post(self, request: web.Request) -> web.Response:
        try:
            recipe = parse_recipe(await request.json(), dt_util.now())
        except json.JSONDecodeError:
            return self.json_message("Bad request", HTTPStatus.BAD_REQUEST)
        except ValueError as err:
            return self.json_message(str(err), HTTPStatus.BAD_REQUEST)
        screens = self.screens(request)
        for coordinator in screens:
            coordinator.recipe = recipe
        return await self.answer(request, screens)


class PageView(HomeAssistantView):
    """The page itself holds no private data, so it needs no token."""

    url = PAGE_PATH + "/{device_id}"
    name = "eink_calendar:page"
    requires_auth = False

    async def get(self, request: web.Request, device_id: str) -> web.FileResponse:
        return web.FileResponse(HERE / "web" / "index.html", headers={"Cache-Control": "no-cache"})


async def async_register_views(hass: HomeAssistant) -> None:
    domain_data = hass.data.setdefault(DOMAIN, {})
    if domain_data.get("views_registered"):
        return
    domain_data["views_registered"] = True
    for view in (
        StatusView,
        ImageView,
        DataView,
        EventView,
        PhotosView,
        PhotoView,
        RecipePageView,
        KitchenActionView,
        MealView,
        HelloView,
        KitchenView,
        RecipeView,
        PageView,
    ):
        hass.http.register_view(view())
    await hass.http.async_register_static_paths(
        [StaticPathConfig(f"{STATIC_PATH}/fonts", str(HERE / "core" / "fonts"), True)]
    )
