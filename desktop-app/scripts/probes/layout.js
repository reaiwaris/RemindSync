/**
 * Layout probe: find out what makes the settings page scroll past its content.
 * Run with: node scripts/page-eval.mjs --port 9333 --file scripts/probes/layout.js
 */

const q = (selector) => document.querySelector(selector);

const describe = (name, el) => {
  if (!el) return { name, missing: true };
  const style = getComputedStyle(el);
  const rect = el.getBoundingClientRect();
  return {
    name,
    height: Math.round(rect.height),
    top: Math.round(rect.top),
    bottom: Math.round(rect.bottom),
    client: el.clientHeight,
    scroll: el.scrollHeight,
    overflowY: style.overflowY,
    paddingBottom: style.paddingBottom,
    paddingTop: style.paddingTop,
    minHeight: style.minHeight,
    height_: style.height,
    display: style.display,
    gridRows: style.gridTemplateRows,
  };
};

const sections = [...document.querySelectorAll('.section')];
const last = sections[sections.length - 1];
const content = q('.content');
const scrollers = [...document.querySelectorAll('*')].filter((el) => {
  const style = getComputedStyle(el);
  return (style.overflowY === 'auto' || style.overflowY === 'scroll') && el.scrollHeight > el.clientHeight + 4;
});

return {
  viewport: { innerHeight: window.innerHeight, innerWidth: window.innerWidth },
  documentScroll: {
    bodyScrollHeight: document.body.scrollHeight,
    htmlScrollHeight: document.documentElement.scrollHeight,
    bodyOverflow: getComputedStyle(document.body).overflowY,
    htmlOverflow: getComputedStyle(document.documentElement).overflowY,
  },
  elements: [
    describe('html', document.documentElement),
    describe('body', document.body),
    describe('#root', q('#root')),
    describe('.app', q('.app')),
    describe('.main', q('.main')),
    describe('.content', content),
    describe('.view', q('.view')),
    describe('.sidebar', q('.sidebar')),
  ],
  scrollersWithOverflow: scrollers.map((el) => ({
    tag: el.tagName.toLowerCase(),
    cls: typeof el.className === 'string' ? el.className : '',
    client: el.clientHeight,
    scroll: el.scrollHeight,
    overflow: el.scrollHeight - el.clientHeight,
  })),
  sectionCount: sections.length,
  lastSection: last
    ? {
        head: last.querySelector('.section__head')?.textContent?.trim() ?? '',
        bottom: Math.round(last.getBoundingClientRect().bottom),
      }
    : null,
  emptyTailPx: last && content ? Math.round(content.clientHeight - (last.getBoundingClientRect().bottom - content.getBoundingClientRect().top) + content.scrollTop) : null,
};
