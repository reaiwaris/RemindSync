/**
 * 自绘标题栏（桌面壳专用）。
 *
 * Windows / Linux 的窗口是无边框的（`frame: false`，见 desktop/main.mjs），
 * 系统那条白色标题栏没有了——用户截图里它和应用深色界面完全割裂。这里用
 * 页面自己画一条：底色/文字色全部走 tokens，跟着浅色/深色主题一起变。
 *
 * 交互上的三件事：
 *  - 整条是拖拽区（`-webkit-app-region: drag`），按钮那一组显式标成 no-drag；
 *  - 双击标题栏最大化 / 还原（Windows 的对拖拽区的原生行为也仍然有效）；
 *  - 关闭按钮 hover 是红色（Windows 习惯），最小化/最大化用中性 hover。
 *
 * 浏览器里 `window.remindsyncDesktop` 不存在，整个组件渲染为 null——普通网页
 * 没有窗口可以控制。
 */

import { useEffect, useState } from 'react';
import { Minus, Square, Copy, X } from 'lucide-react';
import { desktopBridge } from '../desktop';
import { useT } from '../i18n/useT';

export function TitleBar() {
  const t = useT();
  const bridge = desktopBridge();
  const [maximized, setMaximized] = useState(false);
  const [platform, setPlatform] = useState('');

  useEffect(() => {
    if (!bridge) return undefined;
    let alive = true;
    void bridge
      .info()
      .then((info) => {
        if (alive) setPlatform(info.platform);
      })
      .catch(() => undefined);
    void bridge
      .isMaximized?.()
      .then((value) => {
        if (alive) setMaximized(Boolean(value));
      })
      .catch(() => undefined);
    // 双击标题栏 / Win+↑ / 系统菜单都会改状态，主进程广播过来，这里只负责换图标。
    const dispose = bridge.onCommand((command) => {
      if (command.channel === 'window-state') setMaximized(Boolean(command.payload));
    });
    return () => {
      alive = false;
      dispose();
    };
  }, [bridge]);

  if (!bridge) return null;
  // macOS 保留系统红绿灯（hiddenInset），这里只留一条可拖拽的空白。
  if (platform === 'darwin') return <div className="titlebar titlebar--mac" />;

  const toggle = async () => {
    try {
      const next = await bridge.toggleMaximize?.();
      if (typeof next === 'boolean') setMaximized(next);
    } catch {
      /* 窗口操作失败不该冒泡到界面 */
    }
  };

  return (
    <div className="titlebar" onDoubleClick={() => void toggle()}>
      <img className="titlebar__logo" src="/icons/icon-192.png" alt="" width={16} height={16} draggable={false} />
      <span className="titlebar__name">{t('app.name')}</span>
      <div className="titlebar__spacer" />
      <div className="titlebar__controls">
        <button
          type="button"
          className="titlebar__btn"
          aria-label={t('titlebar.minimize')}
          title={t('titlebar.minimize')}
          onClick={() => void bridge.minimize?.()}
        >
          <Minus size={16} strokeWidth={1.6} aria-hidden />
        </button>
        <button
          type="button"
          className="titlebar__btn"
          aria-label={maximized ? t('titlebar.restore') : t('titlebar.maximize')}
          title={maximized ? t('titlebar.restore') : t('titlebar.maximize')}
          onClick={() => void toggle()}
        >
          {maximized ? <Copy size={13} strokeWidth={1.6} aria-hidden /> : <Square size={13} strokeWidth={1.6} aria-hidden />}
        </button>
        <button
          type="button"
          className="titlebar__btn titlebar__btn--close"
          aria-label={t('titlebar.close')}
          title={t('titlebar.close')}
          onClick={() => void bridge.close?.()}
        >
          <X size={16} strokeWidth={1.6} aria-hidden />
        </button>
      </div>
    </div>
  );
}
