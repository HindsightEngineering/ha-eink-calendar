from datetime import date, datetime, time, timedelta
from zoneinfo import ZoneInfo

from core.layout import (
    allocate_lanes,
    bin_icon_for,
    bins_for,
    grid_days,
    grid_start,
    parse_ha_events,
    time_label,
    timed_events_for,
)
from core.model import CalEvent, DayForecast, RenderConfig, RenderData
from core.noaa import icon_for, keep_today, parse_alerts, parse_hours, parse_periods
from core.photos import PhotoLibrary
from core.policy import (
    Published,
    battery_shown,
    content_hash,
    next_sleep_seconds,
    should_publish,
    weather_hash,
)
from core.render import render_calendar
from PIL import Image

TZ = ZoneInfo("America/Los_Angeles")


def at(d: date, h: int, m: int = 0) -> datetime:
    return datetime.combine(d, time(h, m), TZ)


# --- layout -----------------------------------------------------------------

def test_grid_starts_on_sunday_and_covers_five_weeks():
    today = date(2026, 11, 6)  # Friday
    assert grid_start(today) == date(2026, 11, 1)
    assert grid_start(today, first_weekday=0) == date(2026, 11, 2)
    weeks = grid_days(today, 5)
    assert len(weeks) == 5 and all(len(w) == 7 for w in weeks)
    assert weeks[-1][-1] == date(2026, 12, 5)


def test_time_label():
    d = date(2026, 11, 6)
    assert time_label(at(d, 18, 30)) == "6:30p"
    assert time_label(at(d, 10)) == "10a"
    assert time_label(at(d, 0)) == "12a"
    assert time_label(at(d, 12)) == "12p"


def test_lanes_keep_multiday_bar_continuous_and_split_across_weeks():
    weeks = grid_days(date(2026, 11, 6), 5)
    trip = CalEvent("Trip", date(2026, 11, 13), date(2026, 11, 17), True)  # Fri-Mon
    single = CalEvent("Holiday", date(2026, 11, 14), date(2026, 11, 15), True)
    segs = allocate_lanes(weeks[1], [single, trip])
    by = {s.event.summary: s for s in segs}
    assert (by["Trip"].col_start, by["Trip"].col_end, by["Trip"].lane) == (5, 6, 0)
    assert by["Trip"].continues_right and not by["Trip"].continues_left
    assert by["Holiday"].lane == 1
    nxt = allocate_lanes(weeks[2], [trip])
    assert (nxt[0].col_start, nxt[0].col_end, nxt[0].continues_left) == (0, 1, True)


def test_long_timed_event_is_a_bar_short_one_is_not():
    d = date(2026, 11, 10)
    assert CalEvent("Conf", at(d, 9), at(d, 9) + timedelta(days=2), False).is_bar
    late = CalEvent("Late show", at(d, 22), at(d, 23, 30), False)
    assert not late.is_bar
    assert timed_events_for(d, [late]) == [late]


def test_parse_ha_events_tags_waste_and_dedupe():
    resp = {
        "calendar.family": {
            "events": [
                {"start": "2026-11-06T18:30:00-08:00", "end": "2026-11-06T19:30:00-08:00", "summary": "Pizza night"},
                {"start": "2026-11-13", "end": "2026-11-17", "summary": "Trip"},
            ]
        },
        "calendar.kyle": {
            "events": [
                {"start": "2026-11-06T18:30:00-08:00", "end": "2026-11-06T19:30:00-08:00", "summary": "Pizza night"},
            ]
        },
        "calendar.waste": {"events": [{"start": "2026-11-05", "end": "2026-11-06", "summary": "Recycling pickup"}]},
    }
    evs = parse_ha_events(resp, TZ, tags={"calendar.kyle": "K"}, waste_calendar="calendar.waste")
    assert len(evs) == 3  # duplicate pizza night collapsed
    waste = [e for e in evs if e.bin_icon]
    assert waste[0].bin_icon == "recycle"
    trip = next(e for e in evs if e.summary == "Trip")
    assert trip.all_day and trip.last_date == date(2026, 11, 16)


def test_bin_icons():
    assert bin_icon_for("Trash day") == "trash"
    assert bin_icon_for("Recycling") == "recycle"
    assert bin_icon_for("Green waste") == "green"
    assert bin_icon_for("Street sweeping") == bin_icon_for("Sweeping") == bin_icon_for("Street cleaning") == "sweep"
    assert bin_icon_for("Robin visits") == "trash"  # default icon, but not because of "bin" inside a word


def test_street_sweeping_is_an_icon_on_any_calendar():
    def on(calendar, summary):
        raw = {"start": "2026-12-29T08:00:00-08:00", "end": "2026-12-29T12:00:00-08:00", "summary": summary}
        return parse_ha_events({calendar: {"events": [raw]}}, TZ, waste_calendar="calendar.waste")[0]

    assert on("calendar.family", "Street Sweeping - no parking").bin_icon == "sweep"
    assert on("calendar.waste", "Sweeping").bin_icon == "sweep"
    for ordinary in ("Chimney sweep", "Sweep the garage", "Street fair", "Clean the garage"):
        assert on("calendar.family", ordinary).bin_icon is None
    ev = on("calendar.family", "street sweeping")
    assert bins_for(date(2026, 12, 29), [ev]) == ["sweep"] and timed_events_for(date(2026, 12, 29), [ev]) == []


