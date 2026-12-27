"""End-to-end tests against a real Home Assistant core (pytest-homeassistant-custom-component).

Calendar fetching and NOAA are patched; everything else (config flow, setup,
publishing, HTTP views, entities) runs for real.
"""

from datetime import datetime, time, timedelta
from unittest.mock import patch

import pytest

pytest.importorskip("pytest_homeassistant_custom_component")

from homeassistant.core import HomeAssistant, ServiceCall, SupportsResponse  # noqa: E402
from homeassistant.data_entry_flow import FlowResultType  # noqa: E402
from homeassistant.exceptions import HomeAssistantError  # noqa: E402
from homeassistant.setup import async_setup_component  # noqa: E402
from homeassistant.util import dt as dt_util  # noqa: E402
from pytest_homeassistant_custom_component.common import MockConfigEntry  # noqa: E402

from custom_components.eink_calendar.const import CONF_DEVICE_ID, CONF_TOKEN, DOMAIN  # noqa: E402
from custom_components.eink_calendar.core.model import DayForecast  # noqa: E402
from homeassistant import config_entries  # noqa: E402

TOKEN = "test-token-123"


@pytest.fixture(autouse=True)
def auto_enable_custom_integrations(enable_custom_integrations):
    yield


def _forecast():
    today = dt_util.now().date()
    return {today + timedelta(days=i): DayForecast(today + timedelta(days=i), 70 + i, 50, "sun", "Sunny", None) for i in range(7)}


def _raw():
    """What calendar.get_events returns, one timed and one all-day event."""
    today = dt_util.now().date()
    start = datetime.combine(today, time(18, 30), dt_util.get_default_time_zone())
    return [
        {"summary": "Pizza night", "start": start.isoformat(), "end": (start + timedelta(hours=1)).isoformat()},
        {"summary": "Trip", "start": today.isoformat(), "end": (today + timedelta(days=3)).isoformat()},
    ]


@pytest.fixture
def world(hass: HomeAssistant):
    """Calendars and weather the tests can change while the integration runs."""
    state = {"events": {"calendar.family": _raw()}, "broken": set(), "pulls": 0, "created": []}
    state["hours"] = lambda: [{"start": dt_util.now().isoformat(), "temp": 61, "pop": 0}]
    state["alerts"] = lambda: [{"event": "High Wind Warning", "until": ""}]

    async def get_events(call: ServiceCall):
        entity_id = call.data["entity_id"]
        if entity_id in state["broken"]:
            raise HomeAssistantError("Sync from server has not completed")
        return {entity_id: {"events": state["events"].get(entity_id, [])}}

    async def update_entity(call: ServiceCall):
        state["pulls"] += 1

    async def create_event(call: ServiceCall):
        state["created"].append(dict(call.data))

    hass.states.async_set("calendar.family", "off", {"friendly_name": "Family", "supported_features": 1})
    with (
        patch("custom_components.eink_calendar.coordinator.async_get_forecast_url", return_value="u"),
        patch("custom_components.eink_calendar.coordinator.async_fetch_forecast", return_value=_forecast()),
        patch("custom_components.eink_calendar.coordinator.async_fetch_hours", side_effect=lambda *a: state["hours"]()),
        patch("custom_components.eink_calendar.coordinator.async_fetch_alerts", side_effect=lambda *a: state["alerts"]()),
        patch("custom_components.eink_calendar.coordinator.UPDATE_ENTITY_COOLDOWN", 0),
    ):
        # Registered after setup so they replace the real calendar actions.
        def install():
            hass.services.async_register("calendar", "get_events", get_events, supports_response=SupportsResponse.ONLY)
            hass.services.async_register("calendar", "create_event", create_event)
            hass.services.async_register("homeassistant", "update_entity", update_entity)

        state["install"] = install
        yield state


async def _setup(hass: HomeAssistant, world, **options) -> MockConfigEntry:
    for domain in ("http", "calendar"):
        assert await async_setup_component(hass, domain, {})
    world["install"]()
    entry = MockConfigEntry(
        domain=DOMAIN,
        title="Kitchen Calendar",
        unique_id="kitchen_calendar",
        data={"name": "Kitchen Calendar", CONF_DEVICE_ID: "kitchen_calendar", CONF_TOKEN: TOKEN},
        options={"calendars": ["calendar.family"], "tags": {"calendar.family": "F"}, **options},
    )
    entry.add_to_hass(hass)
    assert await hass.config_entries.async_setup(entry.entry_id)
    await hass.async_block_till_done()
    return entry


