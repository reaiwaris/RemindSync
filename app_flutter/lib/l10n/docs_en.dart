/// 使用手册与隐私说明的英文版。
///
/// 这两份是长文档，不适合逐句塞进词条表（一句一个 key 会失去段落结构）；
/// 所以整篇各存一份英文，`tr()` 之外的文档入口按语言挑。
const String manualEn = r"""
RemindSync User Guide
Applies to: phone 1.10.x / desktop 1.3.x
Last updated: 2026-10-23

1. Adding a task
1. Phone: tap the + at the bottom right and type one sentence.
   "hand in the proposal tomorrow at 3pm" is parsed into title, time and reminder
   in Chinese; in English, set the time with the When field.
2. The tools under the input refine it: reminders, repeat, time, full editor.
3. Desktop: the + in the header, or Ctrl+Shift+K for quick add.
4. Clipboard: copy a line (or a multi-line chat excerpt) and the app offers to
   turn it into a task when you come back to it. With the accessibility service
   enabled in Settings → Permissions, copying in other apps also pops a quick-add
   card. The first line becomes the title, the rest the note; no time is fine
   (defaults to one hour later).
5. AI smart capture (optional, off by default): under Settings → AI smart capture
   set "How to add" to "AI smart capture", then fill in the endpoint, API key and
   model (any OpenAI-compatible service works), tap Save and optionally "Test
   connection". From then on the + opens a "Smart capture" sheet that **starts
   recording right away** (a waveform moves below the button) — tap the round
   button to stop. Four more ways in sit below the text box: **from a photo, take a
   photo, from a file, paste a link**. The last one is not just a paste: if the
   clipboard holds a web address, the app **fetches that page**, pulls out the text
   and works from it — a bare URL would only make the model guess. You can also just
   type; a text file's contents are added to the text automatically. **There is no
   button to press:** once you stop talking or typing for a moment, the content goes
   off to the AI by itself. The review page then comes up: go through the items, edit
   them, untick what you do not want, and only "Add N items" writes them to your list.
   The AI also decides how much each task matters: priority, whether it needs a
   strong (full-screen) reminder, and how early to warn you — "be at the airport
   two hours early" becomes a two-hour lead. Both are shown on the review page and
   can be changed with one tap.
6. The endpoint and key stay on this phone and are never synced to your drive, so
   on a new device you fill them in again. Speech prefers on-device recognition
   (the interface says "On-device recognition, no network"); when only the system
   recogniser is available, the audio may be handled by the system speech service,
   and the interface says so. If the phone has no speech recogniser installed at
   all, the sheet says so and keeps the other inputs — typo-free capture still
   works, only the microphone is missing.

2. Completing, editing, deleting
1. Phone: tap the circle on the left of a card to complete; tap the body to edit.
2. Desktop: the square check on the right completes; hover for edit and delete.
   Completed items are struck through and dimmed.
3. Deleting cannot be undone, but completed tasks remain in Completed.
4. A repeating task can be deleted "only this time" — that day is skipped and the
   rest of the series stays.

3. Tags
1. Tags are plain text, so the same name never splits into duplicates.
2. Edit a task and add tags under Tags; tap a chip to remove it.
3. The tasks page filters by tag: the first chip is All, the rest are the tags in
   use. Search ignores the tag filter and looks everywhere.

4. Reminders
1. Pick a preset (on time / 5 min before / 1 hour before …) or type any number of
   minutes and tap Add. A task can have several reminders.
2. A strong reminder lights the screen and takes over full-screen.
3. Reminders ride on system alarms, so they fire even if the app is not running —
   unless the system's "Alarms & reminders" permission is denied.
4. On some Chinese ROMs also allow autostart, unrestricted battery and lock the app
   in recents. Settings → Permissions shows the live state of all nine permissions,
   and Settings → Notifications has "Test notification" to verify the channel.

5. Sync
1. Settings → Sync: device name, sync key, then the drive URL, account and app
   password.
2. The other device needs the same sync key. Data is encrypted before it leaves the
   phone, so the drive provider cannot read it.
3. Timing: local changes are pushed within about 1.5 s; the other side pulls within
   a minute. Rate limiting (like Jianguoyun's 503) pauses sync and retries later.
4. Each device name is one row under "Devices taking part"; removing a row does not
   revoke the key.

6. Appearance
1. Settings → Theme: light / dark / follow system. Choosing light or dark stops
   following the system; the choice is remembered.
2. Settings → Appearance: bottom bar style, corner radius (8–32, default 8), density,
   week start, animations, haptics and the four priority colours.
3. Text size follows the system setting.

7. Language
Settings → Language: 简体中文 / English / follow system. Switching takes effect
immediately and survives a restart. The desktop offers the same three choices.

8. Home-screen widget (Android)
1. Long-press the home screen → widgets → RemindSync; 1×4 and 4×2 are available.
2. The 1×4 shows the next thing; the 4×2 is a rounded list of up to two recent overdue
   tasks followed by today's tasks in time order, up to five rows. Its corners are
   adjustable from 8 to 24 px.
3. The widget refreshes when data changes, and at least every 30 minutes.

9. Backup and migration
1. Settings → Backup & restore → Export .ics writes tasks with a due time as a
   standard calendar file; Import picks a .ics file.
2. Moving to a new phone: enter the same sync key and sync once — simpler than
   import/export.

10. FAQ
1. A reminder is a few minutes late: the system did not grant "Alarms & reminders",
   so inexact alarms are batched.
2. Both sides say synced but see nothing: check that both use the same sync key and
   the same drive folder.
3. The widget says "open RemindSync once": the snapshot has not been written yet.
4. Strong reminders only arrive as banners while the phone is unlocked: full-screen
   permission is missing, or the system downgrades it while you are using the phone.
""";

