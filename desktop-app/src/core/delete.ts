/**
 * 删除一条任务时的决策 —— 和手机端 `task_deletion.dart` / `_deleteScoped` 对齐。
 *
 * 用户的抱怨：「重复任务勾掉已经解决了，但是删除的话还是会全删除」。
 * 根因是重复任务在库里只有**一行**：`recurrence` 描述整串，`due` 只是第一次。
 * 点删除若直接软删这一行，整串未来实例一起消失。
 *
 * 所以删除分两种范围：
 *  - thisOne：只删用户点的那一天 —— 把日期 key 记进 `skippedDays`，
 *    整串规则和其它天完全不动；
 *  - series：整串删掉 —— 原来的行为（进最近删除，可恢复）。
 *
 * 这里只有纯决策，不碰数据库、不碰界面，测试可以直接构造任务验证；
 * 真正的写入在 store（`skipTaskDay` / `deleteTask`）。
 */

import { dayKey, hasDayNote } from './time';
import type { Task } from './types';

/** 删除范围：只这一次 / 整串。 */
export type DeleteScope = 'thisOne' | 'series';

export interface DeletePlan {
  /** skip = 只跳过那一天；trash = 走原来的软删除（进最近删除）。 */
  kind: 'skip' | 'trash';
  /** 这次操作针对的那一天。 */
  day: number;
  /** 那一天的日期 key（YYYY-MM-DD），和 skippedDays 里的写法一致。 */
  key: string;
  /** kind === 'skip' 时的完整跳过集合（已排序，可直接交给 updateTask）。 */
  skippedDays?: string[];
}

/**
 * 删除时是否需要先问「只删这一次 / 删整串」。
 *
 * 只有真的会展开成多天的任务才需要问：没有重复规则（一次性任务）、
 * 或者压根没有日期的任务，整串就等于那一条，直接删，行为不变。
 */
export function needsDeleteScopeChoice(task: Task): boolean {
  return Boolean(task.recurrence) && Boolean(task.due);
}

/** 这一天是不是被单独跳过了（只有重复任务有这个概念）。 */
export function isSkippedOn(task: Task, at: number): boolean {
  if (!task.recurrence) return false;
  // 跳过记录理论上只有 `YYYY-MM-DD`，但手机上两种写法的字段同构，统一按日期比。
  return hasDayNote(task.skippedDays, at);
}

/**
 * 把「删哪一天、删多大范围」算成一个计划。
 *
 * [dayAt] 是用户操作的那一天：日历里点某一天传那天的 0 点/时刻，列表/今日
 * 不传就是今天。以前手机端这里写死 `DateTime.now()`，于是在日历里删未来
 * 某一天时跳过的是今天，那一天的卡当然还在 —— 这里必须显式带上那一天。
 */
export function planDelete(task: Task, scope: DeleteScope, dayAt?: number): DeletePlan {
  const day = dayAt ?? Date.now();
  const key = dayKey(day);
  if (scope === 'thisOne' && needsDeleteScopeChoice(task)) {
    const next = new Set(task.skippedDays ?? []);
    next.add(key);
    return { kind: 'skip', day, key, skippedDays: [...next].sort() };
  }
  return { kind: 'trash', day, key };
}
