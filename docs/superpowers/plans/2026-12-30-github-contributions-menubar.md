# 菜单栏 GitHub 提交统计 Implementation Plan

**Goal:** 菜单栏显示今日贡献数，点开面板显示今日、连续天数和可调范围的热力图。

**Architecture:** 纯计算（ContributionStats）、网络（GitHubAuth / GitHubAPI）、状态（GitHubStore）、界面（SwiftUI + NSPopover）分开。网络、时间、token 存储都可注入，测试不访问网络和 Keychain。

**Tech Stack:** Swift、SwiftUI、AppKit、URLSession async/await、Security、XCTest。

**Spec:** `docs/superpowers/specs/2026-12-30-github-contributions-menubar-design.md`

**执行方式:** 在当前会话内连续完成；提交由用户决定，不自动 commit。

## Global Constraints

- 最低系统版本 macOS 13.6，不引入第三方库。
- 使用只读的 GitHub App（Contents: Read-only）；token 只进 Keychain，不写 UserDefaults 或日志。
- 每个 GitHub API 请求都带 `Time-Zone` 头，否则“今天”按 UTC 划分。
- 日期一律用公历计算，不受系统日历设置影响。
- 保留 `project.pbxproj` 中用户未提交的 1.2.5 版本号改动。

## Review Focus

- 系统日历是佛历等非公历：日期仍与 GitHub 对得上（Task 1）。
- 跨过零点还没刷新：今日显示 `–`，不沿用昨天的数字（Task 1、3）。
- 刷新过程中退出登录：旧结果不能再写回来（Task 3）。
- 空仓库、没有默认分支、GraphQL 部分失败：不影响其余仓库（Task 2）。
- 登录轮询时断网一次：继续等待，不判定失败（Task 2）。

## Tasks

- [x] **Task 1 统计计算** `ContributionStats.swift` / `ContributionStatsTests.swift`
  - `ContributionRange`（1/2/3/6/12 个月，默认 2）
  - `ContributionHistory.merging(calendar:unmerged:today:using:)`、`count(on:)`、`streak(today:)`、`total(in:today:)`、`weeks(in:today:)`
- [x] **Task 2 登录与请求** `GitHubAuth.swift`、`GitHubAPI.swift`、`KeychainStore.swift` / `GitHubAPITests.swift`、`GitHubAuthTests.swift`
  - `GitHubAuth.requestDeviceCode()`、`waitForToken(_:)`
  - `GitHubAPI.fetchCalendar()`、`fetchUnmergedCommits(login:since:)`
- [x] **Task 3 状态与刷新** `GitHubStore.swift` / `GitHubStoreTests.swift`
  - `start()`、`signIn()`、`cancelSignIn()`、`signOut()`、`refresh()`、`refreshIfStale()`、`menuBarTitle`
- [x] **Task 4 界面** `ContributionPanelView.swift`、`GitHubLoginView.swift`、`GitHubSettingsSection.swift`、`AppDelegate.swift`、`SettingsView.swift`、`Info.plist`
- [x] **Task 5 文档与验证** `readme.md`、`logic.md`；全部单元测试；真实登录
