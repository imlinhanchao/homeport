# GitHub Actions Secrets 与包名配置说明 (Homeport)

## 1. 应用包名 / Bundle ID

当前 Homeport 客户端全平台应用标识已统一为 **`org.hancel.homeport`**：

| 平台 | 配置文件 | 标识值 |
| --- | --- | --- |
| Android (`applicationId` / `namespace`) | `app/android/app/build.gradle.kts` / `MainActivity.kt` | `org.hancel.homeport` |
| HarmonyOS NEXT (`bundleName`) | `app/ohos/AppScope/app.json5` | `org.hancel.homeport` |
| macOS (`PRODUCT_BUNDLE_IDENTIFIER`) | `app/macos/Runner/Configs/AppInfo.xcconfig` | `org.hancel.homeport` |
| iOS (`PRODUCT_BUNDLE_IDENTIFIER`) | `app/ios/Runner.xcodeproj/project.pbxproj` | `org.hancel.homeport` |
| Linux (`APPLICATION_ID`) | `app/linux/CMakeLists.txt` | `org.hancel.homeport` |

> 注：`app/pubspec.yaml` 中的 `name: homeport_app` 为 Dart 内部包名，供内部 `package:homeport_app/...` 引用。

---

## 2. Android 发布签名所需 GitHub Secrets 配置项

工作流 [`.github/workflows/release.yml`](.github/workflows/release.yml) 中的 `build-android` 任务会在构建 Release APK 前自动读取以下 GitHub Repository Secrets（路径：**GitHub 仓库 -> Settings -> Secrets and variables -> Actions -> New repository secret**）：

| Secret 名称 | 是否必填 | 说明 | 示例值 / 格式 |
| --- | --- | --- | --- |
| `ANDROID_KEYSTORE_BASE64` | **必填** | Android `.jks` / `.keystore` 签名证书文件经 Base64 编码后的单行字符串 | `MIIJ...==`（长字符串） |
| `ANDROID_KEYSTORE_PASSWORD` | **必填** | Keystore 仓库密码（`storePassword`） | `your-store-password` |
| `ANDROID_KEY_ALIAS` | **必填** | Keystore 中的密钥别名（`keyAlias`） | `svr` |
| `ANDROID_KEY_PASSWORD` | 选填 | 私钥密码（`keyPassword`）；留空时默认与 `ANDROID_KEYSTORE_PASSWORD` 相同 | `your-key-password` |

> 若以上任意必填 Secret 未配置，`build-android` 步骤会中止并提示缺失项，不会回退为 debug 签名。

---

## 3. 生成 Android Keystore 并提取配置值

### 3.1 生成 `.jks` 签名证书（如已有正式证书可跳过）

```bash
keytool -genkeypair \
  -v \
  -keystore svr-release.jks \
  -keyalg RSA \
  -keysize 2048 \
  -validity 10000 \
  -alias svr
```

按提示输入 keystore 密码（对应 `ANDROID_KEYSTORE_PASSWORD`）、key 密码（对应 `ANDROID_KEY_PASSWORD`）与证书信息。请妥善保管 `.jks` 文件，**切勿提交到 Git 仓库**。

### 3.2 将证书转为 Base64 字符串（对应 `ANDROID_KEYSTORE_BASE64`）

- **Linux**:
  ```bash
  base64 -w 0 svr-release.jks
  ```
- **macOS**:
  ```bash
  base64 -i svr-release.jks | tr -d '\n'
  ```
- **Windows (PowerShell)**:
  ```powershell
  [Convert]::ToBase64String([IO.File]::ReadAllBytes("svr-release.jks"))
  ```

### 3.3 通过 GitHub CLI 一键写入 Secrets（可选）

若本机已登录 `gh` CLI（针对仓库 `imlinhanchao/homeport`）：

```bash
base64 -w 0 svr-release.jks | gh secret set ANDROID_KEYSTORE_BASE64 -R imlinhanchao/homeport
gh secret set ANDROID_KEYSTORE_PASSWORD -R imlinhanchao/homeport --body "你的Keystore密码"
gh secret set ANDROID_KEY_ALIAS -R imlinhanchao/homeport --body "svr"
gh secret set ANDROID_KEY_PASSWORD -R imlinhanchao/homeport --body "你的Key密码"
```

---

## 4. 本地手动签名构建配置模板

如需在本地使用正式证书执行 `flutter build apk --release`，可在本地创建 `app/android/key.properties`（该文件已被 `.gitignore` 忽略，不会被提交）：

```properties
storePassword=你的Keystore密码
keyPassword=你的Key密码
keyAlias=svr
storeFile=app/upload-keystore.jks
```

并将证书文件放置到 `app/android/app/upload-keystore.jks`。
