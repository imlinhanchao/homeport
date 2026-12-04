# Homeport iOS App Store 上架评估

> 评估日期：2026-12-02 ｜ 评估对象：`app/`（Flutter 客户端）+ `app/ios/` + `.github/workflows/release.yml`
> 依据：Apple 官方页面（developer.apple.com，2026-12-02 访问）、mac-mini 实测（Xcode 27.2）、本仓库源码。
> 详细取证笔记：`.ios-audit/policy.md`（合规调研）、`.ios-audit/release.md`（构建链路实测）；代码层结论已并入本文。

## 0. 结论

**能上，但不是「改几个配置」的量。** 品类本身没有政策障碍（Termius / Prompt / ServerCat / ServerBox / ShellFish 等 SSH 运维客户端长期在架，其中多数也在中国区），App 也是真功能而非套壳。当前真正的差距集中在四块：

1. **出包链路完全没有**：`release.yml` 有 server/android/linux/windows/macos/harmonyos 六个 job，**唯独没有 iOS**；mac-mini 无 Flutter、无签名身份、无 `DEVELOPMENT_TEAM`；现有 `IPHONEOS_DEPLOYMENT_TARGET=13.0` 低于 Xcode 27 SDK 的下限 15.0，会被判为构建错误。
2. **iOS 端「自更新」是审核硬伤**：App 启动即检查更新，iOS 上会去 GitHub 下载 APK/安装包并提示「已下载至本地目录」，直接踩 Guideline 2.5.2（不得下载/安装可执行代码），必须改为「前往 App Store 更新」。
3. **审核员无法体验核心功能**：产品默认没有任何数据、核心功能依赖用户自己的 SSH 主机或自建服务端，没有演示模式/演示账号 → Guideline 2.1 拒审概率很高（同类应用最大拒审原因）。
4. **合规材料缺失**：`Info.plist` 缺局域网用途说明与出口合规声明，App 内/ASC 无隐私政策，隐私标签未定；面向中国区还要补 App 备案与 AI 生成内容申报（2027-01-31 硬截止）；「Homeport」名称已被两个 App 占用。

**最小上架路径**（非中国区、暂不做文件/推送增强）：账号就绪后约 **1 周**可提交；开发改造约 **3–5 人日**，其中出包链路约 1–1.5 人日。中国区另需 1–2 周备案（可与开发并行）。

---

## 1. 现状盘点

| 项目 | 现状 | 判断 |
|---|---|---|
| Flutter 工程 / iOS target / 图标 / LaunchScreen | 完整，`ios/Runner` 为标准工程；AppIcon 全套含 1024（RGB 无 alpha）；`SceneDelegate` + `UIApplicationSceneManifest`（iOS 26+ 新生命周期已满足） | ✅ 已具备 |
| 原生插件 | **零**（http / dartssh2 / pointycastle / xterm 等 50 个依赖全是纯 Dart；`GeneratedPluginRegistrant` 为空、无 Podfile） | ✅ 优势：不需要 CocoaPods，构建简单 |
| iOS CI 构建/签名/上传 | 无 | ❌ 阻塞 |
| Apple 开发者账号 / 证书 / 描述文件 | 无（mac-mini `security find-identity` = 0） | ❌ 阻塞 |
| 部署目标 | `13.0`；Xcode 27.2 iPhoneOS SDK `MinimumDeploymentTarget=15.0`，且 `__DIAGNOSE_INVALID_DEPLOYMENT_TARGET_AS_ERROR=YES` | ❌ 阻塞（改 15.0） |
| Flutter 版本 | CI 锁 3.38.9；但 `ios/` 是 Flutter 3.50.1 模板生成的（`FlutterImplicitEngineDelegate`、`Generated.xcconfig` 的 `FLUTTER_ROOT=.../3.50.1`）；Xcode 27 适配只在 3.47/3.50 落地 | ⚠️ 需统一到 3.50.x 做 iOS（或全平台升级验证） |
| Info.plist | 缺 `NSLocalNetworkUsageDescription`、`ITSAppUsesNonExemptEncryption`；无 ATS 配置；无隐私清单 | ❌ 需补 |
| 自更新 | 启动自动检查 + 下载安装包 + 「安装/打开目录」 | ❌ 违反 2.5.2，iOS 必须下线 |
| 隐私政策 / 隐私标签 / 数据披露 | 无 | ❌ 需补 |
| 演示模式 / 演示账号 | 无 | ❌ 高风险 |
| 中国区备案 / AI 申报 | 无 | ❌ 若上中国区 |
| App 名称 | 「Homeport」已被 `Homeport: Homelab Manager`（id6831693563）与 `HomePort`（id1550688561）占用 | ❌ 改名 |
| 截图 / 商店素材 | 无（`docs/` 有官网可做支持/隐私页） | ⚠️ 需补 |

