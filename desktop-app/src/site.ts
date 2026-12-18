/**
 * Public static build ("site" mode, deployed to GitHub Pages).
 *
 * There is no local relay and no desktop bridge there, so WebDAV has to be
 * reached directly (the network provider must send CORS headers), and the page
 * notifies through the browser's Notification API. Reminders only fire while
 * the page or its service worker is alive — the honest web-platform limit.
 */
import { isNativeApp } from './native';

export const isStaticSite = import.meta.env.MODE === 'site';

/** Default WebDAV transport for a new configuration. */
export function defaultDavMode(): 'relay' | 'direct' {
  return isNativeApp() || isStaticSite ? 'direct' : 'relay';
}
