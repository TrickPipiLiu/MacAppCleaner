import AppKit
import Foundation
import Testing
@testable import MacAppCleaner

@Suite("MacAppCleaner 安全边界只读与全量回归")
struct SafetyAuditSuite {

    @Test("轻量只读安全边界审计 (SafetyAuditService) 全部通过")
    func readOnlySafetyAuditPasses() {
        let report = SafetyAuditService.runReadOnlyAudit()
        #expect(report.totalCount >= 55)
        #expect(report.failedCount == 0, "存在未通过的只读安全规则：\(report.entries.filter { !$0.passed }.map(\.title))")
        #expect(report.allPassed)
    }

    @Test("Debug 全量安全边界与动态沙盒夹具自检 (SelfTestRunner) 全部通过")
    func fullDebugSelfTestPasses() {
        let report = SelfTestRunner.runAuditSuite()
        #expect(report.totalCount >= 80)
        #expect(report.failedCount == 0, "存在未通过的回归项：\(report.entries.filter { !$0.passed }.map(\.title))")
        #expect(report.allPassed)
    }
}

@Suite("Phase 1 安全加固：提权链路、废纸篓还原与架构瘦身事务")
struct Phase1SecurityHardeningSuite {

    @Test("AdminScriptRunner Base64 载荷封装阻断字面量注入与非法输入")
    func adminScriptRunnerRejectsInjectionAndInvalidPayload() {
        let tricky = "/bin/mv -- '/tmp/a\"b\\c\n$(id)' '/tmp/out'"
        let script = AdminScriptRunner.buildInlinePrivilegedAppleScriptSource(shellCommand: tricky)
        #expect(script != nil)
        #expect(script?.contains("base64 -d | /bin/sh") == true)
        #expect(script?.contains("\n") == false)
        #expect(script?.contains("$(id)") == false)
        #expect(AdminScriptRunner.buildInlinePrivilegedAppleScriptSource(shellCommand: "") == nil)
        #expect(AdminScriptRunner.buildInlinePrivilegedAppleScriptSource(shellCommand: "echo hi\0rm") == nil)
    }

    @Test("CleanerService 废纸篓还原目标白名单与高危系统目录识别")
    func restoreDestinationValidationAndHighRiskDetection() {
        let home = "/Users/demo"
        #expect(CleanerService.validateRestoreDestination(originalPath: "/private/etc/evil.conf", category: "缓存", homeDir: home) != nil)
        #expect(CleanerService.validateRestoreDestination(originalPath: "\(home)/Library/Keychains/login.keychain-db", category: LeftoverCategory.largeFile.rawValue, homeDir: home) != nil)
        #expect(CleanerService.isPrivilegedSystemRestorePath("/Library/LaunchDaemons/com.demo.agent.plist"))
        #expect(CleanerService.isPrivilegedSystemRestorePath("/var/db/receipts/com.demo.pkg.plist"))
        #expect(!CleanerService.isPrivilegedSystemRestorePath("\(home)/Library/Caches/com.demo.cache"))
    }

    @Test("UniversalBinaryScanner 提权瘦身脚本保留原属主并包含失败回滚分支")
    func universalThinningScriptPreservesOwnershipAndHasRollback() {
        let script = UniversalBinaryScanner.buildPrivilegedAppThinningScript(
            appPath: "/Applications/Demo.app",
            backupPath: "/Users/demo/.Trash/Demo-backup.app",
            fileSwaps: [
                UniversalBinaryScanner.PrivilegedFileSwap(
                    stagedTempPath: "/tmp/stage/thin-0",
                    targetDestPath: "/Applications/Demo.app/Contents/MacOS/Demo",
                    originalUID: 501,
                    originalGID: 20
                )
            ],
            backupOwnerUID: 501,
            backupOwnerGID: 20
        )
        #expect(script.contains("/usr/sbin/chown -h 501:20"))
        #expect(!script.contains("/usr/sbin/chown 0:0"))
        #expect(script.contains("/bin/cp -cR -- '/Users/demo/.Trash/Demo-backup.app' '/Applications/Demo.app'"))
        #expect(script.contains("/usr/sbin/chown -Rh 501:20"))
    }
}

@Suite("Phase 2 性能优化：进程归属与 O(1) 最外层 Bundle 提取")
struct Phase2PerformanceSuite {

