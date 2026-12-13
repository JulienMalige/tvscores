import { join } from "node:path";
import { config } from "./config.js";
import { Store } from "./cache.js";
import { Quota } from "./quota.js";
import { sportsDbSport } from "./providers/sportsdb.js";
import { f1Provider } from "./providers/jolpica.js";
import { driverNationalities } from "./providers/sportsdb-drivers.js";
import { motorsportProvider } from "./providers/ocblacktop.js";
import { tennisProvider } from "./providers/livetennis.js";
import { rugbyProvider } from "./providers/rugby.js";
import { TeamSportScheduler } from "./scheduler.js";
import { CalendarScheduler } from "./calendar-scheduler.js";
import { createApp } from "./server.js";
import { PhotoResolver } from "./photos.js";
import { ImageMirror } from "./images.js";
import { EventDetails } from "./details.js";
import { LiveBackup } from "./providers/live-backup.js";
import { AppIcons } from "./app-icons.js";
import { TvChannels } from "./broadcasts.js";
import { Audience } from "./audience.js";
import { createAudienceServer } from "./audience-page.js";
import { amplitudeCredentials, amplitudeReader } from "./amplitude.js";
import { amplitudePeople } from "./amplitude-people.js";
import { ADMIN_ENV, appleDownloads } from "./apple-reports.js";
import { Reminders } from "./reminders.js";
import { apnsSender, readPushKey, PUSH } from "./apns.js";

const log = (msg) => console.log(`${new Date().toISOString()} ${msg}`);
const store = new Store(config.cacheDir);

const schedulers = [];
// The three team sports come from TheSportsDB on one paid key: it carries the
// leagues API-Sports' free plan cannot reach, real dates rather than
// yesterday-to-tomorrow, and a limit counted per minute rather than per day —
// which is what lets these poll every minute instead of every half hour.
for (const sport of ["football", "nfl", "nba"]) {
  const cfg = {
    ...config.schedule,
    dailyQuota: config.schedule.sportsDbDailyQuota,
    liveIntervalSeconds: config.schedule.liveIntervalSeconds[sport] ?? config.schedule.liveIntervalSeconds.default,
  };
  const quota = new Quota(store.sportMeta(sport), cfg);
  const provider = sportsDbSport({
    sport,
    key: config.theSportsDbKey,
    leagues: config.leagues[sport],
    window: config.schedule.teamSportWindow,
    quota,
    // Seasons are learned from the fixtures and written straight into the
    // sport's meta, which the store persists: a restart can read a table
    // before it has seen a fixture.
    seasons: (store.sportMeta(sport).seasons ??= {}),
    // The next fixture of a competition with nothing this week, same home.
    next: (store.sportMeta(sport).next ??= {}),
    log,
  });
  schedulers.push(new TeamSportScheduler({ provider, store, cfg, log }));
}
// Rugby union: the fixtures from TheSportsDB on the same key, on a budget of
// their own, and the scores from API-Sports' free rugby plan, whose 100 calls
// a day are what this scheduler counts and paces its polls by.
{
  const meta = store.sportMeta("rugby");
  const cfg = { ...config.schedule, liveIntervalSeconds: config.schedule.liveIntervalSeconds.rugby };
  const fixturesQuota = new Quota(store.sportMeta("rugbyFixtures"), { dailyQuota: config.schedule.sportsDbDailyQuota, quotaReserve: config.schedule.quotaReserve });
  const fixtures = sportsDbSport({
    sport: "rugby",
    key: config.theSportsDbKey,
    leagues: config.leagues.rugby,
    window: config.schedule.teamSportWindow,
    quota: fixturesQuota,
    seasons: (meta.seasons ??= {}),
    next: (meta.next ??= {}),
    log,
  });
  const provider = rugbyProvider({ fixtures, fixturesQuota, leagues: config.leagues.rugby, key: config.apiSportsKey, quota: new Quota(meta, cfg), meta, log });
  schedulers.push(new TeamSportScheduler({ provider, store, cfg, log }));
}
if (config.ocBlacktopKey) {
  const f1Nationalities = driverNationalities({ key: config.theSportsDbKey });
  for (const [sport, leagueKey] of [["formula1", "f1"], ["moto-gp", "motogp"]]) {
    const league = config.leagues[leagueKey][0];
    const quota = new Quota(store.sportMeta(leagueKey), { dailyQuota: config.schedule.ocbDailyQuota, quotaReserve: 10 });
    const provider = motorsportProvider({ sport, league, key: config.ocBlacktopKey, quota, log, nationalities: leagueKey === "f1" ? f1Nationalities : undefined });
    schedulers.push(new CalendarScheduler({ provider, store, log, quota }));
  }
} else {
  log("no Orange Cat Blacktop key: Formula 1 via Jolpica, no MotoGP");
  schedulers.push(new CalendarScheduler({ provider: f1Provider(config.leagues.f1[0], log, store.sportMeta("f1")), store, log }));
}
{
  const meta = store.sportMeta("tennis");
  const cfg = { ...config.schedule, liveIntervalSeconds: config.schedule.liveIntervalSeconds.tennis ?? config.schedule.liveIntervalSeconds.default };
  const quota = new Quota(meta, cfg);
  schedulers.push(new TeamSportScheduler({ provider: tennisProvider({ key: config.liveTennisKey, quota, meta, tennis: config.tennis, log }), store, cfg, log }));
}

