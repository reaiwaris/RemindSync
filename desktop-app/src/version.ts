/**
 * Shown in Settings → About and in the self-check header, and reported by the
 * console diagnostics API.
 *
 * Bump on every user-visible change so a bug report can state which build it came
 * from:
 *   1.1.0  fixed upload encryption in the browser (NaN envelope header)
 *   1.2.0  reliable updates (version in the worker URL, update prompt, one-click
 *          force reload) plus the pending-count and body-type fixes
 *   1.3.0  the vault gets a home in Settings: the state of the vault, and a way
 *          to join the one that already lives on the drive — so a phone that
 *          made the vault can be answered on the computer
 *   1.3.84 visual refresh (one neutral grey ramp, one 8pt rhythm, aligned page
 *          column), offline licence gating for sync and appearance, and a clean
 *          first run (no pre-filled WebDAV address, no example lists)
 *   1.3.85 the phone owns the sync key: the desktop only pastes it, with no
 *          create / view-recovery-code path, and the sync row is just
 *          sync-now / test / save
 *   1.3.86 the saved-key state is visible: a line saying this computer already
 *          holds the key, plus a «Forget this key» button
 *   1.3.87 no onboarding page: the local vault is built in the background and
 *          the app opens straight away
 *   1.3.88 the desktop has no passphrase of its own: paste the twelve words
 *          from the phone and press Save — nothing else to fill in
 *   1.3.89 the desktop never writes vault.bin any more: a drive holding a
 *          different key is reported instead of overwritten, and the twelve
 *          words stay in the settings field after a restart
 *   1.3.90 a new task with a due time gets a five-minute reminder by default,
 *          and the reminder picker reflects what is actually set
 *   1.3.91 AI drafts with no title are dropped, like the phone already did
 */
export const APP_VERSION = '1.3.91';
