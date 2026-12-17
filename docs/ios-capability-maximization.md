# iOS 权限与设备能力最大化（3.0 build 9）

本文记录 build 9 的权限/能力改造：在 `native/ios-app/Poki/Capabilities/` 新增设备能力审计与申请模块，并最大化 `project-base.yml` 中的 Info.plist 项（用途说明、后台模式、文档共享、可查询 URL scheme）；同时说明 entitlements 的取舍与受 iOS 硬限制、无法在侧载构建中实现的能力。

- 代码位置：`native/ios-app/Poki/Capabilities/`（6 个 Swift 文件）、`native/ios-app/project-base.yml`（仅 Info/entitlements 段）
- 版本号/构建号未改（仍为 3.0 / 8；构建号由发布流程统一升级）
- 不涉及：ChatView / ChatModel / Harness / ChatHeaderBar / ChatMode / Localizable.xcstrings / InfoPlist.xcstrings（本地化由 lead 统一写入，key 表见第 7 节）

## 1. 结论一览

| 项 | 状态 | 说明 |
| --- | --- | --- |
| 权限审计 + 申请 UI（15 项权限） | 已实现 | 实时读取授权状态，未询问项可一键申请；被拒绝/受限项给“打开设置” |
| 后台模式 `processing` + BGProcessingTask | 已实现 | 模式与标识符写入 Info.plist；`CapabilityBackgroundProcessing` 提供注册/调度 API，需 lead 在启动时接入 |
| 用途说明（9 个新 key，含 3 个旧版兼容 key） | 已实现 | 覆盖通讯录、日历、提醒、运动、蓝牙、Apple Music |
| 文件共享 / 原地打开文档 | 已实现 | 已有 `UIFileSharingEnabled`，新增 `LSSupportsOpeningDocumentsInPlace` |
| `LSApplicationQueriesSchemes` 扩到 50 个 | 已实现 | 8 个代理/VPN App + 42 个常用 App 与系统 scheme（iOS 上限 50） |
| App Group | 已实现（保持） | `com.apple.security.application-groups: [$(POKI_APP_GROUP)]` |
| Keychain | 已实现（无需 entitlement） | 使用默认 access group（AppIdentifierPrefix + 签名后的 bundle id），现有 Keychain 代码照常工作 |
| HealthKit / HomeKit / NFC / iCloud / WeatherKit / Screen Time / 推送 / 重要警告 | 需授权（不可行于侧载） | 需要 provisioning profile 中的 entitlement；已如实列在“需要 Apple 授权项”分组 |
| 后台模式 `remote-notification` / `voip` / `bluetooth-*` | 未声明（无效或未实现） | 见第 5 节理由 |

## 2. nanoMuse 对照

对照对象：`D:\workspaces\deepseekworkspace\20261216_v4\nanoMuse\android\src\ios\Info.plist` 与 `Minis.entitlements`。

| 维度 | nanoMuse | Poki（build 9） | 取舍 |
| --- | --- | --- | --- |
| 权限用途说明 | 相机、麦克风、相册读写/仅添加、Face ID、语音识别、本地网络、位置（使用期间/始终）、通讯录（无）、日历 FullAccess+旧 key、提醒 FullAccess+旧 key、蓝牙 Always+Peripheral、Apple Music、Health 读写、HomeKit、NFC、AlarmKit | 原有 10 条；build 9 新增蓝牙（2）、通讯录、日历（2）、提醒（2）、运动、Apple Music 共 9 条 | 把“能申请的”补齐；Health/HomeKit/NFC 需要 profile entitlement，Poki 不声明 |
| entitlements | HealthKit(+access)、HomeKit、iCloud 容器与服务、NFC 读取格式、ubiquity、WeatherKit、App Group | 仅 App Group | nanoMuse 走 TestFlight/App Store 正式签名；Poki 是未签名 IPA + 个人/企业证书重签，profile 里没有的 entitlement 会让安装失败（0xe8008016）而不是生效 |
| 后台模式 | audio, fetch, location, remote-notification | location, audio, fetch, screen-capture；build 9 新增 processing | `remote-notification` 需要 `aps-environment`（重签 profile 通常没有），声明了也无效；`processing` 不需要 entitlement，配合 BGProcessingTask 真实有效 |
| 文档 | `LSSupportsOpeningDocumentsInPlace = true`，JSON + 自有格式文档类型 | `UIFileSharingEnabled = true`，配对文件 + plist 文档类型；build 9 新增 `LSSupportsOpeningDocumentsInPlace` | 对齐 |
| 外部 App 检测 | 无 `LSApplicationQueriesSchemes` | 原有 8 个 VPN/代理 scheme；build 9 扩至 50 | Poki 的启动器/代理页会 `canOpenURL`，补齐常用 App 与系统 scheme |
| 安全传输 | `NSAllowsArbitraryLoads = true` | 仅本地网络例外（`NSAllowsLocalNetworking`、`100.64.0.0/10`、`ts.net`） | 保持 Poki 更严格的 ATS，不开全局明文 |
| 实机权限能力（Calendar/Contacts/Health/HomeKit/NFC） | 已做成 agent 工具（依赖其签名能力） | 审计与申请 UI 可覆盖，但 Health/HomeKit/NFC 的实际读写不可用 | 见第 5 节 |