---

## 2. P0：不做就上不了架

### 2.1 出包与签名链路（先决条件）

- **开发者账号**：Apple Developer Program **99 美元/年**（公司主体需 D-U-N-S；免费 Apple ID 只能 7 天真机签名，**不能上传 App Store**）。这是最长等待项，建议立刻启动。
- **构建机**：mac-mini（macOS 27.0.1 + Xcode 27.2，达标 Apple「Xcode 26+ / iOS 26 SDK」门槛）装 Flutter **3.50.1**（约 2.0GB 下载 + 2–3GB `flutter precache --ios`；免 sudo）。iOS 单独用 3.50.x，Android/HarmonyOS 维持 3.38.9（HarmonyOS fork 3.41.9 的约束不影响 iOS）。**前提**：先在 3.50.1 上跑通 `flutter pub get/analyze/test`——`release.yml` 注释提到 3.50.1 把 `package:flutter/material.dart` 标为 deprecated（导向 `material_ui`），若代码因此编译不过，需先处理依赖或全平台统一升级。
- **部署目标 13.0 → 15.0**：`app/ios/Runner.xcodeproj/project.pbxproj` 三处 + `app/ios/Flutter/AppFrameworkInfo.plist` 补 `MinimumOSVersion=15.0`。不改为构建错误；15.0 同时满足 Apple「2026-09-09 起部署目标 ≥ iOS 13」的要求。
- **签名与上传**：新增 `app/ios/ExportOptions.plist`（`method=app-store-connect`、`teamID`、`signingStyle=automatic`、`uploadSymbols`），并二选一：
  - 方案 A：分发证书 `.p12` + App Store 描述文件（放临时 keychain）；
  - 方案 B：App Store Connect API Key（Issuer ID / Key ID / `.p8`）+ `xcodebuild -authenticationKey* -allowProvisioningUpdates` 云签名，`xcrun altool --validate-app / --upload-app` 上传。
- **CI**：`release.yml` 新增 `build-ios` job（`runs-on: macos-26`，默认 Xcode 26.6 即达标；`subosito/flutter-action` 指定 3.50.1；`flutter build ipa --release --export-method app-store`）。**注意**：`--export-method` 只能写 `app-store`，写 `app-store-connect` 会被 Flutter 参数校验拒绝。需要新增 7 个 Secrets，并把 `build-ios` 加入 `publish-release.needs`。
- 版本号：`CFBundleShortVersionString` 取 tag（如 1.0.0），`CFBundleVersion` 用 CI `run_number` 保证单调递增；`pubspec.yaml` 里 `1.0.0+1` 不能作为正式版长期源。

> 实测：mac-mini 可识别 `Runner` scheme、`plutil -lint` 全部通过；`Generated.xcconfig` 里的 Linux 绝对路径说明**必须先 `flutter pub get`** 才能构建（该文件已被 gitignore）。

### 2.2 iOS 端必须删掉「自更新」（Guideline 2.5.2）

现状链路（全部在 iOS 上会执行）：
1. `app/lib/ui/shell/adaptive_shell.dart` `initState` → `_maybeAutoCheckUpdates()`（默认开启）；
2. `app/lib/core/update/update_service.dart` 请求 GitHub Releases（并可能走 `ghfast.top`/`gh-proxy.com` 镜像）；
3. `pickRecommendedAsset()` 在 iOS 上匹配不到平台包后回退到 `candidates.first`（可能是 `.apk` 或服务端包里的一项）；
4. `app/lib/ui/update/update_sheet.dart` 显示「下载更新」；
5. `app/lib/core/update/app_download_manager.dart` 下载到 `systemTemp/homeport_updates`，然后提示「更新包已下载至本地目录」；`installOrOpenPackage()` 在 iOS 返回 `false`（无任何反应）。