const String privacyEn = r"""
RemindSync Privacy
Applies to: phone 1.85.x / desktop 1.3.x
Last updated: 2026-11-12

In one sentence: there is no server, and your tasks never pass through a third
party.

1. What is stored, and where
- Tasks, tags, reminders and settings live in a local SQLite database inside this
  app's private folder.
- The sync key lives in the same private folder and is never uploaded.
- The license code is verified offline, on your device: no device identifier, no
  activation count, no network request, nothing leaves the phone.
- Nothing else is collected: no analytics, no crash reporting, no device
  fingerprinting, no advertising identifiers.

2. What leaves the device
- Only when you configure sync: encrypted operations are written to the WebDAV
  folder you chose.
- Encryption happens on the device (AES-GCM with a key derived from your sync key),
  so the drive provider only sees opaque files.
- File names are derived too, so even the folder listing reveals nothing about your
  tasks.

3. Who handles speech recognition
- Recording is done by the speech service built into Android. The app itself
  uploads no audio and keeps no recording.
- When your phone supports on-device (offline) recognition, the audio never
  leaves the phone and the interface says "On-device recognition, no network".
- When only the system recogniser is available, the audio may be handled by that
  system service — that step belongs to the system and its provider, not to this
  app. The interface says so; it never calls a network round trip "offline".
- **When system recognition cannot be used at all** (many phones ship without a
  recogniser), the app records a clip itself and sends it to the AI endpoint you
  entered (`/audio/transcriptions`) to be turned into text. The audio goes only
  from this phone to that address; the author never sees it. The temporary file
  is deleted as soon as the transcript comes back, so no recording is kept.
- The recognised text appears in the text box, and you decide what to do with it.

4. What AI smart capture sends out
- This is an optional feature, off by default. You fill in the endpoint, API key
  and model name yourself under Settings → AI smart capture (any OpenAI-compatible
  service works).
- When you stop talking or typing for a moment, the recognised text and the
  pictures or files you selected go **straight from the phone to the address you
  entered**. The author runs no server, never touches that content and never sees
  your key.
- The API key and endpoint live on this device only and are **never synced to
  your drive**: on a new device you fill them in again.
- What the endpoint returns is **never added to your list directly**: a review
  page comes up first, where you go through the items, edit them, untick what you
  do not want, and only then confirm.
- Files are picked through the system file picker, so no storage permission is
  needed; the app can read only the one file you chose.
- "Paste a link" is different: if the clipboard holds a web address, the app
  **downloads that page first**, strips scripts, styles and tags, and sends the
  text on to the endpoint you entered. That step contacts the site directly, so
  the site sees your IP; the content afterwards goes only to your own endpoint.
  When the link cannot be read, the app says so instead of handing a bare URL to
  the model to guess at.

5. Is any usage data collected
- No. No analytics, no crash reporting, no advertising SDK.
- The app goes online only while you use it: for sync, and for the two optional
  features described above (speech recognition, AI parsing).

6. Which permissions are used, and why
- Notifications: reminders.
- Alarms & reminders: reminders arrive on time.
- Full-screen notification / overlay: a strong reminder can take over the screen.
- Vibration: reminder and haptic feedback (the latter can be turned off).
- Microphone (optional): asked for only while recording in AI smart capture;
  declining it does not affect anything else.
- Accessibility service (optional, only after you enable it in Settings →
  Permissions): only the text you copy is taken from the copy event to suggest a
  task; input fields in other apps are never read.
- Clipboard: read once when the app comes to the foreground and only asks when the
  content changed. Saved only when you tap Add, never sent.

7. Your control
- Disconnect sync, clear the sync key, or export tasks as .ics at any time.
- AI smart capture can be switched off whenever you like: set "How to add" back
  to "Manual entry", or clear the endpoint and key.
- Removing a device from the list only stops it showing there; it does not revoke
  the key. To really cut it off, generate a new sync key — older devices can no
  longer decrypt new data.
""";