## 3. 已实现：Device Capabilities 模块

目录 `native/ios-app/Poki/Capabilities/`（XcodeGen 的 `sources: - path: Poki` 自动纳入，无需改工程源列表）：

| 文件 | 内容 |
| --- | --- |
| `CapabilityCatalog.swift` | `CapabilityKind`（23 项：15 项权限 + 8 项授权项）、`CapabilityStatus`、`CapabilityTone`、`CapabilityAction`，以及 `BackgroundModeInfo`（从 Info.plist 读 `UIBackgroundModes` / `BGTaskSchedulerPermittedIdentifiers`） |
| `CapabilityProbes.swift` | 系统枚举 → `CapabilityStatus` 映射；`LocationProbe`（CLLocationManager）、`BluetoothProbe`（CBCentralManager）、`LocalNetworkProbe`（NWBrowser 探测）、`MotionProbe`（CMMotionActivityManager） |
| `CapabilityCenter.swift` | `@MainActor @Observable final class CapabilityCenter`：`shared`、`status(of:)`、`refresh()`、`request(_:)` |
| `CapabilitiesView.swift` | 审计/申请页面：权限分组、后台模式分组（读 Info.plist）、授权项分组；支持下拉刷新、回到前台自动刷新 |
| `CapabilityBackgroundProcessing.swift` | BGProcessingTask 的注册/调度/取消（读取 Info.plist 中 `.processing` 标识符） |
| `CapabilitiesSettingsEntry.swift` | `CapabilitiesSettingsRow`（复用 `SettingsRow`）+ `CapabilitiesEntryLink`（NavigationLink 包装） |

### 3.1 权限清单（状态来源 / 申请方式）

| 能力 | 状态读取 API | 申请方式（点 Ask） | 需授权 | 备注 |
| --- | --- | --- | --- | --- |
| 通知 Notifications | `UNUserNotificationCenter.current().notificationSettings()` | `requestAuthorization(options: [.alert, .badge, .sound])` | 否 | 映射 provisional / ephemeral |
| 照片库 Photo Library | `PHPhotoLibrary.authorizationStatus(for: .readWrite)` | `PHPhotoLibrary.requestAuthorization(for: .readWrite)` | 否 | 含 limited（有限访问） |
| 仅添加到照片 Save to Photos | `authorizationStatus(for: .addOnly)` | `requestAuthorization(for: .addOnly)` | 否 | 独立于读取权限 |
| 相机 Camera | `AVCaptureDevice.authorizationStatus(for: .video)` | `AVCaptureDevice.requestAccess(for: .video)` | 否 | 模拟器无相机 |
| 麦克风 Microphone | `AVCaptureDevice.authorizationStatus(for: .audio)` | `AVCaptureDevice.requestAccess(for: .audio)` | 否 | — |
| 通讯录 Contacts | `CNContactStore.authorizationStatus(for: .contacts)` | `CNContactStore.requestAccess(for: .contacts)` | 否 | 含 iOS 18 limited |
| 日历 Calendars | `EKEventStore.authorizationStatus(for: .event)` | `requestFullAccessToEvents` | 否 | 含 writeOnly（仅写入） |
| 提醒 Reminders | `EKEventStore.authorizationStatus(for: .reminder)` | `requestFullAccessToReminders` | 否 | 同上 |
| 位置 Location | `CLLocationManager.authorizationStatus` | `requestWhenInUseAuthorization()` | 否 | 读 whenInUse / always / denied / restricted |
| 蓝牙 Bluetooth | `CBManager.authorization` | 创建 `CBCentralManager` 触发系统弹窗（关闭电源提醒） | 否 | 状态由 `CBManager.authorization` 统一给出 |
| 本地网络 Local Network | iOS 无公开状态 API → `NWBrowser` 探测 | 浏览已声明的 `_poki._tcp` Bonjour 类型 | 否 | `.ready`=允许；`.waiting/.failed` 且错误为 `kDNSServiceErr_PolicyDenied(-65555)` 或 `EPERM/EACCES`=拒绝；8 秒无结果=未检查 |
| 运动与健身 Motion & Fitness | `CMMotionActivityManager.authorizationStatus()` | `startActivityUpdates` 触发弹窗，2 秒后停止并回读 | 否 | 系统无显式 request API |
| Apple Music | `MPMediaLibrary.authorizationStatus()` | `MPMediaLibrary.requestAuthorization` | 否 | — |
| 语音识别 Speech | `SFSpeechRecognizer.authorizationStatus()` | `SFSpeechRecognizer.requestAuthorization` | 否 | — |
| Face ID | `LAContext.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics)` + `biometryType` | 无独立申请接口（首次使用才弹） | 否 | 显示“可用 / 未设置 / 不可用”，不提供 Ask 按钮 |

