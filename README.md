# Dyno Logger (iOS)

An iPhone app that records a run from an OBD-II adapter, a GPS and a GoPro at the same time and saves the two files
the [Virtual Dyno](https://dyno.turboloser.co) reads.

| Source | How it connects | What it records |
| --- | --- | --- |
| ELM327 BLE OBD-II adapter (OBDLink CX/MX+, Vgate iCar Pro, vLinker, Veepeak...) | CoreBluetooth, ELM327 text commands | RPM, speed, accelerator pedal (or throttle), manifold pressure, barometric pressure, ambient temperature |
| RaceBox Mini / Mini S / Micro | CoreBluetooth, Nordic UART, RaceBox binary messages | 25 Hz GPS: position, speed, heading, altitude |
| Any BLE GPS that sends NMEA over Nordic UART | CoreBluetooth | GPS at the receiver's rate |
| The iPhone's own GPS | CoreLocation | about 1 Hz GPS (used when no external GPS is connected) |
| The iPhone's barometer | CoreMotion (CMAltimeter) | air pressure, and altitude change in steps of about 10 cm for road grade |
| Open-Meteo weather | HTTPS, at the start and end of a run (a switch on the Record screen) | humidity, wind, air temperature and sea-level pressure where the phone is |
| GoPro HERO9 or later (several) | Open GoPro BLE | every paired camera starts and stops video with the run, locked too, and starts again after a drop; sets the camera clock to the phone's so the video lines up with the logs |

Dragy is listed but not supported: its Bluetooth protocol is not public. Export the run from the Dragy app and load its
CSV into the dyno's GPS box, which already reads Dragy files.

## What it writes

Each run is a folder in the app's Documents (Files app: On My iPhone > Dyno Logger > Sessions):

```
GolfR_2026-10-10_170503/
  GolfR_2026-10-10_170503.csv   -> dyno's "Cobb Accessport log" box
  GolfR_2026-10-10_170503.gpx   -> dyno's "RaceBox, Dragy or GPX" box (video-overlay reads it too)
  session.json
```

The `.csv` uses Cobb Accessport column names, because that is what the dyno's `parse()` matches:

```
Time (msec),Engine Speed (RPM),Vehicle Speed (km/h),Accel. Pedal Position (%),Ambient Air Temp (F),Ambient Pressure (psi),Boost Press. (psi)
0,2400,50,16.1,69.8,14.21,0.3
```

- Speed stays in km/h, the resolution OBD-II reports; the dyno converts it and rebuilds stepped speed from RPM.
- The pedal is rescaled so a floored pedal reads 100 %. OBD pedal sensors rest near 15 % and top out near 80 %, and the
  dyno only counts a pull above its "Throttle Position >=" field (90 % by default).
- Boost is gauge pressure: manifold pressure minus the logged barometric pressure.
- Ambient temperature and pressure fill the dyno's air temperature and density altitude.

After those come columns the dyno can pick from (their names stay clear of the words the dyno's column matching
looks for, so they never replace the columns above by mistake):

- `Phone Pressure (psi)`: the iPhone's barometer. When the car reports no barometric pressure, `Ambient Pressure (psi)`
  is filled from the phone too.
- `Weather Humidity (%)`, `Weather Wind (MPH)`, `Weather Wind From (deg)`, `Weather Air Temp (F)`,
  `Weather Sea-Level Pressure (hPa)`: Open-Meteo's current conditions where the phone was, from the snapshot nearest
  each row (one at the start of the run and one at the end). Only the location rounded to 0.01 degree (about 1 km) is
  sent. With no signal the run is saved without them, and the dyno can still look the weather up from the GPX.

- `Fuel Level (%)` from the car (PID 0x2F), and the vehicle profile from **Weight & drag** on the Record screen:
  `Curb Weight (lbs)` (the typed full-tank curb weight), `Fuel Tank (gal)` (the dyno takes the fuel the level says is
  missing off the curb weight, 6.1 lb a gallon; with no OBD-II fuel level, type it in the Dyno tab's Fuel Level field),
  `Driver + Cargo (lbs)`, `Drag Coefficient` and `Frontal Area (m2)`. The dyno fills its fields of the same names.

### Attaching an Accessport log

A run logged with a Cobb Accessport as well can carry its log: on the Runs tab, open the run and use **Attach Accessport
log**. The Accessport's file is kept as it is, every row and column, and the app's other columns (weather, barometer,
fuel, weight, and ambient temperature or pressure when the Accessport lacks them) are appended, so the run still has one
log for the dyno's log box. The two clocks are lined up by matching RPM against the OBD-II log (to about 0.05 s), or speed
against the GPS track when there is no OBD-II log. The run's own OBD-II log is kept in `sources/` and comes back with
**Take the Accessport log off**.

The `.gpx` is GPX 1.0 so each point can carry `<speed>` (m/s), which both the dyno and video-overlay read. Each point
also carries the phone's barometer in the app's own namespace (`xmlns:dl="https://dynologger.turboloser.co/gpx/1"`):
`<dl:relalt>` is the altitude change since the run started in metres, for road grade, and `<dl:pressure>` is in hPa.
Other GPX readers skip them.

## Recording a pull

Connect the devices you have on the Devices tab (they reconnect on their own after that), add your car in the
garage on the Profile tab (or with **New car** on the Record screen), and fill in its **Car details** once: a photo, weight, drag, and the rest of the dyno's per-car fields (rolling resistance, drivetrain loss, throttle position for a pull, fuel tank size, and RPM per MPH or the tire size and gearing for GPS-only runs). The
current car names every run's files and puts its weight and drag in the log; switch cars on the Record screen or in
the garage. **What the Dyno Gets** on the Record screen shows which of the dyno's fields this setup
fills and from what; anything missing is typed in the dyno.

Press Start Run and follow **Guided Run**:

1. Coast 1: on a flat, straight road, from 70 MPH or more, clutch in (or neutral), coast to 30 MPH without braking.
2. Coast 2: turn around and coast the same stretch the other way. The pair cancels the hill and the wind, so the dyno
   can fit drag as well as rolling resistance.
3. Pull: in one gear, floor it from about 2,500 RPM to redline.

Each step is checked as you drive with the same rules the dyno uses (`RunCheck` in Core is a port of its
`findCoasts()`; CI checks the two agree on one shared run, `tools/data/runcheck.sample.json`, with
`tools/check_runcheck.py` on the dyno side and `RunCheckDynoTests` on the Swift side): a coast in gear, one cut short by the brakes, a pull that changed gear, and two coasts that are not
opposite ways on the same stretch are each called out with what to fix. The coasts can be switched off for a plain
pull.

A run survives the app being closed from the app switcher, ended by iOS or crashing: every reading goes to a run
journal on disk as it arrives, and the next launch saves the run up to its last reading (marked `interrupted` in its
`session.json`). The journal, the iPhone's GPS setup for a run (kept on with the phone locked, with a
`CLBackgroundActivitySession`) and the rule for when Siri can start a run with the phone locked come from
[TurboloserKit](https://github.com/syntaxless/turboloser-kit), the package Dragon Drive shares, so both apps record
the same way.

How fast the OBD log is depends on the car: CAN cars (2008 and later) answer all four fast PIDs in one request and
give roughly 10-25 rows a second through a good adapter; older protocols are much slower.

## The Dyno tab

The Dyno tab is the Virtual Dyno itself, a copy of syntaxless/virtual-dyno's page bundled in the app
(`App/Resources/Dyno`), so it opens with no signal and never counts as a site visit. **Open in Dyno** on a run (the Runs
tab, or the Record screen right after a run) hands its log and track to the page's `dynoRun()` with no upload, and the
page sends the shown pull's peaks back (`App/Dyno/DynoBridge.swift`), which the tab's title bar shows. The run's car goes along too: the dyno fills a field from the car's details only where the log, GPS, weather, a coast-down or your own typing didn't. The page's Print
button opens the share sheet with the chart image. **Share chart** makes a 1080 x 1350 card (the car's photo, name,
peaks and curves, `App/Dyno/ShareCard.swift`) and a dyno.turboloser.co link that carries the chart after the `#`, so
anyone can open it in the dyno: no account, nothing stored on a server, and no GPS in it. Links out of the page open in Safari.

**Dragon Drive** (optional, `App/Dyno/DragonDrive.swift`): sign in on the Profile tab with a Dragon Drive account (an
emailed code, or a password), and the Dyno tab gets **Post to Dragon Drive**, which writes the shown pull (peaks, a curve
of up to 80 points, the chart link and the conditions line, no GPS) to the person's Dragon Drive feed as a `drives` row
with kind `dyno`, for followers or everyone. Posting a run again replaces its post. The logger has no feed of its own.
Dragon Drive needs its `supabase/dyno.sql` run once before the first post.

**One account, one garage** (1.2 build 5): the Dragon Drive account is the one account for the logger, Dragon Drive and
the Virtual Dyno website, and a new email makes one from the Profile tab (no @handle needed until you post). Signed in,
with **Sync my garage** on, `App/Dyno/GarageSyncer.swift` keeps the garage the same in all three: it reads only the
garage out of the account (`snapshots.data.settings`), merges it with the phone's (`GarageSync.merge` in Core: three-way,
field by field, against the garage after the last sync; when both sides changed a field the later edit wins; a delete
loses to an edit made since), sends newer car photos to Dragon Drive's private photo store as the car's cover
(`veh:<name>`), and writes the garage back with Dragon Drive's `garage_put` (`supabase/garage-sync.sql`, a
compare-and-set that never touches drives). Dragon Drive stores the fields in metric (`curbKg loadKg tankL cd areaM2 crr
lossPct pedPct rpmPerMph`). It syncs on sign-in, when the app comes to the front, on the Profile tab and two seconds after
an edit, and never while a run records. Cars made here start private on the Dragon Drive profile. Cars are matched by Dragon Drive's
fixed car key (`garage[name].key`, kept per car in `Garage.carKey`), and by name only when one side has no key yet, so a
car renamed in Dragon Drive is renamed here too, with its details and photo; runs recorded under the old name still find
it (`Garage.current`).

