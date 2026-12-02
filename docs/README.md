# 母港 Homeport · 产品网站（docs）

> 为服务器，留一盏灯。

这是 **Homeport / 母港** 的产品官网：一套编辑设计（editorial）风格的静态站点，视觉语言取自高级时装杂志式版面——米白纸面、Didone 衬线、极细字距的等宽标签、琥珀色的一盏灯、大量留白与慢速动效；内容与信息全部来自 Homeport 真实的产品能力。

站点为纯静态 HTML / CSS / JS：无构建步骤、无外部运行时依赖（字体已本地化），可以直接放到任意静态服务器或 GitHub Pages 的 `/docs` 目录。

## 本地预览

```bash
cd docs
python3 -m http.server 8080
# 打开 http://localhost:8080
```

也可以直接用浏览器打开 `index.html`（少数浏览器对本地字体/剪贴板的限制不影响阅读）。

## 目录结构

```text
docs/
├── index.html                  # 单页站点
├── assets/
│   ├── css/
│   │   ├── fonts.css           # 自托管拉丁字体 @font-face
│   │   ├── tokens.css          # 三层设计令牌：原始 → 语义 → 主题（明 / 暗）
│   │   ├── site.css            # 壳层、Hero、能力卡片与动效
│   │   └── sections.css        # 双模、App、时刻、夜间章节、问答、下载、页脚
│   ├── js/site.js              # 渐进增强交互：主题、揭示、按钮、菜单、横向滚动
│   ├── fonts/                  # Bodoni Moda / Inter / JetBrains Mono / Noto Serif CJK 子集
│   └── img/
│       ├── favicon.svg         # 母港「港门」标记
│       ├── og-cover.png        # 社交分享封面
│       └── app-*.png           # Android 模拟器实拍 App 界面（主机 / 监控 / 告警）
├── scripts/subset-cjk-font.sh  # 依据页面用字重新生成中文字体子集
└── README.md
```

## 设计系统摘要

- **色彩**：纸面 `#F3EEE4`、墨 `#14110C`、夜海 `#0B111E`、灯 `#F2A33C`。琥珀只作品牌与状态灯，红 / 绿严格用于告警语义（与 `design/logo/README.md` 的品牌规则一致）。
- **字体**：Bodoni Moda（拉丁展示）、Noto Serif CJK SC（中文标题，按页面用字做了本地子集）、Inter（正文拉丁）、JetBrains Mono（技术标签）。正文中文回落到系统字体（PingFang SC / HarmonyOS Sans / Microsoft YaHei / Noto Sans CJK），保证多端观感自然。
- **排版**：8pt 间距体系、`rem` 字号阶、正文 ≥ 14px；展示字号使用 `clamp()` 流体缩放，并同时受视口高度约束（`min(vw, vh)`），因此在 1920×1080 @125% 缩放的笔电视口（约 1536×730 CSS px）上首屏仍能完整看到标题、CTA 与港门图版。
- **主题**：默认日间，`localStorage` 记忆用户的夜间选择；两套主题都由语义令牌推导，并非简单反色。
- **动效**：只动 `transform` / `opacity`，100–1100ms，`prefers-reduced-motion` 下全部降级为静态；滚动揭示、逐行点亮、数据描线、灯点呼吸均为渐进增强。
- **无障碍**：语义化 landmark、跳转链接、键盘可达、可见焦点环、`details/summary` 问答、`tablist` 双模切换、`aria-hidden` 装饰性界面示意、对比度按 WCAG AA 设计。

## App 截图

`assets/img/app-hosts.png`、`app-detail.png`、`app-alerts.png` 均截取自 **Android 模拟器**
（`Medium_Phone_API_37.0`，1080 × 2400）上真实运行的 Homeport Flutter App，而不是手绘示意图。

截图使用的演示服务端与主机数据均为虚构：主机名（`web-01`、`db-01`、`edge-hk` 等）、
内网地址、指标曲线与告警事件都由本地演示环境生成，不包含任何真实基础设施信息。
如需重新截图，可在模拟器里登录一个演示用 Homeport 服务端，再按相同页面截取并替换同名文件。

## 编辑指南

- **文案**：直接改 `index.html`，中文标题类内容使用 `.serif` 字体栈。
- **链接**：GitHub 地址统一为 `https://github.com/imlinhanchao/svr`；如仓库迁移，可全局替换。
- **颜色 / 间距 / 动效**：只改 `tokens.css` 中的语义层，组件样式不出现裸色值。
- **更换中文展示字体**：修改 `scripts/subset-cjk-font.sh` 中的字体路径后重新运行；或直接替换 `assets/fonts/homeport-serif-cjk.woff2`。

## 部署

**GitHub Pages**：在仓库 Settings → Pages 中选择 *Deploy from a branch*，分支 `main`、目录 `/docs` 即可。

**任意静态服务器**（Nginx 示例）：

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

- **Bodoni Moda** — SIL Open Font License 1.1
- **Inter** — SIL Open Font License 1.1
- **JetBrains Mono** — SIL Open Font License 1.1
- **Noto Serif CJK SC** — SIL Open Font License 1.1（本站使用 `fontTools` 按页面用字生成子集，仅含页面实际出现的字形）

详见 `assets/fonts/LICENSES.md`。
