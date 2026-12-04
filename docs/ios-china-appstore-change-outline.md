# Homeport iOS 国区（中国大陆）上架修改纲要

> 版本：v1 ｜ 日期：2026-12-02 ｜ 范围：`app/`（Flutter iOS 客户端）+ `app/ios/` + `.github/workflows/release.yml` + App Store Connect / 备案材料
> 前提：沿用前一份评估（[iOS App Store 上架评估](ios-appstore-readiness.md)）的结论；本文只讲**国区**增量，不重复通用项。
> 事实基线：Apple 官方页面（2026-12-02 访问）、mac-mini 实测（Xcode 27.2）、仓库源码。标注 `[待确认]` 的项需在备案/提审前以官方口径复核。

## 0. 国区上架的三条硬约束

1. **App 备案（工信部）是前置**：国区上架前必须完成移动互联网应用程序备案；**备案主体应与 Apple 开发者账号主体一致**（不一致会导致核验/主体展示问题），App 名称、Bundle ID 与商店信息需一致。`[待确认：备案系统对 iOS 的具体字段与管局要求]`
2. **AI 生成内容合规申报**：App Store Connect 中国区「App 合规」页强制申报。若国区提供 AI 生成/合成服务，需提交**大模型/算法备案号 + 备案名称 + 第三方模型授权协议**；若不提供或已 geoblock，选 **No**（Apple 原文明确允许 "disabled or geoblocked in China mainland"）。2027-01-31 前所有存量 App 必须完成。
3. **隐私合规按 PIPL/App 侵权认定标准**：首启隐私政策同意、最小必要、权限说明、用户权利（查询/更正/删除/撤回）、第三方共享披露、境内可访问的隐私政策 URL。

> 推荐策略：**国区版本砍掉 AI（geoblock），首发以「监控 + SSH/SFTP + 告警」基础运维版过审**；AI 保留在海外版本。这样绕开大模型备案、算法备案、内容安全评估与数据出境，周期从「按月」降到「按周」。

---

## 1. 先拍板的三个决策

| 决策 | 选项 | 推荐 | 影响 |
|---|---|---|---|
| **D1 AI 策略** | A. 国区隐藏 AI（geoblock，ASC 申报 No）<br>B. 国区接国内已备案大模型（通义/DeepSeek/豆包/智谱等） | **A** | A：工期 +3~4 人日，无需模型备案；B：需企业主体 + 模型备案号/授权协议 + 安全评估 + AI 内容标识，合规周期 2–6 个月 |
| **D2 开发者主体** | A. 公司主体（营业执照 + D-U-N-S + USCI）<br>B. 个人主体 | **A** | App 备案、中国区信息展示、后续开 AI 都要求/更适合企业；个人主体在部分省份对工具类备案有限制 `[待确认]` |
| **D3 审核演示** | A. 内置「演示模式」（本地假数据）<br>B. 公网 demo 服务端 + 只读账号 | **A 为主，B 可选** | A 无需境内服务器/备案/等保；B 需境内云 + 域名 ICP 备案 + 公安联网备案，且审核员必须能访问 |

**若选 D1-B（保留 AI）**，额外必须做：国内模型 provider、内容安全过滤（涉政/涉黄/暴恐/未成年）、AI 生成内容标识（《人工智能生成合成内容标识办法》）、未成年人保护、模型备案号与授权协议归档、安全评估报告 `[待确认：是否属于"具有舆论属性或社会动员能力"需做安全评估]`。首发不建议。

---

## 2. 合规前置（与开发并行，最长路径）

### 2.1 顺序

```text
公司主体（已有营业执照）
  → Apple Developer Program（$99/年，申请 D-U-N-S）
  → 域名 + ICP 备案（官网 / 隐私政策 / 支持页必须境内可访问）
  → App 备案（工信部，名称/Bundle ID/图标/服务器信息）
  → App Store Connect 建 App 记录 + 中国区合规申报（AI 选 No）
  → 提审
```

### 2.2 材料清单

