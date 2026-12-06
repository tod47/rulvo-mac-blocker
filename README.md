<p align="center">
  <img src="Resources/AppIcon-mac-1024.png" width="120" height="120" alt="格律 Mac 应用屏蔽伴侣图标" />
</p>

# 格律 · Mac 应用屏蔽伴侣（Rulvo Mac Blocker）

面向 Apple Silicon Mac 上运行「格律（Rulvo）」iPad 版的**开源原生 macOS 应用与网站屏蔽伴侣**。

> **为什么需要这个独立伴侣工具？**
> 苹果至今未在 macOS 上向第三方 App 开放 iOS 端的 Screen Time 屏蔽框架（`FamilyControls` / `ManagedSettings` / `DeviceActivity` 在 macOS SDK 中均为 `unavailable`），且 App Store 沙盒禁止应用终止其他进程或拦截浏览器标签页。
> 因此，格律本体继续通过 App Store 分发，而在 Mac 上配合这款开源、非沙盒的原生伴侣工具，即可在严格/硬核专注时段实现真正可靠的全系统软件与网站屏蔽。

---

## 核心特性

- **与格律 App 实时联动**：通过共享容器（`group.com.hengshuimode.simulator`）+ 文件系统监听与 Darwin 通知，毫秒级同步作息、自习、考试、预约与过夜保护时间窗。
- **全进程真关闭（非简单隐藏）**：
  - 扫描所有运行中的桌面应用（含副屏、分屏、后台播放视频/游戏），支持三种执行强度：
    - **自动关闭（推荐）**：先礼貌退出并隐藏，若 1.8 秒内未响应（如弹窗挽留）则自动强退；
    - **硬核强退**：立即 `forceTerminate()`，音视频瞬间停止；
    - **仅隐藏窗口**：温和模式，适合不想丢失临时状态的场景。
- **内置应用扫描与真实图标选择器**：自动扫描 `/Applications`、`~/Applications`、`/System/Applications` 与当前运行中应用，支持搜索勾选，并内置 50+ 常见非商店软件（微信、QQ、Steam、Discord、B站、Spotify 等）的分类兜底。
- **浏览器分网站屏蔽（可选）**：支持 Safari、Google Chrome、Microsoft Edge、Arc、Brave、Vivaldi。学习时可继续使用浏览器查资料，同时自动关闭黑名单娱乐网站标签页（内置视频/社交/游戏/购物快捷预设包）。
- **右下角原生悬浮闹铃卡片（同步格律主题色）**：
  - 复刻格律安卓端底部闹铃卡（无背景图/无大铃铛），到点从桌面**右下角**浮出，自动同步格律 App 当前主题色（含浅色/深色模式）；
  - 显示状态标签（`上课/自习/考试/休息`）、实时跳动声波条、大号时间、阶段标题、模式副标题与「滑动关闭铃声」滑块（支持右滑或下拉关闭）；
  - 可在设置中自由切换 **「右下角浮窗 + 响铃」/「仅右下角浮窗（静音不响铃）」/「关闭」**，直接调用本机格律 App 内置原版铃声，30 秒后自动停铃；
  - 同步格律所有模式（普通/严格/自习/考试）闹铃，同时兼容旧版格律按时间窗边界自动触发。
- **原生 Shield 阻断提示窗**：拦截应用或网站时在屏幕中央弹出毛玻璃提示卡片，显示被拦目标、当前学习阶段与剩余倒计时，支持一键返回格律。
- **后台常驻与防删防退守护**：
  - 关闭窗口后始终作为后台菜单栏服务运行，不会退出；
  - 支持登录 Mac 自动启动（`SMAppService.mainApp`）；
  - 屏蔽时段内禁用菜单栏退出及 `Cmd+Q`；
  - 可选开启 **LaunchAgent 后台防强退守护**（严格时段被活动监视器强杀后 ~2 秒自动拉起继续拦截）；
  - 默认开启 **严格时段防删除锁（`UF_IMMUTABLE`）**：进入严格时段自动锁定 `RulvoMac.app` 与守护配置，访达无法拖进废纸篓或改名，普通删除命令会被拒绝；屏蔽结束自动解锁，绝不影响正常更新和卸载；
  - 可选在严格时段同时拦截「活动监视器」与常见终端工具（Terminal / iTerm2 / Warp / Ghostty）。
