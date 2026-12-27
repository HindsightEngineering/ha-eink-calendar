# Audit, December 24, 2026

Covers version 0.1.0 (November 2026) and the bill of materials. Everything marked fixed is fixed in 0.2.0.

## Code

| # | Severity | Finding in 0.1.0 | Status |
| --- | --- | --- | --- |
| 1 | High | **New events could take about 55 minutes to appear, not 30.** Home Assistant pulls Google every 15 minutes, the integration re-read that every 10, and the display wakes every 30. The green button only re-read Home Assistant's copy, so it didn't help. | Fixed: the integration asks Google itself, every 5 minutes, at every wake and on every button press |
| 2 | High | **A Home Assistant restart could draw an empty calendar.** The image was published before the Google calendars had loaded. | Fixed: waits for them, and saved events survive a restart |
| 3 | High | **One failing calendar emptied or froze all of them.** | Fixed: calendars are read separately, each keeps its last events, and a problem sensor turns on |
| 4 | High | **All three non-firmware CI checks failed in November and went unreported:** tests (import path), hassfest (invalid translation keys), HACS (missing repository details). | Fixed in code. HACS's repository description and topics must be set on GitHub, and are only needed for the public store |
| 5 | Medium | Every restart and settings change forced an unneeded redraw and forgot the battery level. | Fixed: state is saved |
| 6 | Medium | With quiet hours off, the wake just after midnight could still show yesterday. | Fixed: a date change forces a refresh |
| 7 | Medium | Battery noise around a rounding edge (84-86%) could redraw the display at every wake. | Fixed: the shown level holds until the change is clear |
| 8 | Medium | A failed NOAA request left the forecast stale for an hour. | Fixed: retries after 10 minutes |
| 9 | Low | In the evening, today's high turned into a dash. | Fixed: keeps the earlier value |
| 10 | Low | The same event on two people's calendars showed only the first person's tag. | Fixed: shows both |
| 11 | Low | On a full day, wrapped titles pushed events out of sight that would have fitted on one line. | Fixed |
| 12 | Low | Two bin icons could overlap the weather icon. | Fixed |
| 13 | Low | Tag fields in setup were labelled with internal names such as `tag_calendar.family`. | Fixed |

Found and fixed while testing 0.2.0: a green-button press within 10 seconds of another sync was silently postponed by Home
Assistant, and the display went back to sleep with old events. It now waits up to 11 seconds.

### November's open questions

- **Does the firmware compile?** Yes. GitHub's build compiled it on November 6.
- **Does the panel go blank on a wake with nothing to redraw?** No, by reading the ESPHome driver: starting up doesn't touch the picture.
- **Could sleep cut power in the middle of a redraw?** Not with ESPHome 2026.12, whose driver finishes the refresh first. The firmware now requires that version.

## Bill of materials

| Finding | Correction |
| --- | --- |
| The display was listed at about $205, converted from an Australian price | $159.90 from Seeed, $184.90 at Micro Center |
| The frame was listed at $23.50 | $20.00 from Seeed |
| "Changes appear within 30 minutes" was wrong for 0.1.0 | Now true, see finding 1 |
| ESPHome "2026.7 or later" | 2026.12 or later |
| No parts for a touchscreen version | Added |
| Battery life of 3 to 5 months | Still an estimate. The arithmetic holds up, but nothing has been measured |

## What was tested

Home Assistant 2026.12.3 ran for real, with its own Google Calendar integration talking to a stand-in server that speaks
Google's calendar API. Chrome loaded the pages. Times are from that setup.

