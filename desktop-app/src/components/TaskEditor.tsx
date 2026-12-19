/**
 * Task editor (bottom sheet on mobile, centred dialog on desktop).
 *
 * Edits are kept in a local draft and committed on save, which keeps the op log
 * clean: one op per field that actually changed, not one per keystroke.
 */

import { useEffect, useMemo, useState } from 'react';
import { Bell, X } from 'lucide-react';
import { useT } from '../i18n/useT';
import { appStore, useApp } from '../state/store';
import { Button, Field, Modal, Panel, Picker, Switch } from './primitives';
import { DeleteTaskDialog } from './DeleteTaskDialog';
import { needsDeleteScopeChoice } from '../core/delete';
import type { Due, Locale, Priority, Reminder, Task } from '../core/types';
import { currentTimezone, formatDurationShort, formatRelative, fromDateValue, fromDateTimeLocalValue, toDateValue, toDateTimeLocalValue } from '../core/time';
import { recurrenceKey } from './TaskCard';
import { uuid } from '../core/crdt';

const REMINDER_PRESETS: Array<{ seconds: number; key: string }> = [
  { seconds: 0, key: 'task.reminder.at_due' },
  { seconds: 300, key: '5' },
  { seconds: 600, key: '10' },
  { seconds: 1800, key: '30' },
  { seconds: 3600, key: '60' },
  { seconds: 86400, key: '1440' },
];

/** 新建任务的默认提醒：提前 5 分钟（和手机端一致）。 */
const DEFAULT_REMINDER_SECS = 300;

export function TaskEditor({ inline = false }: { inline?: boolean } = {}) {
  const editingId = useApp((s) => s.editingTaskId);
  const editingDayAt = useApp((s) => s.editingTaskDayAt);
  const tasks = useApp((s) => s.tasks);
  const locale = useApp((s) => s.locale);
  const task = useMemo(() => tasks.find((x) => x.id === editingId) ?? null, [tasks, editingId]);
  if (!task) return null;
  return (
    <EditorSheet
      key={task.id}
      task={task}
      locale={locale}
      inline={inline}
      dayAt={editingDayAt ?? undefined}
      onClose={() => appStore.setEditingTask(null)}
    />
  );
}