- **15 秒规则快速测试**：无需等待上课时间，安装后即可一键验证规则是否生效。
- **分时段差异化屏蔽预设（Blocking Profiles）**：内置「编程专注」「阅读与笔记」「全屏蔽冲刺」等预设并支持自定义或由 AI 动态生成，课表中不同时间段到点自动切换对应的应用白名单与网站黑名单。
- **内置「AI 日程与屏蔽管家」（BYOK）**：支持 OpenAI / DeepSeek / Google Gemini / 本地 Ollama 或任意 OpenAI 兼容端点，结合本机真实软件列表、格律铃声库与近期专注记录，一句话生成完整作息表、每时段任务说明与分时段屏蔽策略并一键同步到格律。
- **原生零依赖 MCP Server & CLI（`rulvo-mcp`）**：随 App 打包于 `RulvoMac.app/Contents/Helpers/rulvo-mcp`，支持 Codex、Claude Code、Cursor 等外部 Agent 直接读取状态、查询本机软件/铃声、管理分时段屏蔽预设与下发定制课表，同时受严格会话安全锁保护（严禁 AI 在专注途中帮用户放宽屏蔽）。

---

## 接入外部 AI Agent（Codex / Claude Code / MCP）

安装 `RulvoMac.app` 后，即可直接将内置的 `rulvo-mcp` 接入你常用的 Agent，把格律升级为 Personal Focus Agent：

### 1. Codex (`~/.codex/config.toml`)
```toml
[mcp_servers.rulvo]
command = "/Applications/RulvoMac.app/Contents/Helpers/rulvo-mcp"
args = ["serve"]
```

### 2. Claude Code / Cursor (`mcpServers` JSON)
```json
{
  "mcpServers": {
    "rulvo": {
      "command": "/Applications/RulvoMac.app/Contents/Helpers/rulvo-mcp",
      "args": ["serve"]
    }
  }
}
```

### 3. 直接在终端调用 CLI
```bash
/Applications/RulvoMac.app/Contents/Helpers/rulvo-mcp status
/Applications/RulvoMac.app/Contents/Helpers/rulvo-mcp apps
/Applications/RulvoMac.app/Contents/Helpers/rulvo-mcp sounds
/Applications/RulvoMac.app/Contents/Helpers/rulvo-mcp profiles
/Applications/RulvoMac.app/Contents/Helpers/rulvo-mcp apply ./my-plan.json
```

> **安全锁原则**：当格律处于严格学习会话锁定期（含课间）时，`rulvo-mcp` 会自动拦截任何修改/放宽当前屏蔽预设的请求；下发的新课表只会安全保存至课表库，待返回首页解锁后才可切换生效。

---

## 安装与使用

### 方式一：下载官方发布版（推荐）
1. 先在 Mac App Store 安装「格律（iPad 版）」并至少打开一次。
2. 前往本仓库的 **Releases** 页面下载最新的 `RulvoMac-*.dmg`，将 `RulvoMac.app` 拖入「应用程序（`/Applications`）」。
3. 打开 `RulvoMac.app`（图标会出现在屏幕顶部菜单栏）：
   - 首次运行时，如果 macOS 弹窗提示“允许访问其他 App 的数据”，请点击**允许**（用于读取格律同步过来的专注时间窗）。
   - 在「应用屏蔽」中设置屏蔽范围（推荐：**全部普通应用 + 学习软件白名单**）与拦截动作。
   - 如需网页屏蔽，在「网站屏蔽」中开启开关并按提示授予对浏览器的「自动化」权限。
   - 点击「测试当前规则（15 秒）」确认拦截效果。
4. 回到格律 App → 设置 → 严格模式，即可自动识别已就绪并开始严格专注。

### 方式二：从源码编译
需要 **macOS 14.0+** 与 **Xcode 16+ / Swift 6**。

如果你克隆的是独立开源仓库：
```bash
swift test
./scripts/build-app.sh
open build/RulvoMac.app
```

如果你在主工程 `HengshuiSimulator` 内开发与打包 DMG：
```bash
./HengshuiSimulatorMac/scripts/build-release.sh
```

支持通过环境变量配置 Developer ID 签名与 Apple 公证：
```bash
DEVELOPER_ID_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE="your-notarytool-profile" \
./HengshuiSimulatorMac/scripts/build-release.sh
```

---

## 隐私与安全承诺

本工具完全开源，**默认不联网、不收集任何数据、不上传使用记录**：
- 仅在本地共享容器（`~/Library/Group Containers/group.com.hengshuimode.simulator/MacRestrictions/v2/`）与格律 App 交换日程、主题色、闹铃与屏蔽上下文；
- 所有规则与 API Key 仅保存在本机 `UserDefaults`；只有当你主动在「AI 管家」点击生成时，才会向你自己填写的 API 端点（或本地 Ollama）发送请求；
- 浏览器网站屏蔽仅在开启该开关且处于严格时段时，检查当前活跃标签页的域名是否命中你配置的黑名单，不记录浏览历史。

---

## 许可证

MIT License，详见 [LICENSE](LICENSE)。
