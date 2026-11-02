/**
 * Hybrid Logical Clock (Kulkarni et al.).
 *
 * Wall clock alone is not safe for last-write-wins: a device with a skewed
 * clock silently overwrites newer data. The HLC keeps causality (a happens
 * after b => hlc(a) > hlc(b)) while staying close to physical time, so it can
 * also be shown to the user. `deviceId` is the final tie-break, guaranteeing a
 * total order that every replica computes identically.
 */

import type { DeviceId, Hlc } from './types';

export function compareHlc(a: Hlc, b: Hlc): number {
  if (a.wallMs !== b.wallMs) return a.wallMs < b.wallMs ? -1 : 1;
  if (a.counter !== b.counter) return a.counter < b.counter ? -1 : 1;
  if (a.deviceId === b.deviceId) return 0;
  return a.deviceId < b.deviceId ? -1 : 1;
}

export function hlcToString(h: Hlc): string {
  return `${h.wallMs.toString(36).padStart(9, '0')}-${h.counter.toString(36)}-${h.deviceId}`;
}

export interface ClockOptions {
  deviceId: DeviceId;
  /** Injectable for tests. */
  physicalNow?: () => number;
}

export class HlcClock {
  private wallMs = 0;
  private counter = 0;
  private readonly deviceId: DeviceId;
  private readonly physicalNow: () => number;

  constructor(opts: ClockOptions) {
    this.deviceId = opts.deviceId;
    this.physicalNow = opts.physicalNow ?? (() => Date.now());
  }

  /** State after the most recent local or observed event. */
  peek(): Hlc {
    return { wallMs: this.wallMs, counter: this.counter, deviceId: this.deviceId };
  }

  /** Timestamp for a locally generated event. */
  tick(): Hlc {
    const pt = this.physicalNow();
    if (pt > this.wallMs) {
      this.wallMs = pt;
      this.counter = 0;
    } else {
      this.counter += 1;
    }
    return this.peek();
  }

  /** Merge a timestamp received from another replica. */
  observe(remote: Hlc): Hlc {
    const pt = this.physicalNow();
    if (pt > this.wallMs && pt > remote.wallMs) {
      this.wallMs = pt;
      this.counter = 0;
    } else if (remote.wallMs > this.wallMs) {
      this.wallMs = remote.wallMs;
      this.counter = remote.counter + 1;
    } else if (this.wallMs > remote.wallMs) {
      this.counter += 1;
    } else {
      this.counter = Math.max(this.counter, remote.counter) + 1;
    }
    return this.peek();
  }

  /** Persist/restore so a reload cannot hand out an already-used timestamp. */
  save(): Hlc {
    return this.peek();
  }

  restore(h: Hlc | null | undefined): void {
    if (!h) return;
    this.wallMs = Math.max(this.wallMs, h.wallMs);
    this.counter = Math.max(this.counter, h.counter);
  }

  /** Highest HLC seen across a set of patches — useful for "updatedAt". */
  static max(a: Hlc | null, b: Hlc | null): Hlc | null {
    if (!a) return b;
    if (!b) return a;
    return compareHlc(a, b) >= 0 ? a : b;
  }
}
