"""Coordinator: gathers calendar events and NOAA weather, decides when to publish."""

from __future__ import annotations

import asyncio
import base64
import hashlib
import logging
from collections.abc import Iterable
from dataclasses import dataclass
from datetime import date, datetime, time, timedelta
from typing import Any

import aiohttp
from astral import Observer
from astral.sun import sunrise, sunset
from homeassistant.components.calendar import CalendarEntityFeature
from homeassistant.config_entries import ConfigEntry
from homeassistant.const import ATTR_SUPPORTED_FEATURES, STATE_UNAVAILABLE
from homeassistant.core import HomeAssistant, callback
from homeassistant.exceptions import HomeAssistantError
from homeassistant.helpers import entity_registry as er
from homeassistant.helpers.aiohttp_client import async_get_clientsession
from homeassistant.helpers.event import async_track_time_interval
from homeassistant.helpers.start import async_at_started
from homeassistant.helpers.storage import Store
from homeassistant.helpers.update_coordinator import DataUpdateCoordinator
from homeassistant.requirements import RequirementsNotFound, async_process_requirements
from homeassistant.util import dt as dt_util

from .const import (
    ALERT_REFRESH_MINUTES,
    BATTERY_EMPTY_V,
    BATTERY_FULL_V,
    CHECKIN_MAX_AGE,
    CHECKIN_SYNC_TIMEOUT,
    CONF_ALLOW_ADD,
    CONF_CALENDARS,
    CONF_FIRST_WEEKDAY,
    CONF_HEIGHT,
    CONF_IDLE_MINUTES,
    CONF_LATITUDE,
    CONF_LEAVE_ON,
    CONF_LONGITUDE,
    CONF_PHOTO_FOLDER,
    CONF_PHOTO_SECONDS,
    CONF_QUIET_END,
    CONF_QUIET_START,
    CONF_REFRESH_MINUTES,
    CONF_SHOW_END_TIME,
    CONF_TAGS,
    CONF_TEMP_UNIT,
    CONF_TITLE,
    CONF_WAKE_MINUTES,
    CONF_WASTE_CALENDAR,
    CONF_WEATHER_REDRAW_HOURS,
    CONF_WEEKS,
    CONF_WIDTH,
    DEFAULTS,
    DOMAIN,
    HEIF_REQUIREMENT,
    PALETTE,
    PHOTO_RESCAN_MINUTES,
    PROBLEM_RETRY_SECONDS,
    UPDATE_ENTITY_COOLDOWN,
    WEATHER_REFRESH_MINUTES,
    WEATHER_RETRY_MINUTES,
    WEATHER_STALE_HOURS,
)
from .core.kitchen import Kitchen, parse_kitchen
from .core.layout import grid_days, parse_ha_events
from .core.model import CalEvent, DayForecast, RenderConfig, RenderData
from .core.noaa import (
    NoaaError,
    async_fetch_alerts,
    async_fetch_forecast,
    async_fetch_hours,
    async_get_forecast_url,
    keep_today,
)
from .core.photos import PhotoLibrary, heif_available
from .core.policy import (
    Published,
    battery_shown,
    content_hash,
    next_sleep_seconds,
    should_publish,
    weather_hash,
)
from .core.recipe import KEEP_FOR, Recipe
from .core.render import render_png
from .core.tips import tips_for
from .travel import TravelPlanner

_LOGGER = logging.getLogger(__name__)


@dataclass
class Telemetry:
    battery_v: float | None = None
    battery_pct: int | None = None
    rssi: int | None = None
    last_checkin: datetime | None = None
    last_wake_reason: str | None = None
    next_wake: datetime | None = None
    last_redraw: datetime | None = None


def battery_percent(volts: float | None) -> int | None:
    if volts is None:
        return None
    pct = (volts - BATTERY_EMPTY_V) / (BATTERY_FULL_V - BATTERY_EMPTY_V) * 100
    return round(max(0.0, min(100.0, pct)))


def _parse_time(value: Any, fallback: str) -> time:
    try:
        return time.fromisoformat(str(value or fallback))
    except ValueError:
        return time.fromisoformat(fallback)


def store_for(hass: HomeAssistant, entry_id: str) -> Store[dict[str, Any]]:
    return Store(hass, 1, f"{DOMAIN}.{entry_id}", private=True)


