import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import { App } from './App';
import { TitleBar } from './components/TitleBar';
import { installDebugApi } from './debug';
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