| 事项 | 准备物 | 负责 | 预估 |
|---|---|---|---|
| 开发者账号 | 营业执照、法人证件、D-U-N-S、对公账户/信用卡 | 主体 | 1–3 周 |
| 域名 ICP 备案 | 境内云服务器（≥3 个月）、域名实名、主体证件、网站负责人核验 | 主体 | 1–3 周 |
| **App 备案** | 营业执照、App 名称「母港」、Bundle ID `org.hancel.homeport`、iOS 图标、版本号、官网/演示域名与 IP、SDK 清单（本项目无收集类第三方 SDK）、承诺书 | 主体 | 1–2 周（管局审核） |
| 隐私政策/用户协议 | 中文正文（要点见 §6.3），境内 URL | 产品/法务 | 2–3 天 |
| 中国区合规申报 | ASC「App 合规」：AI 生成内容=No；Security Assessment=No（不传播 AI 内容、无端到端加密 IM） | 运营 | 0.5 天 |
| 商店素材 | 中文名称/副标题/描述/关键词、iPhone+iPad 截图、支持 URL、隐私政策 URL、年龄分级、版权 | 运营 | 1–2 天 |

> **关键坑**：隐私政策/支持页不要放 GitHub Pages（大陆访问不稳定，审核员打不开会被打回或延迟）。用境内云 + 已备案域名；网站备案后 30 日内做公安联网备案。
> **关键坑**：App 名称必须与备案名称一致。商店名建议 **「母港」**（英文区用本地化名称 Homeport），副标题「自托管服务器监控与 SSH 运维」。
> 说明：App Store 上架**不要求软件著作权**（软著是国内部分 Android 商店的要求）；若同时分发 Android，可提前申请。免费 App 不涉及付费协议/税务信息。

---

## 3. 代码修改纲要（iOS 客户端）

原则：**同一份二进制 + 运行时地区开关**（不做好几个包）；所有 AI 入口统一由 `AppFeatures.chinaMainland` 控制，便于将来开关与回滚。

### 3.1 地区能力开关（新增，基础件）

| 文件 | 改动 |
|---|---|
| `ios/Runner/AppDelegate.swift` | 新增 StoreKit 通道 `org.hancel.homeport/storefront`：`SKStorefront.current?.countryCode`（iOS 13+；启动早期为 nil 时延迟 0.5s 重试一次）。需 `import StoreKit` |
| `app/lib/core/region/region_gate.dart`（新增） | `RegionGate.storefrontCountry()`（MethodChannel）+ 兜底 `PlatformDispatcher.locale.countryCode`；缓存到本地配置；导出 `RegionGate.isChinaMainland` |
| `app/lib/core/storage/local_config_store.dart` | 新增 `storefront_country`、`privacy_policy_version`、`privacy_accepted_at` 字段（含老配置兼容） |
| `app/lib/main.dart` | 启动时先取 storefront（带 1s 超时，失败不阻塞），再决定 `AppFeatures`；首启插入隐私同意页（§3.4） |
| `app/lib/core/state/app_state.dart` | 暴露 `chinaMainland`、`aiEnabled`（= 非国区）；国区强制 `autoCheckUpdates=false` |

**验收**：中国区 Apple ID 登录的设备 → `chinaMainland=true`；美区 ID 设备 → false；无 Storefront 时按 Locale 兜底；切换账号后重启生效。

### 3.2 AI 功能在国区全量下线（6 个入口 + 文案）

| 位置 | 文件 | 改法 |
|---|---|---|
| 底部/侧栏「助手」Tab（手机远程/单机、桌面宽屏三套导航） | `app/lib/ui/shell/adaptive_shell.dart` | 导航项改为**动态列表**（去掉固定下标 `_selectTab(3)` 的假设），国区过滤掉「助手」；`AgentChatScreen` 不构建 |
| 主机卡片快捷入口（`openAgent: true`） | `app/lib/ui/dashboard/dashboard_screen.dart:196` | 国区隐藏该按钮 |
| 服务器详情「AI 诊断」Dock 按钮 | `app/lib/ui/dashboard/server_detail_screen.dart:237` | 国区隐藏 |
| 工作区工具栏「AI 伴随助手」+ 右栏 | `app/lib/ui/workspace/workspace_screen.dart:413/469` | 国区隐藏按钮与面板 |
| 终端页 AI 侧栏/弹层 | `app/lib/ui/workspace/terminal_session_screen.dart:105/128/345/436` | 国区不初始化、不展示 |
| 设置「AI 模型渠道」「MCP Server Tokens」 | `app/lib/ui/settings/settings_screen.dart:366/383` | 国区隐藏两行；`LlmProvidersScreen` 路由加守卫 |
| Agent 面板内「去添加模型」CTA | `app/lib/ui/workspace/agent_sheet.dart:326` | 守卫（防深链） |
| 服务端下发/同步带来的入口 | `app/lib/core/state/app_state.dart` | 国区不注册 agent 相关 provider 回调（`LocalAgentRunner` 不实例化） |

