"""Config and options flow.

Setup:   calendars -> tags -> links and credentials.
Options: a menu, so each screen stays short and saves on its own.
"""

from __future__ import annotations

import re
import secrets
from pathlib import Path
from typing import Any

import voluptuous as vol
from homeassistant.config_entries import (
    ConfigEntry,
    ConfigFlow,
    ConfigFlowResult,
    OptionsFlow,
)
from homeassistant.const import CONF_NAME
from homeassistant.core import HomeAssistant, callback
from homeassistant.helpers import selector
from homeassistant.helpers.network import NoURLAvailableError, get_url

from .const import (
    CONF_ALLOW_ADD,
    CONF_CALENDARS,
    CONF_DEVICE_ID,
    CONF_FIRST_WEEKDAY,
    CONF_HEIGHT,
    CONF_IDLE_MINUTES,
    CONF_LATITUDE,
    CONF_LEAVE_BUFFER,
    CONF_LEAVE_NOTIFY,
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
    CONF_TOKEN,
    CONF_WAKE_MINUTES,
    CONF_WASTE_CALENDAR,
    CONF_WEATHER_REDRAW_HOURS,
    CONF_WEEKS,
    CONF_WIDTH,
    DEFAULTS,
    DOMAIN,
    PAGE_PATH,
)

INTEGERS = {
    CONF_WEEKS,
    CONF_WAKE_MINUTES,
    CONF_REFRESH_MINUTES,
    CONF_WIDTH,
    CONF_HEIGHT,
    CONF_PHOTO_SECONDS,
    CONF_LEAVE_BUFFER,
}
# Optional fields come back missing, not empty, when the user clears them.
CLEARABLE = {CONF_WASTE_CALENDAR, CONF_TITLE, CONF_LATITUDE, CONF_LONGITUDE, CONF_PHOTO_FOLDER}
CONF_NEW_TOKEN = "new_token"


def _slug(text: str) -> str:
    return re.sub(r"[^a-z0-9]+", "_", text.lower()).strip("_") or "calendar"


def _calendar(multiple: bool) -> selector.EntitySelector:
    return selector.EntitySelector(selector.EntitySelectorConfig(domain="calendar", multiple=multiple))


def _num(lo: float, hi: float, step: float | str = 1, unit: str | None = None) -> selector.NumberSelector:
    config = selector.NumberSelectorConfig(min=lo, max=hi, step=step, mode=selector.NumberSelectorMode.BOX)
    if unit:
        config["unit_of_measurement"] = unit
    return selector.NumberSelector(config)


UNITS = selector.SelectSelector(
    selector.SelectSelectorConfig(
        options=[selector.SelectOptionDict(value="F", label="°F"), selector.SelectOptionDict(value="C", label="°C")]
    )
)
WEEKDAY = selector.SelectSelector(
    selector.SelectSelectorConfig(options=["sunday", "monday"], translation_key=CONF_FIRST_WEEKDAY)
)

SECTIONS: dict[str, dict[str, Any]] = {
    "calendars": {
        CONF_CALENDARS: _calendar(True),
        CONF_WASTE_CALENDAR: _calendar(False),
        CONF_REFRESH_MINUTES: _num(2, 60, unit="min"),
    },
    "layout": {
        CONF_WEEKS: _num(3, 6),
        CONF_FIRST_WEEKDAY: WEEKDAY,
        CONF_SHOW_END_TIME: selector.BooleanSelector(),
        CONF_TITLE: selector.TextSelector(),
        CONF_TEMP_UNIT: UNITS,
        CONF_LATITUDE: _num(-90, 90, "any"),
        CONF_LONGITUDE: _num(-180, 180, "any"),
    },
    "touchscreen": {
        CONF_ALLOW_ADD: selector.BooleanSelector(),
        CONF_PHOTO_FOLDER: selector.TextSelector(),
        CONF_PHOTO_SECONDS: _num(5, 600, unit="s"),
        CONF_IDLE_MINUTES: _num(0.5, 120, 0.5, "min"),
    },
    "leave": {
        CONF_LEAVE_ON: selector.BooleanSelector(),
        CONF_LEAVE_BUFFER: _num(0, 60, unit="min"),
        CONF_LEAVE_NOTIFY: None,  # the phones, filled in by _fields
    },
    "eink": {
        CONF_WAKE_MINUTES: _num(5, 240, unit="min"),
        CONF_QUIET_START: selector.TimeSelector(),
        CONF_QUIET_END: selector.TimeSelector(),
        CONF_WEATHER_REDRAW_HOURS: _num(0, 24, 0.5, "h"),
        CONF_WIDTH: _num(400, 3000),
        CONF_HEIGHT: _num(300, 3000),
    },
}
SETUP_FIELDS = {
    CONF_CALENDARS: SECTIONS["calendars"][CONF_CALENDARS],
    CONF_WASTE_CALENDAR: SECTIONS["calendars"][CONF_WASTE_CALENDAR],
    CONF_ALLOW_ADD: SECTIONS["touchscreen"][CONF_ALLOW_ADD],
    CONF_PHOTO_FOLDER: SECTIONS["touchscreen"][CONF_PHOTO_FOLDER],
}


