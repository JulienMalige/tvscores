# Agent brief — tvscores

You are working on a tvOS app plus a small caching proxy. Read this file before
touching anything. The [README](README.md) is the tour for a human arriving at
the repository; this file is how the work is actually done. Keep it that way:
if a thing is a command, a rule or a convention it belongs here and nowhere
else.

## Layout

```
app/          the app (SwiftUI): tvOS, and iPhone and iPad from the same sources. Xcode project generated from app/project.yml with XcodeGen.
proxy/        caching proxy that runs on Julien's VPS. Owns every provider key.
site/         the app's website (home, privacy, support) in the four languages; the proxy serves it outside /v1/.
docs/         decisions, provider terms, release notes, the roadmap (docs/roadmap.md). One markdown file per topic.
scripts/      repository tooling: the audit, the brand assets (drawn as geometry), the site's screenshots, the App Store Connect client and what sends it the store page (words, screenshots).
CHANGELOG.md  what each TestFlight build changed, for whoever installs it.
.claude/      the source-hygiene skill. Personal settings there are gitignored.
```

## Hard rules

1. **The sports API key never enters `app/`.** The app talks only to the proxy. If you need data in the app, add an endpoint to the proxy. The one exception is usage analytics: with the viewer's yes, the app sends Amplitude its events, with a key that is public by design (`docs/analytics.md`).
2. **Native SwiftUI only.** No React Native, Flutter, or web views. One set of sources builds the tvOS app and, since 2026-11-12, the iPhone and iPad app (`docs/iphone.md`); what one platform alone has goes behind `#if os(tvOS)` or `#if os(iOS)`.
3. **Licensed data only.** Do not add code that scrapes a website or calls an undocumented endpoint. If a provider is proposed, record its terms in `docs/data-providers.md` first.
4. **No odds, no betting, and no links to unofficial streams** anywhere in the app. Opening a broadcaster's official app (the CANAL+ app for Canal+) is allowed (Julien, 2026-10-03); a pirate or unlicensed stream never is.
5. **Crests come from the proxy** (`team.logo`, mirrored from TheSportsDB), decided by Julien on 2026-09-14 knowing the trademark risk; the monogram stays as the fallback. Never bundle logo files in the app.
6. **Do not commit** `.xcodeproj` contents, `DerivedData`, `xcuserdata`, `.env`, or any secret. The `.gitignore` covers these; keep it that way.
7. **Every change a tester could notice goes in `CHANGELOG.md`** under
   `## Unreleased`, in the same commit. It is written for whoever installs the
   app, not for whoever wrote it, and the release job sends it to TestFlight as
   the build's "What to Test" note. Tooling and internal refactors do not
   belong there: a commit that touches the source without changing anything a
   tester could notice carries a `Changelog: none` trailer instead, which the
   audit honours and a reviewer can see.
8. **Apple credentials stay out of the repo.** Enrollment is done and the App Store Connect API key is in
   `~/.config/tvscores/asc.env` plus GitHub secrets. Never commit a `.p8`, and never print a key. Releases go
   through the `TestFlight` workflow; see `docs/release.md`.

## Building and checking

Every check the repository runs, in the order you need them:

```sh
node scripts/audit.mjs   # must be clean before a push
cd proxy && npm test     # the proxy
```

The app's tests run on the CI runner, since there is no Mac here:
`xcodebuild test -scheme TVScores -destination 'platform=tvOS Simulator,name=Apple TV'`
runs the `Unit` suites (Swift Testing, hosted in the app) and then the
`Flows` (XCUITest, one per screen plus the moves between screens, driven by
the remote). The workflow does
this before it takes the screenshots, and keeps `tests.xcresult` as an
artifact when something fails.

The `source-hygiene` skill wraps the audit and adds the judgement a script
cannot make. Run it when asked about the state of the source.

## Building the app

Always from `app/`:

```bash
xcodegen generate
xcodebuild -project TVScores.xcodeproj -scheme TVScores \
  -destination 'platform=tvOS Simulator,name=Apple TV' build
xcodebuild -project TVScores.xcodeproj -scheme TVScoresiOS \
  -destination 'generic/platform=iOS Simulator' build   # iPhone and iPad
```

The `iOS build` workflow (`ios.yml`) builds the second on every push that
touches `app/`, on any branch, and runs it on an iPhone and an iPad simulator
for the `ios-screenshots` artifact, launched with the arguments below.

