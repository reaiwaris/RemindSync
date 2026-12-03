# site/ · RemindSync 官网

这是 RemindSync 的项目主页（应用介绍站），纯静态 HTML/CSS/JS，**没有任何构建步骤**，
也没有外部 CDN 依赖——所有资源都在本目录内，断网也能跑。

> **线上地址待定。** Gitee Pages 服务已停止（`/repos/{owner}/{repo}/pages` 返回 405，
> 仓库「服务 → 集成与服务」里已无 Pages 入口，帮助中心的 Pages 文档也已下架），
> 因此 `*.gitee.io` 目前无法开通。站点已入库，换任意静态托管（GitHub Pages /
> Cloudflare Pages / Netlify 等）上传本目录即可，无需改动代码。

---

## 一、目录结构

```
site/
├── index.html          单页官网（全部内容在这一页）
├── robots.txt
├── sitemap.xml
└── assets/
    ├── css/style.css   全部样式，含深/浅两套主题变量
    ├── js/parse.js     一句话识别的简化演示（本地正则 + 日期算术）
    ├── js/main.js      主题切换 / 导航 / 演示渲染
    └── img/            截图与图标（jpg，已压缩）
```

## 二、本地预览

双击 `index.html` 就能看（全部是相对路径）。更接近线上的方式：

```powershell
python -m http.server 8899 --directory D:/vibe_coding/my_web/site
# 浏览器打开 http://127.0.0.1:8899/
```

## 三、部署到哪里

站点是纯静态目录，任何静态托管都能直接用，**不需要构建、不需要 Node**：

| 平台 | 免费额度 | 网址形态 | 备注 |
|---|---|---|---|
| GitHub Pages | 有 | `用户名.github.io/仓库名` | 与 juniexd.github.io/NextTodo 同款 |
| Cloudflare Pages | 有 | `项目名.pages.dev`，可绑自有域名 | 支持直接拖拽上传 |
| Netlify / Vercel | 有 | `项目名.netlify.app` 等 | 同上 |
| 国内对象存储静态托管 | 按量 | 默认域名可直连 | 绑自有域名需 ICP 备案 |

> Gitee Pages 已下线，`gitee.io` 这条路径走不通了。

## 四、内容维护要点

| 要改什么 | 改哪里 |
|---|---|
| 版本号、下载链接 | `index.html` 里搜 `1.86.57` / `1.3.88`，四处都要改（首屏按钮、下载卡片、页脚、CTA） |
| 文案 | 直接改 `index.html`，全部是静态文本，没有模板语法 |
| 配色 | `assets/css/style.css` 顶部的 `:root` 与 `html[data-theme="light"]` 两组变量 |
| 截图 | 换掉 `assets/img/shot-*.jpg`，保持 576×1280 即可 |
| 一句话演示的识别规则 | `assets/js/parse.js` |

配色与 App 保持一致：墨黑 `#0A0A0A` / 纸白 `#FFFFFF`，强调色只有逾期橙 `#F0A020`、
优先级红 `#E5484D`、绿 `#5FB865`。细节见 `app_flutter/docs/配色表.md`。

## 五、几个实现上的取舍

- **无构建、无依赖**：不引入框架和 CDN，一个文件改完就能上线，也不会因为外部资源被墙而白屏。
- **主题跟随系统**，右上角可手动切换，选择存在 `localStorage`（键名 `rs-theme`）。
- **一句话演示是简化版**：复刻 App 里「本地正则 + 日期算术」的思路，用来让人直观看到
  识别效果；真实 App 的规则更全（英文长句、更多单位、更多时间段词）。页面上已注明这是演示。
- **截图是 App 真实界面**，来自 `prepared-media/reference/`。