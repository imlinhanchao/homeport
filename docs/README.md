# Homeport · 母港 — 产品网站（docs）

> 安静值守，随时接手。

这是 **Homeport / 母港** 的产品官网。版式与信息密度参考 **Echo 主页**（`audio_book/echo-app/docs`）的布局与组件语言——紧凑的双栏 Hero、产品卡片、表格化参数、平台下载卡；**配色严格对齐 Homeport App 当前主题**（`app/lib/core/theme/app_theme.dart` 中的 `OpsColors`），而不是参考站的暖金色。

纯静态 HTML / CSS / JS，可直接放到任意静态服务器，或作为 GitHub Pages 的 `/docs` 目录。

## 本地预览

```bash
cd docs
python3 -m http.server 8080
# 打开 http://localhost:8080
```

## 目录结构

```text
docs/
├── index.html               # 单页站点
├── assets/
│   ├── css/
│   │   ├── fonts.css        # Inter / JetBrains Mono 自托管字体
│   │   ├── tokens.css       # 设计令牌：App 同款明暗双主题
│   │   └── site.css         # 组件与响应式
│   ├── js/site.js           # 主题、滚动导航、双模 Tab、Release、复制、平台推荐
│   ├── fonts/               # 仅拉丁字体（中文使用系统字体，见许可证说明）
│   └── img/
│       ├── favicon.svg      # App 同款深色底「港门」标记
│       ├── og-cover.png     # 社交分享封面
│       └── app-*.png        # Android 模拟器实拍 App 界面
└── README.md
```

## 设计系统

### 配色（对齐 App）

| 令牌 | 暗色（默认） | 浅色 |
| --- | --- | --- |
| 画布 `--bg` | `#0A0D12` | `#F4F5F7` |
| 卡片 `--bg-elevated` | `#131820` | `#FFFFFF` |
| 分层 `--bg-soft` | `#1A212C` | `#ECEFF3` |
| 描边 `--line` | `#232C3A` | `#E3E7EE` |
| 文字 `--ink` | `#F3F5F8` | `#0F141B` |
| 品牌 / 主操作 `--primary` | `#F2A33C` | `#D98218`（填充）/ `#8F4F08`（文字） |
| 信息蓝 `--info` | `#38BDF8` | `#0369A1` |
| 成功 / 告警 / 危险 | `#22C55E` / `#F59E0B` / `#EF4444` | `#15803D` / `#9A4508` / `#B91C1C` |
| 终端 `--terminal-bg` | `#07090D` | `#0A0D12` |

颜色来自 `OpsColors.dark` / `OpsColors.light`：深海军黑画布、琥珀品牌色与信息蓝/绿/红状态色。浅色主题保留 App 品牌琥珀 `#D98218` 作为填充按钮底色（配深色文字），文字/图标类强调色则用同色相加深的 `#8F4F08` 以满足 WCAG AA。

### 排版与布局

- 正文/标题使用 **Inter + 系统中文字体**（PingFang SC / HarmonyOS Sans / Microsoft YaHei / Noto Sans CJK），与 App 的原生字体观感一致；中文不额外打包 webfont。
- 等宽使用 JetBrains Mono（版本号、代码、指标标签）。
- 容器宽 `1120px`，8pt 间距体系，卡片圆角 16px，控件 12px。
- 暗色为默认主题，浅色为“日光”主题；选择写入 `localStorage`，键名 `homeport-site-theme`。

### 交互

- 双模对比用 `role="tablist"` Tab 组件，支持方向键 / Home / End。
- 下载区自动读取 `imlinhanchao/homeport` 的 GitHub 最新 Release（版本、日期、资产、SHA-256；缓存 5 分钟，失败时静态兜底）。
- 自动识别系统（Android / iOS / HarmonyOS / Windows / macOS / Linux）并推荐对应下载卡，主按钮与资产文件名/体积同步更新。
- 支持“GitHub 直连 / ghfast.top 加速镜像”线路切换，持久化到 `localStorage`；镜像只重写 Release 资产下载地址，文档与 GitHub 页面链接保持不变。
- iOS 暂未随 Release 分发：iOS 卡片与主按钮会显示安装/源码构建入口；服务端二进制按当前系统匹配（Linux/macOS amd64·arm64、Windows amd64）。
- 代码块一键复制；导航滚动高亮；首屏与卡片轻量滚动揭示（尊重 `prefers-reduced-motion`）。
- 表格容器可键盘聚焦横向滚动，移动端表格不撑破页面。

## App 截图

`assets/img/app-hosts.png`、`app-detail.png`、`app-alerts.png` 截取自 **Android 模拟器**
（`Medium_Phone_API_37.0`，1080 × 2400）上真实运行的 Homeport Flutter App，不是手绘示意图。

截图使用虚构演示数据（`web-01`、`db-01`、`edge-hk` 等主机与 127.0.0.x 内网地址），指标曲线与告警均为本地演示环境生成；真实服务端与数据库未被修改，也未出现在图片中。

## 部署

**GitHub Pages**：仓库 Settings → Pages → *Deploy from a branch*，分支 `main`、目录 `/docs`。

**Nginx 示例**：

```nginx
location /homeport/ {
    alias /path/to/repo/docs/;
    try_files $uri $uri/ /homeport/index.html;
    add_header Cache-Control "public, max-age=3600";
}
location /homeport/assets/fonts/ {
    alias /path/to/repo/docs/assets/fonts/;
    add_header Cache-Control "public, max-age=31536000, immutable";
}
```

## 字体许可

- **Inter** — SIL Open Font License 1.1
- **JetBrains Mono** — SIL Open Font License 1.1

详见 `assets/fonts/LICENSES.md`。中文使用系统字体，不随站点分发。