→ 审核员看到「App 内下载安装包」即触发 2.5.2。**改法**：iOS 分支只返回「请前往 App Store」并 `openExternalUrl(App Store 商品页)`；隐藏设置里的「软件更新与镜像」「启动时自动检查更新」「下载通道」入口与启动检查；`update_platform_bridge.dart` 增加 `storeOnly` 能力，禁止 iOS 下载。

同一处还有**第三方数据外发**：`update_service.detectCountryCode()` 把用户 IP 发给 `api.country.is` / `ipwho.is`，设置页打开即触发。这会打破「Data Not Collected」隐私标签结论，**建议删除或改为服务端代理**。

### 2.3 运行权限与合规模块（Info.plist / 隐私）

| 改动 | 说明 |
|---|---|
| `NSLocalNetworkUsageDescription` | **必须**。App 要连 `192.168.x.x` 的 SSH/HTTP，iOS 14+ 首次本地网络操作会弹权限框（TN3179 明确：BSD socket 的外连 TCP 也适用，首次操作可能被立即拒绝，需要重试）。建议文案说明「用于连接你所在局域网内的服务器」。同时 `direct_ssh_pool` 首连失败要给「请在设置中允许本地网络后重试」的提示。 |
| `ITSAppUsesNonExemptEncryption = false` | SSH（AES-GCM/ChaCha20、RSA/Ed25519）、TLS/WSS、本地 AES-256-GCM 均为标准算法，按 EAR 5D992 mass-market 自分类可主张豁免；不写 key 则每次上传都要回答问卷。保留一页「仅标准算法、无专有密码学」判定记录。 |
| `PrivacyInfo.xcprivacy` | Flutter 引擎自带清单（Flutter 在 Apple 第三方 SDK 清单内），纯 Dart 工程非强制；但仍建议加空清单（`NSPrivacyTracking=false`、无收集类型），避免 ITMS-91053 类告警。 |
| 隐私政策 URL | ASC 元数据字段 + App 内「关于」页都要有；`docs/` 官网可托管 `/privacy`。 |
| 隐私标签 | 数据只存在本机、只发给用户自己的服务器和用户自带的 LLM → 可申报 **Data Not Collected**；前提是**先删 IP 地区探测**，并对「AI 请求会发往 OpenAI/Anthropic/Gemini」做 5.1.2(i) 式显式披露 + 首次同意（未同意不得发起请求）。 |
| ATS | Flutter 的 `http`/`WebSocket`/`dartssh2` 都走 `dart:io`（BSD socket），**不受 ATS 约束**，所以内网明文 HTTP 技术上能跑；但仍建议加 `NSAllowsLocalNetworking`（将来引入 WKWebView/系统 API 时用得上，也便于向审核解释）。 |

**AI 功能的合规改造**（5.1.2(i)，审核可能同时引用 4.7 / 1.2）：
- Settings 里配置 AI 供应商时，明确写出「对话内容与服务器指标会发送给 `<供应商>`」，首次使用需勾选同意，未同意不发起请求；
- AI 输出面板提供「报告问题/联系邮箱」入口，并在审核备注说明「单用户本地会话，不向其他用户分发、不含 UGC 分享」；
- 首次开启 AI 助手弹免责声明（仅在你拥有或获授权的服务器上使用，执行前由你确认），写操作审批默认开启、高危命令拦截不可关闭（代码已有 `command_safety.dart`，需保证入口不可跳过）。

### 2.4 审核可访问性：演示模式（最大拒审风险）

审核员不会部署你的 Go 服务端，也没有 SSH 主机 → 打开 App 看到空主机列表，核心功能（监控曲线、终端、SFTP、告警、AI 助手）都无法体验，2.1 拒审概率很高。

方案（建议两条都做）：
- **内置「演示模式」**：首启页提供「先体验演示」入口，加载本地假数据（2–3 台示例主机、指标曲线、告警、终端回放、AI 对话示例），覆盖全部 Tab，不联网；
- **公网演示服务端**：一台只读账号的 Homeport demo（放审核备注，注明 URL/账号/密码/有效期）。
- 审核备注说明：产品是自托管、无云端账号、无注册；AI 用用户自带 Key（可说明可跳过）；iOS 更新走 App Store；不含代理/VPN 功能。
- Apple 官方允许「demo 模式替代 demo 账号」（2.1(a)，需在备注中说明），这是自托管类应用（如 Home Assistant）的通行做法。

