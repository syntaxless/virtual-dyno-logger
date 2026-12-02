# App Store submission notes

Everything App Store Connect asks for that is not in the code. The Team ID is set in `project.yml` (`DEVELOPMENT_TEAM`), so the app is ready to archive.

## Upload from GitHub (no Mac needed)

The **TestFlight** workflow (`.github/workflows/testflight.yml`) archives, signs and uploads from GitHub's Macs. One-time
setup, all doable on a phone:

1. App Store Connect > Users and Access > Integrations > App Store Connect API > Team Keys > **+**. Name it
   "GitHub", Access **Admin**, Generate. (Only the Account Holder can make the first key; accept the terms if asked.)
2. Note the **Issuer ID** (above the list) and the new key's **Key ID**. Tap **Download** (it downloads once only).
3. Files app > Downloads > touch and hold `AuthKey_<Key ID>.p8` > Rename to `AuthKey.txt` > open it > select all > Copy.
4. github.com/syntaxless/virtual-dyno-logger > Settings > Secrets and variables > Actions > New repository secret,
   three times: `ASC_KEY_P8` (paste the whole text), `ASC_KEY_ID`, `ASC_ISSUER_ID`.

Then Actions > TestFlight > Run workflow (type the build number, 1 the first time; each upload needs a higher one).
It takes about 10 minutes, and the build shows in TestFlight after Apple's processing.

## Build and upload from a Mac

```
brew install xcodegen
xcodegen
open DynoLogger.xcodeproj
```

In Xcode: pick "Any iOS Device (arm64)", then Product > Archive, then Distribute App > App Store Connect > Upload.
The build appears in TestFlight after processing (10 to 30 minutes). For every later upload, raise
`CURRENT_PROJECT_VERSION` in `project.yml` (2, 3, ...); raise `MARKETING_VERSION` for a new store version.

Create the app record first in App Store Connect > Apps > + > New App: platform iOS, name "Virtual Dyno Logger",
primary language English (U.S.), bundle ID `com.itschefff.virtualdynologger` (register it at
developer.apple.com > Identifiers if it is not offered; Xcode's automatic signing usually registers it on the first
archive), SKU anything, e.g. `virtualdynologger`.

## Listing

| Field | Value |
| --- | --- |
| Name | Virtual Dyno Logger |
| Subtitle (30 max) | Log OBD + GPS, see HP & torque |
| Promotional text | New in 1.2: the Virtual Dyno is built in. Finish a run and see HP and torque for every pull, start runs from CarPlay or Siri, and keep your garage in sync. |
| Category | Utilities (secondary: Navigation, or none) |
| Age rating | 4+ (answer "None" to everything) |
| Price | Free |
| Support URL | https://dynologger.turboloser.co/support/ |
| Marketing URL | https://dynologger.turboloser.co/ |
| Privacy Policy URL | https://dynologger.turboloser.co/privacy/ |
| Copyright | 2026 followed by your name or business name |

Keywords (100 characters, comma separated, no spaces needed):
`dyno,obd2,obd,elm327,racebox,horsepower,torque,gps,logger,gopro,accessport,datalog,carplay,tuning,hp`

Description (1.2):