**文案清理（国区可见字符串全量审计）**：`adaptive_shell.dart:69/76`（AI 运维助手）、`dashboard_screen.dart:192`（AI 运维诊断）、`server_detail_screen.dart:235`（AI 诊断）、`settings_screen.dart:366-367/384/401`（AI 模型渠道、MCP Token 副标题含 "AI IDE"、审计日志副标题含 "AI Agent"）、`workspace_screen.dart:371/413`、`terminal_session_screen.dart:340`（"上下文 AI 排障"/"AI 伴随助手"）。国区：隐藏入口 + 改写残留文案；发版前用 `grep -rn "AI\|大模型\|LLM" lib` 做一次字符串审计。

**文案**：设置「关于」里加一行说明——「依据当地法规，中国大陆区版本不提供 AI 助手」。避免在描述/截图/设置里出现「AI 运维/大模型」等字样。

### 3.3 更新与第三方网络（iOS 收口 + 国区零外发）

| 文件 | 改动 |
|---|---|
| `app/lib/core/update/*`、`app/lib/ui/update/update_sheet.dart` | iOS 一律 store-only：不请求 GitHub/镜像、不下载安装包、不显示下载 UI；国区直接隐藏「软件更新与镜像设置」整节 |
| `app/lib/ui/shell/adaptive_shell.dart` | 启动自动检查在 iOS 关闭（国区也关闭） |
| `app/lib/core/update/update_service.dart` | 删除 `detectCountryCode()`（避免把 IP 发给 `api.country.is`/`ipwho.is`），或改为服务端代理 |
| `app/lib/ui/settings/settings_subpages.dart:995/1023` | 「国内加速/直连/自定义加速前缀」等文案随更新页一起在国区隐藏 |
| `app/lib/core/crypto/*`、`local_vault_store.dart` | 无网络外发；保持 AES-256-GCM 本地加密 |

**结果**：国区版本除用户主动配置的服务器外，App 不向任何第三方发请求（GitHub、IP 探测、LLM 全部无）。

### 3.4 隐私合规改造（PIPL 关键）

| 文件 | 改动 |
|---|---|
| `app/lib/ui/legal/privacy_consent_screen.dart`（新增） | 首启隐私弹窗（非默认勾选）：摘要 + 「隐私政策」「用户协议」链接 + 「同意并继续」/「暂不同意，仅本地基础功能」。拒绝后仍可本地直连 SSH/SFTP，但禁用远端登录、AI、更新；设置内可重新同意 |
| `app/lib/ui/legal/privacy_policy_screen.dart`、`terms_screen.dart`（新增） | 内置中文全文（版本化，与在线 URL 同文） |
| `app/lib/ui/settings/settings_screen.dart` | 新增「关于与合规」分组：App 名称/版本、运营者名称、**App 备案号**、隐私政策、用户协议、开源许可（`showLicensePage`）、举报/投诉邮箱、**清除本机数据**、退出登录 |
| `app/lib/core/state/app_state.dart` | 新增 `clearLocalData()`：关闭所有 SSH/WS 会话 → 清 vault.json / config.json / Keychain（若启用）→ 重置状态回到首启 |
| `app/lib/core/storage/local_vault_store.dart` | 提供 `wipe()`；若后续接 Keychain，同步清理 |
| `ios/Runner/Info.plist` | `NSLocalNetworkUsageDescription`（中文文案：「用于连接你所在局域网内的服务器」）、`ITSAppUsesNonExemptEncryption=false`、`CFBundleDevelopmentRegion=zh-Hans` |
| `ios/Runner/zh-Hans.lproj/InfoPlist.strings`（新增） | `CFBundleDisplayName = "母港"`；英文区保持 Homeport |
| `ios/Runner/PrivacyInfo.xcprivacy`（新增） | 空清单：`NSPrivacyTracking=false`、无收集类型、无 required-reason API |
| 权限 | 仅本地网络；无相机/相册/定位/通讯录/通知 → 不写多余 usage description |

**隐私政策正文必须包含**：处理者名称与联系方式；处理的个人信息类型（SSH 凭证、主机信息、API Key、AI 对话内容——国区不启用 AI）；目的与方式；**全部本地存储、不向开发者上传**；第三方共享（国区：无；海外：用户选择的 LLM 供应商）；保存期限（直至用户删除）；用户权利（查询/更正/删除/撤回同意/注销）；未成年人条款；数据出境说明（国区无；用户自连境外服务器属用户行为）；政策更新机制。

**数据落盘与备份**：vault/config 在 App 容器内，默认会进 iCloud 备份；国区建议对含凭证的文件设置 `NSURLIsExcludedFromBackupKey`（或明确在隐私政策写「仅存于本机，随系统备份至 iCloud」），避免"仅本地"表述与备份行为不一致。

