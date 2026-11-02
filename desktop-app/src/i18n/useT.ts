/**
 * React binding for the translator: components call `useT()` and re-render when
 * the language changes, because the locale lives in the store.
 */

import { useMemo } from 'react';
import { createTranslator } from './index';
import type { Translator } from './index';
import { useApp } from '../state/store';

export function useT(): Translator {
  const locale = useApp((state) => state.locale);
  return useMemo(() => createTranslator(locale), [locale]);
}

export type { Translator };
