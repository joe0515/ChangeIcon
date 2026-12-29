# ChangeIcon v0.8.5

> 发布日期：2026-12-29

---

## ✨ 改进与修复

- **菜单栏菜单**：修复主窗口关闭后菜单栏一直显示「加载中」，应用状态改为进程级持有。
- **图标刷新**：深浅色切换后列表图标即时更新；新添加应用正确显示当前图标，不再回退为文件夹占位图。
- **图标尺寸统一**：按 macOS 标准归一化图标留白（824/1024），修复新添加应用换图标后偏大；直连与管理员写入路径均生效。
- **侧边栏布局**：搜索框与列表间距及左右边界对齐；切换应用时不再闪现粗滚动条，细滚动条仅在滚动时显示。
- **液态玻璃按钮**：底部 `…` 按钮改为 36pt 玻璃圆，与顶部系统按钮水平对齐；点击恢复弹出原有菜单。
- **设置窗口**：恢复标准窗口背景与圆角边框，不再透出桌面。

## 📦 下载

| 文件 | 架构 |
|------|------|
| ChangeIcon-0.8.5-arm64.dmg | Apple Silicon |
| ChangeIcon-0.8.5-x86_64.dmg | Intel Mac |

---

# ChangeIcon v0.8.1

> 发布日期：2026-12-29

---

## 🔧 Bug 修复

### 点击关闭按钮导致意外退出

- **现象**：点击主窗口左上角红色关闭按钮，应用弹出「意外退出」崩溃对话框（SIGSEGV）
- **根因**：v0.8.0 改为 AppKit 原生创建窗口后，`NSWindow` 默认 `isReleasedWhenClosed = true`；窗口由 ARC 管理且 `SharedAppState.mainWindow` 仅为弱引用，关闭时 AppKit 额外 release 一次，与 ARC 释放叠加成二次释放，在自动释放池回收（`objc_release`）时崩溃
- **修复**：主窗口与设置窗口创建后显式设置 `isReleasedWhenClosed = false`，窗口生命周期完全交给 ARC 管理
- **验证**：关闭主窗口 → 进程存活无崩溃；重新打开生成新窗口且不重复建窗；设置窗口打开/关闭均正常

### 涉及文件
- `Sources/AppDelegate.swift` — 主窗口与设置窗口均设置 `isReleasedWhenClosed = false`

## 📦 下载

| 文件 | 架构 |
|------|------|
| ChangeIcon-0.8.1-arm64.dmg | Apple Silicon |
| ChangeIcon-0.8.1-x86_64.dmg | Intel Mac |

---

# ChangeIcon v0.8.0

> 发布日期：2026-12-29

---

## ✨ 重要更新

### 原生液态玻璃交通灯（红黄绿按钮）

- **根因**：`Package.swift` 声明 `.macOS(.v14)` 后，SwiftPM 将二进制的 `LC_BUILD_VERSION` 链接 SDK 写为 14.0；macOS 27 依据链接 SDK 版本（需 ≥ 26）决定交通灯渲染方式，sdk < 26 的应用一律以兼容模式绘制旧式扁平红黄绿
- **修复**：`scripts/build_app.sh` 与 `scripts/build_dmg.sh` 在签名前用 `vtool -set-build-version macos 14.0 "$(xcrun --show-sdk-version)"` 提升链接 SDK，同时保留 `minos 14.0` 以维持 macOS 14 兼容
- **效果**：激活态为玻璃高光红黄绿并支持悬停显示 × / − / ↗ 符号，未激活为带边缘高光的玻璃灰圆点

### 应用入口切换为纯 AppKit

- 新增 `Sources/main.swift`：`NSApplication` + `AppDelegate` 直接启动，规避 SwiftUI `App`/`WindowGroup` 入口在 macOS 27 下回退旧式交通灯的问题
- `Sources/AppDelegate.swift`：承接主窗口创建（`NSHostingView` 承载 SwiftUI 根视图）、主菜单（迁移原 `.commands` 命令组）与设置窗口（迁移原 `Settings` 场景）
- `Sources/ChangeIconApp.swift`：由 SwiftUI `App` 改为根 `View`，移除 `WindowGroup` 与 `OpenWindowBridge`
- `Sources/ContentView.swift`：移除失效的 `openWindow` 环境桥接