> Virtual Dyno Logger records a dyno pull from your car and works out horsepower and torque on your iPhone, with the Virtual Dyno (dyno.turboloser.co) built in.
>
> Connect a Bluetooth OBD-II adapter, a GPS (a RaceBox, any Bluetooth NMEA receiver, or the iPhone's own) and, if you like, one or more GoPros, then press Start Run. The app logs engine speed, vehicle speed, accelerator pedal, boost, barometric pressure, air temperature and fuel level, records a GPS track with speed and barometric altitude, and starts and stops every GoPro with the run so the video lines up with the data.
>
> DYNO RESULTS RIGHT AWAY
> When a run stops, the built-in dyno finds every pull in it and shows the peak horsepower, torque, wheel horsepower and boost of each, with where each input came from: the log, GPS, weather, a coast-down, your garage or your own typing. The Dyno tab shows the full chart, works with no signal, and can share a chart card and a link anyone can open.
>
> GUIDED RUN
> Follow the on-screen steps for two coast-downs and a pull. The app checks each step as you drive and says what to fix, so the dyno can measure drag and rolling resistance instead of guessing.
>
> YOUR GARAGE
> Keep each car's weight, drag, drivetrain loss, fuel tank, tire size and gearing, plus a photo. The current car names every run and fills the dyno's car fields.
>
> CARPLAY AND SIRI
> Start a run and see the last result from CarPlay. Or say "Start dyno" and "End dyno" (or "Start Dyno logging" and "Stop Dyno logging") hands-free.
>
> OPTIONAL DRAGON DRIVE ACCOUNT
> Sign in with a Dragon Drive account to keep the same garage in the app, Dragon Drive and the Virtual Dyno website, post a dyno chart to your Dragon Drive feed, or add a run to Dragon Drive as a private drive. Everything else works without an account.
>
> FILES THAT GO ANYWHERE
> Each run is also saved as a Cobb Accessport-style CSV and a GPX track, visible in the Files app, ready for the Virtual Dyno website and for video overlays. You can attach a real Accessport log to a run, and the app lines up the two clocks.
>
> - Works with ELM327 Bluetooth LE adapters such as OBDLink CX and MX+, Vgate iCar Pro, vLinker and Veepeak
> - 25 Hz GPS from a RaceBox Mini, Mini S or Micro
> - GoPro HERO9 and later
> - Weather for each run from Open-Meteo (optional), using a location rounded to about 1 km
> - No ads, no tracking: your runs stay on your iPhone unless you share them or add them to Dragon Drive
>
> Dragy GPS units cannot connect directly (their Bluetooth protocol is not public), but a Dragy CSV export loads into the Virtual Dyno website.
>
> Only use the app where it is legal and safe: on a closed course or a dyno. Set it up before you drive.

## App Privacy

**1.0: "Data Not Collected".** App Store Connect > App Privacy > Get Started > "No, we do not collect data from this
app". 1.0 sends nothing off the phone (no analytics, no network calls other than opening links in Safari).

**1.1 and later: Coarse Location.** 1.1 fetches the weather for each run from Open-Meteo (a switch on the Record screen,
on by default), sending the location rounded to about 1 km. Before submitting 1.1, change App Privacy to:
- Data types: Location > **Coarse Location**.
- Used for: **App Functionality** only.
- Linked to the user's identity: **No**. Used for tracking: **No**.

`App/Resources/PrivacyInfo.xcprivacy` already declares this, and the support site's privacy page says it. If the app
starts sending anything else, update all three.

**1.2 and later: also Email Address, User ID and Other User Content (only if the person signs in to Dragon Drive).**
1.2 adds an optional "Dragon Drive" sign-in on the Profile tab and a "Post to Dragon Drive" button in the Dyno tab. Before
submitting 1.2, add to App Privacy:
- Contact Info > **Email Address**, Identifiers > **User ID**, User Content > **Other User Content** (the posted chart).
- Used for: **App Functionality** only. Linked to the user's identity: **Yes**. Used for tracking: **No**.

The privacy manifest declares these too; update the support site's privacy page to match. Apple asks apps with sign-in
to offer account deletion: the account is Dragon Drive's, and Dragon Drive already deletes accounts (You tab), so the
logger only signs in to an existing account and never creates one. For App Review, give Dragon Drive's demo account
(the one with a password) in the review notes: Profile, Dragon Drive, "Use a password instead".

Open-Meteo's free API is for non-commercial use. A free app with no ads or in-app purchases fits that; if the app is
ever sold or carries ads, take an Open-Meteo API subscription or move the lookup to Apple's WeatherKit.

## Export compliance

`ITSAppUsesNonExemptEncryption` is `false` in Info.plist, so App Store Connect will not ask about encryption.

## Notes for App Review

Paste into App Review Information > Notes, and put the Dragon Drive demo account (the one with a password) in the Sign-In Information fields.

> This app records data from Bluetooth car accessories (an ELM327 OBD-II adapter, a RaceBox GPS, GoPro cameras) during a driving run, saves it as CSV and GPX files, and works out horsepower and torque with a bundled copy of the web tool at https://dyno.turboloser.co (the Dyno tab, which works offline).
>
> No sign-in is needed for any recording or dyno feature. Without the hardware, the Record screen uses the iPhone's own GPS, and a run can be recorded and saved with GPS only.
>
> Optional sign-in: the account is a Dragon Drive account (our separate app and website, same developer). It is used only to sync the car garage, post a dyno chart to the user's Dragon Drive feed, and add a run to Dragon Drive as a private drive. The logger has no feed, comments or other community features of its own; reporting, blocking, moderation and account deletion (Dragon Drive, You tab, Account, Delete account) are handled in Dragon Drive. To sign in for review: Profile tab, Dragon Drive, "Use a password instead", then the demo account in Sign-In Information.
>
> Background modes: "location" keeps the GPS track recording when the screen locks during a run (the blue location indicator shows), and "bluetooth-central" keeps the OBD-II and GPS connections streaming. Recording only happens between Start Run and Stop Run. CarPlay (Driving Task) offers Start run and the last run's result. Siri: "Start Dyno logging" / "Stop Dyno logging".
>
> A video of the app working with an OBD-II adapter is attached.

Reviewers often ask for a video of the app working with real hardware when Bluetooth accessories are needed. A short
screen recording of a real run with the adapter connected (from Control Center > Screen Recording) avoids a round trip.

## Screenshots

The app is iPhone only, so App Store Connect needs one set at 6.9" (1320x2868, iPhone 16 Pro Max) and scales it for
smaller iPhones; a 6.5" set (1242x2688, iPhone 11 Pro Max) is optional. On a Mac:

```
tools/screenshots.sh
DEVICE="iPhone 11 Pro Max" tools/screenshots.sh
```

It writes `screenshots/<device>/` with the app in screenshot mode (made-up devices and a simulated pull, since the
Simulator has no Bluetooth, and three made-up runs worked out by the bundled dyno), a 9:41 status bar and full battery.
CI takes both sets when run by hand (Actions, CI, Run workflow, tick screenshots) and keeps them as the `screenshots`
artifact. Suggested order for the listing:

1. `1_record_live`: recording mid-pull, big RPM, MPH and boost numbers. The strongest one; use it first.
2. `2_dyno`: the Dyno tab's power and torque chart for a run.
3. `3_result`: the Dyno Result card after a run, with each pull's numbers.
4. `4_runs`: the saved runs with their peaks.
5. `5_devices`: OBD-II adapter, RaceBox and GoPro connected.
6. `6_record_idle`: the record screen before a run.
7. `7_profile`: optional (the garage, settings and About).
