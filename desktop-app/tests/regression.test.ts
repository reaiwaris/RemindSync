// @vitest-environment node
/**
 * Regression tests for the failures users actually hit, plus the new analytics.
 *
 * The gzip path is the important one here: it used to drop the writer's promise
 * on the floor, which on some browsers surfaced as an "unknown error" *before*
 * anything was uploaded — i.e. sync failed with no HTTP request at all.
 */

import { describe, expect, it, vi } from 'vitest';
import { open, openJson, ready, seal, sealJson, utf8, fromUtf8, KDF_TEST, createVault, deriveSubkeys } from '../src/core/crypto';
import { computeDashboard, occurrenceMap } from '../src/core/stats';
import { parseWithAi, testAi, AiError } from '../src/core/ai';
import { SyncEngine } from '../src/core/sync';
import { MemoryStore } from '../src/core/db';
import { firstKey } from '../src/core/crdt';
import { startMockWebdav } from './mock-webdav';
import type { AiConfig, Task } from '../src/core/types';

/* ------------------------------------------------------------------ */
/* Compression                                                        */
/* ------------------------------------------------------------------ */

describe('gzip envelope path', () => {
  const key = new Uint8Array(32).fill(11);

  it('writes the documented envelope layout (version, flags, 24-byte nonce, tag)', async () => {
    await expect(ready()).resolves.toBeUndefined();
    const sealed = await seal(key, utf8('layout probe'));
    expect(sealed[0]).toBe(1);
    expect(sealed.length % 4096).toBe(0);
    // 2 header bytes + 24-byte nonce + ciphertext(with tag) — never NaN-derived.
    expect(sealed.length).toBeGreaterThan(2 + 24 + 16);
    expect(sealed.slice(2, 26).length).toBe(24);
  });

  it('compresses large payloads and marks the flag', async () => {
    // Highly compressible content, over the 256-byte threshold.
    const payload = utf8('remindsync '.repeat(400));
    const sealed = await seal(key, payload);
    expect(sealed[1] & 0b1).toBe(1);
    expect(fromUtf8(await open(key, sealed))).toBe(fromUtf8(payload));
    // Still padded to a 4 KiB multiple.
    expect(sealed.length % 4096).toBe(0);
  });

  it('leaves small payloads uncompressed', async () => {
    const sealed = await seal(key, utf8('short'));
    expect(sealed[1] & 0b1).toBe(0);
    expect(fromUtf8(await open(key, sealed))).toBe('short');
  });

  it('falls back to storing the payload when the platform stream fails', async () => {
    const original = globalThis.CompressionStream;
    // A stream that rejects on write — the old code ignored this promise.
    class BrokenStream {
      writable = {
        getWriter: () => ({
          write: () => Promise.reject(new Error('write failed')),
          close: () => Promise.resolve(),
        }),
      };
      readable = new ReadableStream({
        start(controller) {
          controller.close();
        },
      });
    }
    (globalThis as { CompressionStream?: unknown }).CompressionStream = BrokenStream;
    try {
      const payload = utf8('x'.repeat(600));
      const sealed = await seal(key, payload);
      expect(sealed[1] & 0b1).toBe(0); // stored uncompressed, not lost
      expect(fromUtf8(await open(key, sealed))).toBe(fromUtf8(payload));
    } finally {
      (globalThis as { CompressionStream?: unknown }).CompressionStream = original;
    }
  });

  it('survives a JSON round-trip of a realistic op-sized object', async () => {
    const value = {
      opId: 'c1f2',
      docId: 't:abc',
      patches: Array.from({ length: 12 }, (_, index) => ({ key: `field${index}`, value: '和张总 review 方案 '.repeat(6) })),
    };
    const sealed = await sealJson(key, value);
    expect(await openJson<typeof value>(key, sealed)).toEqual(value);
  });
});

/* ------------------------------------------------------------------ */
/* Self check                                                         */
/* ------------------------------------------------------------------ */

