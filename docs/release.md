# Release and TestFlight

No Mac is involved. A GitHub Actions macOS runner archives the app and hands
it to App Store Connect.

Signing is **manual**. Xcode's cloud signing (`-allowProvisioningUpdates`) was
tried first and Apple refused it with "Cloud signing permission error": that
path needs an API key with the Admin role, and ours is App Manager. The same
App Manager key can create the signing assets through the API directly, so the
distribution certificate and the App Store profile were minted once and stored
as repository secrets.

The profile goes to the app targets alone (2026-11-14): `app/project.yml`
gives their Release configuration `PROVISIONING_PROFILE_SPECIFIER:
$(TVSCORES_PROFILE)` with manual signing, and the workflow passes
`TVSCORES_PROFILE`. Passed as `PROVISIONING_PROFILE_SPECIFIER` on the
xcodebuild command line, as builds up to 49 did, it would reach every target,
and the Swift packages Amplitude brings (`docs/analytics.md`) build resource
bundles that take no profile: Xcode stops with "does not support provisioning
profiles".

## Apple side (already done)

| Item | Value |
| --- | --- |
| Team ID | `BNZ6TK345E` |
| Bundle ID | `com.julienmalige.tvscores` |
| App ID (App Store Connect) | `6811973076`, SKU `tvscores` |
| API key | `72PN8L6U72`, role App Manager |
| Admin API key | `H9K3P6K7JM` (2026-11-05), the VPS's key for any project there, used as `ASC_ENV=~/.config/secrets/asc-admin.env`; not in GitHub. TV Scores uses it for the analytics reports, which an App Manager key cannot read |
| Analytics reports | ongoing request `2d5f6086-cc3f-4e67-bf83-5316fdbe2f70` (2026-11-05): Apple's daily reports, among them App Downloads, App Store Installation and Deletion, App Sessions and App Store Discovery and Engagement, the first a day or two after the request |
| Issuer ID | `69a6de7c-7178-47e3-e053-5b8c7c11a4d1` |
| Internal TestFlight group | `Internal`, account holder added as tester |
| Distribution certificate | `TLAS59R725`, expires 2027-09-14 |
| Provisioning profile | `TV Scores tvOS App Store 4` (`MMPUSWXM24`), expires 2027-09-14 — minted 2026-12-13 with User Management, iCloud (the key-value store My Teams keeps the followed sides in) and Push Notifications; the workflow reads it from Apple by name. `TV Scores tvOS App Store 3` (`UF79A92DJ4`, 2026-11-15, builds 53 to 73) went invalid when Push Notifications was added to the App ID, as `TV Scores tvOS App Store 2` (`3YA4WZL5X6`, 2026-09-19, builds 19 to 52) did when iCloud was |
| iPhone and iPad profile | `TV Scores iOS App Store 3` (`424327VVR4`), expires 2027-09-14 — minted 2026-12-13 with iCloud and Push Notifications (`aps-environment` production, for the kickoff reminders), on the same certificate and bundle id (`UNIVERSAL`); the workflow reads it from Apple by name with its key. `TV Scores iOS App Store 2` (`D67T24ZRBD`, 2026-11-15, builds 54 to 74) and `TV Scores iOS App Store` (`L928T77N6Y`, 2026-11-12, builds 50 to 53) went invalid with the App ID's changes |
| Push key | for the kickoff reminders (2026-12-13): an APNs key made by Julien on developer.apple.com (team-scoped, sandbox and production), `AuthKey_<KEY ID>.p8` in `~/.config/tvscores/apns/` on the VPS (mode 600), read by the proxy (`proxy/src/apns.js`); not in GitHub, never committed. The App ID has the Push Notifications capability since the same day |

The App Manager key's `.p8` lives only in `~/.config/tvscores/` on the VPS
(mode 600) and in GitHub Actions secrets, the Admin key's only in
`~/.config/secrets/` on the VPS. Neither is ever committed; `.gitignore` blocks
`*.p8`.

## GitHub secrets

