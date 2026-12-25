"""Problem sensor: on while any chosen calendar can't be read."""

from __future__ import annotations

from typing import Any

from homeassistant.components.binary_sensor import (
    BinarySensorDeviceClass,
    BinarySensorEntity,
)
from homeassistant.const import EntityCategory
from homeassistant.core import HomeAssistant
from homeassistant.helpers.entity_platform import AddConfigEntryEntitiesCallback

from . import EinkCalendarConfigEntry
from .entity import EinkEntity


async def async_setup_entry(
    hass: HomeAssistant, entry: EinkCalendarConfigEntry, async_add_entities: AddConfigEntryEntitiesCallback
) -> None:
    async_add_entities([EinkSyncProblem(entry.runtime_data, "sync_problem")])


class EinkSyncProblem(EinkEntity, BinarySensorEntity):
    _attr_device_class = BinarySensorDeviceClass.PROBLEM
    _attr_entity_category = EntityCategory.DIAGNOSTIC

    @property
    def is_on(self) -> bool:
        return bool(self.coordinator.problems)

    @property
    def extra_state_attributes(self) -> dict[str, Any]:
        return {"calendars": self.coordinator.problems}
