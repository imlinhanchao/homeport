# Server Master

私有化自托管的服务器监控、SSH Shell/SFTP 管理、自定义告警、MCP 服务与内置 Linux AI Agent 运维平台。

## 目录结构

- `server/` — Go 单二进制核心后端（REST API、WebSocket、SSH/ProxyJump 连接池、PTY 断线驻留、SFTP、无侵入监控采集与 30 天降采样、告警引擎、内置 ReAct Agent、原生 MCP Server + `mcp-stdio`）。
- `web/` — Vue 3 + Vite + TypeScript + Naive UI + `@xterm/xterm` + ECharts Web 端。
- `app/` — Flutter 全平台客户端（Android / iOS / Linux / macOS / Windows / HarmonyOS NEXT）。
- `deploy/` — `Dockerfile` 与 `docker-compose.yml`。

## 快速启动

### Docker 一键部署
```bash
cd deploy
docker compose up -d --build
```
访问 `http://localhost:8080` 完成初始化向导。

### 本地源码构建单二进制
```bash
# 1. 构建 Web 静态资源并注入 Go embed 目录
cd web && pnpm install && pnpm build
rm -rf ../server/webdist/dist && cp -r dist ../server/webdist/dist

# 2. 编译 Go 单二进制
cd ../server && go build -o bin/server-master ./cmd/server-master
./bin/server-master serve --listen :8080 --data ./data
```

### MCP 客户端接入
在 Web 端「系统与 MCP」生成 Token 后可直接复制 JSON 配置：
- **Streamable HTTP**: `POST http://<host>:8080/mcp` (`Authorization: Bearer <token>`)
- **Legacy SSE**: `GET http://<host>:8080/mcp/sse`
- **本地 Stdio 桥接**: `server-master mcp-stdio --url http://<host>:8080 --token <token>`
