<p align="center">
  <img src="design/logo/homeport-banner.svg" alt="Homeport · 母港" width="100%" />
</p>

<p align="center">
  <strong>私有化自托管 &amp; 单机直连双模一体的服务器监控、SSH/SFTP 运维、自定义告警、MCP 服务与 AI Agent 控制中心</strong>
</p>

<p align="center">
  <a href="https://github.com/imlinhanchao/homeport/releases"><img src="https://img.shields.io/github/v/release/imlinhanchao/homeport?style=flat-square&amp;logo=github&amp;label=Release&amp;color=F2A33C" alt="GitHub Release" /></a>
  <a href="https://github.com/imlinhanchao/homeport/actions/workflows/release.yml"><img src="https://img.shields.io/github/actions/workflow/status/imlinhanchao/homeport/release.yml?style=flat-square&amp;logo=githubactions&amp;logoColor=white&amp;label=Build" alt="Release Build" /></a>
  <img src="https://img.shields.io/badge/Go-1.27+-00ADD8?style=flat-square&amp;logo=go&amp;logoColor=white" alt="Go 1.27+" />
  <img src="https://img.shields.io/badge/Vue-3.5-4FC08D?style=flat-square&amp;logo=vuedotjs&amp;logoColor=white" alt="Vue 3.5" />
  <img src="https://img.shields.io/badge/Flutter-3.38-02569B?style=flat-square&amp;logo=flutter&amp;logoColor=white" alt="Flutter 3.38" />
  <img src="https://img.shields.io/badge/Docker-Compose-2496ED?style=flat-square&amp;logo=docker&amp;logoColor=white" alt="Docker Compose" />
  <a href="#mcp-客户端接入"><img src="https://img.shields.io/badge/MCP-HTTP%20%7C%20SSE%20%7C%20Stdio-D97706?style=flat-square" alt="MCP Server" /></a>
  <img src="https://img.shields.io/badge/Platforms-Web%20%7C%20Android%20%7C%20iOS%20%7C%20HarmonyOS%20%7C%20Desktop-1E293B?style=flat-square" alt="Supported Platforms" />
</p>

<p align="center">
  <a href="#核心特性">核心特性</a> •
  <a href="#目录结构">目录结构</a> •
  <a href="#快速开始">快速开始</a> •
  <a href="#mcp-客户端接入">MCP 接入</a> •
  <a href="#配置说明">配置说明</a> •
  <a href="#开发与测试">开发与测试</a>
</p>

---

## 简介

**Homeport（母港）** 是一套面向个人开发者与中小运维团队的全平台基础设施运维平台，提供两种协同运作的使用形态：

- **单机客户端（Standalone-First）**：Flutter 客户端开箱即用，无需预先部署后端，直接通过纯 Dart SSH / SFTP / ProxyJump 管理主机、浏览编辑传输文件、拉取前台实时状态快照、在启动时检查阈值告警，并支持本地直连 LLM 进行分级审批式 AI 排障；敏感凭证与 API Key 采用 AES-256-GCM 本地加密并支持可选主密码锁。
- **母港中心化服务端（Homeport Server）**：单二进制服务端 + 内嵌 Web 控制台，提供 24 小时无侵入指标采集与 30 天降采样趋势、PTY 断线驻留、Webhook 多渠道告警、RBAC + 2FA、全链路审计与原生 MCP Server。客户端登录服务端后自动开启 **UUID + LWW 双向同步**，在线走服务端、断网自动降级本地直连。

---

## 核心特性

| 模块 | 能力说明 |
|---|---|
| **多端覆盖** | Web 端（Vue 3 + Naive UI + ECharts + `@xterm/xterm`）与 Flutter 全平台客户端（Android / iOS / HarmonyOS NEXT / Linux / macOS / Windows） |
| **SSH 与 SFTP** | 支持密码、PEM 私钥（含 Passphrase）、`keyboard-interactive`、多级 ProxyJump 跳板机；服务端支持 PTY 断线驻留，客户端支持直连 SFTP 浏览、在线编辑与本地文件上传/下载 |
| **快捷运维** | 主机详情页支持手动维护常用运维指令（含 sudo 开关），点击即通过侧通道执行并就地展示输出与退出码，不跳转终端；主机列表支持多选批量导出 JSON 配置（可选含关联凭证密钥）与批量删除，并支持从配置文件导入恢复主机、分组、凭证与运维指令 |
| **无侵入监控** | 零目标机 Agent 依赖，支持 Linux、macOS（Darwin）与 Windows（OpenSSH + PowerShell）指标采集；服务端支持原始秒级、5 分钟、1 小时降采样（30 天留存） |
| **告警中心** | 支持 CPU、内存、磁盘、Load、网络带宽与离线检测；服务端支持防抖冷却与 Webhook 推送（飞书 / 企业微信 / Slack 等），单机端支持启动自动巡检 |
| **AI 运维助手** | 内置 ReAct 多轮诊断循环，支持 OpenAI 兼容、Anthropic Claude、Google Gemini（服务端额外支持 OpenCode / Cursor CLI），具备只读命令放行、写操作人工审批与高危指令硬拦截 |
| **原生 MCP Server** | 提供 Streamable HTTP（`/mcp`）、Legacy SSE（`/mcp/sse`）与本地 `mcp-stdio` 桥接，按 `metrics_readonly` / `diag_readonly` / `ops_readwrite` 权限档位控制 |
| **安全与同步** | 服务端采用 AES-256-GCM 凭证落盘、JWT + Refresh Token、TOTP 两步验证与操作审计；App 与 Server 之间支持基于 UUID 与墓碑标记的 LWW 自动双向同步 |