    @Test("ProcessAttributionHelper 准确提取嵌套 Helper 的最外层 .app 路径")
    func extractOuterAppBundlePath() {
        let chromeHelper = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/130.0/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"
        #expect(ProcessAttributionHelper.extractOuterAppBundlePath(from: chromeHelper) == "/Applications/Google Chrome.app")
        #expect(ProcessAttributionHelper.extractOuterAppBundlePath(from: "/Applications/Demo.app/Contents/MacOS/Demo") == "/Applications/Demo.app")
        #expect(ProcessAttributionHelper.extractOuterAppBundlePath(from: "/Applications/Exact.app") == "/Applications/Exact.app")
        #expect(ProcessAttributionHelper.extractOuterAppBundlePath(from: "/usr/libexec/foo") == nil)
        #expect(ProcessAttributionHelper.extractOuterAppBundlePath(from: "") == nil)
    }

    @Test("ProcessAttributionHelper 有效 PID 枚举与短时缓存命中")
    func activePIDsAndShortTTLCache() {
        let selfPID = getpid()
        let activePIDs = ProcessAttributionHelper.listAllActivePIDs()
        #expect(!activePIDs.isEmpty)
        #expect(activePIDs.allSatisfy { $0 > 0 })
        #expect(activePIDs.contains(selfPID))

        ProcessAttributionHelper.invalidateCache()
        let synthetic = ProcessAttributionHelper.TargetApp(
            id: "/Applications/SyntheticUnitTest.app",
            rootPID: selfPID,
            bundlePath: "/Applications/SyntheticUnitTest.app"
        )
        let first = ProcessAttributionHelper.attributedPIDsByTargetIndex(for: [synthetic], cacheTTLSeconds: 1.5)
        let second = ProcessAttributionHelper.attributedPIDsByTargetIndex(for: [synthetic], cacheTTLSeconds: 1.5)
        ProcessAttributionHelper.invalidateCache()

        #expect(first.count == 1)
        #expect(first[0].contains(selfPID))
        #expect(second == first)
    }
}

@Suite("Phase 3 架构解耦：独立领域 Store 与取消令牌协调")
struct Phase3StoreCoordinationSuite {

    @Test("ScanCancellationToken 取消状态原子切换")
    func scanCancellationTokenSemantics() {
        let token = ScanCancellationToken()
        #expect(!token.isCancelled)
        token.cancel()
        #expect(token.isCancelled)
    }

    @Test("CleanupHistoryStore 统计聚合计算准确")
    @MainActor
    func cleanupHistoryStoreTotals() {
        let store = CleanupHistoryStore()
        store.historyRecords = [
            CleanupRecord(
                id: UUID(),
                timestamp: Date(),
                targetName: "DemoA",
                bundleIdentifier: "com.demo.a",
                operationType: "卸载清理",
                totalFreedBytes: 1_000_000,
                entries: [
                    CleanupRecord.TrashedEntry(
                        originalPath: "/tmp/a",
                        trashedPath: "/tmp/.Trash/a",
                        category: "缓存",
                        sizeBytes: 1_000_000,
                        restoredAt: Date()
                    )
                ]
            ),
            CleanupRecord(
                id: UUID(),
                timestamp: Date(),
                targetName: "DemoB",
                bundleIdentifier: "com.demo.b",
                operationType: "缓存清理",
                totalFreedBytes: 2_500_000,
                entries: [
                    CleanupRecord.TrashedEntry(
                        originalPath: "/tmp/b1",
                        trashedPath: "/tmp/.Trash/b1",
                        category: "缓存",
                        sizeBytes: 1_500_000,
                        restoredAt: nil
                    ),
                    CleanupRecord.TrashedEntry(
                        originalPath: "/tmp/b2",
                        trashedPath: "/tmp/.Trash/b2",
                        category: "日志",
                        sizeBytes: 1_000_000,
                        restoredAt: nil
                    )
                ]
            )
        ]

        #expect(store.totalHistoricalFreedBytes == 3_500_000)
        #expect(store.totalHistoricalEntryCount == 3)
        #expect(store.totalHistoricalRestoredCount == 1)
    }
}

@Suite("Phase 4 产品渐进式披露与一键重置")
struct Phase4ExperienceAndResetSuite {