def kitchen_store_for(hass: HomeAssistant, entry_id: str) -> Store[dict[str, Any]]:
    return Store(hass, 1, f"{DOMAIN}.{entry_id}.kitchen", private=True)


class EinkCalendarCoordinator(DataUpdateCoordinator[None]):
    """Owns the events, the published image, the photo library and the device's telemetry."""

    config_entry: ConfigEntry

    def __init__(self, hass: HomeAssistant, entry: ConfigEntry) -> None:
        self._normal_interval = timedelta(minutes=int(self.opt_static(entry, CONF_REFRESH_MINUTES)))
        super().__init__(
            hass,
            _LOGGER,
            config_entry=entry,
            name=f"{DOMAIN} {entry.title}",
            update_interval=self._normal_interval,
        )
        self.events: list[CalEvent] = []
        self.today: date = dt_util.now().date()
        self.problems: dict[str, str] = {}
        self.last_sync: datetime | None = None  # last time every calendar answered
        self._raw: dict[str, list[dict[str, Any]]] = {}  # last good answer per calendar
        self._refreshed_at: datetime | None = None
        self._last_pull: datetime | None = None
        self._retries = 0

        self.forecast: dict[date, DayForecast] = {}
        self._forecast_url: str | None = None
        self._forecast_next: datetime | None = None
        self._forecast_ok: datetime | None = None
        self.hours: list[dict[str, Any]] = []
        self.alerts: list[dict[str, str]] = []
        self._alerts_next: datetime | None = None

        self.published: Published | None = None
        self.png: bytes | None = None
        self.telemetry = Telemetry()
        self._battery_shown: int | None = None
        self.stay_awake = False
        self.photos: PhotoLibrary | None = None
        self._recipe: Recipe | None = None
        self._store = store_for(hass, entry.entry_id)
        self.kitchen: Kitchen | None = None
        self._kitchen_store = kitchen_store_for(hass, entry.entry_id)
        self.travel = TravelPlanner(self) if self.opt_static(entry, CONF_LEAVE_ON) else None
        self._force_publish = False
        self._pull_everything = False
        self._lock = asyncio.Lock()

    # ----- options ---------------------------------------------------------

    @staticmethod
    def opt_static(entry: ConfigEntry, key: str) -> Any:
        return entry.options.get(key, DEFAULTS.get(key))

    def opt(self, key: str) -> Any:
        return self.opt_static(self.config_entry, key)

    def render_config(self) -> RenderConfig:
        return RenderConfig(
            width=int(self.opt(CONF_WIDTH)),
            height=int(self.opt(CONF_HEIGHT)),
            weeks=int(self.opt(CONF_WEEKS)),
            first_weekday=0 if self.opt(CONF_FIRST_WEEKDAY) == "monday" else 6,
            show_end_time=bool(self.opt(CONF_SHOW_END_TIME)),
            temp_unit=str(self.opt(CONF_TEMP_UNIT)),
            title=str(self.opt(CONF_TITLE) or ""),
        )

    @property
    def quiet_hours(self) -> tuple[time, time]:
        return (
            _parse_time(self.opt(CONF_QUIET_START), DEFAULTS[CONF_QUIET_START]),
            _parse_time(self.opt(CONF_QUIET_END), DEFAULTS[CONF_QUIET_END]),
        )

    @property
    def calendar_ids(self) -> list[str]:
        """Every calendar in use, the trash calendar last."""
        waste = self.opt(CONF_WASTE_CALENDAR)
        return list(dict.fromkeys([*(self.opt(CONF_CALENDARS) or []), *([waste] if waste else [])]))

    @property
    def image_hash(self) -> str:
        return self.published.image_hash if self.published else ""

    # ----- saved state: a restart must not blank or redraw the display -----

    async def async_load_saved(self) -> None:
        if kitchen := await self._kitchen_store.async_load():
            try:
                received = datetime.fromisoformat(kitchen["received"]).astimezone(dt_util.get_default_time_zone())
                self.kitchen = parse_kitchen(kitchen["raw"], received, kitchen.get("gone", []))
            except (KeyError, TypeError, ValueError):
                _LOGGER.warning("Ignoring unreadable meals and shopping list; Coriander will send them again")
        raw = await self._store.async_load()
        if not raw:
            return
        try:
            if pub := raw.get("published"):
                self.published = Published(
                    pub["content_hash"],
                    pub["weather_hash"],
                    datetime.fromisoformat(pub["published_at"]),
                    datetime.fromisoformat(pub["weather_published_at"]),
                )
                self.png = base64.b64decode(raw["png"])
            tel = raw.get("telemetry", {})
            self.telemetry = Telemetry(
                battery_v=tel.get("battery_v"),
                battery_pct=tel.get("battery_pct"),
                last_checkin=dt_util.parse_datetime(tel.get("last_checkin") or ""),
                next_wake=dt_util.parse_datetime(tel.get("next_wake") or ""),
            )
            self._battery_shown = tel.get("battery_shown")
            self._raw = {k: v for k, v in raw.get("events", {}).items() if k in self.calendar_ids}
            if raw.get("unit") == self.opt(CONF_TEMP_UNIT):
                self.forecast = {f.day: f for f in map(DayForecast.from_dict, raw.get("forecast", []))}
                self._forecast_ok = dt_util.parse_datetime(raw.get("forecast_ok") or "")
        except (KeyError, TypeError, ValueError):
            _LOGGER.warning("Ignoring unreadable saved state; the display will redraw once")
            self.published = self.png = None

    @callback
    def _saved_state(self) -> dict[str, Any]:
        t, p = self.telemetry, self.published
        return {
            "published": p
            and {
                "content_hash": p.content_hash,
                "weather_hash": p.weather_hash,
                "published_at": p.published_at.isoformat(),
                "weather_published_at": p.weather_published_at.isoformat(),
            },
            "png": base64.b64encode(self.png or b"").decode(),
            "telemetry": {
                "battery_v": t.battery_v,
                "battery_pct": t.battery_pct,
                "battery_shown": self._battery_shown,
                "last_checkin": t.last_checkin and t.last_checkin.isoformat(),
                "next_wake": t.next_wake and t.next_wake.isoformat(),
            },
            "events": self._raw,
            "unit": self.opt(CONF_TEMP_UNIT),
            "forecast": [f.as_dict() for f in self.forecast.values()],
            "forecast_ok": self._forecast_ok and self._forecast_ok.isoformat(),
        }

    async def async_save_now(self) -> None:
        await self._store.async_save(self._saved_state())

    @callback
    def async_start(self) -> None:
        """Begin the work that shouldn't delay setup."""
        entry = self.config_entry

        async def _started(_: HomeAssistant) -> None:
            await self.async_request_refresh()

        entry.async_on_unload(async_at_started(self.hass, _started))
        if self.travel:
            entry.async_on_unload(
                async_track_time_interval(self.hass, self.travel.async_remind, timedelta(minutes=1))
            )
        if self.opt(CONF_PHOTO_FOLDER):
            entry.async_create_background_task(self.hass, self._load_photos(), "eink_calendar photos")

            async def _rescan(_: datetime) -> None:
                if self.photos:
                    await self.hass.async_add_executor_job(self.photos.scan)

            entry.async_on_unload(
                async_track_time_interval(self.hass, _rescan, timedelta(minutes=PHOTO_RESCAN_MINUTES))
            )

    async def _load_photos(self) -> None:
        folder = str(self.opt(CONF_PHOTO_FOLDER))
        if not await self.hass.async_add_executor_job(self.hass.config.is_allowed_path, folder):
            _LOGGER.error("Photo folder %s is outside Home Assistant's media folders", folder)
            return
        heif = await self.hass.async_add_executor_job(heif_available)
        if not heif:
            # Only needed for iPhone HEIC pictures, so a failed install must not stop the calendar.
            try:
                await async_process_requirements(self.hass, DOMAIN, [HEIF_REQUIREMENT])
                heif = await self.hass.async_add_executor_job(heif_available)
            except RequirementsNotFound:
                _LOGGER.warning("Couldn't install HEIC support; iPhone .heic pictures will be skipped")
        library = PhotoLibrary(folder, heif)
        count = await self.hass.async_add_executor_job(library.scan)
        self.photos = library
        _LOGGER.log(logging.WARNING if library.error else logging.INFO, "Photos: %s", library.error or f"{count} found")

    # ----- update cycle ----------------------------------------------------

    async def _async_update_data(self) -> None:
        async with self._lock:
            now = dt_util.now()
            cfg = self.render_config()
            everything, self._pull_everything = self._pull_everything, False
            await asyncio.gather(
                self._pull_calendars(now, everything), self._refresh_weather(now), self._refresh_alerts(now)
            )
            now = dt_util.now()
            self.today = now.date()

            days = grid_days(self.today, cfg.weeks, cfg.first_weekday)
            answers, problems = await self._query(days[0][0], days[-1][-1] + timedelta(days=1))
            self._raw.update(answers)
            self.problems = problems
            if not problems:
                self.last_sync = now
            self._schedule_retry(bool(problems))
            self._refreshed_at = now

            never_seen = [c for c in problems if c not in self._raw]
            if never_seen and not self.hass.is_running:
                # Home Assistant is still starting. Publishing now would draw an empty calendar.
                _LOGGER.debug("Waiting for calendars: %s", ", ".join(never_seen))
                return
            self.events = self._parse(self._raw)
            self._battery_shown = battery_shown(self.telemetry.battery_pct, self._battery_shown)
            data = RenderData(
                today=self.today,
                events=self.events,
                forecast=self.current_forecast,
                battery_pct=self._battery_shown,
            )
            force, self._force_publish = self._force_publish, False
            await self._maybe_publish(data, cfg, now, force)
        if self.travel:  # its own task: Waze can be slow, and the calendar shouldn't wait
            self.config_entry.async_create_background_task(self.hass, self.travel.async_refresh(), "eink_calendar drive times")

    @property
    def current_forecast(self) -> dict[date, DayForecast]:
        return {d: f for d, f in self.forecast.items() if d >= self.today}

    def _parse(self, raw: dict[str, list[dict[str, Any]]]) -> list[CalEvent]:
        order = {c: {"events": raw.get(c, [])} for c in self.calendar_ids}
        return parse_ha_events(
            order,
            dt_util.get_default_time_zone(),
            dict(self.opt(CONF_TAGS) or {}),
            self.opt(CONF_WASTE_CALENDAR) or None,
        )

    def _schedule_retry(self, problem: bool) -> None:
        """Check again soon while a calendar is failing, then settle back to normal."""
        self._retries = self._retries + 1 if problem else 0
        quick = timedelta(seconds=PROBLEM_RETRY_SECONDS)
        self.update_interval = quick if 0 < self._retries <= 10 else self._normal_interval

    async def _pull_calendars(self, now: datetime, everything: bool) -> None:
        """Ask Home Assistant to sync with Google now.

        Left alone, HA polls Google every 15 minutes, so a new event could take
        that long to exist here at all. A sync only transfers what changed.
        Slow-changing sources (subscribed .ics files) are pulled only on request.
        """
        if not self.hass.services.has_service("homeassistant", "update_entity"):
            return
        registry = er.async_get(self.hass)
        targets = []
        for entity_id in self.calendar_ids:
            reg = registry.async_get(entity_id)
            if self.hass.states.get(entity_id) and (everything or (reg and reg.platform in ("google", "caldav"))):
                targets.append(entity_id)
        if not targets:
            return
        if self._last_pull and (wait := UPDATE_ENTITY_COOLDOWN - (now - self._last_pull).total_seconds()) > 0:
            # HA would quietly postpone this pull and we'd read old events, so wait it out.
            await asyncio.sleep(wait)
        try:
            await self.hass.services.async_call(
                "homeassistant", "update_entity", {"entity_id": targets}, blocking=True
            )
        except HomeAssistantError as err:
            _LOGGER.debug("Calendar pull failed: %s", err)
        self._last_pull = dt_util.now()

    async def _query(self, first: date, end: date) -> tuple[dict[str, list[dict[str, Any]]], dict[str, str]]:
        """Read each calendar on its own, so one failure can't empty the others."""
        tz = dt_util.get_default_time_zone()
        window = {
            "start_date_time": datetime.combine(first, time.min, tz).isoformat(),
            "end_date_time": datetime.combine(end, time.min, tz).isoformat(),
        }
        answers: dict[str, list[dict[str, Any]]] = {}
        problems: dict[str, str] = {}

        async def _one(entity_id: str) -> None:
            state = self.hass.states.get(entity_id)
            if state is None:
                problems[entity_id] = "not found in Home Assistant"
            elif state.state == STATE_UNAVAILABLE:
                problems[entity_id] = "unavailable"
            else:
                try:
                    response = await self.hass.services.async_call(
                        "calendar",
                        "get_events",
                        {"entity_id": entity_id, **window},
                        blocking=True,
                        return_response=True,
                    )
                    answers[entity_id] = (response or {})[entity_id]["events"]  # type: ignore[index,call-overload]
                except (HomeAssistantError, KeyError) as err:
                    problems[entity_id] = str(err) or type(err).__name__

        await asyncio.gather(*(_one(c) for c in self.calendar_ids))
        return answers, problems

    @property
    def location(self) -> tuple[float, float]:
        lat, lon = self.opt(CONF_LATITUDE), self.opt(CONF_LONGITUDE)
        return (
            self.hass.config.latitude if lat in (None, "") else float(lat),
            self.hass.config.longitude if lon in (None, "") else float(lon),
        )

    def _sun(self, days: int = 3) -> list[dict[str, str]]:
        """Sunrise and sunset, starting yesterday so the page can compare. Empty inside the polar circles."""
        observer, tz = Observer(*self.location), dt_util.get_default_time_zone()
        out = []
        for i in range(-1, days):
            day = self.today + timedelta(days=i)
            try:
                rise, down = sunrise(observer, day, tz), sunset(observer, day, tz)
            except ValueError:
                return []
            out.append(
                {"day": day.isoformat(), "rise": rise.isoformat(timespec="minutes"), "set": down.isoformat(timespec="minutes")}
            )
        return out

    async def _refresh_alerts(self, now: datetime) -> None:
        """Watches and warnings. After a failure the last ones stay until they run out."""
        if self._alerts_next and now < self._alerts_next:
            return
        self._alerts_next = now + timedelta(minutes=ALERT_REFRESH_MINUTES)
        try:
            self.alerts = await async_fetch_alerts(async_get_clientsession(self.hass), *self.location)
        except (NoaaError, aiohttp.ClientError, TimeoutError, ValueError) as err:
            _LOGGER.debug("NOAA alerts unavailable: %s", err or type(err).__name__)

    async def _refresh_weather(self, now: datetime) -> None:
        if self._forecast_next and now < self._forecast_next:
            return
        session = async_get_clientsession(self.hass)
        try:
            if not self._forecast_url:
                self._forecast_url = await async_get_forecast_url(session, *self.location)
            new = await async_fetch_forecast(session, self._forecast_url, str(self.opt(CONF_TEMP_UNIT)))
            self.forecast = keep_today(new, self.forecast, now.date())
            self._forecast_ok = now
            self._forecast_next = now + timedelta(minutes=WEATHER_REFRESH_MINUTES)
        except (NoaaError, aiohttp.ClientError, TimeoutError, ValueError) as err:
            _LOGGER.warning("NOAA forecast unavailable, keeping the previous one: %s", err or type(err).__name__)
            self._forecast_url = None  # re-resolve the grid point next time
            self._forecast_next = now + timedelta(minutes=WEATHER_RETRY_MINUTES)
            if self._forecast_ok and now - self._forecast_ok > timedelta(hours=WEATHER_STALE_HOURS):
                self.forecast = {}
                self.hours = []
            return
        try:
            self.hours = await async_fetch_hours(session, self._forecast_url, str(self.opt(CONF_TEMP_UNIT)))
        except (NoaaError, aiohttp.ClientError, TimeoutError, ValueError) as err:
            _LOGGER.warning("NOAA hourly forecast unavailable, keeping the previous one: %s", err or type(err).__name__)
            self._forecast_next = now + timedelta(minutes=WEATHER_RETRY_MINUTES)

    async def _maybe_publish(self, data: RenderData, cfg: RenderConfig, now: datetime, force: bool) -> None:
        ch = content_hash(data, cfg)
        wh = weather_hash(data)
        gate = timedelta(hours=float(self.opt(CONF_WEATHER_REDRAW_HOURS)))
        prev = self.published
        if self.png and not should_publish(prev, ch, wh, now, gate, force):
            return
        data.published_at = now
        self.png = await self.hass.async_add_executor_job(render_png, data, cfg)
        weather_at = now if prev is None or wh != prev.weather_hash else prev.weather_published_at
        self.published = Published(ch, wh, now, weather_at)
        self._store.async_delay_save(self._saved_state, 5)
        _LOGGER.debug("Published calendar image %s (%d bytes)", self.image_hash, len(self.png))

    async def async_sync_now(self, *, force_publish: bool = False) -> None:
        """Pull from Google and re-render. Stops waiting, but doesn't stop the work, after a limit."""
        self._pull_everything = True
        self._force_publish = self._force_publish or force_publish
        task = self.config_entry.async_create_task(self.hass, self.async_refresh(), "eink_calendar sync")
        await asyncio.wait({task}, timeout=CHECKIN_SYNC_TIMEOUT)

    # ----- e-paper display -------------------------------------------------

    async def async_handle_checkin(
        self, battery_v: float | None, rssi: int | None, shown_hash: str, wake: str, simulated: bool = False
    ) -> dict[str, Any]:
        now = dt_util.now()
        t = self.telemetry
        if not simulated:
            if battery_v is not None and 2.5 < battery_v < 5.0:
                t.battery_v = round(battery_v, 3)
                t.battery_pct = battery_percent(battery_v)
            t.rssi = rssi
            t.last_checkin = now
            t.last_wake_reason = wake

        stale = self._refreshed_at is None or (now - self._refreshed_at).total_seconds() > CHECKIN_MAX_AGE
        if wake == "button":
            # The green button means "show me the latest now".
            await self.async_sync_now(force_publish=True)
        elif stale or now.date() != self.today:
            await self.async_sync_now()

        now = dt_util.now()
        current = self.image_hash
        redraw = bool(current) and shown_hash != current
        sleep_s = next_sleep_seconds(now, timedelta(minutes=float(self.opt(CONF_WAKE_MINUTES))), *self.quiet_hours)
        if not simulated:
            if redraw:
                t.last_redraw = now
            t.next_wake = now + timedelta(seconds=sleep_s)
            self._store.async_delay_save(self._saved_state, 30)
            self.async_update_listeners()
        return {"hash": current, "redraw": redraw, "sleep_s": sleep_s, "stay_awake": self.stay_awake}

    # ----- touchscreen / iPad page -----------------------------------------

    @property
    def recipe(self) -> Recipe | None:
        """The recipe being cooked. A forgotten one goes away by itself."""
        if self._recipe and dt_util.now() - self._recipe.received > KEEP_FOR:
            self._recipe = None
        return self._recipe

    @recipe.setter
    def recipe(self, recipe: Recipe | None) -> None:
        self._recipe = recipe

    async def async_set_kitchen(self, payload: Any) -> None:
        """Meals, leftovers and shopping from Coriander. Raises ValueError with a message for the app."""
        if isinstance(payload, dict) and payload.get("off") is True:  # sharing was turned off in the app
            self.kitchen = None
            await self._kitchen_store.async_remove()
            return
        self.kitchen = parse_kitchen(payload, dt_util.now(), self.kitchen.gone if self.kitchen else ())
        await self._kitchen_store.async_save(self.kitchen.saved())

    async def async_leftover_gone(self, cooked_id: str) -> None:
        if self.kitchen and any(c.id == cooked_id for c in self.kitchen.cooked):
            self.kitchen.gone.add(cooked_id)
            await self._kitchen_store.async_save(self.kitchen.saved())

    def cook_planned(self, meal_id: str) -> bool:
        """Open a planned meal's recipe from the screen, without the phone."""
        recipe = self.kitchen.open_recipe(meal_id, dt_util.now()) if self.kitchen else None
        if recipe:
            self.recipe = recipe
        return recipe is not None

    def _recipe_dict(self, recipe: Recipe) -> dict[str, Any]:
        tips = tips_for(recipe, self.render_config().temp_unit)
        return recipe.as_dict() | {"tips": [t.as_dict() for t in tips]}

    def planned_recipe(self, meal_id: str) -> dict[str, Any] | None:
        recipe = self.kitchen.open_recipe(meal_id, dt_util.now()) if self.kitchen else None
        return self._recipe_dict(recipe) if recipe else None

    def _event_dict(self, event: CalEvent) -> dict[str, Any]:
        trip = self.travel.for_event(event) if self.travel else None
        return event.as_dict() | ({"leave": trip.as_dict()} if trip else {})

    def _calendar_info(self) -> list[dict[str, Any]]:
        registry = er.async_get(self.hass)
        tags = self.opt(CONF_TAGS) or {}
        allow_add = bool(self.opt(CONF_ALLOW_ADD))
        out = []
        for i, entity_id in enumerate(self.opt(CONF_CALENDARS) or []):
            state = self.hass.states.get(entity_id)
            reg = registry.async_get(entity_id)
            color = (reg.options.get("calendar", {}).get("color") if reg else None) or PALETTE[i % len(PALETTE)]
            features = state.attributes.get(ATTR_SUPPORTED_FEATURES, 0) if state else 0
            out.append(
                {
                    "id": entity_id,
                    "name": state.name if state else entity_id,
                    "tag": tags.get(entity_id, ""),
                    "color": color,
                    "can_add": allow_add and bool(features & CalendarEntityFeature.CREATE_EVENT),
                }
            )
        return out

    async def async_page_data(self, start: date | None = None) -> dict[str, Any]:
        """Everything the page draws. ``start`` asks for weeks other than the current ones."""
        cfg = self.render_config()
        days = grid_days(start or self.today, cfg.weeks, cfg.first_weekday)
        events: Iterable[CalEvent] = self.events
        if start is not None:
            answers, _ = await self._query(days[0][0], days[-1][-1] + timedelta(days=1))
            events = self._parse(answers)
        quiet = [t.isoformat("minutes") for t in self.quiet_hours]
        data: dict[str, Any] = {
            "name": self.config_entry.title,
            "title": cfg.title,
            "today": self.today.isoformat(),
            "start": days[0][0].isoformat(),
            "weeks": cfg.weeks,
            "show_end": cfg.show_end_time,
            "unit": cfg.temp_unit,
            "calendars": self._calendar_info(),
            "events": [self._event_dict(e) for e in events],
            "forecast": [f.as_dict() for f in self.current_forecast.values()],
            "hours": self.hours,
            "alerts": self.alerts,
            "sun": self._sun(),
            "recipe": self._recipe_dict(self.recipe) if self.recipe else None,
            "kitchen": self.kitchen.as_dict(self.today) if self.kitchen else None,
            "problems": [s.name if (s := self.hass.states.get(c)) else c for c in self.problems],
            "all_failing": bool(self.problems) and len(self.problems) == len(self.calendar_ids),
            "photos": len(self.photos.files) if self.photos else 0,
            "photo_error": self.photos.error if self.photos else "",
            "photo_seconds": int(self.opt(CONF_PHOTO_SECONDS)),
            "idle_minutes": float(self.opt(CONF_IDLE_MINUTES)),
            "quiet": quiet if quiet[0] != quiet[1] else None,
            "battery": self.telemetry.battery_pct,
        }
        data["version"] = hashlib.sha1(repr(data).encode()).hexdigest()[:16]
        data["synced"] = self.last_sync and self.last_sync.isoformat()
        return data

    async def async_add_event(self, payload: dict[str, Any]) -> None:
        """Create an event from the touchscreen. Raises ValueError with a message for the screen."""
        calendar = payload.get("calendar")
        if not any(c["id"] == calendar and c["can_add"] for c in self._calendar_info()):
            raise ValueError("Adding to this calendar is turned off")
        summary = str(payload.get("summary") or "").strip()[:200]
        if not summary:
            raise ValueError("Give the event a title")
        data: dict[str, Any] = {"entity_id": calendar, "summary": summary}
        for key, limit in (("location", 300), ("description", 2000)):
            if text := str(payload.get(key) or "").strip()[:limit]:
                data[key] = text
        try:
            if payload.get("all_day"):
                first = date.fromisoformat(str(payload["start"]))
                last = date.fromisoformat(str(payload["end"]))
                data["start_date"] = first.isoformat()
                data["end_date"] = (last + timedelta(days=1)).isoformat()  # HA's end date is exclusive
                valid = last >= first
            else:
                begin = datetime.fromisoformat(str(payload["start"]))
                finish = datetime.fromisoformat(str(payload["end"]))
                data["start_date_time"], data["end_date_time"] = begin.isoformat(), finish.isoformat()
                valid = finish > begin
        except (KeyError, TypeError, ValueError) as err:
            raise ValueError("Check the date and time") from err
        if not valid:
            raise ValueError("The event must end after it starts")
        try:
            await self.hass.services.async_call("calendar", "create_event", data, blocking=True)
        except HomeAssistantError as err:
            raise ValueError(f"The calendar refused it: {err}") from err
        await self.async_sync_now()
