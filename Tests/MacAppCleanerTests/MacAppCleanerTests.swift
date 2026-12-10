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
