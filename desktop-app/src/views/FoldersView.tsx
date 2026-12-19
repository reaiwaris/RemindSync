/**
 * Folder view (desktop / web).
 *
 * The phone already groups tasks by folder (its `listName`); the desktop stores
 * the same thing as `l:<id>` list docs. This view gives that model the same
 * first-class UI: one folder per card, tap to open, icon is a line glyph chosen
 * by name, rename / change icon / delete from the header, and adding a task from
 * a folder pre-selects that folder in the quick-add dialog.
 */
import { useMemo, useState } from 'react';
import { ChevronDown, FolderPlus, Pencil, Plus, Trash2 } from 'lucide-react';
import { useT } from '../i18n/useT';
import { appStore, useApp } from '../state/store';
import type { Task, TaskList } from '../core/types';
import { TaskCard } from '../components/TaskCard';
import { Button, EmptyState, Field, Modal } from '../components/primitives';
import {
  FOLDER_ICON_CATEGORIES,
  folderCategory,
} from '../components/FolderIcon';

interface FolderDraft {
  id?: string;
  name: string;
  icon: string;
}

function displayName(name: string, t: ReturnType<typeof useT>): string {
  return name.includes('.') ? t(name) : name;
}

function compareTasks(a: Task, b: Task): number {
  const ad = a.status === 'done';
  const bd = b.status === 'done';
  if (ad !== bd) return ad ? 1 : -1;
  const at = a.due?.at ?? Number.POSITIVE_INFINITY;
  const bt = b.due?.at ?? Number.POSITIVE_INFINITY;
  if (at !== bt) return at - bt;
  return a.createdAt - b.createdAt;
}

export function FoldersView() {
  const t = useT();
  const lists = useApp((s) => s.lists);
  const tasks = useApp((s) => s.tasks);
  const [expanded, setExpanded] = useState<Set<string>>(new Set());
  const [draft, setDraft] = useState<FolderDraft | null>(null);

  const groups = useMemo(() => {
    const map = new Map<string, Task[]>();
    for (const list of lists) map.set(list.id, []);
    const unfiled: Task[] = [];
    for (const task of tasks) {
      if (task.deleted) continue;
      const bucket = map.get(task.listId);
      if (bucket) bucket.push(task);
      else unfiled.push(task);
    }
    for (const bucket of map.values()) bucket.sort(compareTasks);
    unfiled.sort(compareTasks);
    return { map, unfiled };
  }, [lists, tasks]);

  function toggle(id: string): void {
    setExpanded((current) => {
      const next = new Set(current);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });
  }

  function collapseAll(): void {
    setExpanded(new Set());
  }

  function addTaskTo(list: TaskList): void {
    // The quick-add dialog reads activeListId for its default folder.
    appStore.setView('folders', list.id);
    appStore.setQuickAdd(true);
  }

  async function removeFolder(list: TaskList): Promise<void> {
    if (!window.confirm(t('folder.delete_confirm'))) return;
    await appStore.deleteList(list.id);
  }

  const openTask = (id: string, dayAt?: number) => appStore.setEditingTask(id, dayAt ?? null);

  function folderCard(list: TaskList) {
    const folderTasks = groups.map.get(list.id) ?? [];
    const open = expanded.has(list.id);
    const category = folderCategory(list.icon, list.name);
    const Icon = category.Icon;
    const openCount = folderTasks.filter((task) => task.status !== 'done').length;
    return (
      <article className="folder-card" key={list.id} data-open={open ? 'true' : 'false'}>
        <div className="folder-card__head">
          <button
            type="button"
            className="folder-card__toggle"
            aria-expanded={open}
            onClick={() => toggle(list.id)}
          >
            <span className="folder-card__icon">
              <Icon size={20} strokeWidth={1.7} aria-hidden />
            </span>
            <span className="folder-card__text">
              <strong>{displayName(list.name, t)}</strong>
              <span>
                {t('list.count', { count: openCount })}
                {folderTasks.length !== openCount ? ` · ${t('folder.done_count', { count: folderTasks.length - openCount })}` : ''}
              </span>
            </span>
            <ChevronDown
              size={18}
              className={open ? 'folder-card__chevron is-open' : 'folder-card__chevron'}
              aria-hidden
            />
          </button>
          <div className="folder-card__tools">
            <button
              type="button"
              className="iconbtn folder-card__tool"
              aria-label={t('folder.edit')}
              title={t('folder.edit')}
              onClick={() => setDraft({ id: list.id, name: list.name, icon: list.icon || 'list' })}
            >
              <Pencil size={15} />
            </button>
            <button
              type="button"
              className="iconbtn folder-card__tool folder-card__tool--danger"
              aria-label={t('folder.delete')}
              title={t('folder.delete')}
              onClick={() => void removeFolder(list)}
            >
              <Trash2 size={15} />
            </button>
          </div>
        </div>
        <div className={open ? 'folder-card__bodywrap is-open' : 'folder-card__bodywrap'}>
          <div className="folder-card__bodyinner">
            <div className="folder-card__body">
              {folderTasks.length === 0 ? (
                <div className="folder-card__empty">{t('folder.empty')}</div>
              ) : (
                <div className="tasklist folder-card__tasks">
                  {folderTasks.map((task) => (
                    <TaskCard
                      key={task.id}
                      task={task}
                      onOpen={openTask}
                      dayAt={task.due?.at}
                    />
                  ))}
                </div>
              )}
              <button
                type="button"
                className="folder-add"
                onClick={() => addTaskTo(list)}
              >
                <Plus size={15} aria-hidden />
                {t('folder.add_task')}
              </button>
            </div>
          </div>
        </div>
      </article>
    );
  }

  const unfiledCard =
    groups.unfiled.length > 0 ? (
      <article className="folder-card" key="__unfiled__" data-open="true">
        <div className="folder-card__head">
          <button type="button" className="folder-card__toggle" aria-expanded>
            <span className="folder-card__icon">
              <FolderPlus size={20} strokeWidth={1.7} aria-hidden />
            </span>
            <span className="folder-card__text">
              <strong>{t('folder.unfiled')}</strong>
              <span>{t('list.count', { count: groups.unfiled.length })}</span>
            </span>
            <ChevronDown size={18} className="folder-card__chevron is-open" aria-hidden />
          </button>
        </div>
        <div className="folder-card__bodywrap is-open">
          <div className="folder-card__bodyinner">
            <div className="folder-card__body">
              <div className="tasklist folder-card__tasks">
                {groups.unfiled.map((task) => (
                  <TaskCard key={task.id} task={task} onOpen={openTask} dayAt={task.due?.at} />
                ))}
              </div>
            </div>
          </div>
        </div>
      </article>
    ) : null;

  return (
    <div className="content__inner folders">
      <div className="folders__bar">
        <div>
          <h2 className="folders__title">{t('folder.title')}</h2>
          <p className="folders__sub">{t('folder.hint')}</p>
        </div>
        <div className="row" style={{ gap: 'var(--space-2)' }}>
          {expanded.size > 0 ? (
            <Button small variant="text" onClick={collapseAll}>
              {t('folder.collapse_all')}
            </Button>
          ) : null}
          <button
            type="button"
            className="btn btn--primary btn--small"
            onClick={() => setDraft({ name: '', icon: 'list' })}
          >
            <FolderPlus size={15} aria-hidden />
            {t('folder.new')}
          </button>
        </div>
      </div>

      {lists.length === 0 && groups.unfiled.length === 0 ? (
        <EmptyState
          icon={<FolderPlus size={44} strokeWidth={1.4} />}
          title={t('folder.empty_all')}
          subtitle={t('folder.empty_all_hint')}
          action={
            <button
              type="button"
              className="btn btn--primary"
              onClick={() => setDraft({ name: '', icon: 'list' })}
            >
              {t('folder.new')}
            </button>
          }
        />
      ) : null}

      <div className="folders__list">
        {lists.map(folderCard)}
        {unfiledCard}
      </div>

      {draft ? (
        <FolderEditor
          key={draft.id ?? 'new'}
          initial={draft}
          isNew={!draft.id}
          onClose={() => setDraft(null)}
        />
      ) : null}
    </div>
  );
}

