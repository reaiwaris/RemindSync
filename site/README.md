# site/ · RemindSync 官网

这是 RemindSync 的项目主页（应用介绍站），纯静态 HTML/CSS/JS，**没有任何构建步骤**，
也没有外部 CDN 依赖——所有资源都在本目录内，断网也能跑。

线上地址：`https://warisablimit.gitee.io/RemindSync/`（由 Gitee Pages 托管）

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

## 二、部署到 Gitee Pages

Gitee Pages **没有开放 API**，只能在网页控制台开启（`/repos/{owner}/{repo}/pages`
对 GET/POST 都返回 405）。步骤：

1. 在浏览器登录 Gitee；
2. 打开 <https://gitee.com/warisablimit/RemindSync>；
3. 顶部「服务」→「Gitee Pages」；
4. 部署分支选 **main**，部署目录填 **site**；
5. 点「启动 / 更新」，等 1–3 分钟。

首次开启可能要求完成实名认证；免费版有月度流量上限。

> 想换成根域名 `https://warisablimit.gitee.io/`，需要另建一个与用户名同名的仓库
> （`warisablimit`），把站点放到那个仓库里。那样会多一个仓库，本站没有这么做。

### 改了内容怎么发布

Pages 不会自动跟着 git 走，**每次推完都要回控制台点一次「更新」**：

```powershell
git -C D:/vibe_coding/my_web add site
git -C D:/vibe_coding/my_web commit -m "docs(site): ..."
git -C D:/vibe_coding/my_web push
# 然后去 服务 → Gitee Pages → 更新
```

## 三、本地预览

站点用的是相对路径，直接双击 `index.html` 也能看，但更接近线上的方式是起个静态服务器：

```powershell
# 任意静态服务器都行，例如 Python 自带的
python -m http.server 8899 --directory D:/vibe_coding/my_web/site
# 浏览器打开 http://127.0.0.1:8899/
```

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