async def test_config_flow_creates_entry_with_token(hass: HomeAssistant, world) -> None:
    assert await async_setup_component(hass, "calendar", {})
    world["install"]()
    hass.states.async_set("calendar.kyle", "off", {"friendly_name": "Kyle"})
    result = await hass.config_entries.flow.async_init(DOMAIN, context={"source": config_entries.SOURCE_USER})
    assert result["type"] is FlowResultType.FORM and result["step_id"] == "user"
    form = {"name": "Kitchen Calendar", "calendars": [], "allow_add": False}
    result = await hass.config_entries.flow.async_configure(result["flow_id"], form)
    assert result["errors"] == {"calendars": "no_calendars"}
    form["calendars"] = ["calendar.family", "calendar.kyle"]
    result = await hass.config_entries.flow.async_configure(result["flow_id"], {**form, "photo_folder": "/nowhere"})
    assert result["errors"] == {"photo_folder": "folder_missing"}
    result = await hass.config_entries.flow.async_configure(result["flow_id"], {**form, "photo_folder": "/etc"})
    assert result["errors"] == {"photo_folder": "folder_not_allowed"}
    result = await hass.config_entries.flow.async_configure(result["flow_id"], form)
    assert result["step_id"] == "tags"
    result = await hass.config_entries.flow.async_configure(result["flow_id"], {"Kyle": "Kyle"})
    assert result["step_id"] == "finish"
    token = result["description_placeholders"]["token"]
    assert len(token) >= 20 and token in result["description_placeholders"]["touch"]
    result = await hass.config_entries.flow.async_configure(result["flow_id"], {})
    await hass.async_block_till_done()
    assert result["type"] is FlowResultType.CREATE_ENTRY
    assert result["data"][CONF_DEVICE_ID] == "kitchen_calendar" and result["data"][CONF_TOKEN] == token
    assert result["options"]["tags"] == {"calendar.kyle": "Kyl"}  # tags are capped at 3 characters


async def test_device_checkin_redraw_cycle(hass: HomeAssistant, hass_client_no_auth, world) -> None:
    await _setup(hass, world)
    client = await hass_client_no_auth()

    # wrong token / unknown device -> 404, no information leaked
    assert (await client.get("/api/eink_calendar/kitchen_calendar/status?token=nope")).status == 404
    assert (await client.get(f"/api/eink_calendar/other/status?token={TOKEN}")).status == 404

    # first wake: nothing shown yet -> redraw
    resp = await client.get(
        f"/api/eink_calendar/kitchen_calendar/status?token={TOKEN}&battery_v=3.95&rssi=-58&hash=&wake=boot"
    )
    assert resp.status == 200
    body = await resp.json()
    assert body["redraw"] is True and body["hash"] and body["sleep_s"] >= 60 and body["stay_awake"] is False

    img = await client.get(f"/api/eink_calendar/kitchen_calendar/image.png?token={TOKEN}")
    assert img.status == 200 and img.headers["Content-Type"] == "image/png"
    png = await img.read()
    assert png[:8] == b"\x89PNG\r\n\x1a\n"
    etag = img.headers["ETag"]
    assert (
        await client.get(f"/api/eink_calendar/kitchen_calendar/image.png?token={TOKEN}", headers={"If-None-Match": etag})
    ).status == 304

    # second wake with the drawn hash -> no redraw
    resp = await client.get(
        f"/api/eink_calendar/kitchen_calendar/status?token={TOKEN}&battery_v=3.94&hash={body['hash']}&wake=timer"
    )
    assert (await resp.json())["redraw"] is False

    # telemetry landed in entities
    battery = hass.states.get("sensor.kitchen_calendar_battery")
    assert battery is not None and int(battery.state) == round((3.94 - 3.27) / (4.15 - 3.27) * 100)
    assert hass.states.get("image.kitchen_calendar_calendar") is not None

    # republish button -> new hash -> device redraws next wake
    await hass.services.async_call(
        "button", "press", {"entity_id": "button.kitchen_calendar_sync_now"}, blocking=True
    )
    resp = await client.get(
        f"/api/eink_calendar/kitchen_calendar/status?token={TOKEN}&hash={body['hash']}&wake=timer"
    )
    again = await resp.json()
    assert again["redraw"] is True and again["hash"] != body["hash"]

    # keep-awake switch is reported to the device
    await hass.services.async_call(
        "switch", "turn_on", {"entity_id": "switch.kitchen_calendar_keep_awake_for_update"}, blocking=True
    )
    resp = await client.get(f"/api/eink_calendar/kitchen_calendar/status?token={TOKEN}&hash={again['hash']}")
    assert (await resp.json())["stay_awake"] is True


