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
 *   1.3.69 visual refresh (one neutral grey ramp, one 8pt rhythm, aligned page
 *          column), offline licence gating for sync and appearance, and a clean
 *          first run (no pre-filled WebDAV address, no example lists)
 */
export const APP_VERSION = '1.3.69';