## 🎨 界面完善

- 搜索框改用原生液态玻璃输入样式 `glassField`（macOS 26+ `glassEffect`，旧系统降级 `.regularMaterial`）
- 并排玻璃按钮统一包裹 `glassGroup`（`GlassEffectContainer`），实现光学折射与融合
- 详情页「应用当前外观图标」「恢复原始图标」与侧栏「添加应用」补齐主/次玻璃按钮样式

## 📦 下载

| 文件 | 架构 |
|------|------|
| ChangeIcon-0.8.0-arm64.dmg | Apple Silicon |
| ChangeIcon-0.8.0-x86_64.dmg | Intel Mac |

---

# ChangeIcon v0.7.1

> 发布日期：2026-12-28

---

## 🔧 Bug 修复

### 图标偏大（macOS 27 下图标比其他软件大）

- **现象**：升级 macOS 27.3 后设置深浅色图标，部分图标视觉尺寸明显大于系统图标（约 1.5～2 倍）
- **根因**：图标留白（padding）只在直连设置路径生效；macOS 27 的 `/Applications` 写保护使所有图标都走管理员授权路径（`seticon_helper`），该路径直接写入原始图，**绕过留白处理**，导致无留白图标撑满画布而偏大
- **修复**：将留白逻辑提取为共享模块 `Sources/IconPadding.swift`，主程序与 `seticon_helper` 共用；helper 改为 `@main` 入口以支持多文件联合编译；顺带修正 alpha 通道检测（不再硬编码 `alphaIdx = 3`）

### 涉及文件
- `Sources/IconPadding.swift` — 新建（共享留白模块）
- `Sources/IconApplier.swift` — 调用共享模块
- `seticon_helper.swift` — 应用留白 + `@main` 重构
- `scripts/build_app.sh` / `scripts/build_dmg.sh` — helper 联合编译共享模块

## 🎨 界面升级

### 按 macOS 27 Liquid Glass 规范完善界面

- 权限引导页按钮由旧 `.borderedProminent` 升级为液态玻璃按钮样式（`.glass` / `.glassProminent`）
- 权限引导页与详情页背景由不透明 `windowBackgroundColor` 升级为毛玻璃材质（`.regularMaterial`），配合透明窗口呈现桌面折射的液态玻璃观感

### 涉及文件
- `Sources/PermissionGuideView.swift` — 按钮与背景玻璃化
- `Sources/ContentView.swift` — 详情页背景玻璃化

---

# ChangeIcon v0.7.0

> 发布日期：2026-09-19

---

## 🚀 新增

### 用户数据备份
- 一键导出/导入全部软件信息与深浅色图标文件，打包为 `.changeiconbackup` 归档
- 图标统一命名 `<应用名>-light/dark.<扩展名>`，与所属软件、外观模式一一对应

### 图标固化
- 设置图标时自动复制到应用数据目录并统一命名，移动/删除原始文件不影响已设置的图标

### 设置界面重构
- 采用 macOS 26+ Liquid Glass 液态玻璃设计，卡片化布局（备份与恢复 / 启动 / 权限 / 管理员授权）
- macOS 14–25 自动降级为毛玻璃材质

## 🔧 改进
- 主界面滚动条改为 overlay 样式：不滚动时隐藏，滚动时显示
- 构建脚本统一菜单栏图标来源、从 Info.plist 读取版本号、接入 entitlements 签名

---

# ChangeIcon v0.6.2

> 发布日期：2026-07-25

---

## 🔧 Bug 修复

### 最小化到 Dock 后点击图标重复打开窗口

