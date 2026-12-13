# TV Scores proxy

The middleman between the Apple TV app and the data providers. It polls on a
schedule, caches on disk, and serves one JSON shape. The app never talks to a
provider and never holds a key.

Node 22, no npm dependencies; the image mirror calls `python3` with Pillow to shrink pictures, and serves them as they came when that is missing. `npm test` runs the unit tests (`node --test`).

## Endpoints

| Path | Purpose |
|---|---|
| `GET /v1/scoreboard?tz=Europe/Paris&sports=football,rugby,…` | `days.yesterday / today / upcoming`, each a list of `{sport, league, events[]}` groups, bucketed in the viewer's time zone. Live games always sit in `today`. `stale` flags per sport. `sports` names the sports the app can show; without it the board holds `firstSports` (`src/config.js`), those of builds up to 1.0, which have no place for rugby. |
| `GET /v1/fixtures?date=YYYY-MM-DD&tz=` | flat list of events on one local date |
| `GET /v1/teams?sports=…` | My Teams' picker and search: every competition's teams, drivers and players, keyed `sport:league`, each `{ key, name, logo?, photo?, flag? }`; the key (`sport:slug`) is also on every side of a game and every race row of the board (`src/teams.js`) |
| `GET /v1/standings` | every table we hold, keyed `sport:league` |
| `GET /v1/standings/{sport}/{league}` | one league's tables (drivers, constructors, rankings); rugby's carry `source`: the Wikipedia article to credit under them (and `pages`, the pages read, when they are others) and how many games already played they still lack |
| `GET /v1/img/{sha1}` | a mirrored crest or portrait, shrunk to at most 256 px WebP (`scripts/shrink.py`, Pillow; kept as it came when that is not possible); redirects to the original if the mirror is cold |
| `GET /v1/assets/leagues/{id}.png` | competition badge we ship |
| `GET /v1/assets/teams/{sport}/{slug}.png` | constructor or team badge we ship |
| `GET /v1/health` | uptime, cached event count, image-mirror totals, and per-sport quota: `used / limit / remaining`, last success, last error |
| `GET /v1/event?id=<event id>` | one game's page for football, NFL and NBA: score by period, a trimmed set of statistics, goals and cards, venue, both records from the tables. Fetched when asked, held 12 h once final and 1 min otherwise |
| `GET /`, `/privacy`, `/support` | the app's website (`site/`, `src/site.js`): each sends the visitor to its language, `/en/`, `/fr/privacy`, `/pt/support`… (en, fr, pt, es). Every path outside `/v1/` is the site's; a wrong one is its 404 page |
| `PUT /v1/reminders` | an iPhone's or iPad's kickoff reminders (`src/reminders.js`, cleaned by `src/subscriptions.js`): `{ token, follow, on, off, countries, names }`, its push token, the keys it follows, the games it rang the bell on and those it silenced, the countries whose channel a reminder names, and its language's names for a few competitions; 16 KB at most. 60 a minute from one address. Kept in `reminders.json` under the cache directory, readable by the proxy alone. Each minute a game or race 15 minutes from its start goes to the devices that want it, through Apple's push service (`src/apns.js`) with the team's push key from `~/.config/tvscores/apns/`; the words are the app's (`loc-key`), in the device's language |
| `PATCH /v1/reminders` | the same body, from another of the viewer's devices (their Apple TV, another phone) with a change made there: it only updates a phone that subscribed itself, 404 otherwise, and 410 for one Apple called gone in the last month, until that phone's own `PUT` |
| `DELETE /v1/reminders` | `{ token }`: reminders off on that device, which is forgotten. Apple calling a device gone, or six months without a word from it, forgets it too. Past 50,000 devices (or 32 MB) the one heard from longest ago that never had a reminder delivered makes room (`src/devices.js`) |
| `POST /v1/diag` | a television's trace — focus moves, menu selection, refreshes — appended to `traces/<device>.log` under the cache directory, capped at 512 KB per device. Anonymous device id, no personal data; the only way to watch a real Apple TV without a Mac |

