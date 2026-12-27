"""NOAA / National Weather Service forecast client (api.weather.gov).

The NWS API needs no key but does require a User-Agent that identifies the
application. The flow is two requests:

1. ``GET /points/{lat},{lon}`` returns the forecast office grid and the URL of
   the 12-hour period forecast for that point (cached; it rarely changes).
2. ``GET {forecast url}`` returns ~14 alternating day/night periods (about
   seven days), which ``parse_periods`` folds into one ``DayForecast`` per
   local calendar day.
3. ``GET {forecast url}/hourly`` returns one period per hour (``parse_hours``).
4. ``GET /alerts/active?point={lat},{lon}`` returns the watches, warnings and
   advisories in effect (``parse_alerts``).
"""

from __future__ import annotations

import re
from dataclasses import replace
from datetime import date, datetime
from typing import Any

import aiohttp

from .model import DayForecast

API_BASE = "https://api.weather.gov"
USER_AGENT = "ha-eink-calendar (https://github.com/HindsightEngineering/ha-eink-calendar)"
HEADERS = {"User-Agent": USER_AGENT, "Accept": "application/geo+json"}

_TIMEOUT = aiohttp.ClientTimeout(total=15)

# Order matters: the first pattern that matches the NWS shortForecast wins.
_ICON_RULES: list[tuple[str, str]] = [
    (r"thunder|t-storm", "thunder"),
    (r"snow|flurr|sleet|blizzard|ice pellets|freezing", "snow"),
    (r"rain|shower|drizzle", "rain"),
    (r"fog|haze|smoke|dust|mist", "fog"),
    (r"partly|partial|mostly sunny|mostly clear|few clouds|scattered clouds", "partly"),
    (r"cloud|overcast", "cloudy"),
    (r"wind|breezy|blustery|gust", "wind"),
    (r"sunny|clear|fair|hot", "sun"),
]


class NoaaError(Exception):
    """Raised when the NWS API returns an unusable response."""


def icon_for(short_forecast: str) -> str:
    text = (short_forecast or "").lower()
    for pattern, icon in _ICON_RULES:
        if re.search(pattern, text):
            return icon
    return "cloudy"


def _to_unit(value: float | int | None, from_unit: str, to_unit: str) -> int | None:
    if value is None:
        return None
    if from_unit == to_unit:
        return round(value)
    if from_unit == "F" and to_unit == "C":
        return round((value - 32) * 5 / 9)
    if from_unit == "C" and to_unit == "F":
        return round(value * 9 / 5 + 32)
    return round(value)


def parse_periods(periods: list[dict[str, Any]], unit: str = "F") -> dict[date, DayForecast]:
    """Fold NWS 12-hour periods into one forecast per local day.

    * Daytime period on day D -> high, icon and short text for D.
    * Night period starting on day D -> low for D (the night that follows D).
    * When the forecast is fetched in the evening the first period is
      "Tonight", so today gets a low but no high; the icon then comes from the
      night period.
    * Precipitation chance is the max of the day's periods.
    """
    days: dict[date, dict[str, Any]] = {}
    for period in periods:
        try:
            start = datetime.fromisoformat(period["startTime"])
        except (KeyError, ValueError):
            continue
        day = start.date()
        rec = days.setdefault(day, {"high": None, "low": None, "icon": None, "short": "", "pop": None})
        temp = _to_unit(period.get("temperature"), period.get("temperatureUnit", "F"), unit)
        short = period.get("shortForecast") or ""
        pop_obj = period.get("probabilityOfPrecipitation") or {}
        pop = pop_obj.get("value") if isinstance(pop_obj, dict) else None
        if pop is not None:
            rec["pop"] = max(rec["pop"] or 0, int(pop))
        if period.get("isDaytime", True):
            rec["high"] = temp
            rec["icon"] = icon_for(short)
            rec["short"] = short
        else:
            rec["low"] = temp
            if rec["icon"] is None:
                rec["icon"] = icon_for(short)
                rec["short"] = short
    return {
        day: DayForecast(day=day, high=r["high"], low=r["low"], icon=r["icon"], short=r["short"], pop=r["pop"])
        for day, r in sorted(days.items())
    }


