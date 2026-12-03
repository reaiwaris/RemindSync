# site/ · RemindSync 官网

单页静态站，**没有构建步骤**、没有外部 CDN，双击 `index.html` 就能看。

- 线上地址：`https://reaiwaris.github.io/RemindSync/`（GitHub Pages）
- 设计：只有深色一套（取自应用 `AppColors` 的深色值），不做明暗切换
- 语言：中文 / English，右上角切换；素材中英各一套，切换时连截图一起换
- 中文：`?lang=zh`，英文：`?lang=en`

## 目录

```
site/
├── index.html            单页（所有文案都是 data-i18n 占位）
├── robots.txt
├── sitemap.xml
└── assets/
    ├── css/style.css     全部样式
    ├── js/i18n.js        中英文案字典（改文案只动这里 + HTML 的 key）
    ├── js/app.js         语言切换 / 画廊 / 灯箱 / 拖拽演示 / 统计
    └── img/              截图与图标（已压缩，共约 1.3 MB）
```

## 部署到 GitHub Pages

仓库：`https://github.com/reaiwaris/RemindSync`（公开）。

**方式 A：仓库里的 `site/` 目录**

1. 把本目录推到 GitHub 仓库的 `main`；
2. 仓库 → Settings → Pages → Source 选 **Deploy from a branch**；
3. Branch 选 `main`，目录选 **`/site`**，Save；
4. 一两分钟后访问 `https://reaiwaris.github.io/RemindSync/`。

**方式 B：`gh-pages` 分支**

把 `site/` 的内容推到 `gh-pages` 分支根目录，Pages 的 Branch 选 `gh-pages` / `/`。

> 本站是纯静态相对路径，放仓库根、放 `site/`、放 `gh-pages` 都能跑，不用改任何路径。

## 改内容

| 要改什么 | 改哪里 |
|---|---|
| 任意文案（中/英） | `assets/js/i18n.js`，两个语言各一条，key 保持一致 |
| 新增一段可翻译文案 | HTML 里写 `<p data-i18n="your.key"></p>`，再到字典补两条 |
| 版本号 / 下载链接 | `index.html` 里搜 `1.86.63`（安卓）与 `1.3.91`（桌面），首屏、下载区、CTA、页脚各有一处 |
| 截图 | `assets/img/shot-<页面>-<zh|en>.jpg`，宽 640、JPEG 质量 82 |
| 配色 | `assets/css/style.css` 顶部 `:root` |

## 交互（都在 `assets/js/app.js`）

- **语言切换**：改 `html[lang]`、所有 `[data-i18n]`、截图 `data-shot`、爱发电卡片图片，存 `localStorage`
- **画廊**：9 个标签切换截图，点图开灯箱（Esc / 点背景关闭）
- **一句话解析演示**：中英文各一套正则，实时高亮并给结构化结果
- **强提醒演示**：卡片可以真的拖——向右松手=完成，向上=关闭，单击重置
- **爱发电卡片**：悬停跟随鼠标做 3D 倾斜，点击放大
- **统计**：Gitee 公开接口取星标/复刻；下载数只有 GitHub 的 release 接口会给
  （`download_count`），Gitee 不暴露，所以镜像到 GitHub 后才会亮；拿不到就自动隐藏那一格
- **进场动画**：默认可见，JS 确认支持 `IntersectionObserver` 后才启用，另有 800ms 兜底

## 素材来源

`官网/素材/` 里的原始截图（1272×2800 与 2160×1368），用 PowerShell + System.Drawing
压到网页尺寸；不直接引用原图，避免一页几十 MB。