说明：
- 所有读取均不触发弹窗；“Ask”只在 `notDetermined` 时出现（Local Network 恒有“检查/再次检查”）；被拒绝、受限、limited、writeOnly 显示“打开设置”。
- `.checking` 状态在请求进行中显示，防止重复点击；请求返回后逐项回读真实状态。
- 本地网络与 Face ID 的结论仅按系统可观察行为给出，不猜测；本地网络若从未探测显示“未检查”。
- 没有 `NSUserTrackingUsageDescription`（无广告/跟踪需求，未纳入）。

### 3.2 后台模式分组（运行时读取 Info.plist）

`BackgroundModesSection` 读取 `Bundle.main` 的 `UIBackgroundModes` 与 `BGTaskSchedulerPermittedIdentifiers` 原样展示，未知值回退显示原始字符串。

## 4. Info.plist 最大化（project-base.yml，仅 Info/entitlements 段）

### 4.1 新增用途说明（9 条）

| Key | en（写入 project-base.yml 的原文） |
| --- | --- |
| `NSBluetoothAlwaysUsageDescription` | PokiFreeFall uses Bluetooth to talk to nearby devices when you ask it to, and to show this iPhone's Bluetooth permission in Device Capabilities. |
| `NSBluetoothPeripheralUsageDescription` | PokiFreeFall uses Bluetooth to talk to nearby devices when you ask it to. |
| `NSContactsUsageDescription` | PokiFreeFall reads your contacts only when you ask it to look someone up, and to show its permission in Device Capabilities. |
| `NSCalendarsUsageDescription` | PokiFreeFall reads and adds calendar events only when you ask it to. |
| `NSCalendarsFullAccessUsageDescription` | PokiFreeFall reads and adds calendar events only when you ask it to, and to show its permission in Device Capabilities. |
| `NSRemindersUsageDescription` | PokiFreeFall reads and adds reminders only when you ask it to. |
| `NSRemindersFullAccessUsageDescription` | PokiFreeFall reads and adds reminders only when you ask it to, and to show its permission in Device Capabilities. |
| `NSMotionUsageDescription` | PokiFreeFall reads walking, running, cycling and other motion activity only when you ask it to, and to show its permission in Device Capabilities. |
| `NSAppleMusicUsageDescription` | PokiFreeFall searches your Apple Music library only when you ask it to, and to show its permission in Device Capabilities. |

旧版兼容 key（`NSBluetoothPeripheralUsageDescription`、`NSCalendarsUsageDescription`、`NSRemindersUsageDescription`）一并声明，供低版本系统与旧调用路径使用。

### 4.2 后台模式与后台任务

- `UIBackgroundModes`：`[location, audio, fetch, processing, screen-capture]`（新增 `processing`）
- `BGTaskSchedulerPermittedIdentifiers`：`["$(POKI_BUNDLE_ID).refresh", "$(POKI_BUNDLE_ID).processing"]`（新增 `.processing`）
- `CapabilityBackgroundProcessing`：
  - `static let id: String?` — 从 Info.plist 取以 `.processing` 结尾的标识符（与 `BackgroundRefresh` 同思路：签名器改 bundle id 时该条目随之改名；没有条目则什么也不注册，不会启动崩溃）
  - `static func register(onRun: @escaping @MainActor () async -> Bool)` — 启动时注册一次
  - `static func schedule(earliest: TimeInterval = 15 * 60)` — 请求一次后台处理；置 `requiresNetworkConnectivity = false`、`requiresExternalPower = false`
  - `static func cancel()`、`static var isDeclared`、`static var isRegistered`
- 集成位置（lead）：`PokiApp.init` 中 `BackgroundRefresh.register(...)` 之后调用：

```swift
CapabilityBackgroundProcessing.register {
    // 维护工作；返回是否在过期前完成。可留空返回 true 先让模式生效。
    true
}
```

并在进入后台/启动后调用 `CapabilityBackgroundProcessing.schedule()`（可放在 `PokiApp.init` 末尾及 `scenePhase == .background` 处；未注册时调用是 no-op）。

### 4.3 文档与文件共享

- `UIFileSharingEnabled: true`（原有）
- `LSSupportsOpeningDocumentsInPlace: true`（新增）
- 原有 `CFBundleDocumentTypes`（配对文件、plist）、`UTImportedTypeDeclarations`（`nz.zheha.poki.pairing`）保持不变；未加 `UISupportsDocumentBrowser`（会把 App 变成文档浏览器入口，不适合 Poki）。

### 4.4 LSApplicationQueriesSchemes（50/50）

原有 8 个：`karing, surge, loon, shadowrocket, sing-box, stash, quantumult-x, clashmi`。

新增 42 个：`clash, hiddify, streisand, wireguard, tailscale, termius, ish, shortcuts, tel, sms, mailto, facetime, maps, comgooglemaps, googlechrome, firefox, microsoft-edge, youtube, weixin, alipays, dingtalk, feishu, qq, mqq, weibo, bilibili, zhihu, xhsdiscover, taobao, tmall, openapp.jdmobile, meituan, dianping, pinduoduo, snssdk1128, kwai, telegram, whatsapp, discord, spotify, github, gmail`

iOS 对 `LSApplicationQueriesSchemes` 的上限是 50 个；PyYAML 校验结果：共 50 个、无重复。

## 5. Entitlements 决策与硬限制

### 5.1 已保持 / 已确认可用