def _fields(hass: HomeAssistant, step: str, current: dict[str, Any]) -> dict[str, Any]:
    fields = SECTIONS[step]
    if CONF_LEAVE_NOTIFY not in fields:
        return fields
    # Phones with the Home Assistant app, and any other notifier that takes a plain message.
    skip = {"notify", "send_message", "persistent_notification"}
    found = sorted(set(hass.services.async_services_for_domain("notify")) - skip)
    chosen = [n for n in current.get(CONF_LEAVE_NOTIFY) or [] if n not in found]
    options = [
        selector.SelectOptionDict(value=n, label=n.removeprefix("mobile_app_").replace("_", " ").title())
        for n in [*found, *chosen]
    ]
    phones = selector.SelectSelector(
        selector.SelectSelectorConfig(options=options, multiple=True, mode=selector.SelectSelectorMode.LIST)
    )
    return {**fields, CONF_LEAVE_NOTIFY: phones}


def _schema(fields: dict[str, Any], current: dict[str, Any]) -> vol.Schema:
    out: dict[Any, Any] = {}
    for key, field in fields.items():
        value = current.get(key, DEFAULTS.get(key))
        if key in CLEARABLE:
            out[vol.Optional(key, description={"suggested_value": value})] = field
        else:
            out[vol.Required(key, default=value)] = field
    return vol.Schema(out)


def _normalise(fields: dict[str, Any], user_input: dict[str, Any]) -> dict[str, Any]:
    out: dict[str, Any] = {}
    for key in fields:
        value = user_input.get(key)
        if isinstance(value, str):
            value = value.strip()
        if key in INTEGERS and value is not None:
            value = int(value)
        out[key] = (value or DEFAULTS.get(key)) if key in (CONF_WASTE_CALENDAR, CONF_TITLE, CONF_PHOTO_FOLDER) else value
    return out


async def _errors(hass: HomeAssistant, values: dict[str, Any]) -> dict[str, str]:
    errors: dict[str, str] = {}
    if CONF_CALENDARS in values and not values[CONF_CALENDARS]:
        errors[CONF_CALENDARS] = "no_calendars"
    if folder := values.get(CONF_PHOTO_FOLDER):

        def _check() -> str | None:
            if not Path(folder).is_dir():
                return "folder_missing"
            return None if hass.config.is_allowed_path(folder) else "folder_not_allowed"

        if problem := await hass.async_add_executor_job(_check):
            errors[CONF_PHOTO_FOLDER] = problem
    return errors


def _tag_fields(hass: HomeAssistant, calendars: list[str]) -> dict[str, str]:
    """Label shown on the form -> entity id. Labels must be unique."""
    out: dict[str, str] = {}
    for entity_id in calendars:
        state = hass.states.get(entity_id)
        label = state.name if state else entity_id
        out[label if label not in out else f"{label} ({entity_id})"] = entity_id
    return out


def _tags_schema(fields: dict[str, str], tags: dict[str, str]) -> vol.Schema:
    return vol.Schema(
        {
            vol.Optional(label, description={"suggested_value": tags.get(entity_id, "")}): selector.TextSelector()
            for label, entity_id in fields.items()
        }
    )


def _collect_tags(fields: dict[str, str], user_input: dict[str, Any]) -> dict[str, str]:
    return {
        entity_id: tag
        for label, entity_id in fields.items()
        if (tag := str(user_input.get(label) or "").strip()[:3])
    }


def _links(hass: HomeAssistant, device_id: str, token: str) -> dict[str, str]:
    try:
        base = get_url(hass, allow_external=False, allow_cloud=False)
    except NoURLAvailableError:
        # New Home Assistant OS installs use port 80 since 2026.8; older ones use 8123.
        port = hass.config.api.port if hass.config.api else 8123
        base = "http://HOME-ASSISTANT-IP" + ("" if port == 80 else f":{port}")
    page = f"{base}{PAGE_PATH}/{device_id}?token={token}"
    return {"base": base, "device_id": device_id, "token": token, "touch": f"{page}&view=touch", "eink": f"{page}&view=eink"}