**The run's result, right away** (1.2 build 6): the app loads the page in app mode (`window.dynoAppMode`, set before the
page runs), so the Dyno tab shows only the results, the chart and Car & Conditions: no banner, upload boxes, How It Works
or footer, and no boot-in. The website itself is unchanged. When a run stops, the dyno works it out in the background and
the Record screen shows a **Dyno Result** card (`App/Views/DynoResultCard.swift`): the peaks, how many pulls it found, and
every Car & Conditions field with where its value came from (log, GPS, weather, coast-down, garage, typed, or a default),
which the page sends with its `fields` message after each change. **Open chart** goes to the Dyno tab with that run as it
is. The list is saved with the run (`dynoFields` and `dynoCoast` in session.json) and shown on the run in the Runs tab.
**Save to <car>** keeps a coast-down's drag and rolling resistance, and car values typed in the dyno, in the car's
details (`VehicleProfile.updated(with:)` in Core; values that came from the log are never saved back, since they came from
the car's details), and signed in, the shared garage syncs them to Dragon Drive and the website.

Refresh the copy before each release from a checkout of the dyno: `tools/bundle_dyno.sh ../virtual-dyno`, then commit
`App/Resources/Dyno` (its `VERSION` file holds the dyno commit it came from). Never edit the copy by hand:
`python tools/check_drift.py ../virtual-dyno` (run in CI) fails if it differs from the dyno at that commit, if it
lacks a function the app calls, or if a color in `App/Views/Theme.swift` no longer matches the dyno's green theme. It
only warns when the dyno's main has moved on, which is normal between releases.

## Look

The app uses the Virtual Dyno page's look: its green phosphor palette (the page's default theme tokens, in
`App/Views/Theme.swift` under the same names), the VT323 font (bundled with its OFL licence in `App/Resources/Fonts`),
a terminal title bar, fieldset-style panels and `[ bracket ]` buttons. The app icon is the dyno's own 8-bit chart icon
unchanged; `python3 tools/app_icon.py` redraws it.

