# CoreProcessManager 设计

目标：把「内核二进制从哪来、怎么下载更新、进程怎么起停」从 `CoreController` 里独立出来，形成一层可单独测试的内核生命周期管理层。

## 1. 范围

**CoreProcessManager 负责**
- 内核来源解析：内置 / 下载版二选一
- 内置二进制的架构选择与版本读取
- 检查更新、下载、校验、原子安装、回滚
- 进程启动、优雅停止、意外退出感知、stdout/stderr 转发

**CoreController 保留**
- 控制 API 的 `/status`、`/nodes`、`/switch`、`/logs` 轮询
- 菜单/窗口展示用状态（出口、速率、uptime、节点、日志）
- 把「启动/停止/重启」委托给 CoreProcessManager

## 2. 分层

```
AppDelegate
 ├─ Settings                       持久化偏好
 ├─ CoreProcessManager   (新增)    二进制 + 进程生命周期
 │   ├─ CoreSourceResolver         来源决策 / 架构选择
 │   ├─ CoreReleaseFetcher         GitHub Releases + SHA256SUMS
 │   ├─ CoreInstaller              解压、校验、原子替换、回滚
 │   └─ ProcessRunner              Process + Pipe + terminationHandler
 └─ CoreController                 展示状态 + 控制 API 轮询
```

`CoreProcessManager` 用 `@MainActor final class` + `@Observable`，与现有 `CoreController` 一致；网络下载用 `URLSession` async，不阻塞菜单。进程输出通过闭包回调给 `CoreController`，避免反向依赖。

## 3. 关键类型

```swift
enum CoreSource: String, Codable, Sendable {
    case bundled       // 默认，随 app 打包
    case downloaded    // Kodama 下载并管理
}

struct CoreBinary: Sendable, Equatable {
    let path: String
    let version: String       // 由 `yamabiko -version` 解析
    let arch: String          // arm64 / x86_64
    let source: CoreSource
    let sha256: String?
}

struct CoreRelease: Sendable {
    let version: String
    let tagName: String
    let archiveURL: URL
    let checksumURL: URL
    let expectedSHA256: String?
}

enum CoreManagerState: Equatable {
    case unavailable(String)      // 当前来源没有可用内核
    case ready(CoreBinary)
    case checking
    case downloading(Double)
    case verifying
    case installing
    case starting
    case running(CoreBinary)
    case stopping
    case error(String)
}
```

主要接口：

```swift
@MainActor @Observable
final class CoreProcessManager {
    var source: CoreSource
    var state: CoreManagerState
    var bundledBinary: CoreBinary?
    var downloadedBinary: CoreBinary?
    var availableRelease: CoreRelease?
    var lastCheckAt: Date?

    var onOutput: ((String) -> Void)?
    var onUnexpectedExit: ((Int32) -> Void)?

    func prepare() async                              // 解析两种来源、读版本
    func setSource(_ newSource: CoreSource) async     // 切换来源
    func start(configPath: String, controlPort: Int) async throws
    func stop() async                                 // POST /quit → 等待 → SIGTERM
    func restart(configPath: String, controlPort: Int) async
    func checkForUpdates() async throws
    func install(release: CoreRelease) async throws
    func rollback() async throws
}
```

## 4. 两种来源

### 4.1 内置内核（默认）

打包位置：

```
Kodama.app/Contents/Resources/Core/
  yamabiko-arm64
  yamabiko-x86_64
  SHA256SUMS          // 构建时生成，用于自检
```

架构选择用编译条件即可（universal app 的每个 slice 各自编译）：

```swift
#if arch(arm64)
let name = "yamabiko-arm64"
#else
let name = "yamabiko-x86_64"
#endif
```

> 注意：yamabiko 官方 `deploy/build-release.sh` 的默认目标是
> `darwin/arm64`（**没有 darwin/amd64**）。Intel 版需要 Kodama 侧自行用
> Go 构建，或推动上游增加该目标。不能只打包 arm64，否则老 Intel Mac
> 要么跑不起来，要么走 Rosetta，性能会明显下降。

### 4.2 下载内核

存放位置（无需 helper，普通用户权限）：

```
~/Library/Application Support/Kodama/Cores/
  manifest.json                  // { activeVersion, previousVersion, sourceURL, installedAt }
  versions/
    301.1.1/
      yamabiko                   // 当前架构一份，0755，已去 quarantine
      info.json                  // version / arch / sha256 / assetURL
    301.0.9/                     // 上一版，供回滚
  cache/
    yamabiko-301.1.1-darwin-arm64.tar.gz
```