URL = "/api/eink_calendar/kitchen_calendar"
HEAD = {"X-Eink-Token": TOKEN}


async def _status(client, shown="", wake="timer", **extra):
    query = {"hash": shown, "wake": wake, **extra}
    return await (await client.get(URL + "/status", params=query, headers=HEAD)).json()


async def test_new_event_reaches_both_screens(hass: HomeAssistant, hass_client_no_auth, world, freezer) -> None:
    await _setup(hass, world)
    client = await hass_client_no_auth()
    shown = (await _status(client, wake="boot"))["hash"]
    today = dt_util.now().date().isoformat()
    world["events"]["calendar.family"].append({"summary": "Dentist", "start": today, "end": today})

    # A press of the green button asks Google straight away.
    pulls = world["pulls"]
    body = await _status(client, shown, wake="button")
    assert world["pulls"] == pulls + 1 and body["redraw"]
    data = await (await client.get(URL + "/data", headers=HEAD)).json()
    assert "Dentist" in [e["summary"] for e in data["events"]]

    # An ordinary wake does too.
    world["events"]["calendar.family"].append({"summary": "Haircut", "start": today, "end": today})
    freezer.tick(20)
    assert (await _status(client, body["hash"]))["redraw"]


async def test_failing_calendar_keeps_its_last_events(hass: HomeAssistant, hass_client_no_auth, world) -> None:
    entry = await _setup(hass, world)
    client = await hass_client_no_auth()
    before = (await _status(client))["hash"]
    world["broken"].add("calendar.family")
    await entry.runtime_data.async_sync_now()
    assert (await _status(client, before))["redraw"] is False
    assert hass.states.get("binary_sensor.kitchen_calendar_calendar_sync").state == "on"
    data = await (await client.get(URL + "/data", headers=HEAD)).json()
    assert data["problems"] == ["Family"] and len(data["events"]) == 2
    world["broken"].clear()
    await entry.runtime_data.async_sync_now()
    assert hass.states.get("binary_sensor.kitchen_calendar_calendar_sync").state == "off"


async def test_restart_neither_blanks_nor_redraws(hass: HomeAssistant, hass_client_no_auth, world) -> None:
    entry = await _setup(hass, world)
    client = await hass_client_no_auth()
    first = await _status(client, battery_v="3.95")
    await entry.runtime_data.async_sync_now()  # the battery level is drawn from here on
    settled = (await _status(client, first["hash"]))["hash"]
    assert await hass.config_entries.async_unload(entry.entry_id)
    world["broken"].add("calendar.family")  # Google isn't ready yet, as right after a restart
    assert await hass.config_entries.async_setup(entry.entry_id)
    await hass.async_block_till_done()
    assert (await _status(client, settled))["redraw"] is False
    assert hass.states.get("sensor.kitchen_calendar_battery").state not in ("unknown", "unavailable")


async def test_simulated_display_leaves_real_telemetry_alone(hass: HomeAssistant, hass_client_no_auth, world) -> None:
    await _setup(hass, world)
    client = await hass_client_no_auth()
    assert (await _status(client, sim="1", battery_v="3.3"))["redraw"]
    assert hass.states.get("sensor.kitchen_calendar_battery").state == "unknown"