Responses carry `Cache-Control: public, max-age=30`. The server also accepts the
`/tvscores` prefix (`TVSCORES_PATH_PREFIX`), for a reverse proxy that leaves its
mount on the path.

Event shape: see `src/model.js`. Team events have `home/away {name, nick, short}`,
`score {home, away}`, `status {state, clock, detail}` with `state` one of
`scheduled | live | final | other`. Races (`kind: "race"`) carry the whole
classification in `results`: position (absent for a retirement), driver, team,
`grid`, `points`, `laps`, `fastestLap` on the one who set it, and `gap`, which
reads `DNF`, `DNS` or `DSQ` for a car that did not make the flag.
Before the race, `sessionResults: [{kind, name, start, results}]` carries
qualifying (the grid in order, each row with its best lap as `time` and the
gap to pole; MotoGP's Q2 then the rest of Q1, listed at Q2's start) and the
sprint (rows as a race's). Each kind is fetched once, at the first calendar
round after all its sessions are completed, and only for a weekend whose race
is not more than two days past.

`broadcastsBy: { "FR": ["beIN Sports Max 5"], "US": ["ESPN"], "BR": ["SporTV 2"] }`
names where an event airs in each of `broadcastCountries` (France, the US,
Brazil), at most four per country, names only — never a link or a logo; a
country with nothing known is left out, and so is the whole object when no
country has anything. `broadcasts: [...]` repeats France's list for builds
that predate the other countries. Per country, TheSportsDB's TV rows come
first, then the national TV guide (a programme counts only when it starts
45 min before to 15 min after a kickoff or session, is not a rerun or a
women's or youth game, and names both teams — "Lens / Lyon", "Jazz at
Nuggets", "Flamengo x Palmeiras" — is a race weekend's session, or names a
competition with exactly one game of ours at that moment), then the rights
table `broadcasts-<cc>.json` for competitions with one broadcaster. Guides:
XML TV Fr, and epgshare01's US2 and BR2 files (see
`docs/data-providers.md`). Matches are kept in the store per country, so a
failed download serves yesterday's answer.

How to Watch: an event on channels also carries `watchOn: { "FR": ["canalplus", "orangetv"] }`,
the apps that can show it by the country of the channel, in the order to draw
them (its own app, then streaming services, then providers; at most four; only
apps with a tvOS version in that country), and the board carries `apps`, naming
each one it points at: `{ "canalplus": { name, kind, id } }`, where `id` is the
App Store id, or one per country when the store's listing differs, and
`builtIn` marks the Apple TV app. The table is `channel-apps.json`, kept by hand
with its rules inside; `src/watch.js` reads it.

`days.upcoming` stops `schedule.upcomingDays` local days out, seven by default.

## Two kinds of files, and which is which

`proxy/assets/` holds artwork **we ship**: competition badges and constructor
badges, built by `scripts/build-badges.py` and `scripts/build-team-badges.py`
and committed. They change about once a season, the app cannot work without
them, and both scripts use an explicit name mapping because searching
"Mercedes" by name returns an Argentinian football club.

Constructor badges are composed, not copied: the source ships sponsor lockups,
so the script crops the marque out of each with a hand-written box, drops it on
a disc of that team's own colour, and paints it as a silhouette when it would
otherwise melt into its disc. Re-run it after a livery season and look at the
result; a lockup that changed shape puts the crop in the wrong place. A team
with no marque in its lockup is left out on purpose and keeps the monogram the
app already draws.

`~/.local/state/tvscores/` holds **cache**, never committed and safe to delete:
`store.json` for events, standings, resolved portrait URLs and the matched TV channels per country, and `images/`
for the mirror below. Losing it costs one refetch, nothing else. One file there is
not a cache: `reminders.json`, the phones' reminders. Losing it costs each phone its
reminders until it next opens the app and sends them again.

