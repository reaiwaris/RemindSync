/**
 * Optional AI assistant.
 *
 * Design rules that keep this from becoming a privacy hole:
 *  - **off by default**; the app never calls out unless the user enabled it and
 *    explicitly pressed an AI action (or enabled transcription);
 *  - every request goes to `/ai/...` on our own origin, and the **local relay**
 *    forwards it to the endpoint the user configured. The page therefore keeps
 *    `connect-src 'self'`, and the API key travels in a header the relay turns
 *    into `Authorization: Bearer …` — it never lands in a URL or a log line;
 *  - the model is asked for strict JSON and its answer is validated field by
 *    field, so a hallucinated shape cannot corrupt local data;
 *  - the local rule parser stays the default and the fallback: if the model
 *    fails, the user still gets a parsed task.
 */

import type { AiConfig, AiParseResult, AiTaskDraft, Priority } from './types';
import type { ResolvedLocale } from '../i18n';
import { currentTimezone } from './time';

export const AI_DEFAULTS: AiConfig = {
  enabled: false,
  baseUrl: '',
  apiKey: '',
  model: '',
  asrModel: '',
};

export class AiError extends Error {
  constructor(
    public readonly messageKey: string,
    detail: string,
  ) {
    super(detail);
    this.name = 'AiError';
  }
}

const RELAY_PATH = '/ai';

function endpoint(baseUrl: string, path: string): string {
  const base = baseUrl.replace(/\/+$/, '');
  return `${base}${path.startsWith('/') ? path : `/${path}`}`;
}

async function post(config: AiConfig, path: string, body: unknown, signal?: AbortSignal): Promise<unknown> {
  if (!config.baseUrl) throw new AiError('ai.not_configured', 'no endpoint configured');
  let response: Response;
  try {
    response = await fetch(`${RELAY_PATH}${path}`, {
      method: 'POST',
      headers: {
        'content-type': 'application/json',
        'x-ai-upstream': config.baseUrl,
        ...(config.apiKey ? { 'x-ai-key': config.apiKey } : {}),
      },
      body: JSON.stringify(body),
      signal,
    });
  } catch (error) {
    throw new AiError('error.network', error instanceof Error ? error.message : String(error));
  }
  const text = await response.text();
  if (!response.ok) {
    throw new AiError('ai.test_failed', `HTTP ${response.status} ${text.slice(0, 200)}`);
  }
  try {
    return JSON.parse(text) as unknown;
  } catch {
    throw new AiError('ai.test_failed', `not JSON: ${text.slice(0, 120)}`);
  }
}

/* ------------------------------------------------------------------ */
/* Prompting                                                           */
/* ------------------------------------------------------------------ */

function systemPrompt(now: number, tz: string): string {
  return [
    'You turn one short sentence (Chinese or English) into reminder tasks.',
    'Answer with JSON only, no prose, no code fences.',
    'Schema: {"tasks":[{"title":string,"dueAt":number|null,"isAllDay":boolean,',
    '"reminderOffsets":number[],"tags":string[],"subtasks":string[],"notes":string,',
    '"priority":"none"|"low"|"medium"|"high","recurrence":string|null}]}',
    'dueAt is epoch milliseconds in local time; reminderOffsets are seconds BEFORE the due time.',
    'Split the sentence into several tasks only when it clearly contains several distinct actions.',
    'Never invent a time that the sentence does not imply: use null and isAllDay=false instead.',
    `Current local time: ${new Date(now).toISOString()} (epoch ${now}), timezone ${tz}.`,
  ].join('\n');
}

interface ChatResponse {
  choices?: Array<{ message?: { content?: string } }>;
  model?: string;
}

function extractJson(text: string): unknown {
  const trimmed = text.trim().replace(/^```(?:json)?/i, '').replace(/```$/, '').trim();
  try {
    return JSON.parse(trimmed) as unknown;
  } catch {
    const start = trimmed.indexOf('{');
    const end = trimmed.lastIndexOf('}');
    if (start >= 0 && end > start) {
      try {
        return JSON.parse(trimmed.slice(start, end + 1)) as unknown;
      } catch {
        /* fall through */
      }
    }
    throw new AiError('ai.test_failed', `model did not return JSON: ${trimmed.slice(0, 120)}`);
  }
}

const PRIORITIES: Priority[] = ['none', 'low', 'medium', 'high'];