---

## 目录结构

```text
homeport/
├── server/          # Go 核心后端（REST API、WebSocket、SSH/ProxyJump 连接池、PTY 驻留、SFTP、监控采集、告警、ReAct Agent、MCP Server）
├── web/             # Vue 3 + Vite + TypeScript + Naive UI + ECharts + @xterm/xterm Web 控制台
├── app/             # Flutter 六端客户端（单机优先直连 SSH/SFTP/AI + AES-256-GCM 本地库 + 远端双向同步）
├── deploy/          # Dockerfile 与 docker-compose.yml
├── design/          # 品牌标识与 Banner 设计规范资产
└── .github/         # 多平台构建与 Release 工作流
```

---

## 快速开始

### 方式一：Docker 一键部署（推荐服务端）

```bash
cd deploy
docker compose up -d --build
```

部署完成后访问 `http://localhost:8080`，按页面向导创建超级管理员账号即可使用。数据默认持久化在 `homeport_data` 卷（`/app/data`）。

### 方式二：本地源码构建 Go 单二进制

```bash
# 1. 构建 Web 静态资源并注入 Go embed 目录
cd web
pnpm install && pnpm build
rm -rf ../server/webdist/dist && mkdir -p ../server/webdist/dist
cp -r dist/* ../server/webdist/dist/

# 2. 编译并启动 Go 单二进制
cd ../server
go build -o bin/homeport ./cmd/homeport
./bin/homeport serve --listen :8080 --data ./data
```

### 方式三：运行 Flutter 全平台客户端（单机 / 联机）

```bash
cd app
flutter pub get
flutter run
```

- 启动后默认进入**单机直连模式**，可直接添加 SSH 凭证与主机并开启终端、SFTP、实时采样与本地 AI 诊断。
- 如需团队协作、30 天历史曲线或 24 小时后台告警，可在「设置 → 连接 Server」登录已部署的 Homeport 服务端，客户端将自动完成主机/分组/凭证双向同步。

---

## MCP 客户端接入

在 Web 端或 App 端「设置 → MCP Server Tokens」生成 Token 后，可按对应模式接入 Cursor、Claude、Antigravity 等 MCP 客户端：

- **Streamable HTTP**：`POST http://<host>:8080/mcp`（Header: `Authorization: Bearer <token>`）
- **Legacy SSE**：`GET http://<host>:8080/mcp/sse`（Header: `Authorization: Bearer <token>`）
- **本地 Stdio 桥接**：

```bash
homeport mcp-stdio --url http://<host>:8080 --token <token>
```

---

## 配置说明

### 服务端命令行参数与环境变量

| 参数 / 变量 | 默认值 | 说明 |
|---|---|---|
| `--listen` / `HOMEPORT_LISTEN` / `PORT` | `:8080` | HTTP / WebSocket 服务监听地址 |
| `--data` / `DATA_DIR` | `./data` | SQLite 数据库与自动生成密钥存放目录 |
| `MASTER_KEY` | 自动生成并持久化于 `.master_key` | 凭证加密主密钥（32 字节原始值或 64 位 Hex） |
| `JWT_SECRET` | 自动生成并持久化于 `.jwt_secret` | JWT 签名密钥（32 字节原始值或 64 位 Hex） |
| `HOMEPORT_MCP_TOKEN` | - | `mcp-stdio` 子命令使用的默认 Bearer Token |

---

## 开发与测试

```bash
# 运行 Go 后端单元测试与集成测试
cd server && go test -v ./...

# 运行 Flutter 静态分析与单元/组件测试
cd app && flutter analyze && flutter test

# 运行 Web 前端类型检查与构建
cd web && pnpm build
```
