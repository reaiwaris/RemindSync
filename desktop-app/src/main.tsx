import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import { App } from './App';
import { TitleBar } from './components/TitleBar';
import { installDebugApi } from './debug';
import { applyAccent, applyCachedLook, readAccent } from './core/accent';
import './styles/tokens.css';
import './styles/app.css';

/** Add the theme-transition class only around a switch, never permanently. */
function installThemeTransitionGuard(): void {
  const root = document.documentElement;
  let timer: number | undefined;
  const observer = new MutationObserver((records) => {
    for (const record of records) {
      if (record.attributeName !== 'data-theme') continue;
      root.classList.add('theme-transitioning');
      window.clearTimeout(timer);
      timer = window.setTimeout(() => root.classList.remove('theme-transitioning'), 340);
    }
  });
  observer.observe(root, { attributes: true, attributeFilter: ['data-theme'] });
}

installThemeTransitionGuard();
installDebugApi();
// 强调色在 React 挂载之前就贴到 <html>，否则首帧会闪一下默认的墨黑。
// 权益判断在 App 里做：未授权时它会把这里贴的换回默认值。
applyAccent(readAccent());
// 主题与密度同理：先按上次的落地值贴一次，深色用户不会先闪一帧白底。
applyCachedLook();

const container = document.getElementById('root');
if (container) {
  createRoot(container).render(
    <StrictMode>
      {/* 桌面壳把窗口边框画在这里；浏览器里 TitleBar 渲染成 null。 */}
      <div className="appshell">
        <TitleBar />
        <App />
      </div>
    </StrictMode>,
  );
}