const String termsEn = r"""
RemindSync Terms & License
Applies to: phone 1.85.x / desktop 1.3.x
Last updated: 2026-11-09

In one sentence: this is the work of an independent developer. The code is open
source, and the licence ships inside the app.

1. Copyright and licence
- The source code is released under the GNU Affero General Public License v3.0
  (AGPL-3.0); LICENSE and LICENSE.zh.md are in the repository.
- AGPL-3.0 lets you use, modify and redistribute the software, including for
  commercial use. If you run a modified version as a network service, you must
  publish the source of that modified version.
- Closed-source commercial use, or commercial use without publishing your
  changes, requires a separate commercial licence. A commercial licence is a
  contract alongside AGPL-3.0; it does not change the upstream licence.
- The name "RemindSync", the icon and the interface design belong to the
  author. Keep the attribution and the licence notice when you quote, screenshot
  or redistribute.

2. The license code
- The license code grants the right to use this software. It does not transfer
  copyright and does not transfer any ownership.
- The code is verified offline, on your device: no network request, no device
  identifier, no activation counting, and nothing that could stop working if a
  server went down.
- One-off purchase, not a subscription. The same code works on your own devices.
- Refunds and after-sales follow the rules of the store you bought from
  (Afdian). Please check the device and the features you need before buying.
- A license is not an account: it provides no cloud service and stores nothing
  for you.

3. Data, backup and force majeure
- Your data stays on your device; when you sync, encrypted files are uploaded to
  your own drive account. The author runs no server and therefore cannot view,
  back up, restore or recover your data.
- Losing the sync key means losing the synced data. Write down the 12-word
  recovery phrase and export an .ics backup now and then.
- The author is not liable for loss of data.

4. Filing and responsibility
- The app runs no server and offers no public internet information service; the
  build is distributed through already-filed third-party platforms, so there is
  no ICP or App filing obligation on the author.
- The WebDAV address you enter is your own service. If it runs on a host and
  domain inside mainland China, the filing duties belong to you as the
  operator, not to the author.
- Third-party services (your drive, system notifications, speech recognition)
  behave and remain available at their own responsibility.

5. Disclaimer
- The software is provided "as is". To the fullest extent permitted by law, the
  author is not liable for any direct, indirect, incidental or consequential
  loss arising from the use of, or inability to use, the software.
- No guarantee that the software is entirely error-free, never interrupted, or
  fit for a particular purpose. Keep your own backups of anything important.
- The author is an independent developer; features and versions are the ones on
  the official release page.

6. Feedback and updates
- Questions, ideas and vulnerability reports go to the repository issues page.
  The source code, the licence and the changelog are on the repository front
  page.
""";