describe('sync self check', () => {
  it('reports every step as passing against a healthy host', async () => {
    const mock = await startMockWebdav();
    try {
      const created = await createVault('self-test-passphrase', 'test', KDF_TEST);
      const keys = await deriveSubkeys(created.masterKey);
      const engine = new SyncEngine({
        store: new MemoryStore(),
        getConfig: () => ({ url: mock.url, username: '', password: '', root: 'selftest', mode: 'direct' as const }),
        getKeys: () => keys,
        getVault: () => created.vault,
        deviceId: 'aaaaaaaaaaaaaaaa',
        deviceName: 'self-test',
        fetchImpl: fetch,
        callbacks: { onState: () => undefined },
      });
      const steps = await engine.selfTest();
      const failed = steps.filter((step) => !step.ok);
      expect(failed.map((step) => `${step.labelKey}: ${step.detail}`)).toEqual([]);
      expect(steps.map((step) => step.labelKey)).toContain('selftest.crypto');
      expect(steps.map((step) => step.labelKey)).toContain('selftest.download');
      // The probe file must not be left behind.
      const leftovers = [...mock.files.keys()].filter((path) => path.includes('selftest-'));
      expect(leftovers).toEqual([]);
    } finally {
      await mock.close();
    }
  });

  it('names the failing step instead of saying "unknown error"', async () => {
    const mock = await startMockWebdav({ auth: { user: 'u', pass: 'p' } });
    try {
      const created = await createVault('self-test-passphrase', 'test', KDF_TEST);
      const keys = await deriveSubkeys(created.masterKey);
      const engine = new SyncEngine({
        store: new MemoryStore(),
        getConfig: () => ({ url: mock.url, username: 'u', password: 'wrong', root: 'selftest', mode: 'direct' as const }),
        getKeys: () => keys,
        getVault: () => created.vault,
        deviceId: 'aaaaaaaaaaaaaaaa',
        deviceName: 'self-test',
        fetchImpl: fetch,
        callbacks: { onState: () => undefined },
      });
      const steps = await engine.selfTest();
      const server = steps.find((step) => step.labelKey === 'selftest.server');
      expect(server?.ok).toBe(false);
      expect(String(server?.detail)).toMatch(/401|unauthorized/i);
    } finally {
      await mock.close();
    }
  });
});

/* ------------------------------------------------------------------ */
/* AI assistant                                                       */
/* ------------------------------------------------------------------ */

const AI_CONFIG: AiConfig = { enabled: true, baseUrl: 'https://ai.example/v1', apiKey: 'k', model: 'm', asrModel: '' };

function mockFetchOnce(payload: unknown, status = 200): typeof fetch {
  return vi.fn(async () => new Response(JSON.stringify(payload), { status, headers: { 'content-type': 'application/json' } })) as unknown as typeof fetch;
}

describe('ai assistant', () => {
  it('validates the model answer into typed drafts', async () => {
    const globalFetch = globalThis.fetch;
    globalThis.fetch = mockFetchOnce({
      model: 'test-model',
      choices: [
        {
          message: {
            content: JSON.stringify({
              tasks: [
                {
                  title: '和张总 review 方案',
                  dueAt: new Date(2026, 2, 11, 15, 0).getTime(),
                  isAllDay: false,
                  reminderOffsets: [1800, 0],
                  tags: ['工作'],
                  subtasks: ['带合同'],
                  notes: '会议室 A',
                  priority: 'high',
                  recurrence: null,
                },
                { title: '', dueAt: 1 },
                'garbage',
              ],
            }),
          },
        },
      ],
    });
    try {
      const result = await parseWithAi('下周三下午三点和张总开会', AI_CONFIG);
      expect(result.tasks).toHaveLength(1); // empty title and non-objects are dropped
      expect(result.tasks[0].title).toBe('和张总 review 方案');
      expect(result.tasks[0].reminderOffsets).toEqual([1800, 0]);
      expect(result.tasks[0].priority).toBe('high');
      expect(result.tasks[0].tags).toEqual(['工作']);
    } finally {
      globalThis.fetch = globalFetch;
    }
  });

  it('recovers JSON wrapped in prose or code fences', async () => {
    const globalFetch = globalThis.fetch;
    globalThis.fetch = mockFetchOnce({
      choices: [{ message: { content: 'Sure!\n```json\n{"tasks":[{"title":"倒垃圾","dueAt":null,"isAllDay":false}]}\n```' } }],
    });
    try {
      const result = await parseWithAi('倒垃圾', AI_CONFIG);
      expect(result.tasks[0].title).toBe('倒垃圾');
      expect(result.tasks[0].dueAt).toBeNull();
    } finally {
      globalThis.fetch = globalFetch;
    }
  });

  it('surfaces transport failures as AiError with a readable message', async () => {
    const globalFetch = globalThis.fetch;
    globalThis.fetch = vi.fn(async () => new Response('nope', { status: 401 })) as unknown as typeof fetch;
    try {
      const result = await testAi(AI_CONFIG);
      expect(result.ok).toBe(false);
      expect(result.detail).toMatch(/401/);
      await expect(parseWithAi('x', AI_CONFIG)).rejects.toBeInstanceOf(AiError);
    } finally {
      globalThis.fetch = globalFetch;
    }
  });

  it('sends the endpoint and key in headers, never in the URL', async () => {
    const globalFetch = globalThis.fetch;
    const spy = vi.fn(async () => new Response(JSON.stringify({ choices: [{ message: { content: '{"tasks":[{"title":"t"}]}' } }] }), { status: 200 }));
    globalThis.fetch = spy as unknown as typeof fetch;
    try {
      await parseWithAi('t', AI_CONFIG);
      const [url, init] = spy.mock.calls[0] as unknown as [string, RequestInit];
      expect(url).toBe('/ai/chat/completions');
      expect(url).not.toContain('ai.example');
      const headers = init.headers as Record<string, string>;
      expect(headers['x-ai-upstream']).toBe('https://ai.example/v1');
      expect(headers['x-ai-key']).toBe('k');
    } finally {
      globalThis.fetch = globalFetch;
    }
  });
});