    @Test("AppPreferencesStore 持久化体验模式并准确划分极客专属模块")
    @MainActor
    func preferencesPersistenceAndDeveloperSectionClassification() {
        let suiteName = "com.trickpipiliu.MacAppCleaner.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store1 = AppPreferencesStore(userDefaults: defaults, homeDir: "/nonexistent-home-\(UUID().uuidString)")
        store1.experienceMode = .standard
        #expect(!store1.isDeveloperMode)

        let store2 = AppPreferencesStore(userDefaults: defaults, homeDir: "/nonexistent-home-\(UUID().uuidString)")
        #expect(store2.experienceMode == .standard)

        store2.experienceMode = .developer
        let store3 = AppPreferencesStore(userDefaults: defaults, homeDir: "/nonexistent-home-\(UUID().uuidString)")
        #expect(store3.experienceMode == .developer)

        #expect(AppPreferencesStore.isDeveloperOnlySection(.developerCaches))
        #expect(AppPreferencesStore.isDeveloperOnlySection(.universalThinning))
        #expect(AppPreferencesStore.isDeveloperOnlySection(.daemonsAndReceipts))
        #expect(!AppPreferencesStore.isDeveloperOnlySection(.smartCare))
        #expect(!AppPreferencesStore.isDeveloperOnlySection(.uninstaller))
        #expect(!AppPreferencesStore.isDeveloperOnlySection(.systemJunk))
    }

    @Test("应用一键重置策略绝不勾选 .app 本体，且敏感应用自动保护用户数据")
    @MainActor
    func resetAppConfigAndCacheNeverSelectsBundle() {
        let vm = AppViewModel()
        let sensitiveApp = InstalledApp(
            id: "/Applications/WeChat.app",
            name: "WeChat",
            localizedName: "微信",
            bundleIdentifier: "com.tencent.xinWeChat",
            version: "4.0",
            executableName: "WeChat",
            bundleURL: URL(fileURLWithPath: "/Applications/WeChat.app"),
            bundleSizeBytes: 500_000_000,
            lastModified: Date(),
            teamIdentifier: "5A4RE8SF68",
            signingAuthority: "Developer ID Application: Tencent",
            isAppleProtected: false,
            isInTrash: false,
            icon: NSImage()
        )
        vm.installedApps = [sensitiveApp]
        vm.selectedAppID = sensitiveApp.id
        vm.currentAppLeftovers = [
            LeftoverItem(id: "1", url: URL(fileURLWithPath: "/Applications/WeChat.app"), category: .appBundle, confidence: .exact, matchReason: "本体", sizeBytes: 500_000_000, requiresAdmin: false, isSelected: true),
            LeftoverItem(id: "2", url: URL(fileURLWithPath: "/tmp/wechat/cache"), category: .caches, confidence: .exact, matchReason: "缓存", sizeBytes: 120_000_000, requiresAdmin: false, isSelected: false),
            LeftoverItem(id: "3", url: URL(fileURLWithPath: "/tmp/wechat/prefs.plist"), category: .preferences, confidence: .exact, matchReason: "偏好", sizeBytes: 4_096, requiresAdmin: false, isSelected: false),
            LeftoverItem(id: "4", url: URL(fileURLWithPath: "/tmp/wechat/support"), category: .appSupport, confidence: .exact, matchReason: "聊天数据", sizeBytes: 800_000_000, requiresAdmin: false, isSelected: true),
            LeftoverItem(id: "5", url: URL(fileURLWithPath: "/tmp/wechat/heuristic"), category: .caches, confidence: .heuristic, matchReason: "低置信度", sizeBytes: 1_024, requiresAdmin: false, isSelected: true)
        ]

        vm.setResetAppConfigAndCacheSelection()

        let byPath = Dictionary(uniqueKeysWithValues: vm.currentAppLeftovers.map { ($0.path, $0.isSelected) })
        #expect(byPath["/Applications/WeChat.app"] == false)
        #expect(byPath["/tmp/wechat/cache"] == true)
        #expect(byPath["/tmp/wechat/prefs.plist"] == true)
        #expect(byPath["/tmp/wechat/support"] == false)
        #expect(byPath["/tmp/wechat/heuristic"] == false)
    }