async def test_adding_from_the_touchscreen(hass: HomeAssistant, hass_client_no_auth, world) -> None:
    entry = await _setup(hass, world)
    client = await hass_client_no_auth()
    event = {"calendar": "calendar.family", "summary": "Plumber", "all_day": True, "start": "2026-12-30", "end": "2026-12-31"}
    assert (await client.post(URL + "/event", json=event)).status == 404  # no token
    assert (await client.post(URL + "/event", json=event, headers=HEAD)).status == 400  # off by default
    hass.config_entries.async_update_entry(entry, options={**entry.options, "allow_add": True})
    await hass.async_block_till_done()
    assert (await client.post(URL + "/event", json=event, headers=HEAD)).status == 200
    assert world["created"][0]["end_date"].isoformat() == "2027-01-01" if hasattr(
        world["created"][0]["end_date"], "isoformat"
    ) else world["created"][0]["end_date"] == "2027-01-01"
    for bad in ({"summary": " "}, {"calendar": "calendar.other"}, {"end": "2026-12-01"}, {"start": "soon"}):
        assert (await client.post(URL + "/event", json={**event, **bad}, headers=HEAD)).status == 400
    assert (await client.post(URL + "/event", data="nope", headers=HEAD)).status == 400


async def test_page_and_fonts_are_served(hass: HomeAssistant, hass_client_no_auth, world) -> None:
    await _setup(hass, world)
    client = await hass_client_no_auth()
    page = await client.get("/eink_calendar/kitchen_calendar")
    assert page.status == 200 and TOKEN not in await page.text()
    assert (await client.get("/eink_calendar_static/fonts/Inter-Regular.otf")).status == 200


async def test_options_menu(hass: HomeAssistant, world) -> None:
    entry = await _setup(hass, world, waste_calendar="calendar.trash", title="Hi")

    async def change(step, values):
        flow = await hass.config_entries.options.async_init(entry.entry_id)
        assert flow["type"] is FlowResultType.MENU
        flow = await hass.config_entries.options.async_configure(flow["flow_id"], {"next_step_id": step})
        flow = await hass.config_entries.options.async_configure(flow["flow_id"], values)
        await hass.async_block_till_done()
        assert flow["type"] is FlowResultType.CREATE_ENTRY, flow

    await change("layout", {"weeks": 4, "first_weekday": "monday", "show_end_time": True, "temperature_unit": "C"})
    await change("calendars", {"calendars": ["calendar.family"], "refresh_minutes": 10})
    assert entry.options["weeks"] == 4 and entry.options["temperature_unit"] == "C"
    assert entry.options["title"] == "" and entry.options["waste_calendar"] is None  # cleared fields stay cleared
    assert entry.options["tags"] == {"calendar.family": "F"}  # other sections are untouched
    await change("links", {"new_token": True})
    assert entry.data[CONF_TOKEN] != TOKEN


async def test_dashboard_weather(hass: HomeAssistant, hass_client_no_auth, world) -> None:
    entry = await _setup(hass, world)
    client = await hass_client_no_auth()

    async def data():
        return await (await client.get("/api/eink_calendar/kitchen_calendar/data", headers={"X-Eink-Token": TOKEN})).json()

    page = await data()
    assert page["hours"][0]["temp"] == 61 and page["alerts"][0]["event"] == "High Wind Warning"
    assert len(page["sun"]) == 4 and page["sun"][1]["day"] == page["today"]
    assert all(s["rise"] < s["set"] for s in page["sun"])

    # Without hourly weather and alerts, the daily forecast and the last known values stay.
    def fail():
        raise TimeoutError

    world["hours"] = world["alerts"] = fail
    coordinator = entry.runtime_data
    coordinator._forecast_next = coordinator._alerts_next = None
    await coordinator.async_refresh()
    after = await data()
    assert after["hours"] == page["hours"] and after["alerts"] == page["alerts"] and len(after["forecast"]) == 7