### 2.5 中国区（若目标包含大陆）

- **App 备案（工信部）仍是强制**（本次未能直接抓取工信部备案系统原文，提审前请以官方/代理口径复核），备案号填入 ASC 中国区信息；建议公司主体（需 D-U-N-S 与 USCI 一致）。
- **AI 生成内容合规申报是新增硬项**：ASC 中国区合规页要求所有大陆上架 App 声明是否提供 AI 生成/合成服务；若提供，须提交大模型/算法备案号及第三方技术授权协议；**2027-01-31 前所有存量 App 必须完成并核验**，否则中国区下架。
  - 建议：**中国区 geoblock AI 助手并申报 No**（Apple 明确允许功能被 disable/geoblock），否则需企业主体 + 已备案大模型，周期和成本都高。
- SSH/远程运维类**不受 VPN/网络工具类限制**（Termius / ServerCat / ServerBox / Prompt / ShellFish 中国区均在架，已实测）。商店描述与首启文案写明「仅连接你自己拥有或获授权的服务器，不提供代理/加速」。
- 出口合规：中国区另有商用密码相关要求，具体以备案时工信部/密码局口径为准（未逐条核实）。

### 2.6 名称与商店素材

- **改名**：`Homeport` 已被占用 → 建议 **「Homeport 母港」**（30 字符内），副标题如「自托管监控 · SSH/SFTP 运维」。
- **截图**（ASC 现行要求，已核对官方页）：至少 1 张 **iPhone Dynamic Island（中/大屏）**（1320×2868 / 1290×2796 / 1260×2736 之一）+ 至少 1 张 **iPad 13 英寸**（2064×2752 或 2048×2732，因 `TARGETED_DEVICE_FAMILY="1,2"`）；不得带 alpha。截图内容用演示模式，别暴露真实 IP/密钥。
- 图标：现有 AppIcon 全套可用（1024 为 RGB 无 alpha）；如需 iOS 26 深色/着色图标可用 Icon Composer（非强制）。
- 类别：**Developer Tools**（备选 Utilities）；年龄分级按问卷（无网页浏览/无社交 → 预计 4+，AI 内容按新分级问卷如实答）；版权、支持 URL（可用 `docs/` 官网）填齐。

---

## 3. P1：审核风险与明显功能缺陷（建议上架前一起做）

| 项 | 现状 / 证据 | 建议 |
|---|---|---|
| **文件能力** | `sftp_sheet.dart` 的「本地文件」是自绘路径浏览器，iOS 上只能看到 App 沙盒；下载落在 `systemTemp`（可被系统清理），用户拿不到文件，也没有分享面板 | 接 `file_picker` + `share_plus` + `path_provider`（会引入 Podfile/SPM，构建链路需同步），并加 `UIFileSharingEnabled`/`LSSupportsOpeningDocumentsInPlace`；下载目录改 Documents 并支持「导出到文件」 |
| **存储路径** | `local_config_store.dart` 优先 `Platform.environment['HOME']/.config/homeport`；iOS 沙盒容器路径在升级/迁移时可能变化 | 用 `path_provider` 的 Application Support 目录；vault.json 同改 |
| **Keychain** | `vault_cipher.dart` 的 device wrap key 由硬编码字符串 + install salt 推导（`_appWrapKeyBase`），不是 Keychain；主密码只在开启时参与 | 用 Keychain（`flutter_secure_storage`）保存 wrap key；至少加 `NSFileProtectionComplete`。非审核硬性，但这是安全产品的硬伤 |
| **账号创建/删除** | 连接页支持「首次初始化并登录」，即通过 App 在**用户自己的服务端**创建超级管理员（`/api/v1/setup/init`）。Apple 5.1.1(v) 的触发条件是「App 支持账号创建」，这里创建的虽然不是你的云端账号，但审核员可能追问删除入口 | 在设置里提供「退出登录 + 清除本机数据（vault/config）」；服务端删除账号在 Web 控制台完成，审核备注里说明「账号属于用户自托管实例，由用户自行管理/删除」 |
| **SSH 主机密钥** | `direct_ssh_pool.dart:135` `onVerifyHostKey: (_, __) => true`——接受任意主机密钥 | 做 TOFU：首连展示指纹并保存，变更时告警。审核不查，但同类竞品都做 |
| **后台能力** | 无 `UIBackgroundModes`；「24h 告警」只能靠服务端 webhook，客户端仅启动时巡检（`runStartupAlertCheck`） | App 内文案与审核备注说明「后台告警由服务端负责」；后续版本可做 APNs（需服务端改） |
| **本机 CLI 选项** | 设置里 OpenCode/Cursor CLI 探测走后端 API（`/api/v1/llm-providers/cli-info`），iOS 独立模式无 CLI，UI 文案「本机 CLI」会误导 | iOS 隐藏这两类 provider，或改写「服务端 CLI」 |
| **默认服务端地址** | `local_config_store.dart` 默认 `http://127.0.0.1:8080`（iOS 上无意义） | iOS 首启留空并引导「添加主机 / 连接服务端」 |
| **iPad 适配** | `TARGETED_DEVICE_FAMILY="1,2"`，宽屏走桌面布局（≥960）；未在 iPad 上验证 | 用 iPad 13" 模拟器回归旋转/分屏；不支持 iPad 可改 `1`（同时去掉 iPad 截图要求） |
| **语言** | 硬编码中文、无 i18n | 主语言简体中文即可过审；英文元数据可后补 |