| 项 | 状态 | 说明 |
| --- | --- | --- |
| `com.apple.security.application-groups: [$(POKI_APP_GROUP)]` | 已实现（原有） | App / Widget / Poki Setup 共享容器 |
| Keychain（默认 access group） | 已实现（无需改动） | 不写 `keychain-access-groups` 时，App 使用 `AppIdentifierPrefix + bundle id` 的默认组；`export-signing.py` 只替换 app group，若多加带 `$(AppIdentifierPrefix)` 的键会以字面量留在导出文件里，导致重签/安装失败。跨 App/Widget 共享 Keychain 组的代价是 profile 必须匹配，故不做 |
| Local Connection 的 Network Extension | 已实现（原有，本地版） | 仅 `project.yml` 的本地连接版通过 `PokiLocal.entitlements` 增加；未动的部分保持原样 |

> `Poki/Poki.entitlements` 不在仓库中（`.gitignore` 列出，由 XcodeGen 从 `project-base.yml` 生成）；因此本任务的 entitlements 修改落在 `project-base.yml` 的 `targets.Poki.entitlements.properties` 注释与说明中，生成文件保持原属性。

### 5.2 不可行 / 需授权（如实标注在页面第三组，不请求、不伪装）

| 能力 | 需要 | 为什么不可行 |
| --- | --- | --- |
| 健康 HealthKit | `com.apple.developer.healthkit`（+ HealthKit capability 的 profile） | 侧载/个人证书 profile 不含；缺少时 `HKHealthStore` 授权调用直接报错或崩溃 |
| 家庭 HomeKit | `com.apple.developer.homekit` | 同上 |
| NFC | `com.apple.developer.nfc.readersession.formats` + `NFCReaderUsageDescription` | 同上；且仅 A12 及以上、前台读取 |
| iCloud / CloudKit | `com.apple.developer.icloud-services` + 容器标识符 + ubiquity | 需要 iCloud 容器与 profile |
| WeatherKit | `com.apple.developer.weatherkit` | 需要 profile 授权（App Store 上还需配额） |
| 屏幕使用时间 / Family Controls | `com.apple.developer.family-controls`（需 Apple 审批） | 个人/企业 profile 不批 |
| 推送通知（远程） | `aps-environment` | 重签 profile 无推送能力时 `registerForRemoteNotifications` 失败；也未声明 `remote-notification` 后台模式 |
| 重要警告 Critical Alerts | `com.apple.developer.usernotifications.critical-alerts`（需向 Apple 申请） | 个人/企业 profile 不批 |
| Time Sensitive 通知 | `com.apple.developer.usernotifications.time-sensitive` | 需要 profile 能力；本地通知可照常使用 |
| 多播/广播 | `com.apple.developer.networking.multicast`（需 Apple 审批） | 同上 |
| 中国大陆以外的“后台常驻” | iOS 调度策略 | 后台模式只是“多一种被唤醒/继续运行的途径”，不是常驻保证；`processing` 何时运行由 iOS 决定 |
| 始终定位且无蓝标 | iOS 16.4+ 限制 | 现有 `location` 模式已按系统要求使用（BackgroundKeeper），无法绕过 |
| 读取屏（App 外）内容 / 全局输入监听 | iOS 沙箱 | 需要私有 API 或越狱，不在未签名 IPA 可行范围 |

未声明但 nanoMuse 有：`remote-notification`、`AlarmKit`（iOS 26 新 API）、Health/HomeKit/NFC/iCloud/WeatherKit 的用途说明与 entitlements——原因如上；AlarmKit 可待部署目标升到 iOS 26 后再评估。

## 6. 集成（lead）

### 6.1 API 签名

```swift
// CapabilityCatalog.swift
enum CapabilityKind: String, CaseIterable, Identifiable, Sendable { /* 23 cases */ }
enum CapabilityStatus: Equatable, Sendable { /* .notDetermined ... .needsEntitlement(String) */ }
extension CapabilityStatus { var label: LocalizedStringResource; var tone: CapabilityTone; var needsSettings: Bool }
enum BackgroundModeInfo { static var declared: [String]; static var taskIdentifiers: [String] }

// CapabilityCenter.swift
@MainActor @Observable final class CapabilityCenter {
    static let shared: CapabilityCenter
    private(set) var statuses: [CapabilityKind: CapabilityStatus]
    private(set) var busy: Set<CapabilityKind>
    private(set) var isRefreshing: Bool
    func status(of kind: CapabilityKind) -> CapabilityStatus
    func refresh() async
    func request(_ kind: CapabilityKind) async
}

// CapabilitiesView.swift
struct CapabilitiesView: View { /* 自带 List + 分组；需在 NavigationStack 内 push 或 present */ }

// CapabilitiesSettingsEntry.swift
struct CapabilitiesSettingsRow: View   // SettingsRow(title: "Device Capabilities", caption: …, symbol: "checklist")
struct CapabilitiesEntryLink: View     // NavigationLink { CapabilitiesView() } label: { CapabilitiesSettingsRow() }

// CapabilityBackgroundProcessing.swift
@MainActor enum CapabilityBackgroundProcessing {
    static let id: String?
    static var isDeclared: Bool { get }
    static var isRegistered: Bool { get }
    static func register(onRun: @escaping @MainActor () async -> Bool)
    static func schedule(earliest: TimeInterval = 15 * 60)
    static func cancel()
}
```