### 3.5 演示模式（过审关键，建议最小可用版）

| 内容 | 做法 |
|---|---|
| 入口 | 首启页/空列表页「体验演示」按钮；进入后顶部常驻「演示数据」条 |
| 数据 | 注入 2 台示例主机（Linux/群晖）、24h 指标曲线、3 条告警、2 个 SFTP 样例目录 |
| 终端 | 在演示主机上打开终端：回放一段预置会话，输入命令回显固定结果（不联网、不执行真实命令） |
| AI | 国区无 AI，不覆盖（海外版演示 AI 可选做预置对话） |
| 退出 | 一键退出并清空演示数据 |

**验收**：审核员从首启到监控、终端、SFTP、告警四个页面各能走通一次，全程无真实服务器。

### 3.6 工程与 CI（与通用评估一致，国区必须）

- `IPHONEOS_DEPLOYMENT_TARGET 13.0 → 15.0`（pbxproj 3 处 + `AppFrameworkInfo.plist`），Xcode 27.2 SDK 下限为 15.0。
- iOS 构建使用 Flutter **3.50.x**（Xcode 27 适配在 3.47/3.50；3.38.9 未适配），先验证 `pub get/analyze/test`；其余平台保持 3.38.9。
- `release.yml` 新增 `build-ios`：`macos-26` + Flutter 3.50.x + `flutter build ipa --export-method app-store` + `altool --upload-app`；新增签名 Secrets（证书或 ASC API Key）。
- `DEVELOPMENT_TEAM`、`ExportOptions.plist`（`method=app-store-connect`）、`CFBundleVersion` 单调递增。

---

## 4. 国区与海外版本差异（同一二进制，运行时开关）

| 能力 | 中国大陆 storefront | 其他地区 |
|---|---|---|
| AI 助手 Tab / AI 诊断 / AI 伴随面板 | ❌ 隐藏 | ✅ |
| AI 模型渠道、MCP Token 管理 | ❌ 隐藏 | ✅ |
| 更新检查 / 镜像 / 下载 | ❌ 隐藏（仅跳 App Store） | ✅ 跳 App Store |
| IP 地区探测（`api.country.is`） | ❌ 删除 | ❌ 删除（统一删） |
| 首启隐私同意 + 隐私政策/协议 | ✅ | ✅ |
| 备案号展示（关于页） | ✅ | 可选 |
| 演示模式 | ✅ | ✅ |

---

## 5. 商店素材与审核（国区）

- **名称**：首选「母港」；App Store Connect 做语言本地化（zh-Hans：母港；en-US：Homeport）。与备案名称一致。
- **副标题**：「自托管服务器监控与 SSH 运维」；描述不出现 AI/VPN/代理/加速字样；明确「仅连接你拥有或获授权的服务器」。
- **截图**：iPhone Dynamic Island ≥1 张（1320×2868/1290×2796/1260×2736）+ iPad 13" ≥1 张（2064×2752/2048×2732），无 alpha，使用演示模式数据并脱敏。
- **类别**：Developer Tools；年龄分级按问卷（4+）；隐私政策/支持 URL 境内可访问；版权填主体。
- **审核备注（中文）要点**：自托管、无开发者云端账号、内置演示模式、国区不提供 AI、iOS 无 App 内安装包下载、无 VPN/代理功能、仅连接用户自己拥有或获授权的服务器、命令由用户手动执行、数据仅存本机、App 备案号 xxx。
- **TestFlight**：先内部测试（中国区可用）跑通「审核员视角」，再正式提审。

---

## 6. 时间线与工作量

| 工作流 | 内容 | 人日/周期 | 前置 |
|---|---|---|---|
| 合规 | 主体 + D-U-N-S + 开发者账号 | 1–3 周 | — |
| 合规 | 域名 + ICP 备案 + 公安联网备案 | 1–3 周 | 主体 |
| 合规 | App 备案 | 1–2 周 | 主体、名称、Bundle ID、图标、域名 |
| 工程 | 地区开关 + AI 下线 + 隐私同意 + 关于页 + 数据清理 | 3–4 人日 | — |
| 工程 | 演示模式（最小版） | 2–3 人日 | — |
| 工程 | 部署目标/Flutter/CI 出包链路 | 1–1.5 人日 | 开发者账号 |
| 素材 | 隐私政策/协议、截图、商店文案、审核备注 | 1–2 人日 | 名称确定 |
| 提审 | TestFlight + 审核 + 迭代 | 1–3 天 | 以上全部 |

