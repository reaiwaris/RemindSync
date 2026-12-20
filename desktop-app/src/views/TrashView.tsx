import { RotateCcw, Trash2 } from 'lucide-react';
import { useMemo } from 'react';
import { useT } from '../i18n/useT';
import { askConfirm } from '../state/confirm';
import { appStore, useApp } from '../state/store';
import { Button, EmptyState } from '../components/primitives';

/**
 * 「最近删除」：删掉的任务在这儿留 24 小时，随时能要回来。
 *
 * 桌面端本来就是软删除（`deleted` + `deletedAt`），以前只是没有入口 ——
 * 删掉的东西只能靠那条 5 秒的撤销 toast 抓回来，错过就没了。
 */
const KEEP_MS = 24 * 60 * 60 * 1000;

export function TrashView() {
  const t = useT();
  const tasks = useApp((s) => s.tasks);

  const rows = useMemo(() => {
    const now = Date.now();
    return tasks
      .filter((task) => task.deleted && task.deletedAt && now - task.deletedAt < KEEP_MS)
      .sort((a, b) => (b.deletedAt ?? 0) - (a.deletedAt ?? 0));
  }, [tasks]);

  const left = (deletedAt: number): string => {
    const ms = deletedAt + KEEP_MS - Date.now();
    if (ms <= 0) return t('trash.left_soon');
    const hours = Math.floor(ms / 3_600_000);
    if (hours >= 1) return t('trash.left_hours').replace('{n}', String(hours));
    const minutes = Math.max(1, Math.floor(ms / 60_000));
    return t('trash.left_minutes').replace('{n}', String(minutes));
  };

  return (
    <div className="content__inner">
      <section className="section">
        <header className="section__head">{t('trash.title')}</header>
        {(
          rows.length > 0 ? (
            <Button
              variant="text"
              onClick={() => {
                void askConfirm({
                  title: t('trash.purge_all'),
                  message: t('trash.purge_confirm'),
                  confirmLabel: t('trash.purge_all'),
                  danger: true,
                }).then((ok) => {
                  if (ok) void appStore.purgeTrash();
                });
              }}
            >
              <Trash2 size={15} />
              {t('trash.purge_all')}
            </Button>
          ) : null
        )}
        <p className="muted" style={{ marginTop: 0, marginBottom: 'var(--space-3)' }}>
          {t('trash.subtitle')}
        </p>

        {rows.length === 0 ? (
          <EmptyState
            icon={<Trash2 size={44} strokeWidth={1.5} />}
            title={t('trash.empty')}
            subtitle={t('trash.empty_hint')}
          />
        ) : (
          <ul className="trashlist">
            {rows.map((task) => (
              <li key={task.id} className="trashlist__row">
                <div className="trashlist__main">
                  <div className="trashlist__title">{task.title}</div>
                  <div className="trashlist__meta">{left(task.deletedAt ?? Date.now())}</div>
                </div>
                <Button variant="text" onClick={() => void appStore.restoreTask(task.id)}>
                  <RotateCcw size={15} />
                  {t('trash.restore')}
                </Button>
              </li>
            ))}
          </ul>
        )}
      </section>
    </div>
  );
}