### 6.2 调用位置

1. 设置入口（推荐）：`Poki/Chat/PokiDetailsView.swift` 的 Settings 列表（“What Poki may do and read” 那组或 General 组）加一行 `CapabilitiesEntryLink()`；或按现有 value 路由方式，加一个 `DetailsRoute.capabilities` + `NavigationLink(value: .capabilities) { CapabilitiesSettingsRow() }` + 对应 `navigationDestination` 里的 `CapabilitiesView()`。
2. 启动时（可选，让 `processing` 真正生效）：`PokiApp.init` 中 `BackgroundRefresh.register(shouldContinue:onWake:)` 之后调用 `CapabilityBackgroundProcessing.register { true }`；在 `PokiApp.init` 末尾或 `scenePhase == .background` 时调用 `CapabilityBackgroundProcessing.schedule()`。
3. 本地化：把第 7 节表格写入 `Shared/Localizable.xcstrings`（95 个 key）与 `Poki/InfoPlist.xcstrings`（9 个 key）。不写也能编译运行（英文回退），但中文界面会显示英文。

### 6.3 依赖

模块只依赖 SwiftUI/UIKit 与系统框架（Foundation、AVFoundation、Photos、Contacts、EventKit、CoreLocation、CoreBluetooth、Network、CoreMotion、MediaPlayer、Speech、LocalAuthentication、UserNotifications、BackgroundTasks、Observation）。`CapabilityCatalog.swift` 使用 `Theme.swift` 的 `Color(light:dark:)` 与 `Tint.blueText / Tint.blueSoft`；`CapabilitiesSettingsEntry.swift` 使用 `SettingsRow`（`PokiSettingsKit.swift`）与 `CapabilitiesView`。全部自动链接，无需改 `OTHER_LDFLAGS` 或 `project.yml` 依赖。

## 7. 新增本地化 key（en / zh-Hans / zh-Hant）

UI key 共 95 个（状态标签 17 + 能力标题 23 + 能力说明 23 + 后台模式 16 + 页面文案 16）；InfoPlist key 共 9 个。

### 7.1 Localizable.xcstrings（Shared，新增 UI 文案；en 为 key）