**关键路径**：主体/账号 → 域名备案 → App 备案 → 提审。工程改造（约 6–8 人日）可全程并行。**乐观 4 周、稳妥 6 周**。

---

## 7. 验收清单（DoD）

- [ ] App 备案号已取得，主体与开发者账号一致；名称/ Bundle ID 与商店一致
- [ ] ASC 中国区：AI 生成内容=**No**、Security Assessment=**No**，状态 Active
- [ ] 国区设备上：无 AI 入口（Tab/卡片/详情/工作区/终端/设置/深链），无更新下载 UI，无 GitHub/IP 探测请求
- [ ] 首启隐私弹窗；拒绝后可用本地基础功能；设置可撤回并清除本机数据
- [ ] 关于页展示备案号、隐私政策、用户协议、举报邮箱、开源许可
- [ ] 隐私政策/支持 URL 在大陆网络可打开（非 GitHub Pages）
- [ ] 演示模式四页可走通，全程无真实服务器
- [ ] `.ipa` 由 CI/本地产出，Xcode 26+ / iOS 26 SDK、部署目标 15.0；TestFlight 可安装
- [ ] 截图/描述/关键词无 AI、无代理/VPN/加速字样
- [ ] 审核备注（中文）已准备，含演示说明与备案号

---

## 8. 风险与对策

| 风险 | 影响 | 对策 |
|---|---|---|
| 备案主体 ≠ 开发者主体 / 名称不一致 | 国区无法上架 | 立项即统一主体与名称；备案名称用最终商店名 |
| 隐私政策 URL 境外托管不可达 | 审核打回 | 境内云 + ICP 备案 + 公安联网备案 |
| 个人主体备案受限 `[待确认]` | 备案被退 | 优先公司主体；先咨询拟接入云厂商备案客服/管局 |
| AI 入口漏隐藏（深链/服务端下发/旧版本） | 合规申报不实，国区下架 | 统一 `AppFeatures` 开关；全局搜索 AI 字符串与路由；发版前用国区 ID 真机回归 |
| 审核员无法体验 | 2.1 拒审 | 内置演示模式；备注说明 |
| 后续想开 AI | 需重新申报 + 备案/评估 | 架构保留 feature flag；明确产品路线图，国区 AI 需企业 + 国内已备案模型 |
| 审核员用非国区账号看到 AI，与「申报 No」观感冲突 | 审核质疑/申报核验不通过 | 审核备注明确「AI 按 App Store storefront 判断，中国大陆 storefront 全量隐藏」；演示模式不含 AI |
| 自托管用户自建服务端含 AI | App 不展示入口即不提供 | 国区隐藏所有 AI 面板与结果展示；说明自托管服务端由用户自行负责 |
| 公网 demo 服务端（若采用方案 B） | 需境内 ICP 备案、公安联网备案，按《网络安全法》留存网络日志 ≥6 个月 | 首选内置演示模式；如用 demo 服务器，按境内网站合规运营 |
| App 内出现「加速/代理/隧道」文案 | 审核误判为网络工具 | 国区隐藏更新镜像页；全量搜索敏感词；SSH ProxyJump 文案写「跳板机」不写「代理」 |

---

## 9. 待确认事项（提审/备案前复核）

1. App 备案系统对 iOS 的具体填报字段（Bundle ID / 签名信息 / SDK 清单）与各省管局差异 —— 以接入云厂商备案系统与管局要求为准。
2. 国区 App 内是否强制展示备案编号（建议展示在「关于」页；以备案时管局口径为准）。
3. 中国区安全评估触发条件对「纯客户端工具」的判定 —— 本项目不生成/传播内容，按不触发处理，但保留咨询渠道。
4. 后续国区开放 AI 时，模型备案/授权协议/内容标识的具体材料清单。
5. D-U-N-S 与公司英文名、USCI 一致性核对（影响中国区主体展示）。

---

## 10. 附：最小改动版 vs 完整版

| 版本 | 包含 | 工期 | 适用 |
|---|---|---|---|
| **最小过审版** | 地区开关、AI 下线、隐私同意、关于/备案号、演示模式、出包链路、商店素材 | 约 1.5–2 周开发 + 4–6 周合规 | 首发国区 |
| 完整版 | 最小版 + 文件能力（Files/分享）、Keychain、TOFU、iPad 回归、APNs 告警 | 再 +3–5 人日 | 首发后迭代 |

> 建议：**首发走最小过审版**，把 AI、文件导出、推送放到海外版或后续版本，降低国区首次审核的不确定性。