---

## 4. P2：优化项（不阻塞）

- 崩溃/诊断上报（Sentry/Crashlytics 均可，但要在隐私标签与政策中声明）；
- 图标 iOS 26 深色/着色版本、App 预览视频；
- 版本号策略与 CHANGELOG 联动；
- 英文商店文案 + 应用内 i18n；
- VoiceOver/动态字体等无障碍；
- TestFlight 内测 1–2 轮再提审（外部测试需简审）。

---

## 5. 分阶段落地计划

| 阶段 | 内容 | 预计 |
|---|---|---|
| **0. 前置（最长等待）** | 注册 Apple Developer Program（公司主体 + D-U-N-S，1–2 周）；确认名称「Homeport 母港」；确定中国区策略（上/不上）；`docs/` 上隐私政策页 | 1–2 周（并行启动） |
| **1. 出包链路** | mac-mini 装 Flutter 3.50.1 → 部署目标 15.0 → ExportOptions/签名 → 本地打出 `.ipa` → 新增 `build-ios` CI job + Secrets 文档 | 1–1.5 人日 |
| **2. P0 代码改造** | iOS 下线自更新/隐藏更新设置/删 IP 探测；Info.plist 三个 key；AI 数据外发同意；演示模式；首连本地网络失败重试提示 | 2–3 人日 |
| **3. 素材与合规** | 截图（演示模式）、商店文案、类别/年龄分级/出口合规、隐私标签、审核备注（中英） | 1–2 人日 |
| **4. 提审** | TestFlight 内测 → 正式审核 → 按意见迭代 | 1–3 天 |

合计：开发/素材约 **4–6 人日**（不含账号与审核等待）。若同时补 P1 的文件能力/Keychain/TOFU，再加 **2–3 人日**。

---

## 6. 最小可提交清单（Checklist）

- [ ] Apple Developer Program 已付费；App Store Connect 已建 App 记录（Bundle ID `org.hancel.homeport`）
- [ ] `IPHONEOS_DEPLOYMENT_TARGET = 15.0`（3 处）+ `AppFrameworkInfo.plist` `MinimumOSVersion=15.0`
- [ ] `app/ios/ExportOptions.plist`；签名方案（证书或 API Key）落定；mac-mini/CI 能产出 `.ipa`
- [ ] `release.yml` 有 `build-ios`（Flutter 3.50.1 + macos-26 + `--export-method app-store` + `altool` 上传）
- [ ] iOS 无任何「下载安装包」UI/请求；更新只跳 App Store；启动检查在 iOS 关闭
- [ ] `NSLocalNetworkUsageDescription`、`ITSAppUsesNonExemptEncryption=false`、隐私清单
- [ ] 隐私政策 URL（ASC + App 内）、隐私标签、AI 数据外发同意
- [ ] 演示模式（或公网 demo 账号）+ 审核备注
- [ ] 名称「Homeport 母港」、副标题、描述、关键词、类别、年龄分级、版权、支持 URL
- [ ] iPhone Dynamic Island 截图 ≥1 + iPad 13" 截图 ≥1（无 alpha），内容为演示数据
- [ ] 出口合规问卷（Missing Compliance 会卡住 build）
- [ ] 中国区（如需）：App 备案号、AI 生成内容申报（geoblock 则选 No）