| en | zh-Hans | zh-Hant |
| --- | --- | --- |
| Not Asked Yet | 尚未询问 | 尚未詢問 |
| Allowed | 已允许 | 已允許 |
| Limited Access | 有限访问 | 有限存取 |
| Denied | 已拒绝 | 已拒絕 |
| Restricted | 受限制 | 受限制 |
| While Using | 使用期间 | 使用期間 |
| Always | 始终 | 始終 |
| Write Only | 仅写入 | 僅寫入 |
| Provisional | 临时授权 | 臨時授權 |
| Ephemeral | 短暂授权 | 短暫授權 |
| Available | 可用 | 可用 |
| Not Set Up | 未设置 | 未設定 |
| Unavailable | 不可用 | 不可用 |
| Not Checked | 未检查 | 未檢查 |
| Checking… | 检查中… | 檢查中… |
| Needs Entitlement | 需要授权项 | 需要授權項 |
| Missing Purpose String | 缺少用途说明 | 缺少用途說明 |
| Notifications | 通知 | 通知 |
| Photo Library | 照片库 | 照片圖庫 |
| Save to Photos | 存储到照片 | 儲存到照片 |
| Camera | 相机 | 相機 |
| Microphone | 麦克风 | 麥克風 |
| Contacts | 通讯录 | 聯絡人 |
| Calendars | 日历 | 行事曆 |
| Reminders | 提醒事项 | 提醒事項 |
| Location | 位置 | 位置 |
| Bluetooth | 蓝牙 | 藍牙 |
| Local Network | 本地网络 | 本機網路 |
| Motion & Fitness | 运动与健身 | 運動與健身 |
| Apple Music | Apple Music | Apple Music |
| Speech Recognition | 语音识别 | 語音辨識 |
| Face ID | Face ID | Face ID |
| Health | 健康 | 健康 |
| HomeKit | HomeKit | HomeKit |
| NFC | NFC | NFC |
| iCloud | iCloud | iCloud |
| WeatherKit | WeatherKit | WeatherKit |
| Screen Time | 屏幕使用时间 | 螢幕使用時間 |
| Push Notifications | 推送通知 | 推播通知 |
| Critical Alerts | 重要警告 | 重大警報 |
| Approvals, finished tasks and other alerts shown while Poki is in the background. | 审批请求、已完成的任务，以及 Poki 在后台时显示的其他提醒。 | 審批請求、已完成的工作，以及 Poki 在背景時顯示的其他提示。 |
| Lets agents see your photos when a task needs to attach one to a message. | 让智能体在执行任务需要把照片附加到消息时查看你的照片。 | 讓代理程式在工作需要把照片附加到訊息時查看你的照片。 |
| Lets agents save a picture they fetch to Photos. | 让智能体把它们获取的图片存储到照片。 | 讓代理程式把它們取得的圖片儲存到照片。 |
| Takes photos to send in a message and scans the pairing code that Poki Setup shows on your computer. | 拍照并发送到消息中，以及扫描 Poki Setup 在电脑上显示的配对码。 | 拍照並傳送到訊息中，以及掃描 Poki Setup 在電腦上顯示的配對碼。 |
| Listens while you talk to Poki in Voice and records audio for dictation. | 在语音模式中你与 Poki 对话时收音，并为听写录制音频。 | 在語音模式中你與 Poki 對話時收音，並為聽寫錄製音訊。 |
| Lets agents look up a contact's name and details when you ask them to. | 让智能体在你要求时查找联系人的姓名和详细信息。 | 讓代理程式在你要求時查詢聯絡人的姓名和詳細資料。 |
| Lets agents read and add calendar events when you ask them to. | 让智能体在你要求时读取和添加日历事件。 | 讓代理程式在你要求時讀取和加入行事曆行程。 |
| Lets agents read and add reminders when you ask them to. | 让智能体在你要求时读取和添加提醒事项。 | 讓代理程式在你要求時讀取和加入提醒事項。 |
| Keeps Poki running in the background while it is on. Poki never reads or sends your location. | 在 Poki 开启期间让它保持后台运行。Poki 从不读取或发送你的位置。 | 在 Poki 開啟期間讓它在背景保持執行。Poki 從不讀取或傳送你的位置。 |
| Lets agents talk to nearby Bluetooth devices when you ask them to. | 让智能体在你要求时与附近的蓝牙设备通信。 | 讓代理程式在你要求時與附近的藍牙裝置通訊。 |
| Reaches developer services on this iPhone, your Mac and the voice bridge on your local network. | 用于连接本 iPhone 上的开发者服务、你的 Mac，以及本地网络上的语音桥接。 | 用於連線本 iPhone 上的開發者服務、你的 Mac，以及本機網路上的語音橋接。 |
| Lets agents read walking, running, cycling and other activity when you ask them to. | 让智能体在你要求时读取步行、跑步、骑行等运动数据。 | 讓代理程式在你要求時讀取步行、跑步、騎乘等運動資料。 |
| Lets agents search your Apple Music library when you ask them to. | 让智能体在你要求时搜索你的 Apple Music 资料库。 | 讓代理程式在你要求時搜尋你的 Apple Music 資料庫。 |
| Transcribes dictation and app audio on this iPhone. | 在本 iPhone 上转写听写内容和 App 音频。 | 在本 iPhone 上轉寫聽寫內容和 App 音訊。 |
| Unlocks Screen History. Face ID asks the first time it is used; there is no separate permission to request here. | 用于解锁屏幕历史。Face ID 会在首次使用时询问，这里没有可单独申请的权限。 | 用於解鎖螢幕歷史。Face ID 會在首次使用時詢問，這裡沒有可單獨申請的權限。 |
| Read and write health data such as steps, heart rate and workouts. | 读取和写入步数、心率、体能训练等健康数据。 | 讀取和寫入步數、心率、體能訓練等健康資料。 |
| Query and control smart-home accessories. | 查询和控制智能家居配件。 | 查詢和控制智慧家庭配件。 |
| Read and write NFC tags. | 读取和写入 NFC 标签。 | 讀取和寫入 NFC 標籤。 |
| Sync data through iCloud and CloudKit. | 通过 iCloud 和 CloudKit 同步数据。 | 透過 iCloud 和 CloudKit 同步資料。 |
| Read weather data with WeatherKit. | 使用 WeatherKit 读取天气数据。 | 使用 WeatherKit 讀取天氣資料。 |
| Read app and website usage, and manage Screen Time. | 读取 App 和网站使用情况，并管理屏幕使用时间。 | 讀取 App 和網站使用情況，並管理螢幕使用時間。 |
| Receive silent and visible remote notifications from your own relay. | 接收来自你自己的中继的静默和可见远程通知。 | 接收來自你自己的中繼的無聲與可見遠端通知。 |
| Deliver Critical Alerts that sound through Focus and silent mode. | 发送可穿透专注模式和静音模式的重要警告。 | 傳送可穿透專注模式和靜音模式的重大警報。 |
| Audio | 音频 | 音訊 |
| Location Updates | 位置更新 | 位置更新 |
| Background App Refresh | 后台 App 刷新 | 背景 App 重新整理 |
| Background Processing | 后台处理 | 背景處理 |
| Remote Notifications | 远程通知 | 遠端通知 |
| Bluetooth LE Central | 蓝牙 LE 中心 | 藍牙 LE 中央 |
| Bluetooth LE Peripheral | 蓝牙 LE 外设 | 藍牙 LE 周邊 |
| Screen Capture | 屏幕录制 | 螢幕擷取 |
| Plays audio and keeps a silent audio session alive while Poki is on, so it is not suspended. | 播放音频，并在 Poki 开启期间维持静音音频会话，避免被系统挂起。 | 播放音訊，並在 Poki 開啟期間維持靜音音訊工作階段，避免被系統暫停。 |
| Keeps Poki running with background location updates when silent audio cannot, with the blue location pill. | 在静音音频失效时用后台位置更新保持 Poki 运行，会显示蓝色定位指示。 | 在靜音音訊失效時用背景位置更新讓 Poki 保持執行，會顯示藍色定位指示。 |
| Wakes Poki now and then with a BGAppRefreshTask so the keeper can start again. | 通过 BGAppRefreshTask 不时唤醒 Poki，让后台保活能重新启动。 | 透過 BGAppRefreshTask 不時喚醒 Poki，讓背景保活能重新啟動。 |
| Runs a short BGProcessingTask to tidy up while the iPhone is idle; iOS decides when. | 在 iPhone 空闲时运行一个短的 BGProcessingTask 做收尾工作，具体时机由 iOS 决定。 | 在 iPhone 閒置時執行一個短的 BGProcessingTask 做收尾工作，時機由 iOS 決定。 |
| Wakes Poki for silent and visible push notifications when the signing profile has push enabled. | 当签名描述文件启用了推送时，为静默和可见推送通知唤醒 Poki。 | 當簽署描述檔啟用了推播時，為無聲與可見推播通知喚醒 Poki。 |
| Keeps Poki running while it is connected to Bluetooth LE accessories. | 在连接蓝牙 LE 配件期间保持 Poki 运行。 | 在連接藍牙 LE 配件期間讓 Poki 保持執行。 |
| Keeps Poki running while it advertises as a Bluetooth LE accessory. | 在作为蓝牙 LE 配件广播期间保持 Poki 运行。 | 在作為藍牙 LE 配件廣播期間讓 Poki 保持執行。 |
| Keeps screen capture running in the background. | 让屏幕采集在后台持续运行。 | 讓螢幕擷取在背景持續執行。 |
| Permissions | 权限 | 權限 |
| PokiFreeFall asks only when you tap Ask, or the first time a feature needs access. After a denial, iOS only changes a permission in Settings. | PokiFreeFall 只会在你点按“询问”或功能首次需要访问时弹出询问。拒绝之后，只能在系统设置中更改权限。 | PokiFreeFall 只會在你點按「詢問」或功能首次需要存取時彈出詢問。拒絕之後，只能在系統設定中變更權限。 |
| Requires an Entitlement | 需要 Apple 授权项 | 需要 Apple 授權項 |
| These need a capability that Apple grants to the app's provisioning profile. A sideloaded build signed with a personal Apple Account does not have them, so they stay listed here as unavailable. | 这些能力需要 Apple 在 App 的描述文件中授予。用个人 Apple 账户侧载签名的构建没有这些授权，因此在此如实列为不可用。 | 這些能力需要 Apple 在 App 的描述檔中授予。以個人 Apple 帳戶側載簽署的版本沒有這些授權，因此在此如實列為不可用。 |
| Device Capabilities | 设备能力 | 裝置能力 |
| Check | 检查 | 檢查 |
| Check Again | 再次检查 | 再次檢查 |
| Ask | 询问 | 詢問 |
| Open Settings | 打开设置 | 開啟設定 |
| Background Modes | 后台模式 | 背景模式 |
| The modes this build declares in Info.plist. iOS decides when any of them runs: a declared mode adds a way back to the app, never a guarantee. | 此构建在 Info.plist 中声明的后台模式。何时运行由 iOS 决定：声明模式只是多一条回到 App 的途径，并非保证。 | 此版本在 Info.plist 中宣告的背景模式。何時執行由 iOS 決定：宣告模式只是多一條回到 App 的途徑，並非保證。 |
| Unknown Background Mode | 未知后台模式 | 未知背景模式 |
| This build declares a background mode this page does not know. | 此构建声明了本页不认识的某个后台模式。 | 此版本宣告了本頁不認得的某個背景模式。 |
| Declared | 已声明 | 已宣告 |
| Background task identifiers | 后台任务标识符 | 背景工作識別碼 |
| Permissions, sensors and background modes | 权限、传感器与后台模式 | 權限、感測器與背景模式 |