function FolderEditor({
  initial,
  isNew,
  onClose,
}: {
  initial: FolderDraft;
  isNew: boolean;
  onClose: () => void;
}) {
  const t = useT();
  const [name, setName] = useState(initial.name);
  const [icon, setIcon] = useState(initial.icon || 'list');
  const [error, setError] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);

  async function save(): Promise<void> {
    const trimmed = name.trim();
    if (!trimmed) {
      setError(t('folder.name_required'));
      return;
    }
    setSaving(true);
    setError(null);
    try {
      if (isNew) {
        await appStore.createList(trimmed, icon);
      } else if (initial.id) {
        if (trimmed !== initial.name) await appStore.renameList(initial.id, trimmed);
        if (icon !== (initial.icon || 'list')) await appStore.setListIcon(initial.id, icon);
      }
      onClose();
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : t('common.error'));
    } finally {
      setSaving(false);
    }
  }

  const resolved = folderCategory(icon, name);

  return (
    <Modal
      title={isNew ? t('folder.new') : t('folder.edit')}
      onClose={onClose}
      footer={
        <>
          <div className="topbar__spacer" />
          <button type="button" className="btn btn--secondary" onClick={onClose}>
            {t('common.cancel')}
          </button>
          <button type="button" className="btn btn--primary" onClick={() => void save()} disabled={saving}>
            {t('common.save')}
          </button>
        </>
      }
    >
      <Field label={t('folder.name')} htmlFor="folder-name">
        <input
          id="folder-name"
          className="input"
          value={name}
          autoFocus
          onChange={(event) => setName(event.target.value)}
          placeholder={t('folder.name_placeholder')}
          onKeyDown={(event) => {
            if (event.key === 'Enter') void save();
          }}
        />
      </Field>
      <Field label={t('folder.icon')} hint={t('folder.icon_hint')}>
        <div className="folder-icons" role="radiogroup" aria-label={t('folder.icon')}>
          {FOLDER_ICON_CATEGORIES.map((category) => {
            const Icon = category.Icon;
            const chosen = category.id === resolved.id;
            return (
              <button
                key={category.id}
                type="button"
                className={chosen ? 'folder-icons__item is-chosen' : 'folder-icons__item'}
                title={category.id}
                aria-label={`${t('folder.icon')}: ${category.id}`}
                aria-pressed={chosen}
                onClick={() => setIcon(category.id)}
              >
                <Icon size={19} strokeWidth={1.7} aria-hidden />
              </button>
            );
          })}
        </div>
      </Field>
      {error ? <div className="notice" style={{ marginTop: 'var(--space-3)' }}>{error}</div> : null}
    </Modal>
  );
}
