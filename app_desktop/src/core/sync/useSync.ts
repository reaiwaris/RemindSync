/**
 * 同步服务和界面之间的桥。
 *
 * 界面这一侧只做三件事：
 *   1. 把设置交给服务（地址改了、密钥填了）；
 *   2. 远端来了新任务 → 刷新界面；
 *   3. 界面上任务变了 → 写回文档库。
 *
 * 真正的加密、合并、推送都在服务里，界面不碰。
 */

import { useCallback, useEffect, useRef, useState } from 'react';
import { SyncService } from './service';
import type { DiagnosticStep, SyncStatus } from './service';
import type { SyncSettings } from '../prefs';
import type { TaskItem } from '../task';

let singleton: SyncService | null = null;

/** 全局只有一个同步服务：设置页、云同步面板、任务列表看的都是同一份状态。 */
export function getSyncService(): SyncService {
  if (!singleton) {
    singleton = new SyncService();
    // 自检脚本要能在真窗口里驱动同步（tools/probe.mjs）。
    // 应用完全跑在本机，这个钩子不往外露任何东西。
    if (typeof window !== 'undefined') {
      (window as unknown as { remindsyncSync?: SyncService }).remindsyncSync = singleton;
    }
  }
  return singleton;
}

/** 订阅同步状态。 */
export function useSyncStatus(): SyncStatus {
  const service = getSyncService();
  const [status, setStatus] = useState<SyncStatus>(() => service.getStatus());
  useEffect(() => service.onStatus(setStatus), [service]);
  return status;
}

export interface SyncBridge {
  service: SyncService;
  status: SyncStatus;
  /** 用 12 词恢复码或主口令打开保险库。 */
  unlock: (credential: string) => Promise<void>;
  /** 新建保险库，返回 12 个词。 */
  createVault: (passphrase: string) => Promise<string[]>;
  /** 诊断：说清楚「网盘上那份 vault.bin 能不能被这把钥匙打开」。 */
  explainVault: (credential: string) => Promise<string>;
  /** 立刻同步一次。 */
  syncNow: () => Promise<void>;
  /** 自检：连接 / 写入 / 钥匙文件。 */
  diagnose: () => Promise<DiagnosticStep[]>;
}