### 7.2 InfoPlist.xcstrings（Poki/InfoPlist.xcstrings，新增用途说明本地化）

| en | zh-Hans | zh-Hant |
| --- | --- | --- |
| NSBluetoothAlwaysUsageDescription | PokiFreeFall uses Bluetooth to talk to nearby devices when you ask it to, and to show this iPhone's Bluetooth permission in Device Capabilities. | PokiFreeFall 会在你要求时使用蓝牙与附近设备通信，并在“设备能力”中显示本 iPhone 的蓝牙权限。 | PokiFreeFall 會在你要求時使用藍牙與附近裝置通訊，並在「裝置能力」中顯示本 iPhone 的藍牙權限。 |
| NSBluetoothPeripheralUsageDescription | PokiFreeFall uses Bluetooth to talk to nearby devices when you ask it to. | PokiFreeFall 会在你要求时使用蓝牙与附近设备通信。 | PokiFreeFall 會在你要求時使用藍牙與附近裝置通訊。 |
| NSContactsUsageDescription | PokiFreeFall reads your contacts only when you ask it to look someone up, and to show its permission in Device Capabilities. | PokiFreeFall 仅在你要求查询某人时读取通讯录，并在“设备能力”中显示其权限。 | PokiFreeFall 僅在你要求查詢某人時讀取聯絡人，並在「裝置能力」中顯示其權限。 |
| NSCalendarsUsageDescription | PokiFreeFall reads and adds calendar events only when you ask it to. | PokiFreeFall 仅在你要求时读取和添加日历事件。 | PokiFreeFall 僅在你要求時讀取和加入行事曆行程。 |
| NSCalendarsFullAccessUsageDescription | PokiFreeFall reads and adds calendar events only when you ask it to, and to show its permission in Device Capabilities. | PokiFreeFall 仅在你要求时读取和添加日历事件，并在“设备能力”中显示其权限。 | PokiFreeFall 僅在你要求時讀取和加入行事曆行程，並在「裝置能力」中顯示其權限。 |
| NSRemindersUsageDescription | PokiFreeFall reads and adds reminders only when you ask it to. | PokiFreeFall 仅在你要求时读取和添加提醒事项。 | PokiFreeFall 僅在你要求時讀取和加入提醒事項。 |
| NSRemindersFullAccessUsageDescription | PokiFreeFall reads and adds reminders only when you ask it to, and to show its permission in Device Capabilities. | PokiFreeFall 仅在你要求时读取和添加提醒事项，并在“设备能力”中显示其权限。 | PokiFreeFall 僅在你要求時讀取和加入提醒事項，並在「裝置能力」中顯示其權限。 |
| NSMotionUsageDescription | PokiFreeFall reads walking, running, cycling and other motion activity only when you ask it to, and to show its permission in Device Capabilities. | PokiFreeFall 仅在你要求时读取步行、跑步、骑行等运动数据，并在“设备能力”中显示其权限。 | PokiFreeFall 僅在你要求時讀取步行、跑步、騎乘等運動資料，並在「裝置能力」中顯示其權限。 |
| NSAppleMusicUsageDescription | PokiFreeFall searches your Apple Music library only when you ask it to, and to show its permission in Device Capabilities. | PokiFreeFall 仅在你要求时搜索你的 Apple Music 资料库，并在“设备能力”中显示其权限。 | PokiFreeFall 僅在你要求時搜尋你的 Apple Music 資料庫，並在「裝置能力」中顯示其權限。 |

