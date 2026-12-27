# Wall calendar for Home Assistant

A family calendar for the wall. Home Assistant reads your Google calendars and the NOAA
forecast, and shows them on any of these:

| Screen | What you get |
| --- | --- |
| **Battery e-paper** (Seeed reTerminal E1003, 10.3") | Black and white, months per charge, updates every 30 minutes |
| **Touchscreen** (Raspberry Pi and any touch monitor) | Bright colours on white with an E-ink black-and-white switch, 3 days, a week or a month, a dashboard you can customize, meals, leftovers and a shopping list, leave-by reminders, kitchen timers, recipes with food safety tips, holiday pictures, tap for details, add events, photo screensaver from a NAS folder |
| **iPad and phone** | The same calendar, in Home Assistant's sidebar or full screen from its link |
| **Apple TV** | An app of its own, dark for the living room and driven by the remote: dashboard, 3 days, week and month, recipes, shopping list and photo slideshow |

| Color | E-ink switch |
| --- | --- |
| ![The calendar in colour](docs/images/touch.png) | ![The same calendar in black and white](docs/images/touch-eink.png) |

| 3 days | Week |
| --- | --- |
| ![Three days with a card for each event](docs/images/three-days.png) | ![One week](docs/images/week.png) |

| Dashboard | Recipe |
| --- | --- |
| ![Two days of weather, upcoming events, countdowns, sun and moon](docs/images/dashboard.png) | ![A recipe with ingredients and steps in large type](docs/images/recipe.png) |

| Apple TV |
| --- |
| ![The dashboard on Apple TV](docs/images/tv-dashboard.jpg) |

(Sample data.)

## How it works

```
Google Calendar ──▶ Home Assistant ──▶ eink_calendar integration ──┬─▶ e-paper: PNG, pulled at each wake
NOAA forecast ────────────────────────▶  (renders, serves, adds)   ├─▶ iPad / Raspberry Pi: web page
                                                                   ├─▶ Apple TV: its own app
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

The buttons at the top switch between 3 days, a week, and a month. 3 days and the week start today, and the month starts with this
week and shows as many weeks as you chose in the settings. Swipe left or right to move a week (3 days in the 3-day view), and up or
down to move a month. A screen left on other days returns to today by itself. Each screen remembers its own view.

Holidays get a small picture, in colour or as a line drawing in the E-ink look: New Year's Eve and Day, Martin Luther King Jr. Day,
Groundhog Day, Lunar New Year, Valentine's Day, Presidents' Day, St. Patrick's Day, Eid al-Fitr, Passover, Easter, Earth Day,
Cinco de Mayo, Mother's Day, Memorial Day, Juneteenth, Father's Day, Independence Day, Labor Day, Rosh Hashanah, Halloween,
Día de los Muertos, Diwali, Veterans Day, Thanksgiving, all eight nights of Hanukkah, Christmas Eve and Day, and Kwanzaa. To leave
one out on a screen, tap its day and turn off **Show picture**. The dates are worked out on the screen, except Diwali's, which are
listed through 2030 in `web/index.html`. Eid can differ by a day, because it depends on sighting the moon. The battery e-paper
picture doesn't show these.

### Trash day and street sweeping

Events on the trash calendar become icons: a can, recycling arrows or a leaf. An event with "street sweeping" in its name becomes a
broom, on any calendar. Give it the posted hours, and the dashboard says when to move the car. For a schedule like "2nd and 4th
Tuesday", make two monthly events in Google Calendar.

### Dashboard

**Calendar | Dashboard** at the top switches screens. The dashboard shows:

- the NOAA forecast hour by hour for the next two days, with rain chances, the best dry daylight hours to be outside, and when rain is likely
- upcoming events, and countdowns to holidays, trips and birthdays
- sunrise, sunset and the moon, the next bin day, street sweeping in the coming week, a question to ask at dinner, and a photo from your photo folder
- meals, leftovers and the shopping list, when an app sends them

**Customize** turns each panel on or off, for that screen only.

Watches and warnings from the National Weather Service for your location appear on both screens while they last. They're checked every
5 minutes and are a convenience: keep a phone or weather radio for emergencies.

### Leave-by reminders

**Configure → Leave-by reminders** turns them on. For events with a street address and a start time in the next 24 hours, the screens show
when to leave home. Drive times come from Waze through the library Home Assistant itself uses: free, no account. It sends your home
location and the event's address to Waze, so it's off until you turn it on. Fifteen minutes before it's time to go, a reminder appears on the screens, and on the phones you pick. It assumes you leave from home.

### Kitchen timers

The stopwatch button starts a timer with a character that changes as the time runs down. Several can run at once. A recipe step that
mentions a time gets its own button. Timers live on the screen that started them, and ring only while that screen is on.

### Food safety and cooking tips

A recipe shows reminders that fit its ingredients, such as 165°F for chicken. Temperatures and times are the ones CDC, FDA and USDA
publish. The rules are in `core/tips.py`. They match words in the recipe, so they can miss something: use a thermometer and your own judgment.

### Send a recipe to the screen

Another app can put a recipe on the screen, where it stays until someone taps **Done cooking** (or for 12 hours). The app signs in to
Home Assistant with a long-lived access token (your profile, Security tab):

```bash
curl -X POST http://YOUR-HOME-ASSISTANT/api/eink_calendar/recipe \
  -H "Authorization: Bearer YOUR_TOKEN" -H "Content-Type: application/json" \
  -d '{"title": "Chili", "ingredients": ["1 lb beef"], "steps": ["Brown the beef."]}'
```

Optional: `note`, `text` (for a recipe without separate steps), and `pages`, up to 6 JPEG pictures in base64. The whole request can be
up to 16 MB. Add `?device=` with a calendar's device id to send to one of several calendars.

### Send meals, leftovers and a shopping list

`POST /api/eink_calendar/kitchen`, with the same login. Everything is replaced each time:

```json
{"meals":    [{"id": "1", "title": "Tacos", "date": "2026-12-28T18:00:00-08:00", "recipe": {"ingredients": ["8 tortillas"], "steps": ["Fill."]}}],
 "cooked":   [{"id": "2", "title": "Chili", "date": "2026-12-26T18:00:00-08:00"}],
 "shopping": [{"name": "Milk", "recipe": ""}]}
```

Cooked dishes show as leftovers with an eat-by day four days later (USDA's limit), then as "toss it" for two more days or until someone taps
**All gone**. `{"off": true}` clears it all. An app that sends by itself should first check it has reached the right Home Assistant: every
answer includes a `pair` key, and `GET /api/eink_calendar/hello?nonce=…` returns the HMAC-SHA256 of `hello:` plus the nonce, made with that key.

### Apple TV

tvOS gives apps no web view, so this is a small native app in `apple-tv/`, built with Xcode 27 on a Mac. It needs an Apple TV with
tvOS 18 or later and version 0.8.0 or later of the integration.

1. On the Apple TV, open **Settings → Remotes and Devices → Remote App and Devices** and leave it open. In Xcode, choose
   **Window → Devices and Simulators**, click **Pair** next to the Apple TV and enter the code it shows.
2. Open `apple-tv/WallCalendar.xcodeproj`. If Xcode offers to download tvOS support, accept.
3. Click **WallCalendar** at the top of the list on the left, then the **WallCalendar** target, **Signing & Capabilities**, and choose
   your **Team**. If Xcode says the bundle identifier is taken, change it to one of your own.
4. Choose your Apple TV at the top of the window and press **Run** (⌘R).
5. On your iPhone, copy the **iPad or Raspberry Pi** link from **Configure → Links and token**. In the app on the TV, click the link
   box, tap the keyboard notice on the iPhone, paste, and choose **Done**.

With a paid Apple developer account the app runs for a year before it needs installing again; with a free one, seven days.

| On the remote | What it does |
| --- | --- |
| Past the left or right edge | the week (or 3 days) before or after |
| Past the bottom of the month | the next month |
| Back | returns to today; from there, leaves the app |
| Play/Pause | starts the photo slideshow |
| Click a day, meal, leftover or the shopping list | opens it |

The slideshow also starts by itself after the minutes set under **Touchscreen and photos**. After two hours without a press, the Apple TV
may sleep as usual. Adding events stays on the phone and iPad.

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

The Apple TV app is tested in a simulator on GitHub's Macs whenever it changes (`.github/workflows/apple-tv.yml`), pictures included.

`custom_components/eink_calendar/core/` has no Home Assistant imports. `web/index.html` is one file with no build step.

What has and hasn't been tested is in [docs/AUDIT.md](docs/AUDIT.md).

## License

MIT for the code. Bundled fonts (Inter, Nunito, Caladea) are under the SIL Open Font License 1.1.