async def test_recipe_from_another_app(hass: HomeAssistant, hass_client, hass_client_no_auth, world) -> None:
    import base64

    await _setup(hass, world)
    app, screen = await hass_client(), await hass_client_no_auth()
    url, head = "/api/eink_calendar/recipe", {"X-Eink-Token": TOKEN}
    device = "/api/eink_calendar/kitchen_calendar"
    jpeg = b"\xff\xd8picture"
    chili = {"title": "Chili", "steps": ["Brown the beef."], "pages": [base64.b64encode(jpeg).decode()]}

    # Only someone signed in to Home Assistant can send. The screen's own link isn't enough.
    assert (await screen.post(url, json=chili)).status == 401
    assert (await screen.post(url, json=chili, headers=head)).status == 401
    assert (await (await app.get(url)).json()) ["screens"] == ["Kitchen Calendar"]
    assert (await app.post(url, json={"title": "Empty"})).status == 400
    assert (await app.post(url + "?device=garage", json=chili)).status == 404
    assert (await app.post(url, json=chili)).status == 200

    async def shown():
        return (await (await screen.get(device + "/data", headers=head)).json())["recipe"]

    first = await shown()
    assert first["title"] == "Chili" and first["pages"] == 1
    assert [t["temp"] for t in first["tips"]] == ["145°F", ""]  # beef, then leftovers
    page = f"{device}/recipe/{first['id']}"
    assert await (await screen.get(page + "/0", headers=head)).read() == jpeg
    assert (await screen.get(page + "/0")).status == 404  # no token
    assert (await screen.get(page + "/1", headers=head)).status == 404

    # Finishing the first recipe late doesn't put away the second one.
    await app.post(url, json={**chili, "title": "Soup"})
    assert (await screen.post(page + "/done", headers=head)).status == 200
    second = await shown()
    assert second["title"] == "Soup"
    await screen.post(f"{device}/recipe/{second['id']}/done", headers=head)
    assert await shown() is None


async def test_meals_leftovers_and_shopping_from_coriander(
    hass: HomeAssistant, hass_client, hass_client_no_auth, world
) -> None:
    import hashlib
    import hmac

    entry = await _setup(hass, world)
    app, screen = await hass_client(), await hass_client_no_auth()
    head, device = {"X-Eink-Token": TOKEN}, "/api/eink_calendar/kitchen_calendar"
    now = dt_util.now()
    kitchen = {
        "meals": [{"id": "m1", "title": "Tacos", "date": (now + timedelta(days=1)).isoformat(),
                   "recipe": {"ingredients": ["1 lb ground beef"], "steps": ["Brown the beef."]}}],
        "cooked": [{"id": "c1", "title": "Chili", "date": (now - timedelta(days=1)).isoformat()}],
        "shopping": [{"name": "Milk"}, {"name": "2 onions", "recipe": "Tacos"}],
    }  # fmt: skip

    async def shown():
        return await (await screen.get(device + "/data", headers=head)).json()

    assert (await shown())["kitchen"] is None
    url = "/api/eink_calendar/kitchen"
    assert (await screen.post(url, json=kitchen, headers=head)).status == 401
    assert (await app.post(url, json={"what": 1})).status == 400
    answer = await app.post(url, json=kitchen)
    assert answer.status == 200
    key = (await answer.json())["pair"]

    # The app can check who it's talking to without sending anything secret.
    proof = await (await screen.get("/api/eink_calendar/hello?nonce=0123456789abcdef")).json()
    assert proof == {"proof": hmac.new(key.encode(), b"hello:0123456789abcdef", hashlib.sha256).hexdigest()}
    assert (await screen.get("/api/eink_calendar/hello?nonce=short")).status == 400

    got = (await shown())["kitchen"]
    assert [m["title"] for m in got["meals"]] == ["Tacos"] and [i["name"] for i in got["shopping"]] == ["Milk", "2 onions"]
    assert [x["id"] for x in got["leftovers"]] == ["c1"]

    # A screen can read a planned recipe without putting it on the others.
    assert (await screen.get(device + "/meal/m1")).status == 404  # no token
    assert (await screen.get(device + "/meal/nope", headers=head)).status == 404
    mine = await (await screen.get(device + "/meal/m1", headers=head)).json()
    assert mine["title"] == "Tacos" and mine["tips"][0]["temp"] == "160°F"
    assert (await shown())["recipe"] is None

    # Opening a planned meal shows its recipe, with its safety tip.
    assert (await screen.post(device + "/meal/m1/cook")).status == 404  # no token
    assert (await screen.post(device + "/meal/nope/cook", headers=head)).status == 404
    assert (await screen.post(device + "/meal/m1/cook", headers=head)).status == 200
    recipe = (await shown())["recipe"]
    assert recipe["title"] == "Tacos" and recipe["tips"][0]["temp"] == "160°F"

    # "All gone" survives a restart, and Coriander sending the same log again.
    assert (await screen.post(device + "/leftover/c1/gone", headers=head)).status == 200
    assert (await screen.post(device + "/leftover/c1/cook", headers=head)).status == 404
    assert await hass.config_entries.async_reload(entry.entry_id)
    await hass.async_block_till_done()
    await app.post(url, json=kitchen)
    got = (await shown())["kitchen"]
    assert got["leftovers"] == [] and got["meals"][0]["id"] == "m1"
    assert (await app.post(url, json={"off": True})).status == 200
    assert (await shown())["kitchen"] is None