## The image mirror

Crests and portraits live on other people's CDNs and almost never change, so
the proxy keeps its own copy (`src/images.js`) and the television fetches every
picture from one host with a year-long cache header. A URL is registered the
instant it appears in a response and the bytes are pulled in the background,
twelve at a time; a request for something not yet mirrored is fetched on the spot,
and if that fails it is redirected to the original rather than left blank. A
URL that fails five times is parked for six hours (a television asking meanwhile is sent to the original at once), then tried again. Portraits are taken in
TheSportsDB's `/preview` size, a fifth of the bytes and still larger than any
avatar the app draws. Anything unasked-for for 60 days is pruned.

## Providers and quota

| Sport | Provider & plan | Cap | Schedule batch | Live poll | Source's own freshness | Worst-case day | Licensed for release? |
|---|---|---|---|---|---|---|---|
| football (8 competitions) | TheSportsDB, Single Developer ($9/mo) | 100/min | 9 calls, once per UTC day after 04:00 (or 3 h stale), +1 per idle competition | 30 s inside a window, 1 call | 60 s (measured) | ~1,500 incl. tables | yes, confirm wording |
| nfl | TheSportsDB, same key | shared | 9 calls, same | 30 s, 1 call | 60 s (assumed, as football) | ~800 | yes |
| nba | TheSportsDB, same key | shared | 9 calls, same | 30 s, 1 call | 60 s (assumed, as football) | ~800 | yes |
| tennis (ATP/WTA, majors and 1000s) | livetennisapi, free | **100/day** | 1 call daily + catalogue once a month | 30 min, 1 call | seconds | ~55 | free tier only |
| rugby (6 competitions) | fixtures: TheSportsDB, same key; scores: API-Sports Rugby, free; tables: Wikipedia's API | 100/min; **100/day**; none (etiquette: one request at a time, `maxlag`) | 9 calls, as football, +1 per idle competition; +1 API-Sports a day to settle yesterday; tables hourly (daily for a complete table with no game within a day), 1 Wikipedia call per language; a competition's season from TheSportsDB every 6 h and after each of its final whistles | 5 min at best (about 8 on a full Saturday), 1 TheSportsDB + 1 API-Sports call | volunteers: hours to days for the tables | ~15 TheSportsDB + ~30 seasons, ~90 API-Sports, ~50 Wikipedia | as football; API-Sports, as the Brasileirão backup; Wikipedia CC BY-SA 4.0, credited under each table |
| f1, motogp | Orange Cat Blacktop, free | 7,500/month | calendar every 6 h; 30 min within 6 h of the race and for 3 h after a qualifying or sprint starts | — (results, not live timing) | post-session | ~13 each (+1 F1 qualifying, +3 MotoGP Q1, Q2, sprint per weekend) | **no — non-commercial** |
| portraits | TheSportsDB, same key | 25/min, soft 1,000/day | once per athlete, kept a month | — | static | ~120 on a new sport | yes |
| crests, badges | mirrored on this proxy | none after first fetch | on first sight | — | static | ~0 | trademark risk accepted |
| TV channels (France, US, Brazil) | TheSportsDB v2 `filter/tv/country/{France,United States,Brazil}` (same key), then each country's XMLTV guide (XML TV Fr; epgshare01 US2 and BR2), then `broadcasts-<cc>.json` | — | once per UTC day per source and country, countries one after another | — | daily | 3 calls + 3 downloads | guides: community-compiled, see `docs/data-providers.md` (2026-10-03) |

TheSportsDB is capped per **minute** (100 on the paid tier), not per day, which
is what lets the team sports poll half a minute apart. Their pricing page calls
it a "2 min livescore"; watching one match for four minutes on 2026-09-15 showed
the `updated` stamp moving every 60 s (23:06:31, 23:07:31, 23:08:30, 23:09:31,
23:10:31). Polling at 30 s — half that period — sees every change within 30 s
of it whichever way the feed's minute falls against ours; polling at 60 s could
sit just ahead of every update, and anything faster than 30 s only spends the
cap. Two consequences worth remembering:

- Adding another competition is free: fixtures are fetched per date and
  filtered by league id locally, and the livescore call covers every league of
  a sport at once. Adding another *sport* costs one call per day of the window.
- The motorsport calendar comes whole from Orange Cat Blacktop, whose free tier
  is 7,500 a **month**, so F1 and MotoGP are polled every six hours except
  within six hours of a session.

League tables come from `lookuptable.php`, one call per competition, every six
hours and again within ten minutes of a final whistle in that competition — a
table nobody sees move is what makes an app feel dead. The feed has none for
the NFL, the NBA, the Champions League or the Europa League (checked
2026-09-18, this season and last), so for those `eventsseason.php` is fetched
instead — one call for the whole season — and `src/tables.js` builds the
table: a record by conference for the American leagues (`src/divisions.js`
says who plays where), points for the cups' league phase. Only providers whose
table is made of results opt in to that second trigger: tennis rankings move
weekly whatever happens on court, and chasing them would spend a 100-a-day
budget on an unchanged number. A cup with no table, or a season that has not
begun, answers with an empty body; that is an answer, not an error, and it is
retried in 30 minutes rather than buying six hours of silence.

Live polling runs only while a tracked game is inside its window (10 min before
kickoff, to 4 h after — 8 h for one already reported live). The interval is the
per-sport floor in `schedule.liveIntervalSeconds`, stretched so the remaining
calls of the day are never exhausted, keeping a reserve of 8. `src/quota.js`
holds that logic and its tests.

## Running

```bash
# keys: files under ~/.config/tvscores/ (thesportsdb.key, ocblacktop.key, livetennisapi.key,
# and the push key for the reminders, apns/AuthKey_<KEY ID>.p8)
npm start                      # http://127.0.0.1:8787
./deploy/install.sh            # systemd --user service
journalctl --user -u tvscores-proxy -f
```

Public URL: `https://tvscores.julienmalige.com/v1/scoreboard`, a Cloudflare Tunnel to
the VPS since 2026-10-25; the tunnel lives outside this repository (`~/.cloudflared`,
recorded in `~/VPS.md`); it sends paths without a prefix. Image links carry
`TVSCORES_PUBLIC_BASE`. Builds up to 44 used the Tailscale Funnel mount
`https://srv1822832.tailf78112.ts.net/tvscores`, turned off on 2026-10-26.

Cloudflare caches the PNGs at fixed addresses (`/v1/assets/...`) at its edge for their
max-age: flags a year, teams a week, leagues a day. After redrawing one, purge the zone's
cache in Cloudflare's dashboard, or fresh installs keep the old picture.

The audience's daily totals (`src/audience.js`, `docs/analytics.md`) are files in
`~/.local/state/tvscores/audience/`, one a day, nothing in them that names a
device; their page answers on `http://127.0.0.1:8789/` (`TVSCORES_AUDIENCE_PORT`),
which `tailscale serve` puts on the tailnet at `:8448` and nowhere else.

Cache lives in `~/.local/state/tvscores/` and survives restarts; on an upstream
failure the last good data is served and `stale` turns true after 6 h without a
successful fetch. Bumping `SCHEMA_VERSION` in `src/cache.js` clears resolved
portraits and standings stamps, which costs several minutes of refetching, so
do it only when the stored shape actually changed.

## Rights

The badges under `assets/leagues` and `assets/teams` are someone else's
trademarks, redistributed from a public repository; `assets/flags` is the
flag-icons set (MIT). Julien accepted the takedown risk for the store release
(2026-10-16, `docs/store-release.md`): if a rights holder objects, that badge
gives way to the monogram the app already draws. What stays open is the files
sitting in this public repository; that note weighs the ways out.