/* ------------------------------------------------------------------ */
/* Dashboard                                                          */
/* ------------------------------------------------------------------ */

function task(overrides: Partial<Task>): Task {
  return {
    id: Math.random().toString(36).slice(2),
    listId: 'l1',
    title: 'task',
    notes: '',
    due: null,
    recurrence: null,
    priority: 'none',
    tags: [],
    subtasks: [],
    reminders: [],
    status: 'todo',
    createdAt: Date.now(),
    completedAt: null,
    source: 'manual',
    order: firstKey(),
    deleted: false,
    deletedAt: null,
    updatedAt: 0,
    ...overrides,
  };
}

describe('dashboard aggregation', () => {
  const now = new Date(2026, 2, 5, 12, 0).getTime();

  it('counts completion rate, streak and heatmap buckets', () => {
    const tasks: Task[] = [
      task({ status: 'done', completedAt: new Date(2026, 2, 5, 9, 30).getTime(), due: { at: new Date(2026, 2, 5, 10, 0).getTime(), isAllDay: false, tz: null } }),
      task({ status: 'done', completedAt: new Date(2026, 2, 4, 21, 0).getTime() }),
      task({ status: 'done', completedAt: new Date(2026, 2, 3, 8, 0).getTime() }),
      task({ status: 'todo', due: { at: new Date(2026, 2, 4, 9, 0).getTime(), isAllDay: false, tz: null }, tags: ['工作'] }),
      task({ status: 'todo', tags: ['工作', '个人'] }),
      task({ status: 'todo', due: { at: new Date(2026, 2, 6, 9, 0).getTime(), isAllDay: false, tz: null }, priority: 'high' }),
    ];
    const data = computeDashboard(tasks, '7d', now, true);

    expect(data.completionTrend).toHaveLength(7);
    expect(data.completionTrend.at(-1)?.completed).toBe(1);
    expect(data.streakDays).toBe(3);
    expect(data.statusDistribution.find((entry) => entry.key === 'done')?.count).toBe(3);
    expect(data.statusDistribution.find((entry) => entry.key === 'overdue')?.count).toBe(1);
    expect(data.tagDistribution[0]).toEqual({ tag: '工作', count: 2 });
    expect(data.priorityDistribution.find((entry) => entry.key === 'high')?.count).toBe(1);
    expect(data.completionRate).toBeGreaterThan(0);
    expect(data.completionRate).toBeLessThanOrEqual(1);
    // Heatmap covers the whole week, 24 hours a day.
    expect(data.heatmap).toHaveLength(7 * 24);
    expect(data.heatmap.some(([, , count]) => count > 0)).toBe(true);
  });

  it('expands recurring tasks onto the right calendar days', () => {
    const recurring = task({
      recurrence: 'FREQ=DAILY',
      due: { at: new Date(2026, 2, 5, 9, 0).getTime(), isAllDay: false, tz: null },
    });
    const map = occurrenceMap([recurring], new Date(2026, 2, 5).getTime(), new Date(2026, 2, 9).getTime());
    expect(map.size).toBe(4);
    expect([...map.keys()]).toEqual(['2026-03-05', '2026-03-06', '2026-03-07', '2026-03-08']);
  });

  it('ignores deleted tasks everywhere', () => {
    const data = computeDashboard([task({ deleted: true }), task({ status: 'done', completedAt: now, deleted: true })], '7d', now, true);
    expect(data.totalTasks).toBe(0);
    expect(data.completionTrend.every((point) => point.completed === 0)).toBe(true);
  });
});
