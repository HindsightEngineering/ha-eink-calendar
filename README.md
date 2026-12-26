# Wall calendar for Home Assistant

A family calendar for the wall. Home Assistant reads your Google calendars and the NOAA
forecast, and shows them on any of these:

| Screen | What you get |
| --- | --- |
| **Battery e-paper** (Seeed reTerminal E1003, 10.3") | Black and white, months per charge, updates every 30 minutes |
| **Touchscreen** (Raspberry Pi and any touch monitor) | Bright colours on white with an E-ink black-and-white switch, 3, 4 or 5 days, a week or 5 weeks, holiday pictures, tap for details, add events, photo screensaver from a NAS folder |
| **iPad and phone** | The same calendar, in Home Assistant's sidebar or full screen from its link |

| Color | E-ink switch |
| --- | --- |
| ![The calendar in colour](docs/images/touch.png) | ![The same calendar in black and white](docs/images/touch-eink.png) |

| 3 days | Week |
| --- | --- |
| ![Three days with a card for each event](docs/images/three-days.png) | ![One week](docs/images/week.png) |

(Sample data.)

## How it works

```
Google Calendar ──▶ Home Assistant ──▶ eink_calendar integration ──┬─▶ e-paper: PNG, pulled at each wake
NOAA forecast ────────────────────────▶  (renders, serves, adds)   ├─▶ iPad / Raspberry Pi: web page
NAS photo folder ─────────────────────▶                            └─▶ Home Assistant sidebar
```

How soon a change made in Google Calendar shows up:

| Screen | Longest wait | Right now |
| --- | --- | --- |
| Touchscreen, iPad | about 5 minutes | tap the sync button |
| E-paper | 30 minutes in the day; 6 am after a change overnight | press the green button |

Home Assistant alone asks Google only every 15 minutes, so the integration asks for it: every
5 minutes, at every e-paper wake, and on every button press.

## Install

1. Connect the built-in **Google Calendar** integration, so your calendars appear on Home Assistant's Calendar page.
2. In Home Assistant's **Terminal & SSH** app (not the Proxmox shell), run:
   ```sh
   curl -fsSL https://raw.githubusercontent.com/HindsightEngineering/ha-eink-calendar/main/homeassistant/install.sh | sh
   ```
   It installs the integration and alerts, checks the configuration, and restarts Home Assistant. If the check
   fails, it puts everything back. Prefer HACS? Three dots, **Custom repositories**, add
   `https://github.com/HindsightEngineering/ha-eink-calendar`, type **Integration**, download **E-Ink Calendar** and restart.
3. **Settings → Devices & services → Add integration → E-Ink Calendar.** Pick calendars, optionally a trash calendar
   and a photo folder. The last screen gives you the links and token for each kind of screen
   (later: **Configure → Links and token**).

### iPad

Open **Wall calendar** in Home Assistant's sidebar. To leave an iPad on the calendar full screen, open the **iPad or
Raspberry Pi** link in Safari instead, then Share, Add to Home Screen. Each screen remembers its own Color or E-ink choice.

If you're thinking about the e-paper display, the preview link shows the exact picture it would draw.

### Views and holidays

The buttons at the top switch between 3, 4 and 5 days, a week, and all the weeks. The day views and the week start today;
the arrows move by that many days, and a screen left on other days returns to today by itself. Each screen remembers its own view.

Holidays get a small picture, in colour or as a line drawing in the E-ink look: New Year's Eve and Day, Martin Luther King Jr. Day,
Groundhog Day, Lunar New Year, Valentine's Day, Presidents' Day, St. Patrick's Day, Eid al-Fitr, Passover, Easter, Earth Day,
Cinco de Mayo, Mother's Day, Memorial Day, Juneteenth, Father's Day, Independence Day, Labor Day, Rosh Hashanah, Halloween,
Día de los Muertos, Diwali, Veterans Day, Thanksgiving, all eight nights of Hanukkah, Christmas Eve and Day, and Kwanzaa. To leave
one out on a screen, tap its day and turn off **Show picture**. The dates are worked out on the screen, except Diwali's, which are
listed through 2030 in `web/index.html`. Eid can differ by a day, because it depends on sighting the moon. The battery e-paper
picture doesn't show these.

### Raspberry Pi touchscreen

Raspberry Pi 4 or 5, Raspberry Pi OS (64-bit) with desktop, and a touch monitor:

```sh
curl -fsSL https://raw.githubusercontent.com/HindsightEngineering/ha-eink-calendar/main/raspberry-pi/install.sh -o install.sh
bash install.sh
sudo reboot
```

It asks for the iPad or Raspberry Pi link, the rotation, and when to turn the screen off at night. `raspberry-pi/uninstall.sh` undoes it.

### Photo screensaver

Add the NAS folder under **Settings → System → Storage → Add network storage**, usage **Media**, then enter its path
(such as `/media/family_photos`) under **Configure → Touchscreen and photos**. Subfolders are included, Synology thumbnail
folders are skipped, and JPEG, PNG, WebP and HEIC all work.

### E-paper display

ESPHome 2026.12 or later. Copy `esphome/secrets.example.yaml` to `esphome/secrets.yaml`, fill it in from the Links screen, then
`esphome run esphome/eink-calendar-e1003.yaml` over USB. Later updates go over Wi-Fi: turn on **Keep awake for update**, press the
green button, flash, and turn it off.

### Alerts

`homeassistant/packages/eink_calendar.yaml` warns about a low battery, a silent display or a calendar that stopped syncing.
The install command sets it up.

## Security

The screens don't log in to Home Assistant (an ESP32 can't, and a wall screen shouldn't hold an account). Each request needs a
random token instead, and anything without it gets a 404. Someone with the token can read this calendar and, if you turned on
**Allow adding events**, add to it; they can't reach anything else. **Configure → Links and token** can replace it.

## Development

```sh
pip install pytest-homeassistant-custom-component pillow-heif && pytest   # Python 3.14
python3 tools/preview.py --out preview.png                               # draw the e-paper image with sample data
python3 tools/ipad-demo/build.py demo.html                               # the page with sample data, no Home Assistant
```

`custom_components/eink_calendar/core/` has no Home Assistant imports. `web/index.html` is one file with no build step.

What has and hasn't been tested is in [docs/AUDIT.md](docs/AUDIT.md).

## License

MIT for the code. Bundled fonts (Inter, Nunito, Caladea) are under the SIL Open Font License 1.1.