    @Test("普通应用一键重置同样严禁自动勾选 .app 本体与 Application Support/Containers 用户数据")
    @MainActor
    func resetOrdinaryAppAlsoProtectsUserDataDirectories() {
        let vm = AppViewModel()
        let ordinaryApp = InstalledApp(
            id: "/Applications/DemoNote.app",
            name: "DemoNote",
            localizedName: "DemoNote",
            bundleIdentifier: "com.demo.note",
            version: "1.2",
            executableName: "DemoNote",
            bundleURL: URL(fileURLWithPath: "/Applications/DemoNote.app"),
            bundleSizeBytes: 80_000_000,
            lastModified: Date(),
            teamIdentifier: "TEAM123456",
            signingAuthority: "Developer ID Application: Demo",
            isAppleProtected: false,
            isInTrash: false,
            icon: NSImage()
        )
        vm.installedApps = [ordinaryApp]
        vm.selectedAppID = ordinaryApp.id
        vm.currentAppLeftovers = [
            LeftoverItem(id: "1", url: URL(fileURLWithPath: "/Applications/DemoNote.app"), category: .appBundle, confidence: .exact, matchReason: "本体", sizeBytes: 80_000_000, requiresAdmin: false, isSelected: true),
            LeftoverItem(id: "2", url: URL(fileURLWithPath: "/tmp/note/cache"), category: .caches, confidence: .exact, matchReason: "缓存", sizeBytes: 10_000_000, requiresAdmin: false, isSelected: false),
            LeftoverItem(id: "3", url: URL(fileURLWithPath: "/tmp/note/prefs.plist"), category: .preferences, confidence: .exact, matchReason: "偏好", sizeBytes: 2_048, requiresAdmin: false, isSelected: false),
            LeftoverItem(id: "4", url: URL(fileURLWithPath: "/tmp/note/support"), category: .appSupport, confidence: .exact, matchReason: "本地笔记与激活码", sizeBytes: 50_000_000, requiresAdmin: false, isSelected: true),
            LeftoverItem(id: "5", url: URL(fileURLWithPath: "/tmp/note/container"), category: .containers, confidence: .exact, matchReason: "沙盒容器", sizeBytes: 30_000_000, requiresAdmin: false, isSelected: true)
        ]

        vm.setResetAppConfigAndCacheSelection()

        let byPath = Dictionary(uniqueKeysWithValues: vm.currentAppLeftovers.map { ($0.path, $0.isSelected) })
        #expect(byPath["/Applications/DemoNote.app"] == false)
        #expect(byPath["/tmp/note/cache"] == true)
        #expect(byPath["/tmp/note/prefs.plist"] == true)
        #expect(byPath["/tmp/note/support"] == false)
        #expect(byPath["/tmp/note/container"] == false)
    }

    @Test("体验模式切换与极客页直达自动同步，杜绝幽灵页面")
    @MainActor
    func experienceModeRoutingSynchronization() {
        let vm = AppViewModel()
        let originalMode = vm.preferences.experienceMode
        defer { vm.setExperienceMode(originalMode) }

        vm.setExperienceMode(.developer)
        vm.selectedSection = .developerCaches
        vm.setExperienceMode(.standard)
        #expect(vm.selectedSection == .smartCare)
        #expect(!vm.preferences.isDeveloperMode)

        // 标准模式下经由外部入口直达极客专属页时，自动同步切回极客模式
        vm.selectedSection = .developerCaches
        #expect(vm.preferences.isDeveloperMode)
    }
}

@Suite("Phase 5 UI/UX 体验升级（P0 撤销闭环 + P1 菜单栏压力感知折叠）")
struct Phase5UIUXUpgradeSuite {

    @Test("StatusBanner 支持默认无撤销与显式绑定批次撤销 ID")
    func statusBannerUndoRecordBinding() {
        let plain = StatusBanner(isWarning: false, title: "提示", detail: "普通信息")
        #expect(plain.undoRecordID == nil)

        let batchID = UUID()
        let undoable = StatusBanner(isWarning: false, title: "清理完成", detail: "已移入废纸篓", undoRecordID: batchID)
        #expect(undoable.undoRecordID == batchID)
    }

    @Test("MenuBarUIState 压力感知折叠逻辑：内存与 CPU 独立折叠态隔离，高负载/待确认自动展开")
    @MainActor
    func menuBarPressureAwareFoldingLogic() {
        let state = MenuBarUIState()
        #expect(!state.shouldExpandTopProcesses(for: .memory, isPressureElevated: false, hasPendingAction: false))
        #expect(!state.shouldExpandTopProcesses(for: .cpu, isPressureElevated: false, hasPendingAction: false))
        #expect(state.shouldExpandTopProcesses(for: .memory, isPressureElevated: true, hasPendingAction: false))
        #expect(state.shouldExpandTopProcesses(for: .cpu, isPressureElevated: false, hasPendingAction: true))

        // 手动展开内存 Tab 不应影响 CPU Tab
        state.toggleManualExpansion(for: .memory)
        #expect(state.shouldExpandTopProcesses(for: .memory, isPressureElevated: false, hasPendingAction: false))
        #expect(!state.shouldExpandTopProcesses(for: .cpu, isPressureElevated: false, hasPendingAction: false))

        state.resetTransientState()
        #expect(!state.shouldExpandTopProcesses(for: .memory, isPressureElevated: false, hasPendingAction: false))
    }