# --- NOAA -------------------------------------------------------------------

def test_noaa_periods_fold_into_days():
    periods = [
        {"startTime": "2026-11-06T18:00:00-08:00", "isDaytime": False, "temperature": 52, "temperatureUnit": "F",
         "shortForecast": "Mostly Clear", "probabilityOfPrecipitation": {"value": None}},
        {"startTime": "2026-11-07T06:00:00-08:00", "isDaytime": True, "temperature": 71, "temperatureUnit": "F",
         "shortForecast": "Chance Rain Showers", "probabilityOfPrecipitation": {"value": 40}},
        {"startTime": "2026-11-07T18:00:00-08:00", "isDaytime": False, "temperature": 50, "temperatureUnit": "F",
         "shortForecast": "Rain", "probabilityOfPrecipitation": {"value": 70}},
    ]
    days = parse_periods(periods)
    today = days[date(2026, 11, 6)]
    assert today.high is None and today.low == 52 and today.icon == "partly"
    sat = days[date(2026, 11, 7)]
    assert (sat.high, sat.low, sat.icon, sat.pop) == (71, 50, "rain", 70)
    assert parse_periods(periods, "C")[date(2026, 11, 7)].high == 22


def test_icon_rules_prefer_specific_matches():
    assert icon_for("Slight Chance Showers And Thunderstorms") == "thunder"
    assert icon_for("Partly Sunny") == "partly"
    assert icon_for("Mostly Cloudy") == "cloudy"
    assert icon_for("Sunny") == "sun"
    assert icon_for("Patchy Fog") == "fog"
    assert icon_for("Rain And Snow") == "snow"


# --- policy -----------------------------------------------------------------

def test_publish_policy_gates_weather_only_changes():
    now = at(date(2026, 11, 6), 12)
    prev = Published("c1", "w1", now - timedelta(hours=1), now - timedelta(hours=1))
    three_h = timedelta(hours=3)
    assert not should_publish(prev, "c1", "w1", now, three_h)
    assert should_publish(prev, "c2", "w1", now, three_h)  # calendar change: now
    assert not should_publish(prev, "c1", "w2", now, three_h)  # weather only, too soon
    assert should_publish(prev, "c1", "w2", now + timedelta(hours=2), three_h)
    assert should_publish(prev, "c1", "w1", now, three_h, force=True)
    assert should_publish(None, "c1", "w1", now, three_h)


def test_content_hash_ignores_small_battery_changes_and_changes_with_date():
    cfg = RenderConfig()
    a = RenderData(today=date(2026, 11, 6), battery_pct=80)
    c = RenderData(today=date(2026, 11, 7), battery_pct=80)
    shown, seen = None, []
    for reading in (86, 84, 86, 83, 85, 81, 80, 79, 78):  # noise around a rounding edge
        shown = battery_shown(reading, shown)
        seen.append(shown)
    assert seen == [90, 90, 90, 90, 90, 80, 80, 80, 80]
    assert battery_shown(None, 80) == 80 and battery_shown(100, 80) == 100
    assert content_hash(a, cfg) != content_hash(c, cfg)
    assert weather_hash(a) == weather_hash(c)


def test_sleep_schedule():
    q0, q1 = time(23, 0), time(6, 0)
    day = date(2026, 11, 6)
    assert next_sleep_seconds(at(day, 12), timedelta(minutes=30), q0, q1) == 1800
    # 22:50 -> wake just after quiet hours begin, then sleep through
    assert next_sleep_seconds(at(day, 22, 50), timedelta(minutes=30), q0, q1) == 630
    # 23:10 -> sleep until 06:00 (+30 s)
    assert next_sleep_seconds(at(day, 23, 10), timedelta(minutes=30), q0, q1) == (6 * 60 + 50) * 60 + 30
    # 03:00 -> until 06:00
    assert next_sleep_seconds(at(day, 3), timedelta(minutes=30), q0, q1) == 3 * 3600 + 30
    # no quiet hours: wake after midnight for the date rollover
    assert next_sleep_seconds(at(day, 23, 50), timedelta(minutes=30), None, None) == 12 * 60


# --- render -----------------------------------------------------------------

def test_render_handles_crowded_days_and_uses_16_levels():
    d = date(2026, 11, 6)
    evs = [CalEvent(f"Event number {i} with a long name", at(d, 8 + i % 12), at(d, 9 + i % 12), False, "K")
           for i in range(12)]
    evs += [CalEvent(f"Bar {i}", d, d + timedelta(days=2), True) for i in range(5)]
    img = render_calendar(RenderData(today=d, events=evs, battery_pct=50), RenderConfig())
    assert img.size == (1872, 1404) and img.mode == "L"
    assert set(img.tobytes()) <= {i * 17 for i in range(16)}


def test_render_scales_to_other_sizes():
    img = render_calendar(RenderData(today=date(2026, 2, 1)), RenderConfig(width=1200, height=825, weeks=4))
    assert img.size == (1200, 825)