`ASC_KEY_P8`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_TEAM_ID` authenticate the
upload. `DIST_P12_BASE64` and `DIST_P12_PASSWORD` carry the
signing certificate (`DIST_PROFILE_BASE64`, the television's profile up to
build 52, is no longer read); the workflow imports them into a throwaway keychain that it
deletes afterwards. Copies live on the VPS in `~/.config/tvscores/` as
`dist.p12`, `dist.p12.password` and `dist.key`; `dist.mobileprovision` there is
the television's profile up to build 52, invalid since iCloud was added to
the App ID (2026-11-15), and the `DIST_PROFILE_BASE64` secret, its copy, is
read no more.

## Renewing the certificate or the profile

Both expire on 2027-09-14. To mint new ones, without a Mac:

```sh
openssl req -new -newkey rsa:2048 -nodes -keyout dist.key -out dist.csr \
  -subj "/CN=TV Scores Distribution/C=BR"
node scripts/asc.mjs get /v1/certificates      # see what exists first
```

Then POST the CSR to `/v1/certificates` with `certificateType: DISTRIBUTION`,
POST a `/v1/profiles` of type `TVOS_APP_STORE` bound to the bundle id and that
certificate, convert the returned certificate to a `.p12` with the private key,
and replace the three `DIST_*` secrets. A team may hold only a few distribution
certificates at once, so revoke the old one when it is no longer referenced.

## Shipping a build

Run the **TestFlight** workflow from the Actions tab, or:

```sh
gh workflow run testflight.yml --repo JulienMalige/tvscores                  # the Apple TV's
gh workflow run testflight.yml --repo JulienMalige/tvscores -f platform=ios  # iPhone and iPad's
```

The iPhone and iPad app needs iOS added to TV Scores in App Store Connect
first (one app record for both, `docs/iphone.md`). Its build leaves the
changelog's Unreleased section open, so the television's next build sends the
same notes and closes the section.

The job finishes by waiting for Apple to process the build, giving it the top
section of `CHANGELOG.md` as its "What to Test" note, adding it to the
`Internal` group, and renaming that `## Unreleased` heading to the build that
just took it. Leaving it open sent the same note to two builds in a row before
the job did this itself. So the only thing to do by hand before a release is
write the entry.

**The store build** is the one to submit to Apple for review:

```sh
gh workflow run testflight.yml --repo JulienMalige/tvscores -f store=true
```

It is an ordinary TestFlight build with `TVScoresEdition` = `store` in its
Info.plist (`app/Sources/Services/Edition.swift`): Settings has no Debug section
(Open apps) and the trace is never posted, so App Privacy has no diagnostics to
declare. Every other build is a tester's and keeps both. The line is drawn at
build time because nothing at run time tells a reviewer from a tester: App
Review runs a build in StoreKit's sandbox, as TestFlight does. Install the store
build from TestFlight and check Settings before submitting it. The job fails if
the archived Info.plist does not carry the edition it was asked for.

The build number is the workflow run number, so every run is unique. The
marketing version comes from `MARKETING_VERSION` in `app/project.yml`; bump it
there for a new version, and the changelog heading the job writes follows it.
Processing in App Store Connect takes a few minutes, after which the build
appears in TestFlight for the `Internal` group and can be installed on the
Apple TV from the TestFlight app.

## Talking to App Store Connect from the shell

`scripts/asc.mjs` signs the ES256 JWT itself and has no dependencies. It reads
`~/.config/tvscores/asc.env`, or `ASC_KEY_P8` from the environment in CI.

```sh
node scripts/asc.mjs whoami            # team id, bundle ids, apps
node scripts/asc.mjs get /v1/apps/6811973076/builds
```

## Brand assets

`scripts/make-brand-assets.py` regenerates `app/Resources/Assets.xcassets`:
the layered tvOS app icon (400x240 and 1280x768) and the top shelf images
(1920x720 and 2320x720). The mark is drawn as geometry, so it needs no font
and no licensed artwork. Layers are split back, middle, front for the tvOS
parallax effect.