function toDraft(raw: unknown): AiTaskDraft | null {
  if (!raw || typeof raw !== 'object') return null;
  const value = raw as Record<string, unknown>;
  const title = typeof value.title === 'string' ? value.title.trim() : '';
  if (!title) return null;
  const dueAt = typeof value.dueAt === 'number' && Number.isFinite(value.dueAt) ? value.dueAt : null;
  const offsets = Array.isArray(value.reminderOffsets)
    ? value.reminderOffsets.filter((n): n is number => typeof n === 'number' && n >= 0).slice(0, 6)
    : [];
  const strings = (input: unknown, max: number): string[] =>
    Array.isArray(input)
      ? input.filter((item): item is string => typeof item === 'string' && item.trim().length > 0).slice(0, max)
      : [];
  const priority = PRIORITIES.includes(value.priority as Priority) ? (value.priority as Priority) : undefined;
  const recurrence = typeof value.recurrence === 'string' && /FREQ=/i.test(value.recurrence) ? value.recurrence.toUpperCase() : null;
  return {
    title,
    dueAt,
    isAllDay: value.isAllDay === true,
    reminderOffsets: offsets,
    tags: strings(value.tags, 6),
    subtasks: strings(value.subtasks, 8),
    notes: typeof value.notes === 'string' && value.notes.trim() ? value.notes.trim().slice(0, 2000) : null,
    priority,
    recurrence,
  };
}

/** Ask the configured model to structure one sentence. */
export async function parseWithAi(
  text: string,
  config: AiConfig,
  opts: { now?: number; tz?: string; signal?: AbortSignal } = {},
): Promise<AiParseResult> {
  const now = opts.now ?? Date.now();
  const tz = opts.tz ?? currentTimezone();
  const response = (await post(
    config,
    '/chat/completions',
    {
      model: config.model || 'gpt-4o-mini',
      temperature: 0,
      messages: [
        { role: 'system', content: systemPrompt(now, tz) },
        { role: 'user', content: text },
      ],
      response_format: { type: 'json_object' },
    },
    opts.signal,
  )) as ChatResponse;

  const content = response.choices?.[0]?.message?.content ?? '';
  const parsed = extractJson(content) as { tasks?: unknown };
  const list = Array.isArray(parsed.tasks) ? parsed.tasks : [];
  const tasks = list.map(toDraft).filter((task): task is AiTaskDraft => Boolean(task)).slice(0, 10);
  if (tasks.length === 0) throw new AiError('ai.test_failed', `no usable task in: ${content.slice(0, 120)}`);
  return { tasks, model: response.model ?? config.model ?? 'model', raw: content };
}

/** Cheap round-trip used by the settings "test" button. */
export async function testAi(config: AiConfig): Promise<{ ok: boolean; detail: string }> {
  try {
    const result = await parseWithAi('ping', config, {});
    return { ok: true, detail: `${result.model} · ${result.tasks.length} task(s)` };
  } catch (error) {
    return { ok: false, detail: error instanceof Error ? error.message : String(error) };
  }
}

/* ------------------------------------------------------------------ */
/* Speech to text                                                      */
/* ------------------------------------------------------------------ */

/**
 * Whisper-compatible transcription through the relay (multipart upload).
 * Used whenever the browser has no SpeechRecognition, or it failed.
 */
export async function transcribeAudio(blob: Blob, config: AiConfig, opts: { language?: string } = {}): Promise<string> {
  if (!config.baseUrl) throw new AiError('ai.not_configured', 'no endpoint configured');
  if (!config.asrModel) throw new AiError('ai.not_configured', 'no transcription model configured');
  const form = new FormData();
  form.append('file', blob, 'speech.webm');
  form.append('model', config.asrModel);
  if (opts.language) form.append('language', opts.language === 'zh-Hans' ? 'zh' : 'en');

  let response: Response;
  try {
    response = await fetch(`${RELAY_PATH}/audio/transcriptions`, {
      method: 'POST',
      headers: {
        'x-ai-upstream': config.baseUrl,
        ...(config.apiKey ? { 'x-ai-key': config.apiKey } : {}),
      },
      body: form,
    });
  } catch (error) {
    throw new AiError('error.network', error instanceof Error ? error.message : String(error));
  }
  const text = await response.text();
  if (!response.ok) throw new AiError('voice.error', `HTTP ${response.status} ${text.slice(0, 160)}`);
  try {
    const parsed = JSON.parse(text) as { text?: string };
    return (parsed.text ?? '').trim();
  } catch {
    return text.trim();
  }
}