To see it, boot a simulator and take a screenshot rather than describing the UI:

```bash
xcrun simctl boot "Apple TV" 2>/dev/null; open -a Simulator
xcrun simctl install booted <path to .app from DerivedData>
SIMCTL_CHILD_TZ=America/Sao_Paulo xcrun simctl launch booted com.julienmalige.tvscores -TVScoresDemo -TVScoresTab today   # bundled sample (captured with tz=America/Sao_Paulo); drop -TVScoresDemo for the live proxy
xcrun simctl io booted screenshot /tmp/tvscores.png
```

Send the screenshot to Julien after every visible change. Judge on the image, not on the code.
Julien watches from Brazil (America/Sao_Paulo): capture `Resources/sample-scoreboard.json` with `?tz=America/Sao_Paulo&sports=football,rugby,f1,motogp,nfl,nba,tennis` (the sports the app names; without `sports` the proxy leaves out rugby, as for builds up to 1.0) and run the demo simulator in that zone so dates and buckets agree.

## Conventions

- Swift, SwiftUI, Swift Concurrency (`async/await`). No Combine unless a framework forces it.
- Minimum tvOS 18.0 and iOS 18.0 (`app/project.yml`). Raise one only for a feature worth losing a device over.
- **Four languages from day one: French, English, Portuguese, Spanish.** Development language is English. Every user-facing string goes through a String Catalog (`Localizable.xcstrings`) with all four translations filled in before a feature is called done; no hard-coded strings in views. Store listing (name, subtitle, keywords, screenshots) is localised for the same four. Default store locales: fr-FR, en-US, pt-BR, es-ES; add pt-PT and es-MX as copies later if wanted.
- **The privacy policy says what leaves the device** (`site/<lang>/privacy.html`, and
  App Privacy in App Store Connect). A change to what the app sends, to the proxy or to
  Amplitude, or to what the proxy keeps, rewrites it in all four languages in the same
  commit. The store holds it as text too, for Apple TV, which opens no link:
  `node scripts/store-listing.mjs push` sends the pages with the next version.
- **Usage analytics go through `Analytics`, after the viewer's yes, and never from
  the simulator** (`docs/analytics.md`). A new event or property goes in `UsageEvent` or
  `UsageProfile` and its tests; a new kind of data also goes in the privacy pages and
  in the App Privacy answers of `docs/analytics.md`. Never the advertising identifier,
  and never whether another app opened or is installed (Apple, 5.1.2(iv)).
- Dates, times and team names are locale-aware: kickoff times in the viewer's time zone, day names via `Date.FormatStyle`, never hand-formatted.
- Product name **TV Scores**, bundle id `com.julienmalige.tvscores`, Xcode scheme and target `TVScores`.
- One feature per commit, with a message that says what changed for the user.
- Every decision that is not derivable from the code goes into `docs/` as a dated note.
- **Review the diff before pushing**, and fix what the review finds. Run
  `node scripts/audit.mjs`, which has to be clean.
