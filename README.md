<div align="center">

<img src="desktop-app/public/icons/icon-512.png" width="112" height="112" alt="RemindSync">

# RemindSync

**Offline-first to-do and reminders.** Your data stays on your own devices; when you want more than one device, it syncs through **your own WebDAV** — encrypted locally, so the server only ever sees ciphertext. There is no server run by the author, and no account to create.

[Website](https://reaiwaris.github.io/RemindSync/) · [Download](#download) · [Releases](https://github.com/reaiwaris/RemindSync/releases) · **English** | [简体中文](README.zh-CN.md)

</div>

---

## Why this one

**Works with no network.** Every read and write hits a local database. In airplane mode you can still add tasks, change due dates and browse the calendar. Sync is an extra, not a prerequisite.

**No sign-up, no login.** There is no account system and no cloud backend. On first launch you get exactly one onboarding list and one task — delete them and nothing is ever generated again.

**You hold the key.** The master key lives only on your devices. Your WebDAV folder holds `vault.bin`, `manifest.bin` and a pile of encrypted oplog files — no plaintext, and no real file names.

---

## Platforms

| Platform | Stack | Source | Version |
|---|---|---|---|
| Windows 10+ | Electron + Vite + React + TypeScript | [`desktop-app/`](desktop-app/) | 1.4.1 |
| Android 8.0+ | Flutter | [`app_flutter/`](app_flutter/) | 1.86.101 |
| iOS 15+ | Flutter | [`app_flutter/ios/`](app_flutter/ios/) | Shares the Android code, must be built on macOS |

---

## Download

All installers are on the [Releases](https://github.com/reaiwaris/RemindSync/releases) page.

| Platform | File |
|---|---|
| Android | [`RemindSync-1.86.101-android.apk`](https://github.com/reaiwaris/RemindSync/releases/download/v1.86.101/RemindSync-1.86.101-android.apk) |
| Windows | [`RemindSync-1.4.1-win-x64.zip`](https://github.com/reaiwaris/RemindSync/releases/download/v1.4.1/RemindSync-1.4.1-win-x64.zip) |

**In-browser demo** (the desktop interface, data stays in your browser only; reminders use browser notifications): <https://reaiwaris.github.io/RemindSync/remindsync/app/>

**Windows**: unzip anywhere, then run `RemindSync.exe` inside the folder. No installer, no admin rights, no registry entries — delete the folder to uninstall.

**Android**: sideload the APK (allow "install unknown apps" once). The current build is signed with a debug key, so uninstalling it also wipes its local database — export an .ics calendar first if you care about the data.

**iOS**: the Xcode project is in the repo, but an `.ipa` can only be produced on macOS. See [`app_flutter/docs/ios-交付说明.md`](app_flutter/docs/ios-交付说明.md) or run `app_flutter/tool/build_ios.sh`.

---

## Quick start: get your data onto WebDAV

A brand new device with an empty WebDAV folder — follow this order. **The key is only ever created on the phone.**

1. **On the phone**: Settings → Sync, fill in **WebDAV URL / account / app password / folder**
2. Tap **Set master passphrase**, pick something at least 8 characters you will remember
3. Save → tap **Sync now**
   - This is what creates `vault.bin` on the server and shows you a **12-word recovery phrase**
   - Write the 12 words down and keep them offline (masked by default; tap reveal, tap copy)
4. **On the desktop**: Settings → Sync, same WebDAV values, paste the 12 words into **Sync key**, save

> **Don't reverse the order.** The phone must run "Sync now" once before `vault.bin` exists;
> otherwise the desktop app has nothing to find.

Both the passphrase and the 12 words open the same data — `vault.bin` carries two wrappers, one per method. The passphrase is the convenient one; **the 12 words are the only way back if you forget it**.

---

## Connecting devices

1. On both devices open **Settings → Sync** and fill in the same WebDAV URL, account, app password and folder
2. In **Sync key**, paste either **the 12 words from another device** or **the master passphrase**
3. Save, then tap **Sync now**

Only the first device creates anything. Every additional device just needs the 12 words (or the passphrase). This works phone↔phone as well as phone↔desktop.

| Situation | What to do |
|---|---|
| One device, empty WebDAV folder | Follow the quick start above on the phone |
| Second device, data already on the server | Fill in WebDAV, paste the 12 words or passphrase, save |
| Forgot the passphrase, still have the 12 words | Paste the 12 words |
| Forgot both, but one phone is still unlocked | On that phone: Settings → Sync → **Regenerate 12 words**, then use those |
| Lost everything and no device is unlocked | **The data is unrecoverable.** The key exists only on your devices |

---

## Features

### Tasks and reminders

- One-off and repeating tasks: daily / weekdays / weekly / monthly / yearly
- Repeating tasks are completed per day; a missed occurrence stays in **Overdue** until the day rolls over (the calendar keeps the record)
- Reminders lead time: 5 min / 30 min / 1 h / 1 day / custom
- System notifications (Windows Action Center, Android notification shade) with optional sound; anything critical can use a **strong alert** (wake screen + full-screen popup)
- Overdue gets its own group; four priority levels
- Lists, tags, search, calendar view, dashboard
- Deleting a repeating task lets you pick **just this occurrence** or **the whole series**
- Deleted items go to **Recently deleted** for a day, fully restorable

### Parse a sentence into a task

Type one line and the app pulls out **due time, tags, priority, repeat rule and reminder lead time**, painting what it recognised as grey rounded chips (and stripping them from the title).

| You type | It reads |
|---|---|
| `tomorrow at 9am meeting` | Tomorrow 09:00 · title "meeting" |
| `in 2 hours pick up parcel` | Now + 2 hours |
| `in half an hour tea` | Now + 30 minutes |
| `every Wednesday standup` | Weekly on Wednesday |
| `groceries #home #supermarket` | Tags "home", "supermarket" |
| `urgent! redo the proposal` | Priority high |
| `remind me 10 minutes early` | Lead time 10 minutes |

It runs **entirely on the device**: no network request, no cloud model — just local regular expressions and date arithmetic. Results appear as you type.

When it isn't sure, it leaves the text alone. Guessing a wrong deadline is worse than having none: `stretch 20 minutes` is treated as a task that takes 20 minutes, not as one due in 20 minutes; idioms like "three days running" and "utterly satisfied" are not parsed as times.

### Voice and AI intake (optional, off by default)

Settings → **AI intake** swaps the plain "＋" sheet for a panel with **recording / photo / camera / file / paste-link / typing**.

- Works with any **OpenAI-compatible** endpoint (OpenAI, DeepSeek, Moonshot, Qwen…): base URL, API key and model all live in one card
- Stop talking and after 1.2 s it is sent for parsing — no "recognise" button
- If the clipboard holds a URL, the app **downloads the page and extracts the body text** first; the model has no internet access, so handing it a raw URL only produces guesses
- Results land in a **review sheet**: edit titles, times and priorities, uncheck what you don't want, then tap **Add N items**. **AI never writes to the database directly**
- The API key stays on that device and is **not synced** through WebDAV

| Question | Answer |
|---|---|
| Who receives the content? | Only the endpoint you configured, straight from your device |
| Can the author see it? | No. There is no server on the author's side |
| Is audio uploaded? | The app never uploads audio; Android 12+ prefers **on-device recognition**, and the UI says so when the system service is used instead |

### Appearance, languages, onboarding

- Theme: system / light / dark; five accent colours; compact / standard / relaxed density
- English, 简体中文, 繁體中文, 日本語, Español, Français, Deutsch — every string, manual, privacy notice and disclaimer is fully translated (enforced by `test/i18n_coverage_test.dart`)
- A 6-page onboarding on first launch, replayable from Settings → About

---

## How sync works

Both clients are **event-driven with a cheap check**, not a full poll on a timer.

| Trigger | Behaviour |
|---|---|
| Local change (add / edit / delete) | 30 s debounce, one round per burst |
| "Sync now" / pull to refresh / tray menu | Immediate |
| Cheap check every 8 minutes (default on) | Index only |
| First unlock, network comes back | One catch-up round |

The cheap check sends **one request**:

```
GET manifest.bin
  unchanged → stop, no other request
  changed   → run a full sync round
```

- Runs in foreground, background and while locked, as long as the process is alive
- On rate limiting (503 / 429) it enters a 30-minute cooldown and sends nothing at all
- If a round is already running, the check is skipped and the timer restarts afterwards

In practice: **another device's changes show up within 8 minutes** without touching anything.

**Honest limitations.** Android 12+ freezes cached apps roughly 10 minutes after they go to the background, which stops every timer — no permission can prevent it. So sync continues while the app is alive, and stops once the system freezes or you swipe it away, until you reopen it. Windows has no such freezer. Steady state is about **180 requests/day** (the old 1–4 minute full poll was ~1740).

---

## Free vs. licensed

| Capability | Free | Needs a licence |
|---|---|---|
| Local tasks, reminders, calendar, search, backup, recently deleted | ✅ | |
| Themes and languages | ✅ | |
| Cloud sync (WebDAV) | | ✅ |
| Appearance customisation (accent, density, background) | | ✅ |
| Strong alerts | | ✅ (falls back to a normal notification, still rings) |
| Trial | **3 days of everything** | |

After the trial without a licence: appearance falls back to defaults (your choices are kept), the sync entry point is hidden, and the licence page explains what stopped working, what still works and that no data was lost.

Licence codes are **offline**: Ed25519 signatures verified locally against a public key baked into the app. No network call, no device counting, no reporting. One-time purchase, no subscription.

---

## Permissions (Android)

Everything lives in **Settings → Permissions** — nine entries, each showing live state, tapping jumps straight to the matching system page.

| Permission | Why |
|---|---|
| Notifications | Reminders can only appear if this is on |
| Exact alarms | Reminders fire on time (Android 12+) |
| Full-screen intents | Strong alerts can fill the lock screen (Android 14+) |
| Display over other apps | Alerts can appear while the app is in the background |
| Ignore battery optimisation | **Otherwise the system freezes background sync** |
| Unrestricted background | Some OEM battery policies need this too |
| Lock in recents | Keeps the process alive when the system cleans up |
| Accessibility | Reads text you **copy** and offers it as a task |
| Autostart | Survives a reboot on some Chinese ROMs |

Microphone is requested **on demand** only, when AI intake starts recording; denying it breaks nothing else.

---

## Privacy

- **Encryption**: XChaCha20-Poly1305; subkeys derived from the master key, file names derived with HMAC — the server sees neither plaintext nor real names
- **The master key never leaves your devices**: forget the recovery phrase and have no unlocked device, and the data is gone
- **Backup**: export a standard `.ics` calendar from Settings → Backup & restore (contains **no keys**)
- **AI keys** follow the same rule: device-local, never synced
- **No telemetry**: no analytics, no tracking, no device reporting

---

## Repository layout

```
RemindSync/
├── app_flutter/      mobile (Flutter) — Android + iOS
├── desktop-app/      desktop (Electron + Vite + React + TypeScript)
├── README.md         English
├── README.zh-CN.md   简体中文
├── LICENSE
└── LICENSE.zh.md
```

The website is a plain static page (no build step, no external CDN) served from the `gh-pages` branch, so it never clutters this branch.

---

## Build from source

### Desktop

```bash
cd desktop-app
npm install
npm run check      # type check
npm test           # vitest
npm run build      # vite build
node scripts/package-desktop.mjs   # produces 安装包/Windows/RemindSync-<version>-win-x64
```

Launch flags: `--hidden` / `--silent` start silently (used by autostart).

### Mobile

```bash
cd app_flutter
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

Toolchain verified here: **Gradle 9.2.0 + AGP 9.0.0**. Change either and re-verify separately.

### Signing licence codes (private key is not in the repo)

```bash
cd desktop-app
node tools/gen-license-keys.mjs                                  # first run: generate a key pair
node tools/issue-license.mjs --count 50 --out out/codes.txt \
     --csv out/ledger.csv [--max-devices 10] [--email you@example.com]
```

---

## Architecture

| Layer | Tech | Size | Notes |
|---|---|---|---|
| UI `ui/` | Flutter widgets | 24 files / ~18,700 lines | Never touches platform APIs |
| Data `data/` `model/` | Dart | 26 files / ~3,800 lines | Storage, reminder service, licensing, bridges |
| Sync `sync/` | Dart | 9 files / ~2,960 lines | WebDAV + CRDT + encrypted vault |
| Crypto `crypto/` `crdt/` | Dart | 6 files / ~830 lines | Envelope encryption, key derivation, recovery phrase, HLC merge |
| i18n `l10n/` | Dart | 7 files / ~5,260 lines | Eight languages plus long-form translations |
| Native `android/` | Kotlin | 12 files / 2,521 lines | Nine MethodChannels |

**Sync, crypto and CRDT are pure Dart** — no platform-specific code — which is what makes iOS (and HarmonyOS) cheap to add.

Nine MethodChannels connect the native shells:

| Channel | Responsibility |
|---|---|
| `app.remindsync/widgets` | Home-screen widgets: write snapshots, trigger repaint |
| `app.remindsync/quickadd` | Floating quick-add + accessibility listener for "copy" |
| `app.remindsync/reminder` | Strong alerts: exact alarms, full-screen intents, heavy vibration |
| `app.remindsync/permissions` | Nine permissions: read state, jump to settings |
| `app.remindsync/apk` | In-app update: download path, launch the installer |
| `app.remindsync/url` | Open external links |
| `app.remindsync/strong` | Lock-screen alert page callback |
| `app.remindsync/settings` | Open system settings (iOS) |

Capability differences live in one file and the UI hides what does not exist rather than drawing dead buttons:

| Capability | Android | iOS |
|---|---|---|
| Core (tasks / lists / calendar / search / reminders / sync / backup / 8 languages) | ✅ | ✅ |
| Strong alerts (wake + full screen) | ✅ | ❌ needs the Time Sensitive entitlement |
| Nine-permission page | ✅ | ❌ no per-permission management |
| In-app APK update | ✅ | ❌ App Store only |
| Cross-app clipboard listener | ✅ | ❌ not allowed |
| Home-screen widgets | ✅ AppWidget | ❌ needs WidgetKit |
| Fixed-interval background polling | ✅ | ❌ system decides the cadence |

Full file-by-file map: [`app_flutter/docs/安卓端框架总览.md`](app_flutter/docs/安卓端框架总览.md).

---

## Sync protocol

Identical on both clients:

```
vault.bin             two wrappers of the master key (passphrase / 12-word phrase), plaintext JSON
manifest.bin          { version, deviceId, deviceName, oplogIndex, updatedAt }
oplog/<hash>.bin      one file per operation (encrypted)
snapshot/<id>         compacted history (encrypted)
```

- File name: first 26 base32 chars of `HMAC(nameKey, logical path)` + `.bin`
- Envelope: `version(1) | flags(1) | nonce(24) | ciphertext | tag(16)`
- Subkeys: `crypto_kdf_derive_from_key(32, id, context, masterKey)` with contexts `rs-conte` / `rs-fname` / `rs-devic`
- Every document field carries an HLC timestamp; deletions are tombstones

---

## FAQ

**Reminders don't fire.** Enable notifications and exact alarms, and exempt the app from battery optimisation. On desktop make sure the tray process is running and Focus Assist is not blocking notifications.

**Where did "create sync key / show recovery phrase" go on desktop?** Removed on purpose. The 12 words and passphrase are generated on the phone only: Settings → Sync → Regenerate 12 words. The desktop app just takes them as input.

**Moving to a new computer?** Fill in the WebDAV URL and folder, paste the 12 words (or passphrase) into Sync key, save.

**WebDAV returns 503.** Rate limited. The client backs off for 30 minutes; try a manual sync later.

**Sync returns 401.** Wrong account, password or app password. Use an **app-specific password** generated by your WebDAV provider, not your login password. Some providers want the full email as the account name, others just the prefix.

**No window after boot?** Expected. Autostart starts silently into the tray; sync and reminders keep running. Click the tray icon to open it.

---

## Contributing

- Bugs and ideas: [open an issue](https://github.com/reaiwaris/RemindSync/issues)
- Run the checks before sending code: `npm run check && npm test` or `flutter analyze && flutter test`
- Translations are welcome, but all eight languages must be complete — English is not accepted as a placeholder

---

## Licence and scope

**Code**: [GNU AGPL-3.0](LICENSE). Free to use, modify and redistribute; if you run a modified version as a network service you must publish the modified source. A Chinese summary is in [LICENSE.zh.md](LICENSE.zh.md). Closed-source commercial use requires a separate commercial licence.

| What you want to do | What you need |
|---|---|
| Use it, modify it | Go ahead, under AGPL-3.0 |
| Redistribute your changes | Fine; ship the licence and the source |
| Run it as a network service | Fine, but the **modified** source must be published (AGPL §13) |
| Closed-source commercial use | Buy a commercial licence; it runs alongside AGPL and does not change the upstream licence |

**Licence codes** grant a right of use only — no copyright transfer. Verification is entirely local: no network calls, no device reporting, and nothing stops working if a server disappears.

**Data and responsibility**: your data lives on your devices and **your own WebDAV**. The author runs no server and therefore cannot view, back up, restore or recover anything. Losing the sync key means losing synced data — write the 12 words down and export .ics backups regularly. **Back up anything important.**

**Compliance**: this project operates no server and provides no public internet information service; installers are distributed through third-party platforms that hold the required filings. The WebDAV server you configure is **yours** — any ICP filing obligations in mainland China are yours as the operator.

The "RemindSync" name, icon and interface design remain the author's copyright. Keep the attribution and licence notice when quoting, screenshotting or redistributing.

> None of the above is legal advice. Consult a professional for compliance or commercial decisions.