/* ------------------------------------------------------------------ */
/* Browser speech recognition (progressive enhancement)                 */
/* ------------------------------------------------------------------ */

interface SpeechRecognitionLike {
  lang: string;
  continuous: boolean;
  interimResults: boolean;
  maxAlternatives: number;
  start: () => void;
  stop: () => void;
  abort: () => void;
  onresult: ((event: { results: ArrayLike<ArrayLike<{ transcript: string }>> }) => void) | null;
  onerror: ((event: { error?: string }) => void) | null;
  onend: (() => void) | null;
  onstart: (() => void) | null;
}

type SpeechCtor = new () => SpeechRecognitionLike;

export function speechRecognitionAvailable(): boolean {
  const scope = globalThis as { SpeechRecognition?: SpeechCtor; webkitSpeechRecognition?: SpeechCtor };
  return Boolean(scope.SpeechRecognition ?? scope.webkitSpeechRecognition);
}

export interface SpeechSession {
  stop: () => void;
  abort: () => void;
}

/** Start browser speech recognition; callbacks report interim and final text. */
export function startSpeechRecognition(
  locale: ResolvedLocale,
  handlers: { onPartial?: (text: string) => void; onFinal: (text: string) => void; onError: (reason: string) => void; onEnd: () => void },
): SpeechSession | null {
  const scope = globalThis as { SpeechRecognition?: SpeechCtor; webkitSpeechRecognition?: SpeechCtor };
  const Ctor = scope.SpeechRecognition ?? scope.webkitSpeechRecognition;
  if (!Ctor) return null;
  const recognition = new Ctor();
  recognition.lang = locale === 'zh-Hans' ? 'zh-CN' : 'en-US';
  recognition.continuous = false;
  recognition.interimResults = true;
  recognition.maxAlternatives = 1;
  recognition.onresult = (event) => {
    let final = '';
    let partial = '';
    for (let i = 0; i < event.results.length; i += 1) {
      const alternative = event.results[i][0];
      if (!alternative) continue;
      if (i === event.results.length - 1) partial += alternative.transcript;
      else final += alternative.transcript;
    }
    if (partial) handlers.onPartial?.(partial);
    if (final) handlers.onFinal(final.trim());
  };
  recognition.onerror = (event) => handlers.onError(event.error ?? 'unknown');
  recognition.onend = () => {
    handlers.onEnd();
  };
  try {
    recognition.start();
  } catch (error) {
    handlers.onError(error instanceof Error ? error.message : String(error));
    return null;
  }
  return {
    stop: () => recognition.stop(),
    abort: () => recognition.abort(),
  };
}

/** MediaRecorder wrapper used for the relay-based transcription fallback. */
export class AudioRecorder {
  private recorder: MediaRecorder | null = null;
  private chunks: Blob[] = [];
  private stream: MediaStream | null = null;

  static supported(): boolean {
    return typeof navigator !== 'undefined' && Boolean(navigator.mediaDevices?.getUserMedia) && typeof MediaRecorder !== 'undefined';
  }

  async start(): Promise<void> {
    this.stream = await navigator.mediaDevices.getUserMedia({ audio: true });
    this.chunks = [];
    this.recorder = new MediaRecorder(this.stream);
    this.recorder.ondataavailable = (event) => {
      if (event.data.size > 0) this.chunks.push(event.data);
    };
    this.recorder.start();
  }

  stop(): Promise<Blob> {
    return new Promise((resolve) => {
      const recorder = this.recorder;
      if (!recorder) {
        resolve(new Blob([], { type: 'audio/webm' }));
        return;
      }
      recorder.onstop = () => {
        this.stream?.getTracks().forEach((track) => track.stop());
        this.stream = null;
        this.recorder = null;
        resolve(new Blob(this.chunks, { type: recorder.mimeType || 'audio/webm' }));
      };
      recorder.stop();
    });
  }

  cancel(): void {
    try {
      this.recorder?.stop();
    } catch {
      /* already stopped */
    }
    this.stream?.getTracks().forEach((track) => track.stop());
    this.stream = null;
    this.recorder = null;
  }
}

export { endpoint as aiEndpoint };
