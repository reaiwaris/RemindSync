/**
 * Settings page: how much empty space is left below the last block, and why the
 * page can still scroll.
 * Run with: node scripts/page-eval.mjs --port <port> --file scripts/probes/settings-tail.js
 */

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// Make sure we are actually on the settings view (clicking is idempotent).
const settingsButton = [...document.querySelectorAll('button')].find((b) => (b.textContent || '').trim() === '设置');
const alreadyThere = [...document.querySelectorAll('.section__head')].some((el) => (el.textContent || '').includes('外观'));
if (!alreadyThere && settingsButton) {
  settingsButton.click();
  await sleep(600);
}

const content = document.querySelector('.content');
if (!content) return { error: 'no .content element' };

/**
 * Scroll to the end, to the middle and to the end again, recording the scroll
 * height each time: with `content-visibility: auto`, off-screen blocks are
 * estimated, and a bad estimate would make the scrollbar jump while scrolling.
 */
const samples = [];
for (const ratio of [1, 0.5, 1]) {
  content.scrollTop = (content.scrollHeight - content.clientHeight) * ratio;
  await sleep(220);
  samples.push({ ratio, scrollHeight: content.scrollHeight, scrollTop: Math.round(content.scrollTop) });
}

content.scrollTop = content.scrollHeight;
await sleep(250);

const sections = [...document.querySelectorAll('.section')];
const last = sections[sections.length - 1] ?? null;
const contentRect = content.getBoundingClientRect();
const contentStyle = getComputedStyle(content);

// The deepest element inside .content — that is what the scroll height is made of.
let deepest = null;
let deepestBottom = -Infinity;
for (const el of content.querySelectorAll('*')) {
  const rect = el.getBoundingClientRect();
  if (rect.height > 0 && rect.bottom > deepestBottom) {
    deepestBottom = rect.bottom;
    deepest = el;
  }
}

return {
  contentClientHeight: content.clientHeight,
  contentScrollHeight: content.scrollHeight,
  /** Scrollbar stability: content-visibility must not change the scroll height. */
  scrollHeightSamples: samples,
  scrollHeightStable: new Set(samples.map((s) => s.scrollHeight)).size === 1,
  scrollableBy: content.scrollHeight - content.clientHeight,
  scrollTop: Math.round(content.scrollTop),
  paddingBottom: contentStyle.paddingBottom,
  paddingTop: contentStyle.paddingTop,
  sectionCount: sections.length,
  lastSectionHead: last?.querySelector('.section__head')?.textContent?.trim() ?? null,
  lastSectionBottom: last ? Math.round(last.getBoundingClientRect().bottom) : null,
  contentBottomEdge: Math.round(contentRect.bottom),
  tailWhitespacePx: last ? Math.round(contentRect.bottom - last.getBoundingClientRect().bottom) : null,
  lastSectionMarginBottom: last ? getComputedStyle(last).marginBottom : null,
  deepestElement: deepest
    ? {
        tag: deepest.tagName.toLowerCase(),
        cls: typeof deepest.className === 'string' ? deepest.className : '',
        bottom: Math.round(deepestBottom),
      }
    : null,
  /** Anything that extends the scroll area beyond the last visible block. */
  oversizedChildren: [...content.children].map((el) => {
    const style = getComputedStyle(el);
    return {
      tag: el.tagName.toLowerCase(),
      cls: typeof el.className === 'string' ? el.className : '',
      height: Math.round(el.getBoundingClientRect().height),
      marginBottom: style.marginBottom,
      paddingBottom: style.paddingBottom,
      minHeight: style.minHeight,
    };
  }),
};
