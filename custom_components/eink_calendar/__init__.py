"""E-Ink Calendar: Home Assistant calendars and NOAA weather on e-paper, iPad and touchscreen."""

from __future__ import annotations

from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant

from .const import PLATFORMS
from .coordinator import EinkCalendarCoordinator, store_for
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
    entry.async_on_unload(entry.add_update_listener(_async_reload))
    return True


async def async_unload_entry(hass: HomeAssistant, entry: EinkCalendarConfigEntry) -> bool:
    await entry.runtime_data.async_save_now()
    return await hass.config_entries.async_unload_platforms(entry, PLATFORMS)


async def async_remove_entry(hass: HomeAssistant, entry: EinkCalendarConfigEntry) -> None:
    await store_for(hass, entry.entry_id).async_remove()


async def _async_reload(hass: HomeAssistant, entry: EinkCalendarConfigEntry) -> None:
    await hass.config_entries.async_reload(entry.entry_id)
