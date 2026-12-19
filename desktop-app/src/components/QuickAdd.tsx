/**
 * Quick add: one sentence in, a structured task out.
 *
 * Three parsers can produce the draft, and the user always chooses:
 *   - local rules (default, offline, instant);
 *   - the browser's speech API for dictation;
 *   - the user's own AI endpoint, only when they press that button.
 *
 * The confirm card is the gate: nothing is created until it is accepted, fields
 * the parser was unsure about get a dashed underline (never a colour), and an AI
 * answer that contains several tasks can be created in one go.
 */

import { useEffect, useMemo, useState } from 'react';
import { Bot, Check, FolderOpen, Sparkles, X } from 'lucide-react';
import { useT } from '../i18n/useT';
import { appStore, useApp } from '../state/store';
import { currentTimezone, formatDurationShort, formatMonthDay, formatTime } from '../core/time';
import { Button } from './primitives';
import type { AiTaskDraft } from '../core/types';

interface AiDraftState {
  tasks: AiTaskDraft[];
  model: string;
}

export function QuickAdd({
  listId,
  autoFocus,
  showFolderPicker = false,
}: {
  listId?: string | null;
  autoFocus?: boolean;
  showFolderPicker?: boolean;
}) {
  const t = useT();
  const locale = useApp((s) => s.locale);
  const lists = useApp((s) => s.lists);
  const activeListId = useApp((s) => s.activeListId);
  const [pickedListId, setPickedListId] = useState<string>(
    () => listId ?? activeListId ?? lists[0]?.id ?? '',
  );
  const ai = useApp((s) => s.ai);
  const voice = useApp((s) => s.voice);
  const [text, setText] = useState('');
  const [open, setOpen] = useState(false);
  const [aiBusy, setAiBusy] = useState(false);
  const [aiDraft, setAiDraft] = useState<AiDraftState | null>(null);

  const result = useMemo(() => (open && text.trim() && !aiDraft ? appStore.parse(text) : null), [open, text, aiDraft]);

  // Dictation writes into the input as soon as the recogniser has something.
  useEffect(() => {
    if (voice.state === 'listening' && voice.text) {
      setText(voice.text);
      setOpen(true);
    }
  }, [voice.state, voice.text]);


  async function create(editAfter: boolean): Promise<void> {
    if (!text.trim()) return;
    const id = await appStore.addFromParsed(text, pickedListId || listId || null);
    setText('');
    setOpen(false);
    setAiDraft(null);
    appStore.clearVoice();
    // The quick-add lives inside a modal when opened from the top bar / empty
    // state; adding one task must dismiss it, not leave an empty dialog behind.
    appStore.setQuickAdd(false);
    appStore.toast({ messageKey: 'task.toast.created' });
    if (editAfter) appStore.setEditingTask(id);
  }

  async function createFromAi(): Promise<void> {
    if (!aiDraft) return;
    const ids = await appStore.addDrafts(aiDraft.tasks, pickedListId || listId || null);
    setAiDraft(null);
    setText('');
    setOpen(false);
    appStore.setQuickAdd(false);
    appStore.toast({ messageKey: 'task.toast.created' });
    if (ids.length === 1) appStore.setEditingTask(ids[0]);
  }

  async function askAi(): Promise<void> {
    if (!text.trim()) return;
    setAiBusy(true);
    try {
      const tasks = await appStore.aiParse(text);
      setAiDraft({ tasks, model: ai.model || 'model' });
    } catch (error) {
      appStore.toast({
        messageKey: 'ai.test_failed',
        args: { reason: error instanceof Error ? error.message.slice(0, 140) : String(error) },
        ttl: 7000,
      });
    } finally {
      setAiBusy(false);
    }
  }

  const listening = voice.state === 'listening';
  const transcribing = voice.state === 'transcribing';

  return (
    <div>
      <div className="quickadd">
        <Sparkles size={18} aria-hidden className="dim" />
        <input
          value={text}
          autoFocus={autoFocus}
          placeholder={listening ? t('voice.listening') : t('task.placeholder')}
          aria-label={t('task.quick_add')}
          onChange={(event) => {
            setText(event.target.value);
            setOpen(event.target.value.trim().length > 0);
            setAiDraft(null);
          }}
          onKeyDown={(event) => {
            if (event.key === 'Enter' && !event.shiftKey) {
              event.preventDefault();
              void create(event.metaKey || event.ctrlKey);
            }
            if (event.key === 'Escape') {
              setOpen(false);
              setText('');
              setAiDraft(null);
            }
          }}
        />
        {ai.enabled ? (
          <Button small variant="text" onClick={() => void askAi()} loading={aiBusy} title={t('ai.enhance')}>
            <Bot size={16} />
            {aiBusy ? t('ai.enhancing') : t('ai.enhance')}
          </Button>
        ) : null}
        {showFolderPicker && lists.length > 0 ? (
          <label className="quickadd__folder" title={t('folder.choose')}>
            <FolderOpen size={15} aria-hidden />
            <select
              value={pickedListId}
              aria-label={t('folder.choose')}
              onChange={(event) => setPickedListId(event.target.value)}
            >
              {lists.map((list) => (
                <option key={list.id} value={list.id}>
                  {list.name.includes('.') ? t(list.name) : list.name}
                </option>
              ))}
            </select>
          </label>
        ) : null}
      </div>

      {listening || transcribing ? (
        <div className="dim" style={{ marginTop: 'var(--space-2)', fontSize: 'var(--fs-micro)' }}>
          {transcribing ? t('voice.transcribing') : t('voice.hint')}
        </div>
      ) : null}

      {voice.errorKey ? (
        <div className="notice" style={{ marginTop: 'var(--space-2)' }}>
          <X size={14} aria-hidden />
          <span>{t(voice.errorKey, { reason: '' })}</span>
        </div>
      ) : null}

      {aiDraft ? (
        <div className="preview">
          <div className="row row--between" style={{ marginBottom: 'var(--space-2)' }}>
            <strong style={{ fontSize: 'var(--fs-caption)' }}>
              {t('ai.source_ai', { model: aiDraft.model })}
              {aiDraft.tasks.length > 1 ? ` · ${t('ai.multi', { count: aiDraft.tasks.length })}` : ''}
            </strong>
            <button type="button" className="iconbtn" aria-label={t('common.close')} onClick={() => setAiDraft(null)}>
              <X size={16} />
            </button>
          </div>
          {aiDraft.tasks.length > 1 ? <div className="dim" style={{ fontSize: 'var(--fs-micro)', marginBottom: 'var(--space-2)' }}>{t('ai.multi_desc')}</div> : null}
          <div className="stack">
            {aiDraft.tasks.map((task, index) => (
              <div className="preview__row" key={index}>
                <span className="preview__key">{index + 1}</span>
                <span className="stack" style={{ gap: 2 }}>
                  <span>{task.title}</span>
                  <span className="dim" style={{ fontSize: 'var(--fs-micro)' }}>
                    {task.dueAt
                      ? `${formatMonthDay(task.dueAt, locale)}${task.isAllDay ? '' : ` ${formatTime(task.dueAt, locale)}`}`
                      : t('task.no_due')}
                    {(task.reminderOffsets ?? []).length > 0
                      ? ` · ${(task.reminderOffsets ?? [])
                          .map((seconds) => (seconds === 0 ? t('task.reminder.at_due') : t('task.reminder.before', { amount: formatDurationShort(seconds, locale) })))
                          .join(' / ')}`
                      : ''}
                    {(task.tags ?? []).length > 0 ? ` · ${(task.tags ?? []).join(' ')}` : ''}
                    {(task.subtasks ?? []).length > 0 ? ` · ${(task.subtasks ?? []).join(' / ')}` : ''}
                  </span>
                </span>
              </div>
            ))}
          </div>
          <div className="row" style={{ marginTop: 'var(--space-4)', justifyContent: 'flex-end' }}>
            <Button variant="text" small onClick={() => setAiDraft(null)}>
              {t('ai.cancel')}
            </Button>
            <Button variant="primary" small onClick={() => void createFromAi()}>
              <Check size={14} />
              {aiDraft.tasks.length > 1 ? t('ai.create_all') : t('ai.confirm')}
            </Button>
          </div>
        </div>
      ) : null}

      {result ? (
        <div className="preview">
          <div className="row row--between" style={{ marginBottom: 'var(--space-2)' }}>
            <strong style={{ fontSize: 'var(--fs-caption)' }}>{t('ai.source_local')}</strong>
            <button type="button" className="iconbtn" aria-label={t('common.close')} onClick={() => setOpen(false)}>
              <X size={16} />
            </button>
          </div>

          <div className="preview__row">
            <span className="preview__key">{t('task.field.title')}</span>
            <span className={result.title.confidence < 0.7 ? 'uncertain' : ''}>{result.title.value}</span>
          </div>

          <div className="preview__row">
            <span className="preview__key">{t('task.field.due')}</span>
            {result.due ? (
              <span className={result.due.confidence < 0.7 ? 'uncertain' : ''}>
                {result.due.value.isAllDay
                  ? formatMonthDay(result.due.value.at, locale)
                  : `${formatMonthDay(result.due.value.at, locale)} ${formatTime(result.due.value.at, locale)}`}
              </span>
            ) : (
              <span className="dim">{t('task.no_due')}</span>
            )}
          </div>

          {result.reminders.length > 0 ? (
            <div className="preview__row">
              <span className="preview__key">{t('task.field.reminders')}</span>
              <span className="row" style={{ flexWrap: 'wrap', gap: 'var(--space-2)' }}>
                {result.reminders.map((reminder, index) => (
                  <span className={`chip ${reminder.confidence < 0.7 ? 'uncertain' : ''}`} key={index}>
                    {reminder.value === 0
                      ? t('task.reminder.at_due')
                      : t('task.reminder.before', { amount: formatDurationShort(reminder.value, locale) })}
                  </span>
                ))}
              </span>
            </div>
          ) : null}

          {result.subtasks.length > 0 ? (
            <div className="preview__row">
              <span className="preview__key">{t('task.field.subtasks')}</span>
              <span className="row" style={{ flexWrap: 'wrap', gap: 'var(--space-2)' }}>
                {result.subtasks.map((subtask, index) => (
                  <span className="chip uncertain" key={index}>
                    {subtask.value}
                  </span>
                ))}
              </span>
            </div>
          ) : null}

          {result.tags.length > 0 ? (
            <div className="preview__row">
              <span className="preview__key">{t('task.field.tags')}</span>
              <span className="row" style={{ flexWrap: 'wrap', gap: 'var(--space-2)' }}>
                {result.tags.map((tag, index) => (
                  <span className="tag" key={index}>
                    {tag.value}
                  </span>
                ))}
              </span>
            </div>
          ) : null}

          {result.degraded ? (
            <div className="notice" style={{ marginTop: 'var(--space-3)' }}>
              {t('ai.degraded')}
            </div>
          ) : null}

          <div className="row" style={{ marginTop: 'var(--space-4)', justifyContent: 'flex-end', flexWrap: 'wrap' }}>
            <Button variant="text" small onClick={() => setOpen(false)}>
              {t('ai.cancel')}
            </Button>
            <Button variant="text" small onClick={() => void create(true)}>
              {t('common.edit')}
            </Button>
            <Button variant="primary" small onClick={() => void create(false)}>
              <Check size={14} />
              {t('ai.confirm')}
            </Button>
          </div>
        </div>
      ) : null}

      {/* The example line that used to sit under the box was noise on the home
          screen — the input already carries its own placeholder. The time zone is
          kept as screen-reader-only text because the parser depends on it. */}
      <span className="sr-only">{currentTimezone()}</span>
    </div>
  );
}