class EinkCalendarConfigFlow(ConfigFlow, domain=DOMAIN):
    VERSION = 1

    def __init__(self) -> None:
        self._name = "Kitchen Calendar"
        self._options: dict[str, Any] = {}
        self._token = secrets.token_urlsafe(18)

    async def async_step_user(self, user_input: dict[str, Any] | None = None) -> ConfigFlowResult:
        errors: dict[str, str] = {}
        if user_input is not None:
            self._name = user_input[CONF_NAME].strip() or self._name
            await self.async_set_unique_id(_slug(self._name))
            self._abort_if_unique_id_configured()
            self._options = _normalise(SETUP_FIELDS, user_input)
            errors = await _errors(self.hass, self._options)
            if not errors:
                return await self.async_step_tags()
        schema = vol.Schema({vol.Required(CONF_NAME, default=self._name): str}).extend(
            _schema(SETUP_FIELDS, self._options).schema
        )
        return self.async_show_form(step_id="user", data_schema=schema, errors=errors)

    async def async_step_tags(self, user_input: dict[str, Any] | None = None) -> ConfigFlowResult:
        fields = _tag_fields(self.hass, self._options[CONF_CALENDARS])
        if user_input is not None:
            self._options[CONF_TAGS] = _collect_tags(fields, user_input)
            return await self.async_step_finish()
        return self.async_show_form(step_id="tags", data_schema=_tags_schema(fields, {}))

    async def async_step_finish(self, user_input: dict[str, Any] | None = None) -> ConfigFlowResult:
        device_id = _slug(self._name)
        if user_input is not None:
            return self.async_create_entry(
                title=self._name,
                data={CONF_NAME: self._name, CONF_DEVICE_ID: device_id, CONF_TOKEN: self._token},
                options=self._options,
            )
        return self.async_show_form(
            step_id="finish",
            data_schema=vol.Schema({}),
            description_placeholders=_links(self.hass, device_id, self._token),
        )

    @staticmethod
    @callback
    def async_get_options_flow(config_entry: ConfigEntry) -> OptionsFlow:
        return EinkCalendarOptionsFlow()


class EinkCalendarOptionsFlow(OptionsFlow):
    async def async_step_init(self, user_input: dict[str, Any] | None = None) -> ConfigFlowResult:
        return self.async_show_menu(
            step_id="init", menu_options=["links", "calendars", "tags", "layout", "touchscreen", "leave", "eink"]
        )

    async def _section(self, step: str, user_input: dict[str, Any] | None) -> ConfigFlowResult:
        current = dict(self.config_entry.options)
        fields = _fields(self.hass, step, current)
        errors: dict[str, str] = {}
        if user_input is not None:
            values = _normalise(fields, user_input)
            errors = await _errors(self.hass, values)
            current |= values
            if not errors:
                return self.async_create_entry(data=current)
        return self.async_show_form(step_id=step, data_schema=_schema(fields, current), errors=errors)

    async def async_step_calendars(self, user_input: dict[str, Any] | None = None) -> ConfigFlowResult:
        return await self._section("calendars", user_input)

    async def async_step_layout(self, user_input: dict[str, Any] | None = None) -> ConfigFlowResult:
        return await self._section("layout", user_input)

    async def async_step_touchscreen(self, user_input: dict[str, Any] | None = None) -> ConfigFlowResult:
        return await self._section("touchscreen", user_input)

    async def async_step_leave(self, user_input: dict[str, Any] | None = None) -> ConfigFlowResult:
        return await self._section("leave", user_input)

    async def async_step_eink(self, user_input: dict[str, Any] | None = None) -> ConfigFlowResult:
        return await self._section("eink", user_input)

    async def async_step_tags(self, user_input: dict[str, Any] | None = None) -> ConfigFlowResult:
        options = dict(self.config_entry.options)
        fields = _tag_fields(self.hass, options.get(CONF_CALENDARS) or [])
        if user_input is not None:
            return self.async_create_entry(data={**options, CONF_TAGS: _collect_tags(fields, user_input)})
        return self.async_show_form(
            step_id="tags", data_schema=_tags_schema(fields, options.get(CONF_TAGS) or {})
        )

    async def async_step_links(self, user_input: dict[str, Any] | None = None) -> ConfigFlowResult:
        entry = self.config_entry
        if user_input is not None:
            if user_input.get(CONF_NEW_TOKEN):
                # Triggers a reload; every screen needs the new link afterwards.
                self.hass.config_entries.async_update_entry(
                    entry, data={**entry.data, CONF_TOKEN: secrets.token_urlsafe(18)}
                )
            return self.async_create_entry(data=dict(entry.options))
        return self.async_show_form(
            step_id="links",
            data_schema=vol.Schema({vol.Optional(CONF_NEW_TOKEN, default=False): selector.BooleanSelector()}),
            description_placeholders=_links(self.hass, entry.data[CONF_DEVICE_ID], entry.data[CONF_TOKEN]),
        )
