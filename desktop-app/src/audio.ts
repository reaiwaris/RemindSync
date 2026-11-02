/**
 * Reminder sounds.
 *
 * The app synthesises its own chime with the Web Audio API instead of shipping an
 * audio file: nothing to download, nothing to keep in sync across three targets,
 * and it works offline in a PWA.
 *
 * Sound modes (stored in `notificationSound`):
 *   'system' — let the OS play its notification sound (desktop/web default)
 *   'chime'  — the app plays the tone below; the OS notification goes silent so
 *              the user does not hear two sounds
 *   'none'   — silent
 */

export type SoundMode = 'system' | 'chime' | 'bell' | 'pulse' | 'none';

export const SOUND_MODES: SoundMode[] = ['system', 'chime', 'bell', 'pulse', 'none'];

/** The synthesised tones; `system` and `none` have no waveform of their own. */
type ToneName = 'chime' | 'bell' | 'pulse';

interface Tone {
  /** Frequency in Hz, played left to right. */
  notes: number[];
  /** Seconds between note onsets. */
  gap: number;
  /** Seconds each note rings for. */
  length: number;
  gain: number;
  type: OscillatorType;
}

/**
 * Three deliberately different characters, so the choice is meaningful:
 *   chime — soft two-note rise (default, unobtrusive)
 *   bell  — bright high pair, carries over background noise
 *   pulse — three even beeps, closest to a classic alarm
 */
const TONES: Record<ToneName, Tone> = {
  chime: { notes: [880.0, 1174.66], gap: 0.19, length: 0.42, gain: 0.22, type: 'sine' },
  bell: { notes: [1046.5, 1567.98], gap: 0.12, length: 0.6, gain: 0.18, type: 'triangle' },
  pulse: { notes: [659.25, 659.25, 880.0], gap: 0.22, length: 0.16, gain: 0.24, type: 'square' },
};

export function isSoundMode(value: unknown): value is SoundMode {
  return typeof value === 'string' && (SOUND_MODES as string[]).includes(value);
}

/** Modes that produce a sound from the app itself (as opposed to the OS). */
export function isSynthSound(mode: SoundMode): mode is ToneName {
  return mode === 'chime' || mode === 'bell' || mode === 'pulse';
}

type AudioContextCtor = typeof AudioContext;

function audioContext(): AudioContext | null {
  if (typeof window === 'undefined') return null;
  const ctor: AudioContextCtor | undefined =
    window.AudioContext ?? (window as unknown as { webkitAudioContext?: AudioContextCtor }).webkitAudioContext;
  if (!ctor) return null;
  try {
    return new ctor();
  } catch {
    return null;
  }
}

/**
 * Play one of the app's tones. Returns false when audio is unavailable, so
 * callers can fall back to the system sound.
 */
export function playSound(mode: SoundMode, volumeScale = 1): boolean {
  if (!isSynthSound(mode)) return false;
  const tone = TONES[mode];
  const context = audioContext();
  if (!context) return false;
  try {
    const start = context.currentTime + 0.02;
    tone.notes.forEach((frequency, index) => {
      const at = start + index * tone.gap;
      const oscillator = context.createOscillator();
      const gain = context.createGain();
      oscillator.type = tone.type;
      oscillator.frequency.value = frequency;
      const peak = Math.max(0.01, tone.gain * volumeScale);
      gain.gain.setValueAtTime(0.0001, at);
      gain.gain.exponentialRampToValueAtTime(peak, at + 0.03);
      gain.gain.exponentialRampToValueAtTime(0.0001, at + tone.length);
      oscillator.connect(gain);
      gain.connect(context.destination);
      oscillator.start(at);
      oscillator.stop(at + tone.length + 0.02);
    });
    const total = (tone.notes.length - 1) * tone.gap + tone.length + 0.3;
    window.setTimeout(() => void context.close().catch(() => undefined), Math.ceil(total * 1000) + 200);
    return true;
  } catch {
    void context.close().catch(() => undefined);
    return false;
  }
}

/** Backwards-compatible alias for the default tone. */
export function playChime(volume = 0.22): boolean {
  return playSound('chime', volume / 0.22);
}

/** Play a short preview for the settings screen, respecting the chosen mode. */
export function previewSound(mode: SoundMode): void {
  playSound(mode);
}