用 `manifest.json` 指向 active 版本，不做符号链接原子切换，避免沙盒/备份上的边界问题。安装采用「写新目录 → 校验 → 更新 manifest」的顺序，失败时 manifest 不动。

## 5. 更新流程

1. `GET https://api.github.com/repos/AFK-in-RL/yamabiko/releases/latest`
2. 从 `tag_name` 得到版本号，在 `assets[]` 中找
   `yamabiko-<version>-darwin-<arch>.tar.gz`
3. 找 `SHA256SUMS-<version>`，解析对应归档的期望哈希
4. `URLSession.download` 到临时文件，回调下载进度
5. 计算 SHA256 比对；不一致即中止且不落盘
6. 解包归档内 `yamabiko-<version>-darwin-<arch>/yamabiko`
7. `chmod 0755`，移除 `com.apple.quarantine` 扩展属性
8. 运行 `yamabiko -version` 验证可执行且架构正确
9. 写入 `versions/<version>/`，更新 `manifest.json`，保留旧版
10. 若内核正在运行，只标记为「需要重启」，不擅自替换正在执行的二进制

安全说明：`SHA256SUMS` 与归档来自同一仓库，只能防传输损坏，不能防仓库被攻陷。真正的来源信任要靠后续 Developer ID 签名 + 公证（P4）。

## 6. 状态机

```
                 ┌──────────────────────────────┐
                 ▼                              │
unavailable ──► checking ──► downloading ──► verifying ──► installing ──► ready
                                │                                          │
                                └─► error ◄────────────────────────────────┘
                                                    │
ready ──► starting ──► running ──► stopping ──► ready
```

下载/安装与运行状态互不阻塞；但**激活新版本必须停掉旧进程并重启**，不能热替换。

## 7. 切换来源的规则

用户说「如果在设置里面切换外部内核，则关闭集成内核」，落实为：

- `Settings.coreSource` 默认 `.bundled`
- `setSource(.downloaded)`：
  1. 若内核正在运行，先优雅停止（复用 `stop()`，走 `POST /quit`）
  2. `activeBinary` 只从下载目录解析
  3. **不回退到内置内核**；若下载版缺失/损坏 → `state = .unavailable("外部内核不可用，请下载")`
  4. 菜单核心状态显示来源标记：`运行中 · 下载版` / `运行中 · 内置`
- 提供显式「切回内置内核」按钮，`setSource(.bundled)` 后重新解析内置二进制
- 内置二进制不删除（在 app bundle 里也删不了），只是不再被选中/执行

## 8. 对现有代码的改造点

| 文件 | 改动 |
|---|---|
| `Settings.swift` | 新增 `coreSource`、`autoCheckCoreUpdates`；保留 `corePath` 作为「手动路径」高级项（待确认） |
| `CoreController.swift` | 删除 `findCore` / `readVersion` / Process / Pipe / `start` / `stop` / `restart` 实现，改为委托 manager；保留控制 API 与展示状态 |
| `AppDelegate.swift` | 持有并注入 `CoreProcessManager`，把 `onOutput` / `onUnexpectedExit` 接到 controller |
| `SettingsView.swift` | 新增「内核来源」分区：来源 Picker、版本/架构、检查更新、下载安装、进度、回滚、切回内置 |
| `MenuView.swift` | 核心状态行显示来源标记；异常时提示去设置处理内核 |
| `project.pbxproj` | 新增 Core 目录下的新 Swift 文件 |
| Xcode target | 增加 Copy Files（或 Resource Bundle）阶段，把两份 yamabiko 放进 `Resources/Core/` |

## 9. 待确认

1. **内置内核怎么来**：是否接受 Kodama 侧用 Go 自行构建 `darwin/arm64` + `darwin/amd64` 两份并打包？本机 Go 为 1.27.1，源码 `go.mod` 要求 1.27.3，需要升级工具链或确认能构建。
2. **现有手动路径 `corePath` 的归属**：并入「下载内核」（即外部内核 = 任何非内置二进制），还是保留为第三种高级来源？
3. **更新触发方式**：启动时自动检查 + 用户手动检查，还是只手动？自动下载是否要确认？
4. 是否现在就实现，还是先只要这份设计。
