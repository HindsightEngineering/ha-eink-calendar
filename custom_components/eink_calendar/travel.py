"""Drive times for events with an address, from Waze: free, no account, no key.

It uses the library behind Home Assistant's own Waze integration, in the version this Home
Assistant expects. Off until someone turns it on, because it sends the home location and the
event's address to Waze.
"""

from __future__ import annotations

import asyncio
import logging
from datetime import datetime, timedelta
from typing import TYPE_CHECKING, Any

from homeassistant.exceptions import HomeAssistantError
from homeassistant.helpers.httpx_client import get_async_client
from homeassistant.loader import IntegrationNotFound, async_get_integration
from homeassistant.requirements import RequirementsNotFound, async_process_requirements
from homeassistant.util import dt as dt_util

from .const import CONF_LEAVE_BUFFER, CONF_LEAVE_NOTIFY, DOMAIN
from .core.model import CalEvent
from .core.travel import REMIND_BEFORE, Trip, address_of, candidates, key_of, needs_check, plan, reminder

if TYPE_CHECKING:
    from .coordinator import EinkCalendarCoordinator

_LOGGER = logging.getLogger(__name__)

MAX_LOOKUPS = 6  # in one go
RETRY = timedelta(minutes=15)
GIVE_UP = timedelta(hours=6)  # after three failures in a row for the same event


def _region(latitude: float, longitude: float) -> str:
    """Waze has a few servers. Everywhere but the Americas and Israel shares one."""
    if longitude < -30:
        return "US"
    return "IL" if 29 < latitude < 34 and 34 < longitude < 36 else "EU"


class TravelPlanner:
    def __init__(self, coordinator: EinkCalendarCoordinator) -> None:
        self.coordinator = coordinator
        self.hass = coordinator.hass
        self.trips: dict[str, Trip] = {}
        self._failed: dict[str, tuple[int, datetime]] = {}
        self._reminded: set[str] = set()
        self._busy = False
        self._client: Any = None

    async def _waze(self) -> Any:
        if self._client is None:
            integration = await async_get_integration(self.hass, "waze_travel_time")
            await async_process_requirements(self.hass, DOMAIN, integration.requirements)
            calculator = await self.hass.async_add_executor_job(_import_waze)
            region = _region(*self.coordinator.location)
            self._client = calculator(region=region, client=get_async_client(self.hass))
        return self._client

    async def _drive_minutes(self, address: str, leave_in: int) -> float:
        home = "{:.5f},{:.5f}".format(*self.coordinator.location)
        routes = await (await self._waze()).calc_routes(home, address, time_delta=leave_in)
        return min(r.duration for r in routes)

    async def async_refresh(self) -> None:
        """Look up what needs it. Never raises: the calendar works without drive times."""
        if self._busy:
            return
        self._busy = True
        try:
            await self._refresh()
        finally:
            self._busy = False

    async def _refresh(self) -> None:
        now = dt_util.now()
        events = candidates(self.coordinator.events, now)
        keys = {key_of(e) for e in events}
        self.trips = {k: t for k, t in self.trips.items() if k in keys}
        self._failed = {k: f for k, f in self._failed.items() if k in keys}
        self._reminded &= keys
        looked = 0
        for event in sorted(events, key=lambda e: e.start):  # type: ignore[arg-type,return-value]
            key, trip = key_of(event), self.trips.get(key_of(event))
            if looked >= MAX_LOOKUPS or not needs_check(event, trip, now):
                continue
            tries, last = self._failed.get(key, (0, now - GIVE_UP))
            if now - last < (GIVE_UP if tries >= 3 else RETRY):
                continue
            if looked:
                await asyncio.sleep(1)
            looked += 1
            buffer = int(self.coordinator.opt(CONF_LEAVE_BUFFER))
            guess = trip.minutes if trip else 30
            leave_in = int((event.start - now).total_seconds() / 60) - guess - buffer  # type: ignore[operator]
            try:
                async with asyncio.timeout(40):
                    minutes = await self._drive_minutes(address_of(event.location) or "", max(0, leave_in))
            except (IntegrationNotFound, RequirementsNotFound) as err:
                _LOGGER.warning("Leave-by times need Home Assistant's Waze library, which couldn't be installed: %s", err)
                return
            except Exception as err:  # noqa: BLE001 - Waze is an unofficial service; whatever it does, keep the last answer
                self._failed[key] = (tries + 1, now)
                _LOGGER.debug("No drive time for %s: %s", event.summary, err or type(err).__name__)
                continue
            self._failed.pop(key, None)
            if new := plan(event.start, minutes, buffer, now):  # type: ignore[arg-type]
                self.trips[key] = new
            else:
                self.trips.pop(key, None)
                self._failed[key] = (3, now)  # too far to be an errand: ask again much later

    async def async_remind(self, _: datetime | None = None) -> None:
        """Tell the chosen phones, once for each event, 15 minutes before it's time to go."""
        targets = list(self.coordinator.opt(CONF_LEAVE_NOTIFY) or [])
        now = dt_util.now()
        for event in candidates(self.coordinator.events, now):
            key = key_of(event)
            trip = self.trips.get(key)
            if trip is None or key in self._reminded or not trip.leave - REMIND_BEFORE <= now:
                continue
            self._reminded.add(key)
            for target in targets:
                try:
                    await self.hass.services.async_call(
                        "notify", target, {"title": "Time to get going", "message": reminder(event, trip)}, blocking=True
                    )
                except HomeAssistantError as err:
                    _LOGGER.warning("Couldn't send the leave-by reminder to %s: %s", target, err)

    def for_event(self, event: CalEvent) -> Trip | None:
        return self.trips.get(key_of(event))


def _import_waze() -> Any:
    from pywaze.route_calculator import WazeRouteCalculator  # noqa: PLC0415 - installed on demand

    return WazeRouteCalculator