    @Test("MenuBarOverallHealth 三维综合健康聚合优先上报最高风险项")
    func menuBarOverallHealthAggregation() {
        let healthy = MenuBarOverallHealth.evaluate(
            diskHealth: .healthy,
            isBelowDiskThreshold: false,
            memoryPressure: .normal,
            cpuLoad: .normal
        )
        #expect(healthy.badgeText == "运行健康")

        // 磁盘充裕但内存告急时，顶栏必须优先上报内存告急，不可显示绿色空间充裕
        let memCritical = MenuBarOverallHealth.evaluate(
            diskHealth: .healthy,
            isBelowDiskThreshold: false,
            memoryPressure: .critical,
            cpuLoad: .normal
        )
        #expect(memCritical.badgeText == "内存告急")

        let cpuElevated = MenuBarOverallHealth.evaluate(
            diskHealth: .healthy,
            isBelowDiskThreshold: false,
            memoryPressure: .normal,
            cpuLoad: .elevated
        )
        #expect(cpuElevated.badgeText == "CPU 偏高")

        let diskLow = MenuBarOverallHealth.evaluate(
            diskHealth: .healthy,
            isBelowDiskThreshold: true,
            memoryPressure: .normal,
            cpuLoad: .normal
        )
        #expect(diskLow.badgeText == "空间告急")
    }

    @Test("AppViewModel 键盘 ↑/↓ 相邻应用切换遵循当前排序边界钳制")
    @MainActor
    func keyboardAdjacentAppNavigationClamping() {
        let vm = AppViewModel()
        #expect(vm.selectAdjacentApp(offset: 1) == nil)

        func makeApp(_ name: String, size: Int64) -> InstalledApp {
            InstalledApp(
                id: "/Applications/\(name).app",
                name: name,
                localizedName: name,
                bundleIdentifier: "com.demo.\(name.lowercased())",
                version: "1.0",
                executableName: name,
                bundleURL: URL(fileURLWithPath: "/Applications/\(name).app"),
                bundleSizeBytes: size,
                lastModified: Date(),
                teamIdentifier: "TEAM123456",
                signingAuthority: "Developer ID Application: Demo",
                isAppleProtected: false,
                isInTrash: false,
                icon: NSImage()
            )
        }

        vm.appSortOrder = .combinedSizeDesc
        vm.installedApps = [
            makeApp("Alpha", size: 300_000_000),
            makeApp("Beta", size: 200_000_000),
            makeApp("Gamma", size: 100_000_000)
        ]

        // 未选中时按 ↓ 选第一项
        let first = vm.selectAdjacentApp(offset: 1)
        #expect(first?.name == "Alpha")
        #expect(vm.selectedAppID == "/Applications/Alpha.app")

        // 在顶部继续按 ↑ 钳制在第一项
        #expect(vm.selectAdjacentApp(offset: -1)?.name == "Alpha")

        // 连续按 ↓ 切至第二、第三项，并在底部钳制
        #expect(vm.selectAdjacentApp(offset: 1)?.name == "Beta")
        #expect(vm.selectAdjacentApp(offset: 1)?.name == "Gamma")
        #expect(vm.selectAdjacentApp(offset: 1)?.name == "Gamma")

        // 按 ↑ 返回第二项
        #expect(vm.selectAdjacentApp(offset: -1)?.name == "Beta")
    }

    @Test("BrandMenuBarIconFactory 为三种守护态生成 18×18 同源模板图标")
    func brandMenuBarTemplateIconsGeneratedCleanly() {
        for style in [BrandMenuBarIconStyle.active, .paused, .alert] {
            let img = BrandMenuBarIconFactory.templateImage(for: style)
            #expect(img.isTemplate)
            #expect(img.size.width == 18)
            #expect(img.size.height == 18)
        }
    }

