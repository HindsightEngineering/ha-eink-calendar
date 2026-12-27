"""When to leave: which events have a real address, and the arithmetic. No Home Assistant here."""

from __future__ import annotations

import re
from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import Any

from .model import CalEvent

LOOK_AHEAD = timedelta(hours=24)
MAX_DRIVE = timedelta(hours=3)  # further than this is a trip, not an errand
SOON = timedelta(hours=3)
REMIND_BEFORE = timedelta(minutes=15)

_STREET = re.compile(
    r"\b\d{1,6}[a-z]?\s+(?:[nsew]\.?\s+)?[\w.'’-]+(?:\s+[\w.'’-]+){0,4}?\s+"
    r"(?:st|street|ave?|avenue|rd|road|blvd|boulevard|dr|drive|ln|lane|way|ct|court|pl|place|pkwy|parkway|hwy|highway"
    r"|cir|circle|ter|terrace|trl|trail|sq|square|loop|row|plaza|pike|expy|broadway)\b",
    re.IGNORECASE,
)
_CITY_ZIP = re.compile(r",\s*[a-z]{2}\.?\s+\d{5}\b", re.IGNORECASE)  # "Vista, CA 92081"
_COORDS = re.compile(r"^\s*[-+]?\d{1,2}\.\d+\s*,\s*[-+]?\d{1,3}\.\d+\s*$")
_ONLINE = re.compile(r"https?://|\b(?:zoom|teams|webex|google meet|facetime|online|virtual)\b", re.IGNORECASE)


def address_of(location: str) -> str | None:
    """The part of a location that can be driven to. "Ice rink, side door" and Zoom links can't."""
    text = " ".join(re.sub(r"<[^>]+>", " ", location).split())
    if not text or _ONLINE.search(text):
        return None
    return text if _STREET.search(text) or _CITY_ZIP.search(text) or _COORDS.match(text) else None


def key_of(event: CalEvent) -> str:
    return "|".join((event.start.isoformat(), event.summary, event.location))


@dataclass(frozen=True)
class Trip:
    minutes: int  # the drive
    leave: datetime
    checked: datetime

    def as_dict(self) -> dict[str, Any]:
        return {"at": self.leave.isoformat(), "minutes": self.minutes}


def plan(start: datetime, drive_minutes: float, buffer_minutes: int, now: datetime) -> Trip | None:
    """Leave time, rounded down to 5 minutes so it's easy to remember and never late."""
    if not 0 < drive_minutes <= MAX_DRIVE.total_seconds() / 60:
        return None
    minutes = max(1, round(drive_minutes))
    leave = start - timedelta(minutes=minutes + buffer_minutes)
    leave -= timedelta(minutes=leave.minute % 5, seconds=leave.second, microseconds=leave.microsecond)
    return Trip(minutes, leave, now)


def candidates(events: list[CalEvent], now: datetime) -> list[CalEvent]:
    return [
        e
        for e in events
        if not e.all_day and not e.bin_icon and now < e.start <= now + LOOK_AHEAD and address_of(e.location)  # type: ignore[operator]
    ]


def needs_check(event: CalEvent, trip: Trip | None, now: datetime) -> bool:
    """Traffic matters more as the time gets closer: hourly, then every 10 minutes."""
    if trip is None:
        return True
    if now >= trip.leave:
        return False
    every = timedelta(minutes=10) if trip.leave - now <= SOON else timedelta(hours=1)
    return now - trip.checked >= every - timedelta(seconds=30)


def reminder(event: CalEvent, trip: Trip) -> str:
    clock = trip.leave.strftime("%I:%M %p").lstrip("0")
    return f"Leave by {clock} for {event.summary}. It's a {trip.minutes} minute drive."
