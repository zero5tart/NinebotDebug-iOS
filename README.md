# NinebotDebug · iOS

`NinebotDebug`（Android / Java，5127 行）的 **iOS 移植版**：业务代码 1:1 对齐，界面用 SwiftUI 重做。

- 原始 Android 实现（Java）：**EVWD1337** — [EVWD1337/NinebotDebug](https://github.com/EVWD1337/NinebotDebug)
- 本仓库：在现有 iOS 移植版基础上修复实车连接闪退、加入一键出包，并完成 MZ3 30 实车验证
- 同步上游：EVWD1337 **v2.8.2**（MZ3 30 可控速度显示与彩蛋 TFT v607、CZ90、MZMAX2025 候选方案）

只包含 Android 工具本身的功能，不再合并投屏 / BFG 校准等其他项目。

## 功能（与 Android 版一一对应）

| 功能 | Android | iOS |
|---|---|---|
| 扫描九号 BLE 广播 / 无过滤扫描 | `BluetoothLeScanner` + 8 秒 `finishScanRunnable` | `VehicleScanner` + 同样的 8 秒窗口 |
| 按 SN 前四位显示车型 | `VehicleModelCatalog` | 同名同表（2PDA 双车型合并、NBNavi 过滤） |
| Encryption2 身份读取与认证 | `NinebotEncryption2` | 同名同算法（含预通信掩码、counter、MAC） |
| 临时配对（车辆按键确认） | `pair()`：3 次前导 + 32 字节 secret + 60 秒超时 | 同名方法、同样时序 |
| 配对密钥保存 | Android Keystore + SharedPreferences | iOS 钥匙串（按车架号） |
| 固件型号下拉 | `MaterialAutoCompleteTextView` + `PopupWindow` | 系统选择对话框（11 种方案，含 MZ110 2025、CZ90、MZMAX2025） |
| DIS 原厂 / 速度解锁 / 时间电压 V1/V2 | `confirmDis*Ota()` | 全部车型，同样两次确认 |
| F2Z 救砖固件（仅 F2z 110） | `confirmF2zRescueOta()` | 同名入口，独立资产与提示 |
| TFT 原厂固件 | `confirmTftOta()` | MzMIX v341、F2z 110 v342、MZ3 30 / MZMAX2025 v607 |
| MZ3 30 可控速度显示 | `confirmDisMz3ToggleOta()` + DIS[0xFE] | 写入后可实时开关速度显示，掉电保持 |
| MZ3 30 彩蛋功能 TFT | `confirmTftMz3EggOta()` | 车机菜单「彩蛋功能」与 DIS[0xFE] 双向同步 |
| 独立灯光设置（仅 MZMIX2024） | `LightingProtocol`（0xF1） | P 档灯 / 行车灯，单色/爆闪/呼吸 + RGB 调色 |
| 灯效固件 v7 | `confirmPBreathFirmwareOta()` | 同资产同 SHA-256，写入 DIS 后解锁灯光设置 |
| OTA 剩余时间估算 | `updateOtaRemainingTime()`（平滑分包速率） | 同名逻辑，写在进度详情里 |
| 自定义 DIS/TFT 固件导入 | `ACTION_OPEN_DOCUMENT` + SHA-256 | 文档选择器 + SHA-256 |
| DIS/TFT IAP 写入 | `runDisOta` / `runTftOta`（128 字节分包、CRC、status=5 重传、TFT 断点） | `VehicleBleClient` 中同名方法 |
| 灯条 RGB | `ColorWheelView` + 亮度条 | 系统取色器 + 预设色 |
| 操作报告 | `reportView` | 「报告」全屏日志 + 分享 |
| 启动免责声明 | `showStartupDisclaimer()` | 启动全屏页 |

## 目录

```
Sources/NinebotDebugCore/     协议层（Foundation，Linux 可测）
  NinebotTea.swift            TEA 固件容器
  NinebotEncryption2.swift    Encryption2（AES-128 + SHA-1）
  AES128.swift / SHA1.swift / MD5.swift
  VehicleModelCatalog.swift   车型表
  FirmwareLibrary.swift       固件资源 / SHA-256 / 型号映射
  NinebotFrames.swift         帧构造、CRC、ACK 判定、通知拼帧
ios/NinebotDebug/             应用层（CoreBluetooth + SwiftUI）
  VehicleBleClient.swift      Android VehicleBleClient 的 1:1 移植
  VehicleScanner.swift        Android BluetoothLeScanner 部分
  PairingKeyStore.swift       配对密钥（钥匙串）
  VehicleHandshakeModel.swift 界面状态机
  UI/                         新界面（SwiftUI）
  Resources/                  28 个内置 DIS/TFT/灯效固件（含 FZ330、CZ90、MZ3 v607、F2Z 救砖、灯光 v7）
Tests/NinebotDebugCoreTests/  Java 生成的逐字节向量 + 目录/帧测试
docs/PORTING.md               逐文件对照与平台差异
```

## 构建

需要 macOS + Xcode 15 及以上（iOS 16 起支持）。

```bash
swift test                                     # 协议层，Linux / macOS
brew install xcodegen                          # 或从源码编译 XcodeGen
xcodegen generate --spec ios/project.yml
xcodebuild -project ios/NinebotDebug.xcodeproj -scheme NinebotDebug \
  -sdk iphoneos -configuration Release CODE_SIGNING_ALLOWED=NO build
```

CI：`.github/workflows/core.yml`（Linux 容器 `swift test`）、
`ios-build.yml`（推送到 main 自动构建未签名 IPA，并更新滚动 Release `latest`）。

## 一键出包（无需本机 Xcode）

推送到 `main` 后 GitHub Actions 自动执行 `.github/workflows/ios-build.yml`（macOS 15 + XcodeGen），产出：

- Artifacts：`NinebotDebug-unsigned-ipa`（IPA + SHA-256，保留 30 天）
- Release：滚动标签 `latest`，始终指向最新构建

也可以在任意机器上用脚本一键完成「建库 → 推送 → 等 CI → 下载 IPA」：

```bash
./publish.sh <github_token>                 # 默认推到 <你的账号>/NinebotDebug-iOS
./publish.sh <github_token> my-repo owner   # 指定仓库名与账号
# 产物默认下载到 ./dist/NinebotDebug-unsigned.ipa（可用 OUT_DIR 覆盖）
```

Token 权限：

- Classic PAT：`repo` + `workflow`（自动建库再加 `admin:repo`）
- Fine-grained：Contents 读写、Actions 读；自动建库再加 Administration 读写
- 脚本不会回显 Token，用完请立即到 GitHub 撤销

### 安装到 iPhone

未签名 IPA 需要用自己的 Apple ID 重签，任选其一：

| 工具 | 说明 |
|---|---|
| **Sideloadly**（Win/macOS） | 拖入 IPA，填 Apple ID，自动重签并安装（需在 iPhone 信任开发者证书） |
| **AltStore / SideStore** | 手机端自签，免费账号 7 天需续签，最多 3 个 App |
| **ESign / 轻松签** | 手机端导入 IPA + 证书直接签 |
| **Xcode 直接 Run** | 有线连接，选自己的 Team，最省事 |

免费 Apple ID 限制：签名 7 天过期、最多 3 个自签 App、无法使用付费账号的 entitlement。

## 行为差异

1. **保存的密钥会真正使用**：Android 的 `login(key16:)` 存在但界面从未调用，每次都要按 P 键；
   iOS 在预通信后如果车端有密码且钥匙串里有密钥，会先自动 `login`，失败再提示配对。
2. **「退出」不强制杀进程**：免责声明页的「退出」在 iOS 上改为停留在启动页（系统不允许
   Android 那种 `finishAndRemoveTask()`），其余流程一致。
3. **补充扫描系统已连接设备**：车机与九号出行 App 保持连接后会停止广播，iOS 额外用
   `retrieveConnectedPeripherals(withServices:)` 把它找回来（列表标注「系统已连接」）。
4. **已知 SN 长度放宽为 14–15 位**：iOS 广播名偶尔比 Android 少一位，避免「过滤扫描」漏掉真车。
5. **新增 MZ110 2025（2PDD）方案**：MZ110 2025 是 MzMIX 25 的锂电版本（同批发布，硬件高度一致）。
   扫描到 `2PDD` 自动切换到独立方案「MZ110 2025」，固件复用 MZ MIX 25 v3.1.5 的原厂 / 解速包。
   **已在 MZ110 实车验证**：原厂 / 解速固件均可成功刷入；
   无 TFT / 救砖 / 时间电压资产。若拿到 MZ110 专用固件，替换 `FirmwareLibrary` 中
   `mz110*` 常量并加入 Resources 即可。

## 验证

| 项 | 结果 |
|---|---|
| `swift test` | **38/38 通过**（Java 向量 + 目录 + 帧 + ACK + 灯效 + MZ3 开关 + 读回探测 + MD5/SHA-1） |
| iOS 编译 | Xcode 27.2 / iOS SDK 27.2 · **BUILD SUCCEEDED** |
| 固件资源 | 28 个 .bin 已进 bundle |
| IPA SHA-256 | 本地构建示例 `6599e8186036309b39722d282a2529f5981a2a439c58091a13e635c03304e0ed`（CI 产物 SHA 见 Release 附件） |

## 实车验证

已在 **MZ3 30（已刷解限速）** 上完成实车验证：扫描、GATT 连接、Encryption2 预通信、车辆识别与认证均正常。
**MZ110 2025（2PDD）** 已实车验证：复用 MZ MIX 25 的原厂 / 解速固件均可成功刷入。

### 本次修复：连接车机后闪退（2026-12）

- **现象**：连接车辆、收到第一条 BLE 通知后 App 直接退出（强退）。
- **根因**：`performRequest` 的完成回调运行在 `vehicle-ble.state` 串行队列上，而 `precomm` / `login` / `authenticate` 的回调里又对同一队列调用 `stateQueue.sync`，libdispatch 判定为同一队列重入同步并触发 `SIGTRAP`：
  `BUG IN CLIENT OF LIBDISPATCH: dispatch_sync called on queue already owned by current thread`。
- **修复**：回调内不再重复 `sync`，直接在 `stateQueue` 上写入状态（`VehicleBleClient.swift` 共三处）。
- **验证**：修复后用 Xcode 27.2 / iOS SDK 27.2 重新编译并实车连接 MZ3 30，未再出现闪退。

固件写入仍有风险：选错型号可能让仪表变砖，App 内保留两次确认与免责声明。

## 致谢

- **EVWD1337**：原始 Android（Java）实现与协议/固件资料 — [EVWD1337/NinebotDebug](https://github.com/EVWD1337/NinebotDebug)
- **bit-tiger-RX**：新增 MZ110 2025（2PDD）方案并完成 MZ110 实车验证，贡献实验性 DIS 固件读回探测（PR #1）— [bit-tiger-RX](https://github.com/bit-tiger-RX)

本仓库在现有 iOS 移植版上修复了实车连接闪退问题，补充了一键出包流程，并完成 MZ3 30 实车验证。
