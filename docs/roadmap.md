# Roadmap

What Julien has asked for in releases to come, in the order he gave it.
Each item moves to CHANGELOG.md when it ships and leaves this list.

## 1. Choose sports and competitions (Settings)

Noted 2026-10-03.

- A switch per sport and per competition in Settings, turning it on or off.
- Hidden ones disappear from Home and from the menu.
- Ordering them comes later, not in the first version.
- Settings is per Apple TV, kept on the device. The proxy still serves
  everything, and the app filters.

## 2. TV channels by country, several at once (Settings)

Noted 2026-10-03.

- In Settings, choose one or more countries whose channels are shown, for
  example France, the US and Brazil.
- The proxy serves France, the US and Brazil side by side since
  2026-10-03 (`broadcastCountries`, `broadcastsBy` on each event); the app
  still shows France's list (`broadcasts`) until the Settings choice exists.
- The app would show the countries chosen from `broadcastsBy: { FR: [...],
  US: [...] }`, labelled by country when there is more than one.
- Each new country needs:
  - TheSportsDB's TV rows for it;
  - its own rights table, like `broadcasts-fr.json`;
  - a TV guide if one exists (XML TV Fr for France, epgshare01 for the US
    and Brazil).
- What we found for each country is in `docs/broadcast-sources.md`.

## 3. Open the channel's app (later, complex)

Noted 2026-10-03.

- Selecting a channel would open the app that streams it, for example
  Canal+ → the CANAL+ app on tvOS.
- This needs a table from channel to app (bundle id or URL scheme) for each
  country, and each app may not accept being opened from outside.
- Allowed by hard rule 4 as reworded 2026-10-03: official broadcasters'
  apps only, never an unofficial stream. Until this is built, channels
  stay names.
- Design (Julien, 2026-10-03, from the Apple TV app's "How to Watch"): on a
  game's page, a "How to Watch" block, one card per service: the app's
  icon on the left, "Open in CANAL+" and "CANAL+ app" in grey on the
  right, an arrow at the end. Selecting it opens the app; if it is not
  installed, its App Store page.
- Proxy done 2026-10-04: `watchOn` on each event and `apps` on the board
  (`proxy/src/watch.js`); the app's "How to Watch" block is next.
- Mapping prepared 2026-10-04 (`proxy/channel-apps.json`, guarded by
  `proxy/test/channel-apps.test.js`): each app has a `kind` (its own app, a
  streaming service, or a provider that carries many channels), the countries
  where Apple's store has a tvOS version of it, and an App Store id. Julien
  keeps it; its `toConfirm` list holds what could not be checked from here.
- What it takes:
  - two many-to-many links (Julien): a game is on several channels, and a
    channel is on several apps — beIN Sports on beIN CONNECT and CANAL+,
    TF1 on TF1+, Molotov and CANAL+, ESPN Brasil on Disney+, Vivo Play,
    SKY+. The second link is hand-kept in `proxy/channel-apps.json`
    (pre-filled 2026-10-03, Julien maintains it); a game's page shows one
    card per app, the most direct first;
  - a table, by country, from channel name to app: "Canal+", "Canal+
    Foot", "Canal+ Sport 360" → CANAL+; "beIN Sports 1–3", "beIN Sports
    Max 4–10" → beIN SPORTS CONNECT; "DAZN 1" → DAZN; "Ligue 1+" → Ligue 1+;
    "ESPN" → ESPN; "Peacock" → Peacock; "Disney+" → Disney+; "Globo",
    "SporTV" → Globoplay; and so on. Several channels share one app, so a
    game on "Canal+ · Canal+ Foot" shows one card;
  - per app, its App Store id and, when it has one, the URL scheme that
    opens it (checked on a real Apple TV; many tvOS apps register none,
    and then only the App Store page can open);
  - the icon and name from Apple's documented iTunes Lookup API
    (`itunes.apple.com/lookup?id=…&country=…&entity=tvSoftware`), fetched
    by the proxy once a week, so no app logo is bundled (rule 5's spirit);
  - opening the app at the game itself is out of reach: no service
    publishes per-game deep links we could use.


## 4. My Teams (favourites) and kickoff reminders

Noted 2026-10-03; redrawn 2026-11-15 after Apple Sports' screens (draft:
https://claude.ai/artifact/FfxPac3PNtchfCokUQmobv).

- Follow teams, and athletes too: F1 drivers, MotoGP riders, tennis players.
- Two views of the day, as in Apple Sports, both entries of the menu on
  every device (Julien, 2026-11-16: no button at the top right, the menu
  has them):
  - Home: a "My Teams" section first, with a star before each followed
    team's crest, then the competitions as today;
  - My Teams: only the followed games, by Yesterday, Today and Upcoming,
    with Edit to choose them.
- Choosing: competition, then its teams, each with a star; and a search
  (Teams and Leagues tabs, the competition under each name), from the first
  version. A team in two competitions is one favourite.
- Competitions stay in Settings (Julien, 2026-11-15).
- Favourites sync between the Apple TV and the iPhone through iCloud
  (Julien, 2026-11-15), and so do Settings' competitions and their order,
  countries and apps (Julien, 2026-11-17: "Ok", `SettingsSync`); the
  language and the usage answer stay each device's own.
- Version 1.2 is My Teams alone; reminders come in a later version
  (Julien, 2026-11-15: "let's do in two time"). Reminders before kickoff
  only, no goals or results ("I just want reminder before the games"), sent
  by the proxy through Apple's push service so they come even when the app
  stays closed: the phone alone schedules only the games it knows when it
  last ran, and football's are known one day ahead. That version needs an
  Apple push key (Julien creates it on developer.apple.com), each device's
  push token and favourites kept on the proxy, and the privacy pages and
  App Privacy rewritten. tvOS shows no notifications; the TV's favourites
  reach the iPhone through iCloud.
- Reminders, built 2026-12-13 for version 1.3 (Julien: "Let's add an option
  to be notify by push 15 min before starting. By default only for my
  sports"; the design below, "Ok"):
  - on by default for every game of My Teams, and every race of a followed
    driver's or rider's series, 15 minutes before the start;
  - a bell beside the time of each game to come: lit when its reminder goes;
    a tap silences a game of My Teams or rings any other game (on the
    television, the game's page rings it, and the rows show only lit bells,
    once a phone of the same iCloud takes reminders);
  - Settings, Reminders: one switch per iPhone or iPad;
  - each phone that takes reminders keeps its push token, channel countries
    and competition names in the viewer's iCloud, so a bell rung or a team
    starred on the television or another device updates that phone's
    reminders on the proxy at once (`PATCH`), its app asleep or not; the
    proxy takes a `PATCH` only for a phone that subscribed itself, so a
    phone that turned reminders off stays off (code review, 2026-12-13);
  - leave to notify asked at the first star, at My Teams with teams in it,
    at the switch, or at any tap on a bell before it is given, never at a
    bare launch; no bell is lit until it is, unless another phone of the
    viewer's takes reminders, and once iOS asks no more a tap offers
    Settings (Julien, 2026-12-14);
  - the push says "PSG – Marseille" over "Starts in 15 min · Ligue 1 ·
    Canal+" in the device's language, and a tap opens the game.
  Left for later unless asked: a switch per team, and a choice of 5, 15 or
  30 minutes.