def keep_today(new: dict[date, DayForecast], old: dict[date, DayForecast], today: date) -> dict[date, DayForecast]:
    """Keep today's high once NWS drops it.

    From late afternoon the first NWS period is "Tonight", so a fresh forecast
    has no high for today. Carry over the values already shown instead of
    replacing them with a dash.
    """
    before, after = old.get(today), new.get(today)
    if before is None or before.high is None:
        return new
    out = dict(new)
    if after is None:
        out[today] = before
    elif after.high is None:
        out[today] = replace(after, high=before.high, icon=before.icon, short=before.short)
    return out


async def _get_json(session: Any, url: str) -> dict[str, Any]:
    async with session.get(url, headers=HEADERS, timeout=_TIMEOUT) as resp:
        if resp.status != 200:
            raise NoaaError(f"NWS {url} returned HTTP {resp.status}")
        return await resp.json(content_type=None)


async def async_get_forecast_url(session: Any, latitude: float, longitude: float) -> str:
    data = await _get_json(session, f"{API_BASE}/points/{latitude:.4f},{longitude:.4f}")
    try:
        return data["properties"]["forecast"]
    except (KeyError, TypeError) as err:
        raise NoaaError("NWS /points response had no forecast URL (location outside the US?)") from err


async def async_fetch_forecast(session: Any, forecast_url: str, unit: str = "F") -> dict[date, DayForecast]:
    data = await _get_json(session, forecast_url)
    try:
        periods = data["properties"]["periods"]
    except (KeyError, TypeError) as err:
        raise NoaaError("NWS forecast response had no periods") from err
    return parse_periods(periods, unit)


def parse_hours(periods: list[dict[str, Any]], unit: str = "F", limit: int = 72) -> list[dict[str, Any]]:
    """One entry per hour for the dashboard. ``wind`` is the top of the range, in mph."""
    hours = []
    for period in periods[:limit]:
        try:
            start = datetime.fromisoformat(period["startTime"])
            temp = _to_unit(period["temperature"], period.get("temperatureUnit", "F"), unit)
        except (KeyError, TypeError, ValueError):
            continue
        if temp is None:
            continue
        short = period.get("shortForecast") or ""
        pop = (period.get("probabilityOfPrecipitation") or {}).get("value")
        wind = [int(n) for n in re.findall(r"\d+", str(period.get("windSpeed") or ""))]
        hours.append(
            {
                "start": start.isoformat(),
                "temp": temp,
                "icon": icon_for(short),
                "short": short,
                "pop": int(pop or 0),
                "wind": max(wind, default=0),
            }
        )
    return hours


def parse_alerts(features: list[dict[str, Any]]) -> list[dict[str, str]]:
    """The alerts in effect, most severe first."""
    order = ("Extreme", "Severe", "Moderate", "Minor")
    alerts = []
    for feature in features:
        prop = feature.get("properties") or {}
        if prop.get("status", "Actual") != "Actual" or prop.get("messageType") == "Cancel" or not prop.get("event"):
            continue
        text = "\n\n".join(str(prop[k]).strip() for k in ("description", "instruction") if prop.get(k))
        alerts.append(
            {
                "event": str(prop["event"]),
                "severity": str(prop.get("severity") or ""),
                "from": str(prop.get("onset") or prop.get("effective") or ""),
                "until": str(prop.get("ends") or prop.get("expires") or ""),
                "text": text[:4000],
            }
        )
    return sorted(alerts, key=lambda a: order.index(a["severity"]) if a["severity"] in order else len(order))


async def async_fetch_hours(session: Any, forecast_url: str, unit: str = "F") -> list[dict[str, Any]]:
    data = await _get_json(session, f"{forecast_url}/hourly")
    try:
        return parse_hours(data["properties"]["periods"], unit)
    except (KeyError, TypeError) as err:
        raise NoaaError("NWS hourly forecast had no periods") from err


async def async_fetch_alerts(session: Any, latitude: float, longitude: float) -> list[dict[str, str]]:
    data = await _get_json(session, f"{API_BASE}/alerts/active?point={latitude:.4f},{longitude:.4f}")
    try:
        return parse_alerts(data["features"])
    except (KeyError, TypeError, AttributeError) as err:
        raise NoaaError("NWS alerts response had no list") from err
