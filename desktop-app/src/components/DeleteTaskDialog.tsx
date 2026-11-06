/**
 * 删除重复任务时的二选一。
 *
 * 用户报的 bug：「重复任务勾掉了，但删除还是整串全删」。重复任务在库里只有
 * 一行（`recurrence` 描述整串），所以删除必须让用户说清楚删到哪一层：
 *
 *  - 只删这一次（默认推荐）：只跳过**这一天**，明天以后照旧；
 *  - 删除整个重复任务：整串软删，进「最近删除」，一天内可恢复。
 *
 * 一次性任务不走这里 —— 它们没有「哪一天」的概念，删了就是删了。
 */

import { useState } from 'react';
import { useT } from '../i18n/useT';
import { appStore, useApp } from '../state/store';
import { Button, Modal } from './primitives';
import { formatMonthDay } from '../core/time';
import type { DeleteScope } from '../core/delete';
import type { Task } from '../core/types';

export function DeleteTaskDialog({
  task,
  /** 用户在日历里点的是哪一天；列表/今日不传就是今天。 */
  dayAt,
  onClose,
  /** 动作完成后的收尾（例如关掉编辑面板）。 */
  onDone,
}: {
  task: Task;
  dayAt?: number;
  onClose: () => void;
  onDone?: () => void;
}) {
  const t = useT();
  const locale = useApp((s) => s.locale);
  const [busy, setBusy] = useState<DeleteScope | null>(null);
  const day = dayAt ?? Date.now();

  async function run(scope: DeleteScope): Promise<void> {
    if (busy) return;
    setBusy(scope);
    try {
      await appStore.deleteTaskScoped(task.id, scope, day);
      onDone?.();
      onClose();
    } finally {
      setBusy(null);
    }
  }

  return (
    <Modal
      title={t('task.delete_scope.title')}
      onClose={onClose}
      footer={
        <Button variant="text" onClick={onClose}>
          {t('common.cancel')}
        </Button>
      }
    >
      <div className="stack" style={{ gap: 'var(--space-4)' }}>
        {/* 推荐项放前面，并且是主按钮：大多数时候用户只想少掉这一次。 */}
        <div>
          <Button variant="primary" block loading={busy === 'thisOne'} onClick={() => void run('thisOne')}>
            {t('task.delete_scope.this_one')}
          </Button>
          <div className="dim" style={{ fontSize: 'var(--fs-caption)', marginTop: 'var(--space-2)' }}>
            {t('task.delete_scope.this_one_hint', { date: formatMonthDay(day, locale) })}
          </div>
        </div>
        <div>
          <Button block loading={busy === 'series'} onClick={() => void run('series')}>
            {t('task.delete_scope.series')}
          </Button>
          <div className="dim" style={{ fontSize: 'var(--fs-caption)', marginTop: 'var(--space-2)' }}>
            {t('task.delete_scope.series_hint')}
          </div>
        </div>
      </div>
    </Modal>
  );
}
