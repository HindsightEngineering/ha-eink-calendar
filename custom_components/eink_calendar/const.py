"""Constants for the E-Ink Calendar integration."""

from __future__ import annotations

DOMAIN = "eink_calendar"
PLATFORMS = ["binary_sensor", "button", "image", "sensor", "switch"]

# config entry data (fixed for the life of the entry)
CONF_DEVICE_ID = "device_id"
CONF_TOKEN = "token"

# options (editable)
CONF_CALENDARS = "calendars"
CONF_WASTE_CALENDAR = "waste_calendar"
CONF_TAGS = "tags"
CONF_TEMP_UNIT = "temperature_unit"
CONF_FIRST_WEEKDAY = "first_weekday"
CONF_WEEKS = "weeks"
CONF_SHOW_END_TIME = "show_end_time"
CONF_TITLE = "title"
CONF_REFRESH_MINUTES = "refresh_minutes"
CONF_WAKE_MINUTES = "wake_minutes"
CONF_QUIET_START = "quiet_start"
CONF_QUIET_END = "quiet_end"
CONF_WEATHER_REDRAW_HOURS = "weather_redraw_hours"
CONF_LATITUDE = "latitude"
CONF_LONGITUDE = "longitude"
CONF_WIDTH = "width"
CONF_HEIGHT = "height"
# touchscreen / iPad page
CONF_ALLOW_ADD = "allow_add"
CONF_PHOTO_FOLDER = "photo_folder"
CONF_PHOTO_SECONDS = "photo_seconds"
CONF_IDLE_MINUTES = "idle_minutes"
# leave-by reminders
CONF_LEAVE_ON = "leave_on"
CONF_LEAVE_BUFFER = "leave_buffer"
CONF_LEAVE_NOTIFY = "leave_notify"

DEFAULTS = {
    CONF_CALENDARS: [],
    CONF_WASTE_CALENDAR: None,
    CONF_TAGS: {},
    CONF_TEMP_UNIT: "F",
    CONF_FIRST_WEEKDAY: "sunday",
    CONF_WEEKS: 5,
    CONF_SHOW_END_TIME: False,
    CONF_TITLE: "",
    CONF_REFRESH_MINUTES: 5,
    CONF_WAKE_MINUTES: 30,
    CONF_QUIET_START: "23:00:00",
    CONF_QUIET_END: "06:00:00",
    CONF_WEATHER_REDRAW_HOURS: 3,
    CONF_WIDTH: 1872,
    CONF_HEIGHT: 1404,
    CONF_ALLOW_ADD: False,
    CONF_PHOTO_FOLDER: "",
    CONF_PHOTO_SECONDS: 20,
    CONF_IDLE_MINUTES: 5,
    CONF_LEAVE_ON: False,
    CONF_LEAVE_BUFFER: 10,
    CONF_LEAVE_NOTIFY: [],
}

WEATHER_REFRESH_MINUTES = 60  # NWS updates forecasts roughly hourly
ALERT_REFRESH_MINUTES = 5  # watches and warnings
WEATHER_RETRY_MINUTES = 10  # after a failed fetch
WEATHER_STALE_HOURS = 6  # drop the forecast rather than show something this old

# reTerminal E1003 battery curve from Seeed's ESPHome cookbook (linear between these)
BATTERY_FULL_V = 4.15
BATTERY_EMPTY_V = 3.27

# How long a check-in may wait for a fresh pull from Google: the cooldown below plus
# the pull itself. The firmware's HTTP timeout is 20 s, so this must stay below it.
CHECKIN_SYNC_TIMEOUT = 15
CHECKIN_MAX_AGE = 15  # seconds; anything older is refreshed first, as the next wake may be 30 min away
UPDATE_ENTITY_COOLDOWN = 11  # HA batches manual calendar refreshes for 10 s
PROBLEM_RETRY_SECONDS = 30
PHOTO_RESCAN_MINUTES = 60
HEIF_REQUIREMENT = "pillow-heif==1.9.0"

API_BASE_PATH = "/api/eink_calendar"
PAGE_PATH = "/eink_calendar"
STATIC_PATH = "/eink_calendar_static"

# Used when Home Assistant has no colour stored for a calendar
PALETTE = ["#1f6f5c", "#c2482d", "#2c5aa0", "#8a5a00", "#7b3f8c", "#00707d", "#a3264f", "#4d6b1a"]