---

## 7. 审核备注模板（草案，提审时贴入）

> Homeport（母港）是一款**自托管**的服务器运维客户端：用户在自己的服务器上部署 Homeport Server（或直接连接自己的 SSH 主机）后，用本 App 管理主机、监控、终端与 SFTP。App **没有开发者提供的云端账号体系，也不能注册开发者账号**；连接页的「首次初始化」是在**用户自己的服务器**上创建该实例的管理员，账号由用户自行管理、可在用户的 Web 控制台删除。所有凭证仅加密保存在本机。
>
> - **演示**：App 首次启动提供「演示模式」（内置离线样例数据），可完整体验监控、终端、SFTP、告警与 AI 助手；另提供只读公网演示服务端与测试账号（见下方）。
> - **AI 助手**：使用用户自己填写的 OpenAI / Anthropic / Gemini API Key，请求由 App 直连所选供应商；**首次使用前会弹窗披露并需明确同意**。AI 生成的命令需用户逐条确认，写操作默认人工审批，高危命令硬拦截。
> - **iOS 更新**：iOS 版本只通过 App Store 更新，App 内无任何安装包下载。
> - **网络**：仅连接用户自己拥有/获授权的服务器；不含 VPN、代理、加速或越狱功能；不收集用户数据（Data Not Collected）。
> - 本 App 与 App Store 上长期在架的 Termius / Prompt / ServerCat / ServerBox 属同一品类。
>
> Demo server: `https://demo.example.com` ｜ user: `reviewer` ｜ password: `xxxx` ｜ 有效期至 2027-xx-xx。

---

## 8. 事实依据与不确定项

| 结论 | 来源 | 状态 |
|---|---|---|
| 2026-04-28 起须 Xcode 26+ / iOS 26 SDK 构建 | developer.apple.com/support/upcoming-requirements/requirement-20260428a | 已核对官方页（2026-12-02） |
| 2026-09-09 起部署目标须 ≥ iOS 13 | .../requirement-20260909a | 已核对 |
| 2026-01-31 起新年龄分级问卷 | .../requirement-20260131a | 已核对 |
| Flutter 在第三方 SDK 清单内（需隐私清单） | developer.apple.com/support/third-party-SDK-requirements/ | 已核对 |
| 本地网络权限覆盖 BSD socket 外连 TCP，首次可能被立即拒绝 | TN3179 | 已核对 |
| 截图：iPhone Dynamic Island ≥1 + iPad 13" ≥1 | App Store Connect Help / screenshot-specifications | 已核对 |
| 中国区 AI 生成内容申报与 2027-01-31 截止 | ASC Help / view-china-mainland-compliance-information | 已核对 |
| 2.5.2 禁止下载/安装可执行代码 | App Review Guidelines 2.5.2 | 已核对 |
| 「Homeport」名称已被占用（2 个 App） | iTunes Search API（2026-12-02） | 已核对 |
| Xcode 27.2 SDK 最低部署目标 15.0 | mac-mini `SDKSettings.plist` 实测 | 已实测 |
| Flutter 3.38.9 与 Xcode 27.2 未适配 | flutter/flutter issue + 发布清单 | 二手来源，需构建验证 |
| 中国区 App 备案具体口径 | beian.miit.gov.cn（本机访问 521） | **未直接核实，备案前以官方为准** |
| Xcode 26.x 的 `MinimumDeploymentTarget` | 本机只有 27.2，未实测 | **未验证**（CI 用 macos-26 时需复核是否需要 15.0） |

> 说明：本评估**没有做真实的 iOS 编译**（mac-mini 无 Flutter SDK、无签名身份）。部署目标、模板版本、CI 参数等结论来自静态实测；`flutter build ipa` 与真机运行需在装好 SDK/账号后回归一次。