    @Test("AppUpdateChecker 语义化版本比对与 GitHub Release 资产挑选准确")
    func updateCheckerSemanticVersionAndReleaseEvaluation() {
        #expect(SemanticVersion(parsing: "v1.4.0") == SemanticVersion(parsing: "1.4"))
        #expect(SemanticVersion(parsing: "v1.4.1")! > SemanticVersion(parsing: "1.4.0")!)
        #expect(SemanticVersion(parsing: "v1.10.0")! > SemanticVersion(parsing: "v1.9.9")!)
        #expect(SemanticVersion(parsing: "v2.0.0-beta.1") == SemanticVersion(parsing: "2.0.0"))
        #expect(SemanticVersion(parsing: "not-a-version") == nil)

        let newerPayload = GitHubReleasePayload(
            tagName: "v1.5.0",
            name: "MacAppCleaner 1.5.0",
            body: "新增菜单栏同源图标与手动检查更新",
            htmlURL: "https://github.com/TrickPipiLiu/MacAppCleaner/releases/tag/v1.5.0",
            assets: [
                GitHubReleaseAsset(name: "README.txt", browserDownloadURL: "https://github.com/TrickPipiLiu/MacAppCleaner/releases/download/v1.5.0/README.txt"),
                GitHubReleaseAsset(name: "MacAppCleaner-1.5.0.dmg", browserDownloadURL: "https://github.com/TrickPipiLiu/MacAppCleaner/releases/download/v1.5.0/MacAppCleaner-1.5.0.dmg")
            ]
        )
        let updateOutcome = AppUpdateChecker.evaluateRelease(currentVersion: "1.4.0", payload: newerPayload)
        if case .updateAvailable(let current, let latest, _, _, _, let directURL) = updateOutcome {
            #expect(current == "1.4.0")
            #expect(latest == "1.5.0")
            #expect(directURL?.absoluteString == "https://github.com/TrickPipiLiu/MacAppCleaner/releases/download/v1.5.0/MacAppCleaner-1.5.0.dmg")
        } else {
            Issue.record("预期判定为 updateAvailable，实际得到 \(updateOutcome)")
        }

        let samePayload = GitHubReleasePayload(
            tagName: "v1.4.0",
            name: "MacAppCleaner 1.4.0",
            body: nil,
            htmlURL: "https://github.com/TrickPipiLiu/MacAppCleaner/releases/tag/v1.4.0",
            assets: nil
        )
        #expect(AppUpdateChecker.evaluateRelease(currentVersion: "1.4.0", payload: samePayload) == .upToDate(current: "1.4.0", latest: "1.4.0"))
    }