export function useSyncBridge(params: {
  tasks: TaskItem[];
  onRemoteTasks: (tasks: TaskItem[]) => void;
  settings: SyncSettings;
}): SyncBridge {
  const { tasks, onRemoteTasks, settings } = params;
  const service = getSyncService();
  const status = useSyncStatus();

  // 用 ref 存最新的值：回调每次渲染都是新的，塞进依赖数组会让订阅反复重挂。
  const tasksRef = useRef(tasks);
  tasksRef.current = tasks;
  const settingsRef = useRef(settings);
  settingsRef.current = settings;
  const remoteRef = useRef(onRemoteTasks);
  remoteRef.current = onRemoteTasks;

  /* 1. 启动：开本地库、读设备信息。不联网。 */
  useEffect(() => {
    void service.init(settingsRef.current);
  }, [service]);

  /* 2. 设置变了：把新地址接上去（防抖，别每敲一个字就动一次网络）。 */
  const signature = `${settings.url}|${settings.username}|${settings.password}|${settings.root}|${settings.deviceName}`;
  useEffect(() => {
    const timer = setTimeout(() => {
      void service.configure(settingsRef.current);
    }, 700);
    return () => clearTimeout(timer);
  }, [service, signature]);

  /* 3. 远端来了新任务 → 刷新界面。 */
  useEffect(
    () =>
      service.onTasks((remote) => {
        remoteRef.current(remote);
      }),
    [service],
  );

  /* 4. 界面上任务变了 → 写回文档库。 */
  useEffect(() => {
    if (!status.unlocked || !status.baselineReady) return;
    const timer = setTimeout(() => {
      void service.saveTasks(tasksRef.current);
    }, 500);
    return () => clearTimeout(timer);
  }, [service, tasks, status.unlocked, status.baselineReady]);

  /**
   * 启动时自动解锁。
   *
   * 主密钥只在内存里（这是对的：它不该落盘），所以每次重开应用都要重新解锁。
   * 但用户已经把 12 个词填进设置里了，没必要每次都让他再点一遍——
   * 启动时静默试一次，成功就直接同步；失败就安静地停在「未解锁」，
   * 不弹错、不循环（每个进程只试一次）。
   */
  const autoUnlockTried = useRef(false);
  const secretTried = useRef(false);
  useEffect(() => {
    if (autoUnlockTried.current) return;
    const credential = settings.credential?.trim();
    if (!credential || status.unlocked) return;
    autoUnlockTried.current = true;
    void service.unlock(credential).catch(() => undefined);
  }, [service, settings.credential, status.unlocked]);

  /**
   * 启动时先试「本机记住的主密钥」（safeStorage 加密）。
   * 成功就不用再问用户要 12 个词；失败再走上面的凭据自动解锁。
   */
  useEffect(() => {
    if (secretTried.current) return;
    if (status.unlocked) return;
    const bridge = (window as unknown as { remindsync?: { loadSecret?: () => Promise<{ key: string | null }> } }).remindsync;
    if (!bridge?.loadSecret) return;
    secretTried.current = true;
    void bridge
      .loadSecret()
      .then(async (result) => {
        if (!result?.key) return;
        const bytes = Uint8Array.from(atob(result.key), (ch) => ch.charCodeAt(0));
        const adopted = await service.adoptMasterKey(bytes);
        if (!adopted) return;
        // 和手动解锁走同一条收尾：把界面手里那份任务并进文档库。
        //
        // 少了这一步，这一路解锁之后「界面上改的东西能推上去」就一直是关着的
        // ——界面上加的任务只活在页面里，既进不了文档库也推不上去，而 outbox
        // 为空又让状态显示成「已同步」。这正是「电脑端改的永远到不了手机端」。
        const merged = await service.mergeLocalTasks(tasksRef.current);
        remoteRef.current(merged);
      })
      .catch(() => undefined);
  }, [service, status.unlocked]);

  const unlock = useCallback(
    async (credential: string) => {
      await service.configure(settingsRef.current);
      await service.unlock(credential);
      // 解锁成功就把主密钥交给系统密钥链记住，下次启动免解锁。
      try {
        const key = service.currentMasterKey();
        const bridge = (window as unknown as { remindsync?: { saveSecret?: (key: string) => Promise<unknown> } }).remindsync;
        if (key && bridge?.saveSecret) {
          const base64 = btoa(String.fromCharCode(...key));
          await bridge.saveSecret(base64);
        }
      } catch {
        /* 记不住也不影响本次解锁 */
      }
      // 网盘上的任务和本机的任务合起来：本机独有的推上去，两边都有的以网盘为准。
      const merged = await service.mergeLocalTasks(tasksRef.current);
      remoteRef.current(merged);
    },
    [service],
  );

  const explainVault = useCallback(
    (credential: string) => service.explainVault(credential),
    [service],
  );

  const createVault = useCallback(
    async (passphrase: string) => {
      await service.configure(settingsRef.current);
      const words = await service.createVault(passphrase);
      // 新库里本来什么都没有，界面手里那些任务要先并进去，否则它们只活在
      // 页面上：进不了文档库、推不上去，而 outbox 为空又显示「已同步」。
      const merged = await service.mergeLocalTasks(tasksRef.current);
      remoteRef.current(merged);
      return words;
    },
    [service],
  );

  const syncNow = useCallback(async () => {
    await service.configure(settingsRef.current);
    await service.syncNow('manual');
    const merged = await service.loadTasks(tasksRef.current);
    remoteRef.current(merged);
  }, [service]);

  const diagnose = useCallback(() => service.diagnose(), [service]);

  return { service, status, unlock, createVault, explainVault, syncNow, diagnose };
}
