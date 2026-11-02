/**
 * jsdom shims. Only the browser APIs the app genuinely uses, and only when the
 * environment lacks them (charts need ResizeObserver, the store watches
 * prefers-color-scheme, notifications are probed at boot).
 */

import { vi } from 'vitest';

if (typeof window !== 'undefined') {
  if (typeof window.matchMedia !== 'function') {
    Object.defineProperty(window, 'matchMedia', {
      writable: true,
      value: (query: string) => ({
        matches: false,
        media: query,
        onchange: null,
        addEventListener: vi.fn(),
        removeEventListener: vi.fn(),
        addListener: vi.fn(),
        removeListener: vi.fn(),
        dispatchEvent: vi.fn(),
      }),
    });
  }

  if (!('ResizeObserver' in window)) {
    class ResizeObserverStub {
      observe(): void {}
      unobserve(): void {}
      disconnect(): void {}
    }
    (window as unknown as { ResizeObserver: unknown }).ResizeObserver = ResizeObserverStub;
    (globalThis as unknown as { ResizeObserver: unknown }).ResizeObserver = ResizeObserverStub;
  }

  if (!('Notification' in window)) {
    class NotificationStub {
      static permission: NotificationPermission = 'default';
      static requestPermission = vi.fn(async () => 'granted' as NotificationPermission);
      constructor(
        public title: string,
        public options?: NotificationOptions,
      ) {}
    }
    (window as unknown as { Notification: unknown }).Notification = NotificationStub;
    (globalThis as unknown as { Notification: unknown }).Notification = NotificationStub;
  }

  if (!('structuredClone' in globalThis)) {
    (globalThis as unknown as { structuredClone: (value: unknown) => unknown }).structuredClone = (value) =>
      JSON.parse(JSON.stringify(value));
  }

  if (!navigator.clipboard) {
    Object.defineProperty(navigator, 'clipboard', {
      value: { writeText: vi.fn(async () => undefined) },
      writable: true,
    });
  }

  // jsdom has no object URLs; downloads are exercised through them.
  if (typeof URL.createObjectURL !== 'function') {
    Object.defineProperty(URL, 'createObjectURL', { writable: true, value: vi.fn(() => 'blob:mock') });
    Object.defineProperty(URL, 'revokeObjectURL', { writable: true, value: vi.fn() });
  }
}