## 8. 验证

| 检查 | 方式 | 结果 |
| --- | --- | --- |
| 新 Swift 文件语法 | WSL（Ubuntu-22.04）内 `swiftc -parse`（Swift 6.4.3），6 个文件 | 全部通过，0 诊断 |
| project-base.yml 语法与取值 | PyYAML `safe_load` | 通过；`UIBackgroundModes` 5 项、任务标识符 2 项、scheme 50 项无重复、`LSSupportsOpeningDocumentsInPlace=true`、9 个新用途 key 均在；版本仍为 3.0/8 |
| 本地化 key 与源码一致 | 抽取 6 个文件的字符串字面量与 key 表双向比对 | 95 个 UI key 全部出现在源码；源码中无表外英文文案（0 个漏项） |
| 类型检查（`swiftc -typecheck`） | 尝试用 WSL 内 iOS SDK：xtool 的 Xcode 27.3 SDK 由 Swift 6.4.4 构建，本机编译器为 6.4.3，模块不兼容；Xcode.app 内的 swiftc 为 Mach-O，Linux 不能运行 | 未完成类型检查，仅有语法解析 + 人工核对 SDK 头文件签名（EventKit `requestFullAccess*`、Contacts `CNAuthorizationStatus.limited`、`AVAudioApplication`、`BGProcessingTaskRequest`、`NWError` 等） |
| XcodeGen 生成 + 真机构建 | 由 lead 的 WSL 构建链执行 | 未在本次子任务内执行 |
| 真机权限弹窗行为 | 需在 iPhone 上运行 | 未验证（见第 9 节） |

## 9. 局限与风险

- 类型检查未跑：新增代码只做了 `swiftc -parse` 与逐 API 对照 SDK 头文件。首次 Xcode 构建若报错，最可能的点是 Swift 并发标注（`@MainActor` 类里的 delegate 回调 / `NWBrowser` 回调）或个别 Swift 导入名；已有 `BackgroundKeeper` 采用同样的 `@MainActor + delegate` 写法，风险较低。
- 本地网络探测依赖已声明的 `_poki._tcp` Bonjour 服务类型与系统错误码 `-65555`；不同 iOS 版本若改用其他错误码，探测可能落到“未检查”而不是“已拒绝”。
- 位置、蓝牙、运动在用户迟迟不回应系统弹窗时，1–2 秒后回读仍是 `notDetermined`，属正常；下拉刷新或回到页面会更新。
- `processing` 模式在 lead 未接入 `CapabilityBackgroundProcessing.register` 前不会生效（页面仍会如实显示 Info.plist 已声明该模式）。
- `screen-capture` 是 Poki 原有条目，未改动；它不属于 Apple 文档列出的公开后台模式，效果取决于现有实现。
- 新用途说明只写入了 `project-base.yml`；`Poki/InfoPlist.xcstrings` 未改（不在写权限内），中文系统下这些用途说明在写入本地化前显示英文。