| Check | Result |
| --- | --- |
| Event added on a phone, nobody touches the touchscreen | Appeared after 238 seconds (limit: 5 minutes) |
| Same event, e-paper's normal wake | Redrawn |
| Same event, green button | Redrawn, 2 seconds (11 if another sync just ran) |
| Same event, sync button on the touchscreen | Under a second to 11 seconds |
| All-day event marked "Free", edited event, deleted event, weekly repeat | All correct |
| Event added on the touchscreen with its own keyboard | Shown, and saved in Google |
| Google stops answering | Last events stay, a message shows, the problem sensor turns on |
| Home Assistant restarts | E-paper doesn't redraw, touchscreen reconnects by itself |
| Photos: JPEG, HEIC, sideways, damaged, Synology thumbnails | Shown upright; the last two are skipped |
| Low-battery alert, "add a family event" script, dashboard | Work |

Also: 26 automated tests on Home Assistant 2026.2 and 2026.10, hassfest, shellcheck, and `esphome config` on 2026.12.2.

## Not tested

- The e-paper firmware on a real display: orientation, and battery life.
- The installer on a real Raspberry Pi. It was run with stand-ins for the Pi's own commands.
- The live NOAA service and a real NAS mount. Both were simulated.

## 0.4.0, December 26, 2026: day and week views, holiday pictures

Checked in Chrome against the same Home Assistant setup: all five views at iPad, monitor, portrait and phone sizes; the arrows
into weeks that aren't loaded yet; an answer that arrives late; a day with 26 events and 8 all-day events; reloads. Holiday dates
for 2026 to 2045 match the Python `holidays`, `lunardate` and `pyluach` libraries. Chrome's own calendar puts Lunar New Year a day
off in 2027 and 2030, so the page corrects those two. Not tested in Safari on a real iPad.

## 0.5.0, December 26, 2026: dashboard, swipes, recipes

Checked in Chrome against the same Home Assistant setup, with a stand-in for NOAA: swipes, wheel and arrows; the dashboard at iPad,
monitor, portrait and phone sizes; a warning; missing weather; a recipe arriving over the screensaver, with ticks and place kept across
updates. The recipe request was also sent by Coriander's own Swift code. New and full moons for 2026 to 2028 are within 5 minutes of
the `ephem` library. Not tested: the live NOAA service, or Safari on a real iPad.

## 0.6.0, December 27, 2026: street sweeping

Checked in Chrome against the same Home Assistant setup, with "Street Sweeping" on an ordinary calendar: the broom and the dashboard
card at iPad, portrait, monitor and phone sizes, and a day with trash, recycling and sweeping together on the page and on the
e-paper picture. Dates with several icons used to push the rain chance into the next day; now it is left out when there is no room.

## 0.7.0, December 27, 2026: meals, leftovers, shopping, leave-by, timers, tips, dashboard switches

Checked in Chrome against the same Home Assistant setup: meals and shopping sent the way Coriander sends them; leftovers marked gone,
across a restart and a resend; the leave-by reminder; timers through pause, reload and ringing; tips on recipes opened from the meal
plan. All 1,024 combinations of dashboard panels were laid out at three sizes, and two of them again with a reminder and timers
showing, with no overlaps, holes or cut-off text. Home Assistant installed the Waze library by itself. Waze's own service couldn't be
reached from the test setup, so drive times were checked against a stand-in that answers in its format, and with Waze unreachable the
calendar keeps working without them. Not tested: live Waze, Safari on a real iPad, or Coriander on a real phone.

## 0.8.0, December 27, 2026: Apple TV app

Built and run in an Apple TV 4K simulator (tvOS 27) on GitHub's Macs. Automated checks press the remote through every page, compare
what the highlight lands on, and take the pictures: paging past each edge, returning to this week, a recipe, the shopping list,
settings, a leave-by reminder put away with one click, and the slideshow waking without also clicking something. The connection was
checked against answers recorded from a real Home Assistant with made-up calendars, over plain http at a local and a home-network
address, with a wrong token, and with nothing answering. Typing the link in and finding it again after a restart work too. Holiday
dates and moon phases match known ones. Not tested: a real Apple TV, pasting from an iPhone, sleep and screen burn-in on a real TV. The paging check was reworked at the end because the
test tool lost track of the highlight; its last version hasn't run yet, as GitHub had no Mac free.