- **现象**：软件最小化到 Dock 栏后，点击 Dock 图标会重复创建新窗口，点击多少次就打开多少个界面
- **根因**：`applicationShouldHandleReopen` 等三个窗口恢复方法优先调用 `openWindow(id:)` 创建新窗口，而非检查已有窗口并恢复
- **修复**：统一为 `restoreOrOpenMainWindow()` 方法：先查找已有窗口（含取消最小化），仅在无窗口时才创建新窗口

### 涉及文件
- `Sources/AppDelegate.swift` — 新增 `restoreOrOpenMainWindow()`，统一 `openMainWindow`、`handleOpenMainWindow`、`applicationShouldHandleReopen` 三个入口

---

# ChangeIcon v0.6.1

> 发布日期：2026-07-18

---

## 🔧 Bug 修复

### Dock 栏固定应用图标切换后位置丢失

- **现象**：目标应用固定在 Dock 栏自定义位置时，切换图标清除缓存后，应用位置全部移到 Dock 最左侧
- **根因**：`DockManager.forceDockIconRefresh()` 移除 Dock 条目后使用 `append` 重新添加到数组末尾，丢失了原始位置索引和 GUID 等元数据
- **修复**：移除前捕获原始索引和完整条目字典，重新添加时在原始位置 `insert`，保留所有 Dock 元数据

### Dock 栏出现重复图标

- **现象**：上版修复后，部分目标应用在 Dock 栏出现两个相同的重复图标
- **根因**：使用 `_CFURLString` 字符串匹配条目，在 `removeAll` 与 `insert` 之间的 sleep 窗口内 Dock 可能自动恢复条目
- **修复**：改用 `bundleID` 匹配条目，重新插入前再次清理可能存在的重复条目，确保目标应用始终只有 1 个条目

### 涉及文件
- `Sources/DockManager.swift` — `forceDockIconRefresh()` 方法重构（插入位置 + bundleID 匹配）

---

# ChangeIcon v0.6.0

> 发布日期：2026-06-17

---

## 🚀 新增：sudoers 免密码授权（macOS 27 兼容）

### 功能说明
- 新增 `SudoersManager` 模块，支持在 `/etc/sudoers.d/` 中安装 NOPASSWD 规则
- 首次使用引导用户完成一次性配置（弹一次管理员密码）
- 配置完成后，**后续所有图标切换完全免密码**
- 原有 osascript 弹窗路径完整保留作为降级回退

### 三层降级策略
1. **Tier 1**：sudoers 已配置 → `sudo -n` 零弹窗直接执行
2. **Tier 2**：未配置（首次） → NSAlert 引导 → 用户接受则安装规则
3. **Tier 3**：用户拒绝或安装失败 → 回退 osascript（保持 v0.5.5 行为）

### 安全加固
- `seticon_helper` 新增参数验证白名单（路径前缀、扩展名、文件存在性）
- sudoers 规则路径锁定，visudo 双重语法验证 + 失败自动回滚

### 文件变更
- `Sources/SudoersManager.swift` — 新建（~350 行）
- `Sources/IconApplier.swift` — 重构（+~120 行，保留原路径）
- `seticon_helper.swift` — 安全加固（+~35 行）
- `Sources/SettingsView.swift` — UI 集成
- `Sources/ChangeIconApp.swift` — 注入 SudoersManager
- `Sources/PermissionGuideView.swift` — 权限引导页（新增管理员授权行）

---

## 🔧 v0.6.0 问题修复 (2026-06-10 晚间)

### 修复 1：管理员授权安装失败（权限引导页）
- **现象**：权限引导页点击「去开启」弹窗输入密码后，sudoers 规则未实际安装
- **根因**：`osascript do shell script with administrator privileges` 环境 PATH 最小化，`visudo`(/usr/sbin) 等命令路径不可达
- **修复**：`makeInstallScript()` 所有命令改用绝对路径 (`/usr/sbin/visudo`, `/bin/cat`, `/bin/rm`)，osascript 使用 `/bin/bash`，添加错误弹窗提示

### 修复 2：权限引导页布局调整
- 管理员授权行移至辅助控制权限**上方**，确保用户在开启辅助控制（触发自动跳转主界面）前先看到管理员授权