const photos = new PhotoResolver({ store, key: config.theSportsDbKey, log });
const images = new ImageMirror({ dir: join(config.cacheDir, "images"), publicBase: config.publicBase, log });
const limits = Object.fromEntries(schedulers.filter((s) => s.quota).map((s) => [s.p.sport, s.quota.dailyQuota]));
limits.photos = 1000; // a soft daily line for the health page, well under the paid key's rate
limits.footballBackup = 100; // API-Sports' free plan, for the Brasileirão's live numbers
limits.rugbyFixtures = config.schedule.sportsDbDailyQuota;
const backup = new LiveBackup({ key: config.apiSportsKey, meta: store.sportMeta("footballBackup"), log });
const details = new EventDetails({ key: config.theSportsDbKey, store, log, backup });
// The test key "3" has no v2 access: without a real key the TV rows are skipped.
const broadcasts = new TvChannels({
  store,
  countries: config.broadcastCountries ?? [config.broadcastCountry ?? "FR"],
  key: config.theSportsDbKey === "3" ? "" : config.theSportsDbKey,
  rights: config.broadcastRights,
  cfg: config.schedule,
  log,
});
const appIcons = new AppIcons({ table: config.channelApps, store, log });
// How the app is used, in totals, for every copy of it (docs/analytics.md).
const audience = new Audience({ dir: join(config.cacheDir, "audience"), log });
// Kickoff reminders for the phones that ask (reminders.js), once the push key is in place.
const pushKey = readPushKey(PUSH.keyDir);
if (!pushKey) log(`no push key in ${PUSH.keyDir}: reminders are kept, none is sent`);
const reminders = new Reminders({
  file: join(config.cacheDir, "reminders.json"),
  events: () => store.all(),
  broadcastsFor: (e) => broadcasts.for(e),
  push: pushKey && apnsSender({ key: pushKey, teamId: PUSH.teamId, topic: PUSH.topic, log }),
  log,
});
const app = createApp({ store, config, photos, images, details, broadcasts, appIcons, audience, reminders, activeSports: schedulers.map((s) => s.p.sport), limits, log });
// Its page, on a port the tunnel never reaches: Tailscale's serve puts it on the tailnet alone.
const nameOf = (key) => {
  const [sport, id] = key.split(":");
  return config.leagues[sport]?.find((l) => String(l.id) === id)?.name ?? key;
};
const audiencePort = Number(process.env.TVSCORES_AUDIENCE_PORT || 8789);
const credentials = amplitudeCredentials();
// Apple's downloads, through the repository's App Store Connect client and the Admin key (docs/release.md).
process.env.ASC_ENV ??= ADMIN_ENV;
const { asc } = await import("../../scripts/asc.mjs");
const apple = appleDownloads({ dir: join(config.cacheDir, "audience"), asc, log });
// Amplitude's totals, and who comes back with Julien left out (amplitude-people.js).
const said = credentials && amplitudeReader(credentials);
const returning = credentials && amplitudePeople(credentials);
const amplitude = said && (async () => ({ ...(await said()), people: await returning().catch((err) => log(`amplitude people: ${err.message}`)) }));
const audiencePage = createAudienceServer(audience, { nameOf, amplitude, apple });
audiencePage.listen(audiencePort, "127.0.0.1", () => log(`audience page on http://127.0.0.1:${audiencePort}`));
// A promise nobody caught is a bug to read about in the journal, not a reason for every television to lose us.
process.on("unhandledRejection", (err) => log(`unhandled rejection: ${err?.stack || err}`));
app.listen(config.port, config.host, () => {
  log(`tvscores proxy listening on http://${config.host}:${config.port} (prefix ${config.pathPrefix || "none"})`);
  for (const s of schedulers) s.start();
  setTimeout(() => photos.start(), 15000); // after the first fetches land
  setTimeout(() => images.startWarming(), 25000); // after the board has named its images
  appIcons.start(); // after the schedules, like the TV channels; nothing is asked unless an icon is due
  setTimeout(() => broadcasts.start(), 60000); // after the schedules' first pass
  setInterval(() => images.prune(), 12 * 3600e3).unref?.();
  reminders.start();
});

for (const sig of ["SIGINT", "SIGTERM"]) {
  process.on(sig, () => {
    for (const s of schedulers) s.stop();
    photos.stop();
    images.stop();
    broadcasts.stop();
    appIcons.stop();
    reminders.stop();
    store.save();
    audience.save();
    audiencePage.close();
    app.close(() => process.exit(0));
  });
}