def test_event_on_two_calendars_shows_once_with_both_tags():
    raw = {"start": "2026-11-06T18:30:00-08:00", "end": "2026-11-06T19:30:00-08:00", "summary": "Skating"}
    evs = parse_ha_events({"calendar.a": {"events": [raw]}, "calendar.b": {"events": [raw]}}, TZ,
                          tags={"calendar.a": "A", "calendar.b": "B"})
    assert len(evs) == 1 and evs[0].tag == "A+B" and evs[0].calendars == ("calendar.a", "calendar.b")


def test_malformed_events_are_skipped_not_fatal():
    evs = parse_ha_events({"calendar.a": {"events": [
        {"summary": "no start"},
        {"start": "2026-11-06", "end": "2026-11-06T10:00:00-08:00", "summary": "mixed"},
        {"start": "2026-11-06T10:00:00-08:00", "end": None, "summary": "no end"},
    ]}}, TZ)
    assert [e.summary for e in evs] == ["no end"]


def test_todays_high_survives_the_evening_forecast():
    today = date(2026, 11, 6)
    old = {today: DayForecast(today, 71, 52, "sun", "Sunny", 0)}
    new = {today: DayForecast(today, None, 50, "partly", "Mostly Clear", 0)}
    assert keep_today(new, old, today)[today].high == 71
    assert keep_today(new, old, today)[today].low == 50
    assert keep_today(new, {}, today)[today].high is None


def test_photo_library(tmp_path):
    (tmp_path / "Trip").mkdir()
    (tmp_path / "@eaDir").mkdir()
    exif = Image.Exif()
    exif[0x0112] = 6  # taken with the phone on its side
    exif.get_ifd(0x8769)[0x9003] = "2019:07:04 12:00:00"
    Image.new("RGB", (400, 200), "red").save(tmp_path / "Trip" / "a.jpg", exif=exif)
    Image.new("RGB", (40, 20)).save(tmp_path / "@eaDir" / "thumb.jpg")
    (tmp_path / "bad.jpg").write_bytes(b"nope")
    lib = PhotoLibrary(str(tmp_path))
    assert lib.scan() == 2  # the Synology thumbnail is ignored
    photos = [lib.load(i, 1000, 100) for i in lib.files]
    good = next(p for p in photos if p)
    assert photos.count(None) == 1  # the damaged file is skipped
    assert good.taken == "2019-07-04" and good.album == "Trip"
    import io

    assert Image.open(io.BytesIO(good.data)).size == (50, 100)  # upright and scaled to fit
    assert lib.load("../../etc/passwd", 100, 100) is None
    files = dict(lib.files)
    lib.root = tmp_path / "gone"  # NAS offline
    lib.scan()
    assert lib.files == files and lib.error


def test_noaa_hours():
    period = {
        "startTime": "2026-12-26T19:00:00-08:00",
        "temperature": 10,
        "temperatureUnit": "C",
        "probabilityOfPrecipitation": {"value": None},
        "windSpeed": "5 to 15 mph",
        "shortForecast": "Chance Rain Showers",
    }
    hours = parse_hours([period, {**period, "temperature": None}, {"bad": 1}], "F")
    assert hours == [
        {
            "start": "2026-12-26T19:00:00-08:00",
            "temp": 50,
            "icon": "rain",
            "short": "Chance Rain Showers",
            "pop": 0,
            "wind": 15,
        }
    ]


def test_noaa_alerts_most_severe_first():
    def alert(event, severity, **more):
        return {"properties": {"event": event, "severity": severity, "status": "Actual", "expires": "E", **more}}

    alerts = parse_alerts(
        [
            alert("Wind Advisory", "Moderate", description="Gusts to 45.", instruction="Tie things down."),
            alert("Test Message", "Extreme", status="Test"),
            alert("Flood Watch", "Severe", messageType="Cancel"),
            alert("Red Flag Warning", "Severe", ends="N"),
            {},
        ]
    )
    assert [a["event"] for a in alerts] == ["Red Flag Warning", "Wind Advisory"]
    assert alerts[0]["until"] == "N" and alerts[1]["until"] == "E"
    assert alerts[1]["text"] == "Gusts to 45.\n\nTie things down."


def test_recipe_is_checked_and_trimmed():
    import base64

    import pytest
    from core.recipe import parse_recipe

    now = datetime(2026, 12, 26, 18, 0)
    jpeg = base64.b64encode(b"\xff\xd8rest").decode()
    recipe = parse_recipe(
        {"title": " Chili ", "ingredients": ["1 lb beef", " ", 5], "steps": ["Brown it."], "pages": [jpeg] * 9}, now
    )
    shown = recipe.as_dict()
    assert shown["title"] == "Chili" and shown["ingredients"] == ["1 lb beef"] and shown["pages"] == 6
    for bad in (None, {}, {"title": "Only a name"}, {"pages": ["%%"]}, {"pages": [base64.b64encode(b"GIF8").decode()]}):
        with pytest.raises(ValueError):
            parse_recipe(bad, now)