- **Run `/code-review` before every TestFlight build**, over everything
  since the last build shipped (Julien, 2026-09-28: "on each release,
  version"), and fix what it finds.
- **Look at the CI screenshots before building for TestFlight.** The workflow
  renders the app against live data; judge the build on those images, not on
  the diff. Releases then go out through the `TestFlight` workflow.

## Proxy

Built 2026-09-13 in `proxy/` (Node 22, no dependencies, see `proxy/README.md`).
Runs on Julien's VPS as a systemd user service, public at
`https://tvscores.julienmalige.com/v1/scoreboard?tz=<IANA tz>`: Julien's domain
(2026-10-25), reaching the VPS through a Cloudflare Tunnel (`~/VPS.md`). Builds
up to 44 used the Tailscale Funnel address,
`https://srv1822832.tailf78112.ts.net/tvscores`, turned off on 2026-10-26 once
build 45 worked on the television; they no longer reach the proxy.
The app reads `/v1/scoreboard` and `/v1/standings/{sport}/{league}`, and loads
images from `/v1/img/...` and `/v1/assets/...` which the scoreboard hands it.
Those requests are also counted, in daily totals that name no one
(`proxy/src/audience.js`, `docs/analytics.md`), read on a page that only Tailscale
reaches (127.0.0.1:8789, served on the tailnet at `:8448`).
An iPhone or iPad that takes kickoff reminders also writes `/v1/reminders`
(its push token and what it follows, `proxy/src/reminders.js`), and keeps
an entry in the viewer's iCloud from which their Apple TV and other devices
update it (`PATCH`, `ReminderSync.swift`); the proxy pushes them through
Apple with the team's push key, kept in `~/.config/tvscores/apns/` and
never in the repository.
Rules: polling on a schedule, never per request; per-sport daily budget with a
reserve; last good cache served with `stale` flags when upstream fails; the
`/v1/health` endpoint exposes quota use per sport.

### When the proxy fetches

This is the mechanic to preserve; `proxy/src/scheduler.js` owns it and
`proxy/test/scheduler.test.js` pins it down.

| What | When | Cost per round |
|---|---|---|
| Schedules (`daily`) | once per UTC day after `dailyRefreshHourUtc`, or after `idleRefreshMinutes` — but never while a game could be in progress | 9 calls per team sport, one per day of the window, plus one per competition with nothing in it (when it is next on) |
| Scores (`live`) | only inside a live window, then every `liveIntervalSeconds` — 30 s for the sports on the paid key, 30 min for tennis, 5 min or more for rugby | 1 call per sport; rugby 2, today's fixtures and API-Sports' games of the day |
| Standings | every 6 hours (rugby's, from Wikipedia, every hour), and within 10 min of a final whistle in that league | 1 per league (the season's results for the leagues the feed has no table for); rugby: 1 Wikipedia request per language, and the season's results per competition |
| Motorsport calendar | every 6 hours, or every 30 min within 6 h of a session and for 3 h after a qualifying or sprint starts | 1 + one per newly finished race, qualifying or sprint |
| Portraits | once per athlete, kept a month | background, 25/min |
| Crests, badges | mirrored once, rechecked every 90 days, served with a year-long header; bump `VERSION` in `proxy/src/images.js` to replace them everywhere | none after the first |
| Kickoff reminders (`reminders.js`) | every minute, from the games already kept: one 15 to 5 minutes from its start, not yet reminded | no provider call; one push to Apple per device that wants it |
| TV channels (`broadcasts.js`) | once per UTC day per source and per country (`broadcastCountries`: France, the US, Brazil, one after another), an hour after `dailyRefreshHourUtc` once the schedules are in; a failed source keeps its last answer and retries after 30 min, then hourly | per country 1 TheSportsDB call + 1 XMLTV download: France ~11 MB, US ~7 MB, Brazil ~0.1 MB gzipped |

A **live window** opens 10 minutes before a stored kickoff and closes
`liveWindowHours` (4 h) after it — twice that for a game already reported
live, because five-setters and overtime run long. Outside a window the
scheduler wakes every 5 minutes and makes **no request at all**.

Invariants worth keeping:

- **Nothing polls on a blind timer.** If you add a fetch, hang it off the
  window or the daily pass, not a `setInterval`.
- **Poll at half the source's period, and measure that period rather than
  believing the plan's wording.** Watch a live match's `updated` stamp for a
  few minutes: TheSportsDB advertises "2 min" and delivers 60 s. Polling at
  30 s means a change is seen within 30 s of it whichever way the two clocks
  are phased; polling at the source's own period can sit just ahead of every
  update, and anything faster than half only spends the cap.
- **A live game must be able to stop being live.** A provider's live feed
  lists only games in progress, so a finished match disappears from it; the
  scheduler refetches that match's own UTC date through `provider.byDate` to
  learn the final score. A provider with a `live()` needs a `byDate()` —
  tennis on the free tier cannot have one: it asks for the match by id
  (`byId`), and a listed match that never went live is let go twelve hours
  past its time.
- **Failures back off**: each consecutive one doubles the wait to a one-hour
  ceiling, cleared by a single good answer.
- **Answers carry an `ETag`** and honour `If-None-Match` with a bodyless 304.
  The board is ~48 KB and the television asks every minute during a game.
- **Swapping a provider changes event ids**, so bump `SCHEMA_VERSION` in
  `proxy/src/cache.js`: it empties the events and the daily stamps, and the
  next tick refills. Without it the same match shows twice, once per id.

## Design

Follow `docs/design-reference.md` (Apple Sports layout adapted to tvOS) for every screen. Judge each build on the screenshot against that note.

The code behind it is named in `docs/design-system.md`: five levels — screen,
section, row, element, chrome — each with its folder under `app/Sources/Views`
and its name ending, and the tests under `app/Tests` mirror them. Every measurement lives in `Views/Metrics.swift`; a view that
writes its own number is a bug, and rows all use `rowSurface(focused:)`.
Numbers are the television's, written through `.tv()`, which halves them on
an iPhone or an iPad — Apple Sports' own sizes — or takes `phone:` where half
does not fit a phone's width: `.tv(48)`, `.tv(180, phone: 66)`.

## Open decisions (ask Julien, do not guess)

- **Usage analytics** (Julien, 2026-11-14: "the most data we can";
  `docs/analytics.md`): Amplitude, on the US data centre, with the address
  kept and Session Replay on iPhone and iPad. Still his: the App Privacy form
  in App Store Connect before the version is submitted (the answers are in
  the note), the store description's "no tracking", and advertising, which is
  not part of this ("We will see for advertising later", 2026-11-14).

- **The iPhone and iPad app** (Julien, 2026-11-12: "lets do it";
  `docs/iphone.md`): the same app on the App Store page, the same bundle id.
  TestFlight waits on Julien adding iOS to the app in App Store Connect; the
  store release on iPhone and iPad screenshots, and the store's copy naming
  the iPhone and the iPad (the privacy pages name them since 2026-11-14).

- **The store release** (`docs/store-release.md`): free, and the takedown risk
  on crests and photos accepted (Julien, 2026-10-16); the proxy's address is
  his domain (2026-10-25); the sources reviewed for the public (2026-10-27):
  Orange Cat Blacktop stays free, as a non-commercial project, the F1 flags
  come from TheSportsDB rather than Jolpica, and tennis and the TV guides
  carry the logos' risk. Version 1.0 (build 46) is on the App Store
  since 2026-11-05. Still his to decide: the
  badges in the public repository.
- **A seven-day Upcoming for football** needs a source with date ranges; the
  free plan serves yesterday to tomorrow only. See `docs/data-providers.md`.
- Leagues in the MVP: Premier League, Champions League, NFL, NBA, F1, MotoGP,
  ATP/WTA. Rugby union since 2026-11-08 (Julien's six: Top 14, Champions
  Cup, Premiership, Nations Championship, Six Nations, World Cup), from
  version 1.1: builds up to 1.0 send no `sports` list and are given none of
  it (`firstSports` in `proxy/src/config.js`). Its tables come from
  Wikipedia (2026-11-09), credited in Settings, Sources as its licence
  asks; Julien wants no source under the tables (`docs/data-providers.md`).
- **The menu is ours, not tvOS's sidebar** (Julien, 2026-09-28, keeping
  every competition in it). tvOS's `sidebarAdaptable` loses focus past
  seven tabs — the menu opened and shut in one movement from its lower
  rows, seen in the television's trace (build 24) and still Apple's known
  issue on tvOS 26.6 (forum thread 769884). `Sidebar.swift` and
  `MenuPanel.swift` draw it after the system's: a chip when shut; a press
  left that goes nowhere on the page (the focus engine's failed-move
  notice) or Back opens a glass panel over the dimmed page. What it cannot copy: the swipe on the remote's pad that
  drags the system's open. Its flows are real tests, not probes. The
  trace (`Diagnostics.swift` → `POST /v1/diag`, files under
  `~/.local/state/tvscores/traces/` on the VPS) stays until the menu has
  been used on the television.
- **National teams, later a menu section of their own** (Julien,
  2026-09-28: "all international principal things, like world cup, euro,
  can etc, in a soccer nation category"). Today the Nations League and
  the friendlies (major sides only, `teams` in `proxy/src/config.js`) sit
  under Football. The plan: a "National teams" section with the World Cup
  (4429), the Euro (4502), Copa América (4499), the Africa Cup of Nations
  (4496), their qualifiers and the Nations League, each added while it is
  on — TheSportsDB has all of them on our plan. Not scheduled yet.
- **Table zones are ours and drift by season.** `proxy/src/config.js` encodes
  this season's formats (Champions League places, relegation, the cups' 8 and
  24). Check them against each competition's regulations every August.

## Working with Julien

- **There is no Mac.** This session runs on a Linux VPS. The app is built,
  screenshotted and signed on GitHub Actions macOS runners; that is the only
  place Xcode exists. Never suggest opening something locally in Xcode.
- Julien is usually on an iPad. Keep replies short and send images for anything
  visual: he judges the work on the picture, not on the description.
- If a step needs `sudo`, an Apple ID login, or an App Store purchase, stop and ask.
- Run the `source-hygiene` skill when asked to check the state of the source.