    @Test("AppUpdateChecker 自更新签名防降级、GitHub HTTPS 域名白名单、提权用户态重启与日志清洗")
    func updateCheckerSelfUpdateSigningAndRollbackScript() {
        let localCertOutput = """
        Executable=/Applications/MacAppCleaner.app/Contents/MacOS/MacAppCleaner
        Identifier=com.trickpipiliu.MacAppCleaner
        Authority=MacAppCleaner Local
        """
        #expect(AppUpdateChecker.parseSigningAuthority(from: localCertOutput) == "MacAppCleaner Local")

        let devIDOutput = """
        Identifier=com.trickpipiliu.MacAppCleaner
        Authority=Developer ID Application: Demo Dev (ABCDE12345)
        Authority=Developer ID Certification Authority
        """
        #expect(AppUpdateChecker.parseSigningAuthority(from: devIDOutput) == "Developer ID Application: Demo Dev (ABCDE12345)")

        let adhocOutput = """
        Identifier=com.trickpipiliu.MacAppCleaner
        Signature=adhoc
        """
        #expect(AppUpdateChecker.parseSigningAuthority(from: adhocOutput) == nil)

        // 1. 签名防降级裁决：官方证书严禁降级为 Ad-hoc 或替换成陌生证书；本地自签证书自动对齐重签
        if case .reject = AppUpdateChecker.validateSigningTransition(
            runningAuthority: "Developer ID Application: Demo Dev (ABCDE12345)",
            stagedAuthority: nil
        ) {
            // expected
        } else {
            Issue.record("预期拦截 Developer ID 向 Ad-hoc 降级")
        }
        #expect(
            AppUpdateChecker.validateSigningTransition(
                runningAuthority: "Developer ID Application: Demo Dev (ABCDE12345)",
                stagedAuthority: "Developer ID Application: Demo Dev (ABCDE12345)"
            ) == .keepAsIs
        )
        #expect(
            AppUpdateChecker.validateSigningTransition(
                runningAuthority: "MacAppCleaner Local",
                stagedAuthority: nil
            ) == .resignWithLocalAuthority("MacAppCleaner Local")
        )

        // 2. HTTPS + GitHub 官方域白名单校验
        #expect(AppUpdateChecker.isAllowedDownloadURL(URL(string: "https://github.com/TrickPipiLiu/MacAppCleaner/releases/download/v1.5.0/app.zip")!))
        #expect(AppUpdateChecker.isAllowedDownloadURL(URL(string: "https://objects.githubusercontent.com/github-production-release-asset/app.zip")!))
        #expect(!AppUpdateChecker.isAllowedDownloadURL(URL(string: "http://github.com/TrickPipiLiu/MacAppCleaner/releases/download/v1.5.0/app.zip")!))
        #expect(!AppUpdateChecker.isAllowedDownloadURL(URL(string: "https://evil.example.com/MacAppCleaner.zip")!))

        let assets = [
            GitHubReleaseAsset(name: "MacAppCleaner-v1.5.0.dmg", browserDownloadURL: "https://github.com/TrickPipiLiu/MacAppCleaner/releases/download/v1.5.0/a.dmg"),
            GitHubReleaseAsset(name: "evil.zip", browserDownloadURL: "https://evil.example.com/evil.zip"),
            GitHubReleaseAsset(name: "MacAppCleaner.zip", browserDownloadURL: "https://github.com/TrickPipiLiu/MacAppCleaner/releases/download/v1.5.0/MacAppCleaner.zip"),
            GitHubReleaseAsset(name: "MacAppCleaner-v1.5.0.zip", browserDownloadURL: "https://github.com/TrickPipiLiu/MacAppCleaner/releases/download/v1.5.0/MacAppCleaner-v1.5.0.zip")
        ]
        #expect(AppUpdateChecker.pickAutoInstallZipURL(from: assets)?.absoluteString == "https://github.com/TrickPipiLiu/MacAppCleaner/releases/download/v1.5.0/MacAppCleaner-v1.5.0.zip")

        // 3. 非提权与提权替换脚本校验（提权模式严禁直接以 root open，必须经由 launchctl asuser 切回原用户）
        let userScript = AppUpdateChecker.buildDetachedReplaceScript(
            parentPID: 12345,
            stagedAppPath: "/tmp/stage/MacAppCleaner.app",
            targetAppPath: "/Applications/MacAppCleaner.app",
            backupAppPath: "/Applications/.MacAppCleaner-prev.app",
            cleanupRootDir: "/tmp/stage"
        )
        #expect(userScript.contains("PARENT_PID=12345"))
        #expect(userScript.contains("/bin/mv \"$TARGET_APP\" \"$BACKUP_APP\""))
        #expect(userScript.contains("/bin/mv \"$BACKUP_APP\" \"$TARGET_APP\""))
        #expect(userScript.contains("/usr/bin/open -n \"$TARGET_APP\""))

        let privilegedScript = AppUpdateChecker.buildDetachedReplaceScript(
            parentPID: 12345,
            stagedAppPath: "/tmp/stage/MacAppCleaner.app",
            targetAppPath: "/Applications/MacAppCleaner.app",
            backupAppPath: "/Applications/.MacAppCleaner-prev.app",
            cleanupRootDir: "/tmp/stage",
            relaunchAsUserID: 501
        )
        #expect(privilegedScript.contains("/bin/launchctl asuser 501 /usr/bin/open -n \"$TARGET_APP\""))

        // 4. 更新日志 Markdown 符号清洗
        let cleaned = AppUpdateChecker.summarizeReleaseNotes("### 新特性\n- **同源图标** 与 `自动更新`")
        #expect(cleaned.contains("新特性"))
        #expect(cleaned.contains("• 同源图标 与 自动更新"))
        #expect(!cleaned.contains("###"))
        #expect(!cleaned.contains("**"))
    }

    @Test("AppUpdateChecker CryptoKit SHA-256 校验解析、流式计算、多资产精确配对与残留清理")
    func updateCheckerSHA256AndStaleCleanup() throws {
        // 1. 解析 shasum -a 256 标准输出与非法输入拦截
        let validHex = "a3f5c8e90123456789abcdef0123456789abcdef0123456789abcdef01234567"
        #expect(AppUpdateChecker.parseSHA256Checksum(from: "\(validHex.uppercased())  MacAppCleaner-v1.5.0.zip\n") == validHex)
        #expect(AppUpdateChecker.parseSHA256Checksum(from: validHex) == validHex)
        #expect(AppUpdateChecker.parseSHA256Checksum(from: "too-short") == nil)
        #expect(AppUpdateChecker.parseSHA256Checksum(from: String(repeating: "z", count: 64)) == nil)

        // 2. 流式计算真实临时文件 SHA-256（与已知 "hello" 的标准 SHA-256 精确匹配）
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacAppCleaner-Test-SHA-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let sampleFile = tempRoot.appendingPathComponent("hello.bin")
        try Data("hello".utf8).write(to: sampleFile)
        let computed = try AppUpdateChecker.computeFileSHA256(at: sampleFile)
        #expect(computed == "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")

        // 3. 多 ZIP 资产时精确配对同名 .zip.sha256，防止错配
        let assets = [
            GitHubReleaseAsset(name: "evil.zip.sha256", browserDownloadURL: "https://evil.example.com/evil.zip.sha256"),
            GitHubReleaseAsset(name: "MacAppCleaner.zip", browserDownloadURL: "https://github.com/TrickPipiLiu/MacAppCleaner/releases/download/v1.5.1/MacAppCleaner.zip"),
            GitHubReleaseAsset(name: "MacAppCleaner.zip.sha256", browserDownloadURL: "https://github.com/TrickPipiLiu/MacAppCleaner/releases/download/v1.5.1/MacAppCleaner.zip.sha256"),
            GitHubReleaseAsset(name: "MacAppCleaner-v1.5.1.zip", browserDownloadURL: "https://github.com/TrickPipiLiu/MacAppCleaner/releases/download/v1.5.1/MacAppCleaner-v1.5.1.zip"),
            GitHubReleaseAsset(name: "MacAppCleaner-v1.5.1.zip.sha256", browserDownloadURL: "https://github.com/TrickPipiLiu/MacAppCleaner/releases/download/v1.5.1/MacAppCleaner-v1.5.1.zip.sha256")
        ]
        let pickedZip = AppUpdateChecker.pickAutoInstallZipURL(from: assets)
        #expect(pickedZip?.absoluteString == "https://github.com/TrickPipiLiu/MacAppCleaner/releases/download/v1.5.1/MacAppCleaner-v1.5.1.zip")
        #expect(AppUpdateChecker.pickAutoInstallSHA256URL(from: assets, matchingZipURL: pickedZip)?.absoluteString == "https://github.com/TrickPipiLiu/MacAppCleaner/releases/download/v1.5.1/MacAppCleaner-v1.5.1.zip.sha256")

        // 4. 启动残留临时更新目录清理（仅清理前缀匹配目录，绝不误删其他目录）
        let staleDir = tempRoot.appendingPathComponent("\(AppUpdateChecker.tempDirectoryPrefix)stale-1", isDirectory: true)
        let unrelatedDir = tempRoot.appendingPathComponent("OtherApp-Keep", isDirectory: true)
        try FileManager.default.createDirectory(at: staleDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: unrelatedDir, withIntermediateDirectories: true)

        AppUpdateChecker.cleanupStaleUpdateDirectories(in: tempRoot)
        #expect(!FileManager.default.fileExists(atPath: staleDir.path))
        #expect(FileManager.default.fileExists(atPath: unrelatedDir.path))
    }

    @Test("AppUpdateChecker 解压目录 .app 定位兼容直接结构与 CI 单层包裹结构，并拦截恶意软链")
    func updateCheckerFindStagedAppBundleStructures() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("MacAppCleaner-Test-Stage-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // 1. 顶层直接 .app 结构（build_app.sh --zip）
        let flatDir = root.appendingPathComponent("flat", isDirectory: true)
        let flatApp = flatDir.appendingPathComponent("MacAppCleaner.app", isDirectory: true)
        try fm.createDirectory(at: flatApp, withIntermediateDirectories: true)
        #expect(AppUpdateChecker.findStagedAppBundle(in: flatDir)?.standardizedFileURL == flatApp.standardizedFileURL)

        // 2. 单层文件夹包裹结构（CI build_dmg.sh 产出的 MacAppCleaner/MacAppCleaner.app）
        let nestedDir = root.appendingPathComponent("nested", isDirectory: true)
        let nestedApp = nestedDir.appendingPathComponent("MacAppCleaner/MacAppCleaner.app", isDirectory: true)
        try fm.createDirectory(at: nestedApp, withIntermediateDirectories: true)
        #expect(AppUpdateChecker.findStagedAppBundle(in: nestedDir)?.standardizedFileURL == nestedApp.standardizedFileURL)

        // 3. 恶意软链 .app 必须被拒绝
        let symlinkDir = root.appendingPathComponent("symlink", isDirectory: true)
        try fm.createDirectory(at: symlinkDir, withIntermediateDirectories: true)
        let fakeAppLink = symlinkDir.appendingPathComponent("Fake.app")
        try fm.createSymbolicLink(at: fakeAppLink, withDestinationURL: flatApp)
        #expect(AppUpdateChecker.findStagedAppBundle(in: symlinkDir) == nil)
    }
}
