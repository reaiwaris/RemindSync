/**
 * Browser speech recognition (progressive enhancement).
 *
 * This is the browser's own dictation API, not a network service: the app never
 * uploads audio anywhere. When the API is missing the feature is simply not
 * offered.
 */

import type { ResolvedLocale } from '../i18n';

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