## Screenshot mode

Launch with `-demo` for made-up devices and a simulated pull on a loop (the Simulator has no Bluetooth);
`tools/screenshots.sh` takes the App Store screenshots that way. See `App/Model/Demo.swift` and `APP_STORE.md`.

## Building

```
brew install xcodegen
xcodegen                     # writes DynoLogger.xcodeproj from project.yml
open DynoLogger.xcodeproj    # run on an iPhone (Bluetooth needs a real device)
swift test --package-path Core
```

`Core/` is a Swift package with everything that does not need an iPhone (file writers, ELM327) and its tests. `App/` is
the SwiftUI app. The recording code shared with Dragon Drive is the TurboloserKit package (public, fetched by Xcode
from GitHub at the commit `project.yml` pins; move that `revision` forward to take a kit change): the crash-safe run journal, run location and start rule, and the devices (one Bluetooth central with
state restoration, the RaceBox/NMEA GPS link, any number of GoPros that start with each run and restart after a drop),
plus the Siri wait and Live Activity rules. The OBD-II link stays in the app.

`python tools/check_contract.py <path to dragon-drive>` checks the garage sync's fields and units against Dragon Drive's
ecosystem contract (`contract/` in that repo, which also describes the account and the dyno-run format), and the Core test
`ContractTests` round-trips its sample garage; CI runs both.

`python tools/check_dyno.py <path to virtual-dyno>` simulates a session, writes it in the app's format and loads it
into the dyno page in headless Chromium (needs `pip install playwright`). CI runs it and the Core tests on Linux
for every push and pull request. The unsigned simulator build runs on macOS for the same events. The App Store screenshots
run only by hand (Actions, CI, Run workflow).

## Not verified yet

- Nothing here has run on an iPhone or against real hardware. The RaceBox message offsets and the Open GoPro
  commands are from their published protocol documents and need a check with a real unit.
- The Swift has not been compiled yet; CI on macOS is the first compile.
