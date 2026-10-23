# GIAE Calendar for iOS

Native SwiftUI + SwiftData port of the Rails GIAE Calendar app, focused on the
calendar vertical slice. It talks to GIAE directly from the device: there is no
backend and no copy of the Rails app on the server.

The Rails app in the parent directory is the reference. Every rule below was
ported from it, and the parity is pinned by tests.

## What it does

- Child switcher with per-child GIAE credentials in the iOS Keychain
- Month grid, Monday first, with bought/not-bought dots and beef/fish markers
- Today's menu card and a per-day sheet with soup, main dish, vegetables,
  dessert and bread
- Card balance in the toolbar, unread notification count
- Pull-to-refresh and a refresh button, both non-blocking while a refresh runs
- Portuguese national holidays and weekends greyed out, matching the Rails grid

## Layout

```
ios/
├── project.yml                     XcodeGen spec; the .xcodeproj is generated
├── scripts/refresh_holiday_fixture.sh
├── GiaeCalendar/                   App target (SwiftUI views, thin wrappers)
│   ├── GiaeCalendarApp.swift       @main, ModelContainer, object graph
│   └── Views/
└── GiaeCalendarKit/                Logic, all unit tested
    ├── Sources/GiaeCalendarKit/
    │   ├── Giae/                   GIAE login + scraping port
    │   ├── Models/                 Store protocol, SwiftData models, grid model
    │   ├── Sync/                   Sync engine, credentials, view model
    │   └── Support/                Portuguese holidays
    └── Tests/GiaeCalendarKitTests/
```

`CalendarViewModel` lives in the kit rather than the app so the interaction rules
are testable; the views only bind to it.

## Build and test

```bash
# Logic and parsing tests (also run the GIAE fixtures)
cd ios/GiaeCalendarKit && swift test

# App
cd ios && xcodegen generate
xcodebuild -project GiaeCalendar.xcodeproj -scheme GiaeCalendar \
  -destination 'platform=iOS Simulator,name=iPhone 17' build
```

Requires Xcode 26.5 / Swift 6.3 and `xcodegen` (`brew install xcodegen`).

## Running on a physical device

Signing is split by SDK in `Config/Signing.xcconfig`, because `[sdk=...]`
conditionals only work in an xcconfig and not in a `.pbxproj`:

- **simulator** — ad-hoc (`-`). This is not a shortcut. The Keychain refuses
  `SecItemAdd` with `errSecMissingEntitlement` (-34018) unless the binary carries
  an application identifier, and Xcode injects one into ad-hoc simulator builds.
  Dropping it silently breaks saving a child's PIN.
- **device** — `Apple Development` with automatic signing, which needs a team.

The team id lives in `Config/Signing.local.xcconfig`, which is gitignored. Copy
`Config/Signing.local.xcconfig.example` and fill it in. Do not use the HealthHive
team; the app is a personal-team build.

```bash
cd ios
xcodebuild -project GiaeCalendar.xcodeproj -scheme GiaeCalendar \
  -destination 'id=<UDID>' -configuration Debug \
  -allowProvisioningUpdates build
xcrun devicectl device install app --device <UDID> <path to>/Debug-iphoneos/GiaeCalendar.app
xcrun devicectl device process launch --device <UDID> pt.tiago.giae-calendar.ios
```

A personal ("free") team's profile **expires after 7 days**. When it does, the
build fails to sign and the installed app stops launching. Renew by rebuilding
with `-allowProvisioningUpdates`; nothing in the code needs to change.

A free account also has a low cap on registered App IDs, so a new bundle
identifier may fail to provision.

First run on a new phone needs two taps on the device:

1. **Developer Mode** — Settings → Privacy & Security → Developer Mode, then
   reboot. Without it `xcodebuild` reports `Developer Mode disabled` for that
   destination.
2. **Trust the profile** — Settings → General → VPN & Device Management → Trust
   the Apple ID. Without it launch fails with `invalid code signature,
   inadequate entitlements or its profile has not been explicitly trusted`.

Note `devicectl` and `xcodebuild` use different identifiers for the same phone:
`devicectl` reports the CoreDevice id, `xcodebuild` wants the classic UDID.

## The app icon

`Assets.xcassets/AppIcon.appiconset/icon-1024.png` is generated, not hand-drawn:

```bash
cd ios && swift scripts/generate_app_icon.swift
```

The design comes from the Rails `public/icon.svg` (navy `#012a4a`, white "GIAE").
It differs in two ways iOS requires: full bleed, because iOS applies its own
mask and the SVG's `rx="6"` corners would double-round it, and no alpha channel,
because App Store validation rejects one. The Rails `public/icon.png` cannot be
reused directly: it is 192px and carries alpha.

## Parity notes

The GIAE scraper is a port of `app/services/giae_scraper_service.rb`:

| Behaviour | Where it came from |
| --- | --- |
| `refeicoes` may be an array or a JSON-encoded string | `parse_json_array` |
| Weekends and national holidays are dropped from tickets | `fetch_refeicoes_compra` |
| One ticket per date, first row wins, so the normal menu sets the dish type | `fetch_refeicoes_compra` |
| Tickets use `get_refeicoes_compra`, menus use `get_ementas` | `fetch_refeicoes_compra`, `fetch_meal_details` |
| The vegetarian row is labelled `"<period> Vegetariano"` | `fetch_meal_details` |
| Dish type only matches `carne`/`peixe`, so e.g. "pescada" has none | `extract_dish_type` |
| Balance `14,31` becomes 1431 cents, from the top level or `config` | `fetch_saldo_disponivel` |
| Cookies are reduced to `name=value` pairs, attributes dropped | `extract_cookies` |
| 401 on login is a bad PIN; 401 later is an expired session | `post_request` |

Refresh behaviour follows the two Rails jobs:

- A failed menu fetch still stores the month grid, with a warning.
- A failed balance keeps the last known value.
- An expired session is retried once with a fresh login.
- One refresh per child at a time.
- `saldo_records` are appended, never overwritten, so the history is kept.

## Deliberate differences

- **Credentials** live in the Keychain, not in SwiftData, so the PIN never
  reaches the store file. The Rails app uses Active Record `encrypts`.
- **No multi-user login.** The Rails app has accounts; this is a single-device
  app with a list of children, so `user_id` columns have no counterpart.
- **Balance formatting** hardcodes `delimiter: "."` and `separator: ","` like
  the Rails `number_to_currency` call, instead of following the device locale.
- **Dates are stored at midnight UTC**, matching the calendar the GIAE parsing
  uses, so a ticket always lands on the same day.
- **Certificate validation is not pinned or bypassed**; the transport uses
  `URLSession` defaults. GIAE serves a certificate the system roots reject, so
  the Rails scraper sets `VERIFY_NONE`. If live logins fail with a TLS error,
  this is the first thing to check.

## Not built yet

History, evaluations, notifications list, push notifications, multi-user
accounts, school years and the vegetarian/normal toggle in the day sheet beyond
what the ported rules already produce.