async def test_leave_by_uses_waze_and_tells_the_phone_once(hass: HomeAssistant, hass_client_no_auth, world) -> None:
    from types import SimpleNamespace

    asked, told = [], []

    class Waze:
        def __init__(self, region, client) -> None:
            assert region == "US"

        async def calc_routes(self, start, end, time_delta):
            asked.append((start, end, time_delta))
            if "Nowhere" in end:
                raise RuntimeError("Cannot get coords")
            return [SimpleNamespace(duration=31.0), SimpleNamespace(duration=24.4)]

    now = dt_util.now()
    start = now + timedelta(minutes=40)

    def ev(name, at, place):
        return {"summary": name, "start": at.isoformat(), "end": (at + timedelta(hours=1)).isoformat(), "location": place}

    world["events"]["calendar.family"] = [
        ev("Swim", start, "200 Saxony Rd, Encinitas, CA 92024"),
        ev("Lunch", now + timedelta(hours=5), "1 Nowhere St"),
        ev("Skating", now + timedelta(hours=5), "Ice rink, side door"),
    ]
    hass.config.latitude, hass.config.longitude = 33.2, -117.24

    async def notify(call: ServiceCall):
        told.append(call.data["message"])

    hass.services.async_register("notify", "mobile_app_kyle", notify)
    with patch("custom_components.eink_calendar.travel.TravelPlanner._waze", autospec=True) as waze:
        waze.return_value = Waze("US", None)
        entry = await _setup(hass, world, leave_on=True, leave_buffer=5, leave_notify=["mobile_app_kyle"])
        await hass.async_block_till_done(wait_background_tasks=True)
        travel = entry.runtime_data.travel
        await travel.async_refresh()  # nothing new to ask yet
        await travel.async_remind()
        await travel.async_remind()
        await hass.async_block_till_done()
    assert asked[0] == ("33.20000,-117.24000", "200 Saxony Rd, Encinitas, CA 92024", 4) and len(asked) == 2
    assert len(told) == 1 and "for Swim. It's a 24 minute drive." in told[0]

    screen = await hass_client_no_auth()
    data = await (await screen.get("/api/eink_calendar/kitchen_calendar/data", headers={"X-Eink-Token": TOKEN})).json()
    leave = {e["summary"]: e.get("leave") for e in data["events"]}
    assert leave["Swim"]["minutes"] == 24 and leave["Lunch"] is None and leave["Skating"] is None


async def test_leave_by_is_off_until_turned_on(hass: HomeAssistant, world) -> None:
    entry = await _setup(hass, world)
    assert entry.runtime_data.travel is None
    hass.services.async_register("notify", "mobile_app_kyles_iphone", lambda call: None)
    hass.services.async_register("notify", "persistent_notification", lambda call: None)
    result = await hass.config_entries.options.async_init(entry.entry_id)
    result = await hass.config_entries.options.async_configure(result["flow_id"], {"next_step_id": "leave"})
    phones = next(v for k, v in result["data_schema"].schema.items() if k == "leave_notify")
    assert [o["label"] for o in phones.config["options"]] == ["Kyles Iphone"]
    form = {"leave_on": True, "leave_buffer": 15, "leave_notify": ["mobile_app_kyles_iphone"]}
    result = await hass.config_entries.options.async_configure(result["flow_id"], form)
    assert result["type"] is FlowResultType.CREATE_ENTRY
    await hass.async_block_till_done()
    assert entry.runtime_data.travel and entry.options["leave_buffer"] == 15
    assert entry.options["calendars"] == ["calendar.family"]  # the other settings stay
