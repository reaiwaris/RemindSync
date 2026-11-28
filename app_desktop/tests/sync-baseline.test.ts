/**
 * 「电脑端改的东西推不上去」的回归测试。
 *
 * ## 那次故障
 *
 * 用户反馈：手机端建的电脑端能看到，**电脑端建的手机端永远收不到**，而两端
 * 都显示「已同步」。
 *
 * 根因既不在加密也不在协议（那些有 `vectors` / `phone-wire` / `sync-e2e`
 * 守着，双向都是通的），而在**电脑端界面层的一道闸门**：
 *
 *     // useSync.ts
 *     if (!status.unlocked || !status.baselineReady) return;   // ← 写回文档库
 *
 * `baselineReady` 只有**手动解锁**那条路会置起来（`useSync.unlock` 结尾自己
 * 调了 `mergeLocalTasks`）。另外两条路——启动时用系统密钥链静默解锁
 * （`adoptMasterKey`）、新建保险库（`createVault`）——都不会。于是那两种情况
 * 下，界面上加的任务**一条都进不了文档库**，outbox 一直是空的，而「outbox
 * 为空」正是显示「已同步」的判据。拉取不看这个标志，所以手机端推上去的东西
 * 这边照样收得到：表现出来的就是**单向**不同步。
 *
 * ## 为什么 e2e 没抓住
 *
 * `sync-e2e.test.ts` 有「任务从 A 传到 B、B 的修改再传回 A」，但它直接调
 * engine 和 store，**绕过了 useSync 那道闸门**——闸门关着它也照样绿。这是典型
 * 的「测了协议，没测界面到协议的那一段」。
 *
 * 这里补的就是那一段。`SyncService.init()` 依赖真浏览器的 `openStore()`，
 * 在 node 里搭不出来，所以这几条用**源码断言**：守住「三条解锁路径都必须
 * 建立基准」这个结构，而不是某一次的运行时值。Flutter 那边的 `lock_screen_test`
 * 也是这样守 `StrongAlarm.kt` 的。
 */
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

const SRC = join(process.cwd(), 'src', 'core', 'sync');

/**
 * 剥掉注释再断言。
 *
 * 源码断言最容易被自己骗过去：把一行代码注释掉，`toContain('loadTasks()')`
 * 照样成立。红检时就是这么露的馅——所以这里先把 `/* *\/` 和 `//` 去掉。
 * 行尾注释那条用 `[^:]` 排除协议里的 `https://`。
 */
function stripComments(source: string): string {
  return source
    .replace(/\/\*[\s\S]*?\*\//g, '')
    .replace(/^\s*\/\/.*$/gm, '')
    .replace(/([^:])\/\/.*$/gm, '$1');
}

const serviceSrc = stripComments(readFileSync(join(SRC, 'service.ts'), 'utf8'));
const useSyncSrc = stripComments(readFileSync(join(SRC, 'useSync.ts'), 'utf8'));

/** 抠出一个方法/函数的函数体（从签名起，按花括号配平）。 */
function bodyOf(source: string, signature: string): string {
  const start = source.indexOf(signature);
  if (start < 0) throw new Error(`找不到：${signature}`);
  const open = source.indexOf('{', start);
  if (open < 0) throw new Error(`找不到函数体：${signature}`);
  let depth = 0;
  for (let i = open; i < source.length; i += 1) {
    if (source[i] === '{') depth += 1;
    else if (source[i] === '}') {
      depth -= 1;
      if (depth === 0) return source.slice(open, i + 1);
    }
  }
  throw new Error(`函数体没有闭合：${signature}`);
}

describe('界面到协议那一段：三条解锁路径都要建立「界面基准」', () => {
  it('startEngine 会建立基准（三条路都会走到这里）', () => {
    const body = bodyOf(serviceSrc, 'private async startEngine(');
    expect(body).toContain('loadTasks()');
    // 更要紧的一点：只建基准，不要把文档库的任务推给界面。界面手里那份可能
    // 还带着文档库里没有的任务（离线加的），提前覆盖就再也推不上去了。
    expect(body).not.toContain('taskListeners');
  });

  it('静默解锁（adoptMasterKey）之后会把界面任务并进文档库', () => {
    // 整条链路里，adopt 成功后必须接一次 mergeLocalTasks。
    const adoptCall = useSyncSrc.indexOf('adoptMasterKey(');
    expect(adoptCall).toBeGreaterThan(-1);
    const tail = useSyncSrc.slice(adoptCall);
    expect(tail).toContain('mergeLocalTasks');
    // 而且要用它的返回值刷新界面，否则用户看到的是旧列表。
    expect(tail).toContain('remoteRef.current');
  });

  it('新建保险库之后也会把界面任务并进文档库', () => {
    const body = bodyOf(useSyncSrc, 'const createVault = useCallback(');
    expect(body).toContain('mergeLocalTasks');
    expect(body).toContain('remoteRef.current');
  });

  it('手动解锁那条路照旧（它一直是好的，别被改坏）', () => {
    const body = bodyOf(useSyncSrc, 'const unlock = useCallback(');
    expect(body).toContain('mergeLocalTasks');
    expect(body).toContain('remoteRef.current');
  });

  it('闸门本身还在：没建立基准之前不许写回文档库', () => {
    // 这个判断是**正解**，不是问题——问题是有路径没满足它的前置条件。
    // 把它当回归点守着：谁要是为了让推送「跑起来」把这道门拆了，就没
    // `baselineReady` 的意义了（拿还没合并的界面数据当基准，会把别的设备
    // 刚改的东西当成「本机改的」再推回去）。
    const body = bodyOf(useSyncSrc, 'useEffect(');
    void body;
    expect(useSyncSrc).toContain('!status.baselineReady');
  });

  it('mergeLocalTasks 只推文档库里没有的任务（不覆盖别的设备的版本）', () => {
    const body = bodyOf(serviceSrc, 'async mergeLocalTasks(');
    expect(body).toContain('docs.has(docId)');
    expect(body).toContain('outboxPut');
  });
});
