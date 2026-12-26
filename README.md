# NinebotDebug · iOS

`NinebotDebug`（Android / Java，5127 行）的 **iOS 移植版**：业务代码 1:1 对齐，界面用 SwiftUI 重做。

- 原始 Android 实现（Java）：**EVWD1337** — [EVWD1337/NinebotDebug](https://github.com/EVWD1337/NinebotDebug)
- 本仓库：在现有 iOS 移植版基础上修复实车连接闪退、加入一键出包，并完成 MZ3 30 实车验证
- 同步上游：EVWD1337 **v2.9.2**（F2Z 110 Max 灯效固件生成、F90M/Fz110 共用锁定 OTA 方案、候选车型 N9DP/N9DF）
- 已整合 **TFT 仪表 Wi-Fi 刷写工具**：参考 **ampm801031-ux** 的 [ninebot-tft-miui-firmware](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware)（Android `miosflasher`，对齐 **v1.7.0**，刷写协议与 v1.6.5 一致）逆向复刻，独立成第二个标签页

只包含 Android 工具本身的功能，不再合并投屏 / BFG 校准等其他项目。

## 功能（与 Android 版一一对应）

| 功能 | Android | iOS |
|---|---|---|
| 扫描九号 BLE 广播 / 无过滤扫描 | `BluetoothLeScanner` + 8 秒 `finishScanRunnable` | `VehicleScanner` + 同样的 8 秒窗口 |
| 按 SN 前四位显示车型 | `VehicleModelCatalog` | 同名同表（2PDA 双车型合并、NBNavi 过滤） |
| Encryption2 身份读取与认证 | `NinebotEncryption2` | 同名同算法（含预通信掩码、counter、MAC） |
| 临时配对（车辆按键确认） | `pair()`：3 次前导 + 32 字节 secret + 60 秒超时 | 同名方法、同样时序 |
| 配对密钥保存 | Android Keystore + SharedPreferences | iOS 钥匙串（按车架号） |
| 固件型号下拉 | `MaterialAutoCompleteTextView` + `PopupWindow` | 系统选择对话框（16 种方案，含 MZ110 2025、Fz3 110、VZ MIX、MZ1 30、MMax110MK2） |
| DIS 原厂 / 速度或第三方显示固件 | `confirmDis*Ota()` | 按车型校验资产、大小与 SHA-256；MMax110MK2 无独立解速包时禁用入口 |
| F2Z 救砖固件（仅 F2z 110） | `confirmF2zRescueOta()` | 同名入口，独立资产与提示 |
| TFT 原厂固件 | `confirmTftOta()` | MzMIX v341、F2z 110 v342、MZ3 30 / MZMAX2025 / FZ330 / Fz3 110 v607 |
| MZ3 30 可控速度显示 | `confirmDisMz3ToggleOta()` + DIS[0xFE] | 写入后可实时开关速度显示，掉电保持 |
| MZ3 30 彩蛋功能 TFT | `confirmTftMz3EggOta()` | 车机菜单「彩蛋功能」与 DIS[0xFE] 双向同步 |
| 独立灯光设置（仅 MZMIX2024） | `LightingProtocol` v4（0xF1） | 单色 / 爆闪 / 呼吸 / 双色交替 / 彩虹，双 RGB 与 1–10 Hz 频率 |
| DIS v14 TFT R4 + 显示上限控制 | `confirmPBreathFirmwareOta()` + `DisplayCapProtocol`（0xF7） | 同资产同 SHA-256；开关写入后独立回读，重启车辆后恢复关闭 |
| TFT 菜单固件 v19.4 | TFT v341 practical v19.4 资产 | 仅 MZMIX2024；电压/电流/功率 + 车辆设置，需配套 DIS v14 TFT R4 |
| F2Z 110 Max 灯效固件包 | `F2ZFirmwareGenerator` + `F2ZLightingFirmwareActivity` | 由版本六底包改写 P 档/行车灯参数并重加密，生成后填入「本地 DIS」走双确认写入 |
| NZMIX 紫色爆闪 | `confirmDisNzMixBoostOta()` | 第三方「加速紫色爆闪解25」，仅 NZMIX 方案可见 |
| OTA 剩余时间估算 | `updateOtaRemainingTime()`（平滑分包速率） | 同名逻辑，写在进度详情里 |
| 自定义 DIS/TFT 固件导入 | `ACTION_OPEN_DOCUMENT` + SHA-256 | 文档选择器 + SHA-256 |
| DIS/TFT IAP 写入 | `runDisOta` / `runTftOta`（128 字节分包、CRC、status=5 重传、TFT 断点） | `VehicleBleClient` 中同名方法 |
| 灯条 RGB | `ColorWheelView` + 亮度条 | 系统取色器 + 预设色 |
| 操作报告 | `reportView` | 「报告」全屏日志 + 分享 |
| 启动免责声明 | `showStartupDisclaimer()` | 启动全屏页 |
| （整合）TFT Wi-Fi 刷写 | `WifiTftOtaClient`（TCP 16868） | 独立「TFT 刷机」页：BEGIN/WRITE/CRC/RESET、断点续传、status=5 重传 |
| （整合）车机 Wi-Fi 凭据 | `VehicleBleClient.readBoardRegister` | BLE 读 TFT 0x23 的 0xE3/0xEB/0xEF/0xF3，显示 SSID/密码/IP/端口 |
| （整合）外置主题管理 | `ThemeUploadClient`（TCP/UDP 16869） | 目录 / 上传 / 切换 / 删除，MTH1 + NTM1，8 槽位、1 MB 上限、UDP 优先 + 断链续传 |
| （整合）/data 容量与文件管理 | `queryFsStat` / `listFsDir` / `deleteFsEntry`（op 48/49/50） | 容量进度条、一键清理残留、`/data` 目录浏览（仅 `/data/mios` 可删） |
| （整合）固件包校验 | `validateTftOtaPackage` | D2X5 全量校验：四分区白名单、`.md5`、BES 尾部魔数、A7 MMU/PSRAM/ROMFS |

## v2.9.2 移植说明

- **F2Z 110 Max 灯效包制作**：内置 DIS 2401 版本六底包（430,156 B，SHA 校验），只改写 P 档/行车灯的 20 个配置字与容器 CRC，再用原厂 TEA 重新加密；默认参数生成的包 SHA-256 与上游一致。
- 生成结果写入「本地 DIS」槽位，沿用原有双确认写入；若当前不是 F2z 110 Max（0KDK），生成与写入都会被阻止。
- **DIS 分片改为 `DisOtaPlan`**：MTU ≥ 240 时走 224 B 扇区对齐快传；F90M / Fz110 强制 128 B（密钥只在 1024 倍数包边界推进）。
- **车型目录**：新增 `N9DP → Fz110`、`N9DF → F90M`，两者共用 DIS v2.5.11 方案；F90M 系列在扫描与连接界面只显示 `****后四位`，扫描标签不再附带代号。
- **TFT v19.4 资产更新**：同名资产内容变化，SHA-256 已同步为 `3fe2124b…`。
- 免责页移除末行的固件测试与 FZ330 致谢信息。

## v2.9.1 移植说明

- **MZMIX2024 配套刷写**：DIS v14 TFT R4 + TFT 菜单固件 v19.4 必须成对写入，否则车辆设置菜单无法通讯。
- **新增方案**：VZ MIX（v3.2.7）、MZ1 30（v2.0.4，解速为「解速 + KW」）、MMax110MK2（2VDA，仅原厂包）。
- **NZMIX**：原厂包回退到 V1.3.14，并新增第三方「加速紫色爆闪解25」入口。
- **F90M**：上游补上 V2.5.11 原厂包，iOS 不再禁用原厂恢复。
- 新增固件均标注为第三方用户上传，格式、板型兼容性与实车刷写结果尚未验证。
- Android 的开屏故障动画与「恶世科技」水印属平台专属视觉，未移植；iOS 保留原有启动页。

## v2.8.5 移植说明

- MZMIX2024 合并为单一方案，删除上游已移除的 4 个时间电压资产及入口。
- 新增 Fz3 110（36DB）、NZMIX、F90M / 老款 FZMix；修正 0WDA 与 0KDK 的自动方案映射。
- NZMIX 的 V1.3.14 是第三方显示固件，不按普通速度解锁宣传。

## TFT Wi-Fi 刷写（整合 miosflasher）

来源：**ampm801031-ux/ninebot-tft-miui-firmware** 的 Android 刷写工具 `miosflasher`（Release APK **v1.7.0**，16,628,038 B，SHA-256 `4FBC9A40FF43FA5795114BAC13BAA8865D7868EBF4BA639447410F0E93B44071`，未混淆）。
本仓库把它的三条链路逐个逆向后复刻进 iOS，并作为**独立标签页**（「TFT 刷机」）与原有「调试」页完全隔离，
共用同一条 BLE 连接与 Encryption2 会话。

### 为什么不是照搬

Android 用 `WifiP2pManager`（Wi-Fi Direct）与仪表建链，iOS **没有**对应 API。本仓库采用方案 A：

1. 先通过 BLE 读取仪表热点凭据（`0xE3` SSID / `0xEB` 密码 / `0xEF` IP / `0xF3` 端口）；
2. 页面提示并一键跳转「设置 → 无线局域网」，由用户手动加入该热点；
3. 回到 App 填入 IP（默认 `192.168.1.1`）点「测试连通」，随后走 TCP。

不申请 `Hotspot Configuration` entitlement，因此未签名 IPA + 自签的分发方式保持不变。

### 复刻的协议

| 链路 | 端口 | 要点 |
|---|---|---|
| 固件刷写 | TCP 16868 | 帧 `5A A5 len 3E 23 cmd idx payload + checksum16`；BEGIN(7) 带包长 + MD5，WRITE(8) 128 B/包按 batchAck 批确认，CRC(9) 为 32 位反码和，RESET(10) 后仪表自动写 4 分区 |
| 主题管理 | TCP/UDP 16869 | 24 B 包头 `MTH1`（op/slot/status/reqId/offset/length/crc32），HELLO/LIST/BEGIN/DATA/COMMIT/SELECT/DELETE + FS_STAT/FS_LIST/FS_DELETE，384 B 分块 + 偏移续传；**UDP 优先、TCP 兜底** |
| `/data` 容量 | TCP/UDP 16869 | FS_STAT(48)：总/剩余/已用/MiOS/残留字节、块大小、文件数；带清理标志时额外返回回收字节与文件数 |
| `/data` 文件管理 | TCP/UDP 16869 | FS_LIST(49) 每页 4 项（size/isDir/tag/name）/ FS_DELETE(50)，路径限定 `/data` 下、禁止 `..` 与 `//` |
| 主题容器 | — | `NTM1` 头 128 B（ABI 1 / 854×480 / 载荷与头部 CRC32 / slug 20 B / title 32 B），上限 **1 MB** |
| 固件容器 | — | `D2X5` 头 128 B（fwVer 必须为 `0x0002050F` = 2.5.15）+ ZIP，仅允许 `nuttx_ota / nuttx_ap / nuttx_a7 / nuttx_a7_psram_xip` 四分区与各自 16 B `.md5` |

所有校验都在本机完成，包不合法时不会向仪表发送任何字节；刷写入口保留两层确认。

### v1.7.0 增量（本次同步：协议零变更）

上游 2026-12-26 发布 v1.7.0，改动全部落在**固件与主题资产**，`miosflasher` 的通信层没有变化。反编译 v1.7.0 APK 后逐文件比对：

| 反编译类 | 与 v1.6.5 比对 |
|---|---|
| `ThemeUploadClient`（MTH1 16869） | **完全一致** |
| `WifiTftOtaClient`（TFT-WiFi 16868） | **完全一致** |
| `VehicleBleClient` / `NinebotEncryption2` / `VehicleModelCatalog` | **完全一致** |
| `MainActivity` | 仅版本号、内置固件大小/SHA-256 与提示文案（9 处），无功能改动 |

同时 APK 内置资产已更新，可供校验自己手上的包：

| 资产 | 大小 | 说明 |
|---|---:|---|
| `assets/mios-tft.bin` | 4,156,779 B | v1.7.0 四分区 A/B 固件（SHA-256 `3BF0D7548CEE21C1129E62CE8E591570EDC0DCAECDFAD8F0909A10778386FDED`） |
| `xiaomi_os.ntm` | 868,600 B | 小米澎湃 OS · 光域（新增 SU7 Ultra 赛道测速弹射秒表、四栏功率/电压卡片、`Wh/km` 平均能耗） |
| `bmw_id8.ntm` | 961,528 B | BMW iDrive 8（v1.7.0 最大主题，仍在 1 MB 上限内） |
| `ktm_track_big.ntm` | 495,280 B | KTM 赛道 · 大数字 |
| `eva_system01.ntm` | 473,620 B | EVA 战术蜂窝 |

因此 iOS 端**无需修改协议代码**：MTH1/NTM1、`/data` 容量与文件管理、1 MB 主题上限、UDP 优先与断点续传均已覆盖 v1.7.0。
v1.7.0 新增的 `EXT 290..296`（自定义键短/长按、行驶能耗）属主题渲染侧寄存器，附录 `0x91→0x94` 扩展读由车机固件内部完成，均不经过手机端协议。
固件/主题包按本仓库约定不内置，导入上游最新资产即可获得 v1.7.0 全部特性。

### v1.6.5 增量

上游把 `miosflasher` 更新到 v1.6.5，主题链路（16869）协议有明显扩展，iOS 侧按反编译结果逐条对齐：

| 变更 | 上游行为 | iOS 实现 |
|---|---|---|
| 主题上限 | 384 KB → **1 MB**；HELLO 的 maxBytes 仅在 `> 0` 时才校验 | `MthProtocol.maxThemeBytes = 1 MB`，0 视为车机不声明上限 |
| 新增 FS 指令 | FS_STAT(48) / FS_LIST(49) / FS_DELETE(50) | `parseFsStat` / `parseFsPage` / `deleteEntry` |
| 错误码 | 8 = /data 空间不足（offset = 剩余字节）、9 = 运行内存不足 | 文案带剩余 KB，8/9 归为「不可重试的策略错误」 |
| 槽位校验位 | 槽位 64 B 中 `flags+3 & 1` 为「已转正」 | `Slot.verified`，未转正显示「试跑未转正」 |
| 激活状态 | LIST 的 `offset` 为激活状态：0 内置 / 1 试跑保护 / 2 已确认 / 3 临时回退 | `activeStateText`，卡片直接展示 |
| SELECT/DELETE 身份 | 请求带 `offset=seq`、`length=1`、`crc32=槽位 CRC`；返回 BAD_REQ(1) 时重读目录、身份未变则以新 seq 重试一次 | `selectTheme` / `deleteTheme` 均带身份 + 一次重试 |
| COMMIT 失联 | 超时/IO 异常后 LIST 两次（间隔 120 ms）核对 used/size/crc/slug 与 active | 核对成功即视为提交成功，否则提示「提交结果待确认（槽位 #x）」 |
| DATA 续传 | 响应 `offset` 为已确认偏移；status 5 重传 ≤5 次，status 1 且槽位一致时重新 BEGIN ≤2 次 | 上传循环按游标续传，断链最多重连 6 次 |
| 传输顺序 | **UDP 优先**（HELLO 探测 2×600 ms），失败再 TCP；闪写类 op TCP 20 s、UDP 4 s×5 | `openSession` 先探测 UDP，`MthSession` 内按 op 分类超时 |
| UDP 目录分页 | 单包 256 B 载荷，LIST 需两页（offset 0 / 4），两页 slot/offset/seq 必须一致 | `mergeCatalogPages` 合并为 512 B 后按普通目录解析 |

iOS 侧唯一保留的差异：**只允许删除 `/data/mios` 下、且非「MiOS 保护/系统」标记的文件**，其余路径只读；
上游 Android 可带 `slot=165` 令牌删除系统路径，本仓库不提供该入口。

### 验证状态

- 协议层新增 11 条 v1.6.5 单测（HELLO maxBytes=0、槽位 verified、UDP 分页合并、FS_STAT、FS_LIST、路径规整、ENOSPC/NOMEM 文案、1 MB 上限），`swift test` **77/77 通过**；
- 已对上游 v1.7.0 APK 反编译比对，协议类与 v1.6.5 完全一致，iOS 端无需改动；
- iOS 编译通过（模拟器与 Release 同源配置），**已在 MZ3 30（Mz330）实机完成 TFT Wi-Fi 刷写**；
- 待实机确认：0xE3 等寄存器返回格式的边界情况、UDP 优先的实际连通率、BEGIN 的批确认与回退语义、1 MB 主题包的上传耗时。

固件与主题包不内置，请自行通过文档选择器导入（可先在 Finder / 文件 App 里共享到本 App）。

## 目录

```
Sources/NinebotDebugCore/     协议层（Foundation，Linux 可测）
  NinebotTea.swift            TEA 固件容器
  NinebotEncryption2.swift    Encryption2（AES-128 + SHA-1）
  AES128.swift / SHA1.swift / MD5.swift / CRC32.swift
  VehicleModelCatalog.swift   车型表
  FirmwareLibrary.swift       固件资源 / SHA-256 / 型号映射
  NinebotFrames.swift         帧构造、CRC、ACK 判定、通知拼帧
  TftWifiProtocol.swift       TFT Wi-Fi OTA 帧与状态码（TCP 16868）
  TftOtaPackage.swift         D2X5 容器全量校验 + 最小 ZIP 解析
  ThemePackage.swift          NTM1 主题容器校验（1 MB 上限）
  MthProtocol.swift           MTH1 主题协议（16869，含 FS_STAT/FS_LIST/FS_DELETE）
ios/NinebotDebug/             应用层（CoreBluetooth + SwiftUI）
  VehicleBleClient.swift      Android VehicleBleClient 的 1:1 移植（含板级寄存器读取）
  VehicleScanner.swift        Android BluetoothLeScanner 部分
  PairingKeyStore.swift       配对密钥（钥匙串）
  VehicleHandshakeModel.swift 界面状态机
  WifiTftOtaClient.swift      TFT Wi-Fi 刷机（TCP 16868，断点 + 重传）
  MthClient.swift             主题会话（16869，UDP 优先 / TCP 兜底，续传 + /data 文件管理）
  TftFlasherModel.swift       「TFT 刷机」页状态机（容量、残留清理、槽位身份、文件浏览）
  UI/                         新界面（SwiftUI，含独立 TftFlasherView）
  Resources/                  39 个内置 DIS/TFT/灯效固件（含 F2Z 灯效底包、TFT v19.4、DIS v14）
Tests/NinebotDebugCoreTests/  Java 生成的逐字节向量 + 目录/帧测试 + TFT Wi-Fi 协议测试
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
   无 TFT / 救砖资产。若拿到 MZ110 专用固件，替换 `FirmwareLibrary` 中
   `mz110*` 常量并加入 Resources 即可。

## 与九号出行 App 共存（重要坑）

**现象**：手机上装了九号出行并连接过车机后，本 App 能扫描到车辆（列表标注「系统已连接」），但一点连接就出现
「车辆响应超时，已断开连接」，或者刚连上就被车机断开（`The specified device has disconnected from us.`）；
换一台从未安装九号出行的手机则完全正常。

**原因**：iOS 允许多个 App 共享同一条系统 BLE 链路（所以本 App 能连上、也能发现服务），但九号车机固件只维护
一个 Encryption2 会话（同时只服务一个连接）。九号出行占着会话时，本 App 发出去的 `0x5B` 不会得到回应，
车机也不会进入配对确认状态，按 P 键自然没有反应；连接中车机还会停止广播，普通扫描看不到设备，
只能靠 `retrieveConnectedPeripherals(withServices:)` 找回——**能看到不等于能通信**。

**使用前请先做其中之一**：

1. 在九号出行里断开与车辆的连接，并把该 App 从后台彻底划掉；
2. 关闭九号出行的蓝牙权限（设置 → 九号出行 → 蓝牙）；
3. 必要时重启车辆，让车机重新广播后再连接。

**本 App 的行为**（build 13 起）：

- 不再把「系统已连接」一律当成刷机残留链路去断开重建——那样等于抢线，九号会立刻自动重连并把本 App 踢掉；
- 链路被其他 App 占用时直接提示「该车机正被其他 App（通常是九号出行）连接，请先在其中断开连接或关闭其蓝牙」，
  并在报告日志里记录 `link_busy_other_app=`；
- 重新扫描后**再次点击同一台设备**视为显式同意强制接管（日志 `link_conflict=`），会断开后重建链路；
  仅当九号出行不再自动重连时才有意义。

**临时配对补充**（build 11 起）：配对与自动认证复用连接时缓存的身份，不再重复发送第二次 `0x5B`。
部分车型（Dz110P MK2、F2z 110 Max 等）不会回应同一连接里的第二次 `0x5B`，旧版本会卡在
「正在准备配对…」并 6 秒超时，车机完全收不到配对请求。

## 验证

| 项 | 结果 |
|---|---|
| `swift test` | **77/77 通过**（Java 向量 + 目录 + 帧 + ACK + 灯效 v4 + 0xF7 + MZ3 开关 + 读回探测 + MD5/SHA-1 + TFT Wi-Fi 协议 23 条） |
| iOS 编译 | Xcode 27.2 / iOS SDK 27.2 · **BUILD SUCCEEDED** |
| 固件资源 | 39 个 .bin 已进 bundle（TFT Wi-Fi 固件与主题包不内置，需本地导入） |
| IPA SHA-256 | 本地构建示例 `b405151fa1d97448cbdcb2e9e05915ea71529a021f72c4e419daae1f9c1704fd`（CI 产物 SHA 见 Release 附件） |

## 实车验证

已在 **MZ3 30（已刷解限速）** 上完成实车验证：扫描、GATT 连接、Encryption2 预通信、车辆识别与认证均正常。
**MZ110 2025（2PDD）** 已实车验证：复用 MZ MIX 25 的原厂 / 解速固件均可成功刷入。
**MZ3 30（Mz330）** 已通过 iPhone 完成 TFT Wi-Fi 刷写（TCP 16868）。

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
- **ampm801031-ux**：TFT 2.5.15 固件/主题与 Android 刷写工具 `miosflasher`，本仓库的 TFT Wi-Fi 刷写、主题管理与 `/data` 文件管理按其 **v1.7.0** 协议复刻 — [ninebot-tft-miui-firmware](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware)

本仓库在现有 iOS 移植版上修复了实车连接闪退问题，补充了一键出包流程，完成 MZ3 30 实车验证与 TFT Wi-Fi 刷写。