### 修复 3：引导页 install() 后多余的 checkConfiguration()
- **现象**：引导页安装成功但状态未更新
- **根因**：`install()` 成功后额外调用 `checkConfiguration()`，内部 Process 调用时序问题可能覆盖 `isConfigured = true`
- **修复**：移除多余调用，与 SettingsView 行为一致

### 修复 4：checkConfiguration() 假阴性误判
- **现象**：引导页配置成功后，打开设置界面仍显示「未开启」
- **根因**：`checkConfiguration()` 用 `sudo -n true` 验证 NOPASSWD，但 sudoers 规则仅覆盖 `seticon` helper，不覆盖 `true` 命令 → **100% 假阴性**
- **修复**：简化为仅检查文件存在性（文件在 install 时已通过 visudo 验证）；移除 `runSudoNonInteractive()` 死代码

### 涉及文件
- `Sources/SudoersManager.swift` — 多项修复
- `Sources/PermissionGuideView.swift` — 布局调整 + 错误处理
- `Sources/SettingsView.swift` — 状态同步修复

---

# ChangeIcon v0.5.5

> 发布日期：2026-06-10

---

## 🔧 macOS 27 Beta 兼容性

### 系统行为变化
macOS 27 beta 进一步加强了 `/Applications/` 目录的写入保护。`NSWorkspace.setIcon()` 对 `/Applications/` 下所有应用均返回 `false`，导致图标切换必须通过管理员授权路径完成。

### 当前行为
- **每次图标切换（手动/自动）均需输入一次管理员密码** — 这是 macOS 27 的安全策略限制，非软件缺陷
- 批量处理机制确保一次切换仅弹出 **一次** 密码提示（而非每个目标应用一次）
- 授权通过后，`seticon` helper 会自动 `chown` 应用包所有权，但在 macOS 27 beta 下该所有权变更可能被系统重置

### 技术说明
- 尝试使用 `Security.framework` 的 `AuthorizationExecuteWithPrivileges` 实现会话级授权缓存，但该 API 在 macOS 27 SDK 中已被标记为不可用
- 替代方案 `SMJobBless`（安装持久化特权 Helper）需要 Developer ID 签名，当前 ad-hoc 签名项目无法使用
- 将持续关注 macOS 27 后续 beta 版本的行为变化，评估是否需要引入签名流程

---

## 🆕 新特性

- 双架构支持：同时提供 Apple Silicon (arm64) 和 Intel (x86_64) DMG 安装包

## 🔧 Bug 修复

### 应用管理权限检测
- **移除自动检测** — macOS 无公开 API 可靠检测 `kTCCServiceSystemPolicyAppBundles`（App Management vs Automation 服务类别不同，ad-hoc 签名下 TCC 数据库 `client` 字段不可预测）
- 权限引导页及设置页改为手动步骤：「去开启」按钮 + 系统设置路径说明

### 权限引导弹窗
- 引导窗口仅在 SIP 保护的系统应用场景弹出，不再对管理员授权失败重复弹窗
- 三个按钮均正确关闭弹窗（`needsPermissionSetup = false`）

### 管理员授权
- 批量处理：多个 root 拥有的应用合并为单次 `osascript` 授权，一次密码输入处理全部
- `seticon` helper 内置 `chown`：授权执行后自动将应用所有权从 root 改为当前用户，后续切换无需密码
- 修复 AppleScript 语法错误（双引号转义 → 单引号路径）
- 修复 chown uid/gid 传递错误（root 进程 `getuid()` 返回 0 → 改为主进程传入真实用户 ID）

### UI 修复
- 软件设置界面内容居中
- 应用管理权限行下方添加系统设置开启路径

## 📦 构建

| 文件 | 架构 | 大小 |
|------|------|------|
| `ChangeIcon-0.5.5-arm64.dmg` | Apple Silicon | 16 MB |
| `ChangeIcon-0.5.5-x86_64.dmg` | Intel | 16 MB |