function EditorSheet({
  task,
  locale,
  onClose,
  dayAt,
  inline = false,
}: {
  inline?: boolean;
  task: Task;
  locale: Locale;
  /** 打开详情时正在看的那一天（日历有值）；不传就是今天。 */
  dayAt?: number;
  onClose: () => void;
}) {
  const t = useT();
  const [title, setTitle] = useState(task.title);
  const [notes, setNotes] = useState(task.notes);
  const [allDay, setAllDay] = useState(task.due?.isAllDay ?? false);
  const [dateValue, setDateValue] = useState(task.due && !task.due.isAllDay ? toDateTimeLocalValue(task.due.at) : task.due ? `${toDateValue(task.due.at)}T09:00` : '');
  const [priority, setPriority] = useState<Priority>(task.priority);
  const [recurrence, setRecurrence] = useState(recurrenceKey(task.recurrence ?? ''));
  const [tags, setTags] = useState(task.tags.join(', '));
  const [tagDraft, setTagDraft] = useState('');
  const tagList = tags
    .split(',')
    .map((tag) => tag.trim())
    .filter((tag, index, all) => tag.length > 0 && all.indexOf(tag) === index);
  const addTag = () => {
    const name = tagDraft.trim();
    if (!name) return;
    if (!tagList.includes(name)) setTags([...tagList, name].join(', '));
    setTagDraft('');
  };
  const removeTag = (name: string) =>
    setTags(tagList.filter((tag) => tag !== name).join(', '));
  /**
   * 新任务的默认提醒：**提前 5 分钟**。
   *
   * 以前新建出来的任务是 `reminders: []`，下拉却写着「准时」——看着像已经设好，
   * 实际一条提醒都没有，同步到手机上自然也不响。有到期时间就先把这条加进去，
   * 用户想改再改。
   */
  const [reminders, setReminders] = useState<Reminder[]>(() => {
    if (task.reminders.length > 0) return task.reminders;
    if (!task.due) return [];
    return [{ id: uuid(), offsetSecs: DEFAULT_REMINDER_SECS, absolute: null, firedAt: null }];
  });

  /**
   * 下拉当前该显示什么：**由 reminders 反推**，而不是单独存一个 state。
   *
   * 以前 `reminderChoice` 每次选完都被写回 'due'，于是「提前 5 分钟」选完立刻
   * 跳回「准时」；而且选「准时」时 `Number('due')` 是 NaN，会把一条 offsetSecs
   * 为 NaN 的提醒塞进任务里。
   */
  const reminderSelected = useMemo(() => {
    const offsets = reminders
      .map((r) => r.offsetSecs)
      .filter((value): value is number => value != null && Number.isFinite(value));
    if (offsets.length === 0) return '';
    const first = offsets[0];
    if (first === 0) return 'due';
    if (REMINDER_PRESETS.some((preset) => preset.seconds === first)) return String(first);
    return 'custom';
  }, [reminders]);
  const [strongReminder, setStrongReminder] = useState(task.strongReminder === true);
  /**
   * 强提醒是付费功能。降级时不是把开关灰掉（那会让人以为坏了），而是
   * 直接显示「需要激活」，同时保留任务上的存储值，激活后自动恢复。
   */
  const license = useApp((s) => s.license);
  const trialStartedAt = useApp((s) => s.trialStartedAt);
  const now = useApp((s) => s.now);
  const canStrongReminder = useMemo(
    () => appStore.entitlementStatus.canStrongReminder,
    [license, trialStartedAt, now],
  );
  const lists = useApp((s) => s.lists);
  const [listId, setListId] = useState(task.listId);
  const [customReminder, setCustomReminder] = useState('');
  const [saving, setSaving] = useState(false);

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if ((event.metaKey || event.ctrlKey) && event.key === 'Enter') void save();
    };
    document.addEventListener('keydown', onKey);
    return () => document.removeEventListener('keydown', onKey);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [title, notes, dateValue, allDay, priority, recurrence, tags, reminders, listId]);

  const due: Due | null = useMemo(() => {
    if (!dateValue) return null;
    if (allDay) {
      const at = fromDateValue(dateValue.slice(0, 10));
      return at === null ? null : { at, isAllDay: true, tz: currentTimezone() };
    }
    const at = fromDateTimeLocalValue(dateValue);
    return at === null ? null : { at, isAllDay: false, tz: currentTimezone() };
  }, [dateValue, allDay]);

  async function save(): Promise<void> {
    setSaving(true);
    try {
      await appStore.updateTask(task.id, {
        title: title.trim() || t('task.untitled'),
        notes,
        due,
        priority,
        recurrence: recurrence === 'none' ? null : `FREQ=${recurrence.toUpperCase()}`,
        tags: tags
          .split(/[,，\s]+/)
          .map((tag) => tag.trim())
          .filter(Boolean),
        reminders,
        strongReminder,
        listId,
      });
      // 子任务编辑已从面板移除（保留读到的既有子任务不动）。
      appStore.toast({ messageKey: 'task.toast.updated' });
      onClose();
    } finally {
      setSaving(false);
    }
  }

  /** 把「自定义」里的分钟数加进提醒；空值或重复就什么也不做。 */
  function addCustomReminder(): void {
    const minutes = Number.parseInt(customReminder, 10);
    if (!Number.isFinite(minutes) || minutes <= 0) return;
    if (!reminders.some((r) => r.offsetSecs === minutes * 60)) {
      setReminders([...reminders, { id: uuid(), offsetSecs: minutes * 60, absolute: null, firedAt: null }]);
    }
    setCustomReminder('');
  }

  const reminderLabel = (seconds: number): string =>
    seconds === 0 ? t('task.reminder.at_due') : t('task.reminder.before', { amount: formatDurationShort(seconds, locale) });

  const sheetTitle = t('task.detail.title');
  /** 重复任务的删除要先问「只删这一次 / 删整串」，一次性任务照旧。 */
  const [askDelete, setAskDelete] = useState(false);
  const footer = (
        <>
          <Button
            variant="text"
            onClick={() => {
              // 重复任务：先问一句；一次性任务：和以前一样直接删。
              if (needsDeleteScopeChoice(task)) {
                setAskDelete(true);
                return;
              }
              void appStore.deleteTask(task.id);
              onClose();
            }}
          >
            {t('task.action.delete')}
          </Button>
          <div className="topbar__spacer" />
          <Button variant="text" onClick={onClose}>
            {t('common.cancel')}
          </Button>
          <Button variant="primary" onClick={() => void save()} loading={saving}>
            {t('common.save')}
          </Button>
        </>
  );

  const body = (
    <>
      <Field label={t('task.field.title')} htmlFor="task-title">
        <input id="task-title" className="input" value={title} onChange={(event) => setTitle(event.target.value)} placeholder={t('task.title_placeholder')} />
      </Field>

      <div className="row" style={{ gap: 'var(--space-4)', alignItems: 'flex-end' }}>
        <div style={{ flex: 1 }}>
          <Field label={t('task.field.due')} htmlFor="task-due">
            <input
              id="task-due"
              className="input"
              type={allDay ? 'date' : 'datetime-local'}
              value={allDay ? dateValue.slice(0, 10) : dateValue}
              onChange={(event) => {
                const next = event.target.value;
                setDateValue(next);
                // 从「没有时间」变成「有时间」：顺手补上默认提醒。
                // 只在 reminders 还空着的时候补，用户删掉的不会被强行加回来。
                if (next.trim().length > 0 && dateValue.trim().length === 0) {
                  setReminders((current) =>
                    current.length > 0
                      ? current
                      : [{ id: uuid(), offsetSecs: DEFAULT_REMINDER_SECS, absolute: null, firedAt: null }],
                  );
                }
              }}
            />
          </Field>
        </div>
        <div className="row" style={{ paddingBottom: 'var(--space-4)' }}>
          <label className="check-row">
            <input type="checkbox" checked={allDay} onChange={(event) => setAllDay(event.target.checked)} />
            <span>{t('task.all_day')}</span>
          </label>
        </div>
      </div>

      {/* These were native <select> elements, which render as a grey system dialog
          on Android and Windows alike. They now open the app's own sheet. */}
      {lists.length > 0 ? (
        <Field label={t('task.field.folder')}>
          <Picker
            value={listId}
            label={t('task.field.folder')}
            onChange={(next) => setListId(next)}
            options={lists.map((list) => ({
              value: list.id,
              label: list.name.includes('.') ? t(list.name) : list.name,
            }))}
          />
        </Field>
      ) : null}

      <div className="fieldrow">
        <Field label={t('task.field.priority')}>
          <Picker
            value={priority}
            label={t('task.field.priority')}
            onChange={(next) => setPriority(next)}
            options={(['none', 'low', 'medium', 'high'] as Priority[]).map((value) => ({
              value,
              label: t(`task.priority.${value}`),
            }))}
          />
        </Field>
        <Field label={t('task.field.recurrence')}>
          <Picker
            value={recurrence}
            label={t('task.field.recurrence')}
            onChange={(next) => setRecurrence(next)}
            options={(['none', 'daily', 'weekly', 'monthly', 'yearly'] as const).map((value) => ({
              value,
              label: t(`task.recurrence.${value}`),
            }))}
          />
        </Field>
      </div>


      <Field label={t('task.field.reminders')}>
        {/* 一个下拉选预设；选「自定义」就在同一行里填数字 + 单位 + 添加。
            已加的提醒列在下面，点一下就删。 */}
        {/* 三个部件排在同一行：下拉 / 分钟数 / 添加。
            以前用 flexWrap，窄一点就把「添加」挤到下一行。 */}
        <div className="reminderrow">
          <div className="reminderrow__picker">
            <Picker
              value={reminderSelected}
              label={t('task.field.reminders')}
              onChange={(next) => {
                if (next === 'custom') return; // 提醒由右边那个输入框加
                const seconds = next === 'due' ? 0 : Number(next);
                if (!Number.isFinite(seconds) || seconds < 0) return;
                setReminders((current) =>
                  current.some((r) => r.offsetSecs === seconds)
                    ? current
                    : [...current, { id: uuid(), offsetSecs: seconds, absolute: null, firedAt: null }],
                );
              }}
              options={[
                { value: 'due', label: t('task.reminder.at_due') },
                ...REMINDER_PRESETS.filter((preset) => preset.seconds > 0).map((preset) => ({
                  value: String(preset.seconds),
                  label: t('task.reminder.before', { amount: formatDurationShort(preset.seconds, locale) }),
                })),
                { value: 'custom', label: t('task.reminder.custom') },
              ]}
            />
          </div>
          {/* 自定义输入一直可见：选完下拉可以直接填分钟数再点添加。 */}
          <input
            className="input reminderrow__minutes"
            inputMode="numeric"
            value={customReminder}
            placeholder="5"
            aria-label={t('task.reminder.custom')}
            onChange={(event) => setCustomReminder(event.target.value.replace(/[^0-9]/g, ''))}
            onKeyDown={(event) => {
              if (event.key !== 'Enter') return;
              event.preventDefault();
              addCustomReminder();
            }}
          />
          <span className="dim" style={{ fontSize: 'var(--fs-caption)' }}>
            {t('task.reminder.offset_minutes')}
          </span>
          <Button small onClick={addCustomReminder}>
            {t('task.reminder.add_custom')}
          </Button>
        </div>

        {reminders.length > 0 ? (
          <div className="row" style={{ gap: 'var(--space-2)', flexWrap: 'wrap', marginTop: 'var(--space-2)' }}>
            {reminders.map((reminder) => (
              <button
                key={reminder.id}
                type="button"
                className="tag tag--button"
                onClick={() => setReminders(reminders.filter((r) => r.id !== reminder.id))}
                aria-label={t('task.reminder.remove')}
              >
                <Bell size={12} aria-hidden />
                {reminderLabel(reminder.offsetSecs ?? 0)}
                <X size={12} aria-hidden />
              </button>
            ))}
          </div>
        ) : null}
      </Field>

      <Field label={t('task.strong.title')}>
        <div className="settingrow" data-strong-reminder={canStrongReminder ? 'on' : 'locked'}>
          <span className="settingrow__label">{t('task.strong.title')}</span>
          <span className="settingrow__control">
            {canStrongReminder ? (
              <Switch
                checked={strongReminder}
                label={t('task.strong.title')}
                onChange={setStrongReminder}
              />
            ) : (
              <span className="muted" style={{ fontSize: 'var(--fs-caption)' }}>
                {t('license.need_activation')}
              </span>
            )}
          </span>
        </div>
        <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>
          {canStrongReminder ? t('task.strong.hint') : t('task.strong.locked')}
        </div>
      </Field>

      <Field label={t('task.field.tags')}>
        {/* 先输入、再加；已经加上的标签排在输入框下面——先有动作，后有结果。 */}
        <div className="tagentry">
          <input
            className="input"
            value={tagDraft}
            onChange={(event) => setTagDraft(event.target.value)}
            onKeyDown={(event) => {
              if (event.key !== 'Enter') return;
              event.preventDefault();
              addTag();
            }}
            placeholder={t('task.add_tag')}
          />
          <Button small onClick={addTag}>
            {t('task.add_tag_button')}
          </Button>
        </div>
        {tagList.length > 0 ? (
          <div className="taglist">
            {tagList.map((tag) => (
              <span key={tag} className="tagchip">
                {tag}
                <button
                  type="button"
                  className="tagchip__x"
                  aria-label={`${t('task.remove_tag')} ${tag}`}
                  onClick={() => removeTag(tag)}
                >
                  <X size={12} />
                </button>
              </span>
            ))}
          </div>
        ) : null}
      </Field>

      <Field label={t('task.field.notes')} htmlFor="task-notes">
        <textarea id="task-notes" className="textarea" value={notes} onChange={(event) => setNotes(event.target.value)} placeholder={t('task.notes_placeholder')} />
      </Field>

      <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>
        {t('task.detail.created_at')} {formatRelative(task.createdAt, locale, Date.now())}
        {task.completedAt ? ` · ${t('task.detail.completed_at')} ${formatRelative(task.completedAt, locale, Date.now())}` : ''}
      </div>
    </>
  );

  const dialog = askDelete ? (
    <DeleteTaskDialog
      task={task}
      dayAt={dayAt}
      onClose={() => setAskDelete(false)}
      // 删除完成后整个详情面板也该收起（任务已经不在列表里了）。
      onDone={onClose}
    />
  ) : null;

  return inline ? (
    <>
      <Panel title={sheetTitle} onClose={onClose} footer={footer}>
        {body}
      </Panel>
      {dialog}
    </>
  ) : (
    <>
      <Modal title={sheetTitle} onClose={onClose} footer={footer}>
        {body}
      </Modal>
      {dialog}
    </>
  );
}
