"""E-Ink Calendar: Home Assistant calendars and NOAA weather on e-paper, iPad and touchscreen."""

from __future__ import annotations

from homeassistant.components import frontend
from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant

from .const import CONF_DEVICE_ID, CONF_TOKEN, DOMAIN, PAGE_PATH, PLATFORMS
from .coordinator import EinkCalendarCoordinator, kitchen_store_for, store_for
from .views import async_register_views

type EinkCalendarConfigEntry = ConfigEntry[EinkCalendarCoordinator]


async def async_setup_entry(hass: HomeAssistant, entry: EinkCalendarConfigEntry) -> bool:
    coordinator = EinkCalendarCoordinator(hass, entry)
    await coordinator.async_load_saved()
    await coordinator.async_config_entry_first_refresh()
    entry.runtime_data = coordinator
    await async_register_views(hass)
    await hass.config_entries.async_forward_entry_setups(entry, PLATFORMS)
    coordinator.async_start()
    _add_to_sidebar(hass, entry)
    entry.async_on_unload(entry.add_update_listener(_async_reload))
    return True


def _add_to_sidebar(hass: HomeAssistant, entry: EinkCalendarConfigEntry) -> None:
    """Put the calendar itself in Home Assistant's sidebar, so it opens in the app too."""
    if "frontend" not in hass.config.components:
        return
    device_id = entry.data[CONF_DEVICE_ID]
    path = f"calendar-{device_id.replace('_', '-')}"
    only_one = len(hass.config_entries.async_entries(DOMAIN)) == 1
    frontend.async_register_built_in_panel(
        hass,
        "iframe",
        sidebar_title="Wall calendar" if only_one else entry.title,
        sidebar_icon="mdi:calendar-month",
        frontend_url_path=path,
        config={"url": f"{PAGE_PATH}/{device_id}?token={entry.data[CONF_TOKEN]}"},
        update=True,
    )
    entry.async_on_unload(lambda: frontend.async_remove_panel(hass, path))


async def async_unload_entry(hass: HomeAssistant, entry: EinkCalendarConfigEntry) -> bool:
    await entry.runtime_data.async_save_now()
    return await hass.config_entries.async_unload_platforms(entry, PLATFORMS)


async def async_remove_entry(hass: HomeAssistant, entry: EinkCalendarConfigEntry) -> None:
    await store_for(hass, entry.entry_id).async_remove()
    await kitchen_store_for(hass, entry.entry_id).async_remove()


async def _async_reload(hass: HomeAssistant, entry: EinkCalendarConfigEntry) -> None:
    await hass.config_entries.async_reload(entry.entry_id)
