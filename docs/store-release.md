# The App Store release

What stands between TestFlight and the public store, and what Julien decided.

## Decisions

- **Free, no ads, no in-app purchase** (Julien, 2026-10-16: "I'm not going to
  sell the app. I'm just going to put it on the App Store. For free."). No
  paid-apps agreement, banking or tax forms; under the EU Digital Services Act
  he can declare himself a non-trader, so no address or phone on the listing.
- **Takedown risk accepted for crests, league logos and player photos**
  (Julien, 2026-10-16: "I'm okay to accept some takedown risk. Because it's a
  small app."), extending the 2026-09-14 decision on crests (hard rule 5) to
  the public release. If a rights holder objects, that league or that athlete
  falls back to the monogram; the app keeps the fallback for exactly that.
  Free does not change Apple's review: guideline 5.2.1 still asks about rights,
  so a rejection on logos remains possible, separately from a takedown.
- **The proxy's address is Julien's own domain** (2026-10-25):
  `https://tvscores.julienmalige.com`, the bundle id read backwards, bought on
  Cloudflare Registrar (`julienmalige.com`, $10.46 a year, auto-renew on, WHOIS
  private). It reaches the VPS through a Cloudflare Tunnel: no port opened, and
  the name points at Cloudflare, not at the machine. The address is what every
  build carries, so the host behind it can change later without a new build.
  Image links follow the proxy's `TVSCORES_PUBLIC_BASE`, on the server. The
  Tailscale Funnel address that builds up to 44 carry was turned off on
  2026-10-26, once build 45 worked on the television.
  Known limit: Spanish ISPs block Cloudflare's shared addresses during LaLiga
  matches, under a court order in force for 2026-27 (Euronews, 2026-09-18). On
  the es-ES store the app may go blank on matchdays; the remedy, if it matters,
  is a fallback host or an address that is not shared.

- **The store build** (2026-10-26): the build submitted to Apple is made with
  the TestFlight workflow's `store: true` (`docs/release.md`). It has no Debug
  section in Settings (Open apps), which a reviewer could take for an
  unfinished app, and never posts the diagnostic trace, so App Privacy has no
  diagnostics to declare. Every other build keeps both. A run-time check could
  not do this: App Review runs a build in StoreKit's sandbox, as TestFlight
  does, so it would have shown the reviewer the tester's page. Tools for
  testers go in that Debug section (Julien, 2026-10-27, keeping Open apps on
  TestFlight: "Like a debug. We can add a debug section with this kind of
  thing").

- **The website** (2026-10-27, Julien: "we need to build a website"): the
  pages Apple asks for live at the proxy's own address, served by the proxy
  from `site/` (`proxy/src/site.js`): a home page, the privacy policy and the
  support page, in the four store languages. The addresses to give App Store
  Connect, per locale: `https://tvscores.julienmalige.com/<lang>/privacy` and
  `/<lang>/support`, with `en` for en-US, `fr` for fr-FR, `pt` for pt-BR and
  `es` for es-ES (the bare `/privacy` and `/support` pick the browser's
  language). The contact is `support@julienmalige.com`, forwarded to Julien's
  Gmail by Cloudflare Email Routing, so his own address stays off the page
  (on since 2026-10-27; a test was logged "Forwarded").
  The policy says the store build collects nothing: the proxy logs no
  visitor, the tunnel's log names Cloudflare's edge rather than the viewer,
  and the trace is a tester's only. App Privacy is answered to match it.
  From version 1.1 the app asks to share usage figures with Amplitude, and
  both change with it (`docs/analytics.md`, 2026-11-14).

- **Sold everywhere but China mainland** (Julien, 2026-10-27), which wants a
  government ICP filing number: 174 of Apple's 175 territories, and any it
  adds later (`availableInNewTerritories`).

- **The sources, for the public** (Julien, 2026-10-27, "ok" to this
  proposal): Orange Cat Blacktop, which carries F1 and MotoGP, stays on its
  free plan, "for prototyping and non-commercial projects", which a free app
  without ads is; the F1 drivers' flags come from TheSportsDB, on the key we
  pay for, instead of Jolpica, whose licence wants no commercial use, a credit
  and the same licence passed on; tennis and the TV guides, whose terms say
  nothing, carry the same risk as the logos: if one objects, it is turned off
  on the proxy, with no app update. The player photos come through the paid
  TheSportsDB key, their own rights under the takedown risk above.

## Submitted

Version 1.0, with build 46 (the store build), went to App Review on
2026-10-27 at 20:57 São Paulo time, once Julien had checked that build on the
television (`WAITING_FOR_REVIEW`, review submission
`b38ff0b5-ea0a-45db-b040-4257555d91f3`). With it:

- **Content rights**: the app shows third-party content
  (`USES_THIRD_PARTY_CONTENT`), on the sources decision above.
- **A note for the reviewer**: no sign-in; the screens show the day's games,
  from our own server, which caches licensed sports data; the menu opens with
  Back, or a press left from the left edge.
- **The privacy policy as text**, in each language: an Apple TV app must carry
  the policy itself, since the television opens no link, and Apple turned the
  submission away without it. `scripts/store-listing.mjs push` makes it from
  `site/<lang>/privacy.html`, so the website stays the only copy.
- **Release by hand**: once approved, the version waits ("Pending Developer
  Release") for Julien's go; the release is then one call,
  `POST /v1/appStoreVersionReleaseRequests`, or a button on the website.

Version 1.1 went to App Review on 2026-11-15 at Julien's "Go", on both
platforms at once: the Apple TV with build 52 (review submission
`780ea569-001a-47a2-ab80-4323d6efd240`) and, for the first time, the iPhone and
iPad with build 53 (`25ea43ce-5774-46c2-94ad-7ca641b0c4ca`; the version Julien
created as 1.0 was renamed 1.1 to match its builds). Both are store builds, both
released by hand once approved. With them: App Privacy published by Julien
the same day (7 data types, linked, none for tracking; `docs/analytics.md`),
the privacy policy text of 15 November, the listing naming the three devices,
What's New for the Apple TV, the iPhone and iPad screenshots
(`store-shots.yml` with `platform: ios`, run 43734887739), and a note telling
the reviewer about the first-launch question. On release, add 52 and 53 to
`STORE_BUILDS` in `proxy/src/audience-page.js`.

**Approved and released** (2026-11-16): the iPhone and iPad version, asked
for information under Guideline 2.1 as 1.0 was, went on once Julien replied
with a screen recording from his iPhone and the answers drafted for 1.0,
adapted (Amplitude, Session Replay, rugby's sources). Both versions were
"Pending Developer Release" on 2026-11-16 and released together on Julien's
go ("release"), with `POST /v1/appStoreVersionReleaseRequests`; builds 52 and
53 joined `STORE_BUILDS` in `proxy/src/audience-page.js` the same day.

**Version 1.2, prepared** (2026-11-17): My Teams, Settings' choices in
iCloud, and one person counted once in Amplitude. Versions created for both
platforms (tvOS `bb29b302-c78c-483b-bacc-5848a3e6b22d`, iOS
`265ec071-fcb2-4962-a708-782a45b6ae20`, manual release), carrying the store
builds 65 (Apple TV) and 66 (iPhone and iPad); What's New in four languages
on both platforms for the first time, the description's MY TEAMS paragraph,
the privacy text, and a reviewer note on My Teams, iCloud and the user id.
App Privacy gained Identifiers, User ID (analytics, linked, not tracking),
set by Julien. Submitted on 2026-11-23 on Julien's go ("let's publish"),
with the 1.1 screenshots: review submissions tvOS
`061042f7-0398-46be-ae76-32ff9084db0e` and iOS
`f285f8df-80ac-4c1a-8953-a7303610c716`, both Waiting for Review.

**Approved and released** (2026-11-24): both versions were "Pending Developer
Release" and released together on Julien's go ("You can release all"), with
`POST /v1/appStoreVersionReleaseRequests`; builds 65 and 66 joined
`STORE_BUILDS` in `proxy/src/audience-page.js` the same day.

What can come back: Apple's reasons for a rejection arrive in App Store
Connect (App Review) and by email to the account holder. A version under
review can still be withdrawn, and changed, then sent again.

**Information needed, then in review** (Guideline 2.1, three hours after the
submission): a developer account with little review history is asked for a
video of the app on a physical device, from its launch through the usual
flow, and for its purpose, how to use it, the services behind it, what
differs by region and its right to any third-party material, in a reply in
App Store Connect (App Review, the submission, Apple's message) and in the
Notes field. tvOS records no screen and there is no Mac, so Julien filmed
the television with his iPhone (720p, from iMovie or the camera's settings, if
the file is too heavy to attach) and replied on 2026-11-05 with the video and
the answers drafted below; the review went on the same day
("In Review" at 17:52 São Paulo time), with no new submission, and Apple
approved the version three minutes later: "Pending Developer Release", until
Julien's go ("Go, you can release it"). Released at 19:35 the same day, with
`POST /v1/appStoreVersionReleaseRequests` (`READY_FOR_DISTRIBUTION`); Apple
allows up to 24 hours before the store lists it, and it took under three:
by 22:42 Brazil, the US, France and Spain all showed it, at
https://apps.apple.com/app/id6811973076, which the website's home now links
to. A storefront lists the app once
`https://itunes.apple.com/lookup?id=6811973076&country=br` answers
`resultCount: 1`; with `&entity=tvSoftware` that lookup answers 0 even then.
The Notes field is left alone while Apple reviews: the answers go there with
the next version, as Apple asked, and the video can go along as an App Review
attachment.

The answers, as drafted for that reply:

```text
Hello,

Thank you for the review. Here is the information you asked for.

1. Screen recording
The attached video is filmed with an iPhone, because Apple TV cannot record its own screen. It shows my Apple TV, on the latest tvOS, running build 46, the build submitted, installed from TestFlight. It starts on the Home screen, opens TV Scores and goes through the usual flow: today's games, a game's details and where to watch it, the menu of competitions, a competition's table, a Formula 1 weekend and Settings. The app has no account, no user-generated content and no paid content.

2. Purpose and audience
TV Scores puts sports scores on the television: today's games live, yesterday's results, the games to come, the tables and, for every game, the channels that show it. It is for fans who follow several competitions and want the scores on the screen where they watch sport, without reaching for a phone, and want to know where a game is on. It is free, with no account, no ads, no in-app purchase and no tracking.

3. How to use it
There is nothing to set up and no login. The app opens on Today, with the day's games by competition. Select a game for its score, its statistics and How to Watch, which opens the broadcaster's or the streaming service's app, or its App Store page. Back, or a press left from the left edge of the screen, opens the menu: every competition with its games and table, Formula 1 and MotoGP with their race weekends, and Settings, where the viewer picks and orders the competitions and chooses the countries whose channels are shown, the streaming apps and the language. What the screens show depends on the games scheduled that day.

4. External services
The app talks to my own server (tvscores.julienmalige.com, reached through Cloudflare), which collects the sports data on a schedule and serves it with the pictures; for a picture the server has not copied yet, the app loads it from the site that publishes it, such as TheSportsDB. The server uses:
- TheSportsDB, on a paid plan: football, NFL and NBA schedules, scores, statistics and tables; team crests, competition badges and athlete photos; TV listings.
- Orange Cat Blacktop: Formula 1 and MotoGP calendars, results and championships.
- Live Tennis API (livetennisapi.com): ATP and WTA matches and scores.
- API-Sports: live statistics for Brazilian football matches when TheSportsDB has none yet.
- Public TV programme guides, XML TV Fr for France and epgshare01 for the United States and Brazil, from which only channel names and times are read.
- Apple's iTunes lookup service, for the icons of the apps How to Watch opens.
No authentication, payment, advertising or AI service is used.

5. Regions
The app works the same in every region. Times follow the Apple TV's time zone, and the app is in English, French, Portuguese and Spanish (English elsewhere). How to Watch names the channels of France, the United States and Brazil, whichever the viewer chooses in Settings; a viewer elsewhere can choose any of them, or none.

6. Third-party material
TV Scores is not affiliated with the leagues, teams, players or broadcasters it shows, and its description says so. Scores, schedules and results are facts, taken from the providers above under their terms. Crests, badges and athlete photos come from TheSportsDB and are shown only to identify a team, a competition or a player beside its result, as score apps do; I hold no licence from the leagues themselves. Should a rights holder object, the picture is removed from my server and the app shows the team's initials instead, with no app update needed.

Best regards,
Julien Malige
```

## Done before the submission

All on 2026-10-27: the store page, its words in fr-FR, en-US, pt-BR and
es-ES, the category, the copyright and the free price (`docs/store-listing.md`,
sent by its push), and the screenshots, from that morning's live data
(`store-shots.yml`); a busier day's, a Sunday afternoon, can go with the next
version, since they are locked once submitted. Live
data sidesteps the demo samples' dead pictures (keys from before the mirror's
`VERSION` 2, 404 on both hosts, since about 2026-10-03); those still want
rekeying for the CI's own demo screenshots. App Privacy says "Data Not
Collected", as the policy does (Julien, on the website: the API has no way to
it). The age rating is 4+, and Brazil's own L, from every answer None or No:
no ads, gambling, web view, user content or chat. App Review's contact is
Julien, `support@julienmalige.com` and his mobile, with no sign-in to give;
Apple refuses a contact without a phone, written with `+` and the country code.
Julien declared himself a non-trader under the EU's Digital Services Act
(Business → Compliance), and the 27 EU countries, which read
`TRADER_STATUS_NOT_PROVIDED` until then, opened within a minute.

Julien's decisions:

- **Other people's trademarks in a public repository** (the badges in
  `proxy/assets/leagues` and `teams`; the flags are MIT) are the most visible
  exposure, and no fix is free. A private repository bills the CI: both
  workflows run on macOS runners, free only for a public repository; private,
  macOS minutes count ten times against the plan's included minutes, and the
  last 30 days used about 1,775 of them over 126 runs. Deleting the files stops
  the proxy (it reads `proxy/assets/teams` at startup) and leaves them in git history.

External TestFlight (a public link, up to 10,000 testers, behind Apple's
lighter beta review) skips the store paperwork, not the licensing, which the
sources decision above settles for both.
