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
2. Settings → Appearance: bottom bar style, corner radius (0–20, default 8), density,
   week start, animations, haptics and the four priority colours.
3. Text size follows the system setting.

7. Language
Settings → Language: 简体中文 / English / follow system. Switching takes effect
immediately and survives a restart. The desktop offers the same three choices.

8. Home-screen widget (Android)
1. Long-press the home screen → widgets → RemindSync; 1×4, 4×2 and 4×4 are available.
2. The 1×4 shows the next thing; the 4×2 shows one card plus two counts; the 4×4
   shows overdue, today and the next three.
3. The widget refreshes when data changes, and at least every 30 minutes.

9. Backup and migration
1. Settings → Backup & restore → Export writes every task as JSON you can copy
   anywhere; Import pastes it back.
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
Applies to: phone 1.10.x / desktop 1.3.x
Last updated: 2026-10-23

In one sentence: there is no server, and your tasks never pass through a third
party.

1. What is stored, and where
- Tasks, tags, reminders and settings live in a local SQLite database inside this
  app's private folder.
- The sync key lives in the same private folder and is never uploaded.
- Nothing else is collected: no analytics, no crash reporting, no device
  fingerprinting, no advertising identifiers.

2. What leaves the device
- Only when you configure sync: encrypted operations are written to the WebDAV
  folder you chose.
- Encryption happens on the device (AES-GCM with a key derived from your sync key),
  so the drive provider only sees opaque files.
- File names are derived too, so even the folder listing reveals nothing about your
  tasks.

3. Which permissions are used, and why
- Notifications: reminders.
- Alarms & reminders: reminders arrive on time.
- Full-screen notification / overlay: a strong reminder can take over the screen.
- Vibration: reminder and haptic feedback (the latter can be turned off).
- Microphone (voice input, if you use it): recognised on the device by the system
  speech service; no audio is uploaded by the app.
- Accessibility service (optional, only after you enable it in Settings →
  Permissions): only the text you copy is taken from the copy event to suggest a
  task; input fields in other apps are never read.
- Clipboard: read once when the app comes to the foreground and only asks when the
  content changed. Saved only when you tap Add, never sent.

4. Your control
- Disconnect sync, clear the sync key, or export everything as JSON at any time.
- Removing a device from the list only stops it showing there; it does not revoke
  the key. To really cut it off, generate a new sync key — older devices can no
  longer decrypt new data.
""";
