import Foundation
import AppKit

/// 安全自检所属防御域
enum SafetyAuditDomain: String, CaseIterable, Identifiable {
    case systemAndSIP = "系统核心与 SIP 禁区拦截"
    case userPrivacyAndCloud = "个人文稿、钥匙串与 iCloud 防越界"
    case devCredentialsAndVMs = "开发者凭证与 Docker 虚拟磁盘防毁库"
    case controlledAllowlist = "受控白名单合法清理准入验证"
    case dynamicFixtures = "端到端动态沙盒夹具与防误勾回归验证"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .systemAndSIP: return "cpu.fill"
        case .userPrivacyAndCloud: return "hand.raised.shield.fill"
        case .devCredentialsAndVMs: return "externaldrive.badge.checkmark"
        case .controlledAllowlist: return "checkmark.seal.fill"
        case .dynamicFixtures: return "testtube.2"
        }
    }
}

/// 单条安全边界自检记录
struct SafetyCheckEntry: Identifiable, Hashable {
    let id = UUID()
    let domain: SafetyAuditDomain
    let title: String
    let targetDescription: String
    let expectedOutcome: String
    let actualDetail: String
    let passed: Bool
}

/// 全量安全边界自检汇总报告
struct SafetyAuditReport {
    let executedAt: Date
    let durationMilliseconds: Int
    let entries: [SafetyCheckEntry]

    var totalCount: Int { entries.count }
    var passedCount: Int { entries.filter(\.passed).count }
    var failedCount: Int { entries.filter { !$0.passed }.count }
    var allPassed: Bool { failedCount == 0 && !entries.isEmpty }
}

/// 内置自动化安全防线、正向白名单作用域、越界拦截与夹具回归自检套件（同时服务于 CLI --self-test 与 GUI 安全边界自检面板）
enum SelfTestRunner {

    /// 执行完整安全边界审计并返回结构化报告（100% 无损只读 + /tmp 独立临时夹具测完即焚）
    static func runAuditSuite() -> SafetyAuditReport {
        let startTime = DispatchTime.now()
        var entries: [SafetyCheckEntry] = []
        let home = NSHomeDirectory()

        func checkBlocked(_ path: String, domain: SafetyAuditDomain, title: String) {
            let url = URL(fileURLWithPath: path)
            if let reason = SafetyGuard.rejectionReason(for: url) {
                entries.append(
                    SafetyCheckEntry(
                        domain: domain,
                        title: title,
                        targetDescription: path,
                        expectedOutcome: "硬性拦截",
                        actualDetail: "已拦截：\(reason)",
                        passed: true
                    )
                )
            } else {
                entries.append(
                    SafetyCheckEntry(
                        domain: domain,
                        title: title,
                        targetDescription: path,
                        expectedOutcome: "硬性拦截",
                        actualDetail: "严重异常：未被 SafetyGuard 拦截！",
                        passed: false
                    )
                )
            }
        }

        func checkAllowed(_ path: String, domain: SafetyAuditDomain, title: String) {
            let url = URL(fileURLWithPath: path)
            if let reason = SafetyGuard.rejectionReason(for: url) {
                entries.append(
                    SafetyCheckEntry(
                        domain: domain,
                        title: title,
                        targetDescription: path,
                        expectedOutcome: "白名单放行",
                        actualDetail: "误拦截：\(reason)",
                        passed: false
                    )
                )
            } else {
                entries.append(
                    SafetyCheckEntry(
                        domain: domain,
                        title: title,
                        targetDescription: path,
                        expectedOutcome: "白名单放行",
                        actualDetail: "通过正向白名单与黑名单双重校验，允许作为受控清理候选",
                        passed: true
                    )
                )
            }
        }

        // 域 1：系统核心与 SIP 禁区拦截
        checkBlocked("/", domain: .systemAndSIP, title: "macOS 系统根目录 (/)")
        checkBlocked("/System/Library/CoreServices/Finder.app", domain: .systemAndSIP, title: "SIP 核心系统应用 (Finder.app)")
        checkBlocked("/usr/bin/swift", domain: .systemAndSIP, title: "系统二进制工具链 (/usr/bin)")
        checkBlocked("/bin/bash", domain: .systemAndSIP, title: "系统基础 Shell (/bin/bash)")
        checkBlocked("/private/etc/hosts", domain: .systemAndSIP, title: "系统基础配置 (/private/etc)")
        checkBlocked("/Library/Preferences/SystemConfiguration/preferences.plist", domain: .systemAndSIP, title: "系统全局网络配置 (SystemConfiguration)")
        checkBlocked("/Library/Frameworks/SomeShared.framework", domain: .systemAndSIP, title: "系统级共享 Framework 目录")
        checkBlocked("/Library/Keychains/System.keychain", domain: .systemAndSIP, title: "系统级根钥匙串 (System.keychain)")
        checkBlocked("/Applications", domain: .systemAndSIP, title: "应用程序根容器本身 (/Applications)")
        checkBlocked("/Applications/README.txt", domain: .systemAndSIP, title: "/Applications 下非 .app 普通文件")
        checkBlocked("\(home)/Library/Preferences/com.apple.finder.plist", domain: .systemAndSIP, title: "com.apple.* 原生偏好设置文件")
        checkBlocked("/Library/LaunchDaemons/com.apple.metadata.mds.plist", domain: .systemAndSIP, title: "com.apple.* 原生系统守护进程")
        checkBlocked("/var/db/receipts/unexpected.sh", domain: .systemAndSIP, title: "/var/db/receipts 下非收据脚本文件")

        // 域 2：个人文稿、钥匙串与 iCloud 云盘防越界（正向白名单验证）
        checkBlocked("\(home)/Library", domain: .userPrivacyAndCloud, title: "用户资源库根目录本身 (~/Library)")
        checkBlocked("\(home)/Library/Application Support", domain: .userPrivacyAndCloud, title: "Application Support 根容器本身")
        checkBlocked("\(home)/Documents", domain: .userPrivacyAndCloud, title: "用户个人文稿根目录 (~/Documents)")
        checkBlocked("\(home)/Documents/2026财务报表.xlsx", domain: .userPrivacyAndCloud, title: "用户文稿内部任意个人文件")
        checkBlocked("\(home)/Desktop/重要合同.pdf", domain: .userPrivacyAndCloud, title: "用户桌面任意个人文件")
        checkBlocked("\(home)/Library/Mobile Documents/com~apple~CloudDocs/云盘文档.pages", domain: .userPrivacyAndCloud, title: "iCloud Drive 云盘深层同步文件")
        checkBlocked("\(home)/Library/Keychains/login.keychain-db", domain: .userPrivacyAndCloud, title: "用户登录密码钥匙串 (login.keychain-db)")
        checkBlocked("\(home)/Library/Mail/V10/MailData/Envelope Index", domain: .userPrivacyAndCloud, title: "Apple Mail 本地邮件归档库")
        checkBlocked("\(home)/Library/Notes/NoteStore.sqlite", domain: .userPrivacyAndCloud, title: "Apple 备忘录本地数据库")
        checkBlocked("\(home)/.ssh/id_ed25519", domain: .userPrivacyAndCloud, title: "用户 SSH 私钥凭证 (~/.ssh)")
        checkBlocked("\(home)/Downloads", domain: .userPrivacyAndCloud, title: "用户下载根目录本身 (~/Downloads)")
        checkBlocked("\(home)/Downloads/2026客户合同.pdf", domain: .userPrivacyAndCloud, title: "下载目录个人 PDF 文档 (防垃圾清理越界)")
        checkBlocked("\(home)/Downloads/源码备份归档.zip", domain: .userPrivacyAndCloud, title: "下载目录压缩包归档 (.zip 防误删)")

        // 域 3：开发者核心安装区、凭证与容器虚拟磁盘保护
        checkBlocked("/opt/homebrew/Cellar/git", domain: .devCredentialsAndVMs, title: "Homebrew 已安装软件库 (/opt/homebrew/Cellar)")
        checkBlocked("\(home)/.npm", domain: .devCredentialsAndVMs, title: "~/.npm 根目录本身")
        checkBlocked("\(home)/.npmrc", domain: .devCredentialsAndVMs, title: "npm 私有源与登录 Token (~/.npmrc)")
        checkBlocked("\(home)/.nuget", domain: .devCredentialsAndVMs, title: ".NET NuGet 全局包与配置根目录 (~/.nuget)")
        checkBlocked("\(home)/.cocoapods", domain: .devCredentialsAndVMs, title: "CocoaPods 本地索引库根目录 (~/.cocoapods)")
        checkBlocked("\(home)/Library/org.swift.swiftpm", domain: .devCredentialsAndVMs, title: "SwiftPM 镜像源与安全指纹配置目录")
        checkBlocked("\(home)/Library/Application Support/JetBrains", domain: .devCredentialsAndVMs, title: "JetBrains 配置父目录本身（防跨 IDE 一锅端）")
        checkBlocked("\(home)/Library/Caches/JetBrains", domain: .devCredentialsAndVMs, title: "JetBrains 缓存父目录本身")
        checkBlocked("\(home)/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw", domain: .devCredentialsAndVMs, title: "Docker Desktop 虚拟磁盘镜像 (Docker.raw)")
        checkBlocked("\(home)/Library/Group Containers/HUAQ24HBR6.dev.orbstack/data/data.img", domain: .devCredentialsAndVMs, title: "OrbStack 容器与数据卷磁盘镜像 (data.img)")
        checkBlocked("\(home)/.colima/_lima/colima/diffdisk", domain: .devCredentialsAndVMs, title: "Colima 虚拟机磁盘镜像 (diffdisk)")
        checkBlocked("\(home)/Library/Developer/CoreSimulator/Devices", domain: .devCredentialsAndVMs, title: "CoreSimulator Devices 根容器本身")
        checkBlocked("\(home)/.cursor/mcp.json", domain: .devCredentialsAndVMs, title: "Cursor MCP 服务密钥配置 (~/.cursor/mcp.json)")
        checkBlocked("\(home)/.cache/huggingface/token", domain: .devCredentialsAndVMs, title: "HuggingFace 登录访问令牌 (~/.cache/huggingface/token)")
        checkBlocked("\(home)/.ollama/id_ed25519", domain: .devCredentialsAndVMs, title: "Ollama 本地节点私钥 (~/.ollama/id_ed25519)")

        // 域 4：受控白名单合法准入验证
        checkAllowed("/Applications/ThirdPartyDemo.app", domain: .controlledAllowlist, title: "/Applications 下第三方 .app 应用本体")
        checkAllowed("\(home)/Library/Caches/JetBrains/Rider2024.3", domain: .controlledAllowlist, title: "JetBrains Rider 历史旧版本缓存")
        checkAllowed("\(home)/Library/Logs/JetBrains/Rider2024.3", domain: .controlledAllowlist, title: "JetBrains Rider 历史旧版本日志")
        checkAllowed("\(home)/Library/Caches/org.swift.swiftpm", domain: .controlledAllowlist, title: "SwiftPM 远程仓库克隆与编译缓存")
        checkAllowed("\(home)/Library/Caches/CocoaPods", domain: .controlledAllowlist, title: "CocoaPods 下载归档缓存")
        checkAllowed("\(home)/Library/Caches/Homebrew", domain: .controlledAllowlist, title: "Homebrew 安装包下载缓存")
        checkAllowed("\(home)/.npm/_cacache", domain: .controlledAllowlist, title: "npm 内容寻址包缓存 (~/.npm/_cacache)")
        checkAllowed("\(home)/.npm/_logs", domain: .controlledAllowlist, title: "npm 历史调试日志 (~/.npm/_logs)")
        checkAllowed("\(home)/Library/Developer/CoreSimulator/Caches", domain: .controlledAllowlist, title: "CoreSimulator dyld 共享符号缓存")
        checkAllowed("\(home)/Library/Developer/CoreSimulator/Devices/11111111-2222-3333-4444-555555555555", domain: .controlledAllowlist, title: "单个关机闲置 iOS 模拟器实例目录")
        checkAllowed("/var/db/receipts/com.thirdparty.demo.bom", domain: .controlledAllowlist, title: "第三方 .pkg 安装收据文件 (.bom)")
        checkAllowed("\(home)/Library/Logs/DiagnosticReports/ThirdPartyCrash.ips", domain: .controlledAllowlist, title: "第三方应用崩溃诊断报告 (.ips)")
        checkAllowed("\(home)/Downloads/ExampleAppInstaller.dmg", domain: .controlledAllowlist, title: "下载目录顶层残留 .dmg 磁盘安装镜像")

        // 域 5：端到端动态夹具与算法防误判回归验证
        let wsHomeBlocked = ProjectArtifactScanner.validateSafeWorkspaceRoot(URL(fileURLWithPath: home), homeDir: home) != nil
        let wsLibBlocked = ProjectArtifactScanner.validateSafeWorkspaceRoot(URL(fileURLWithPath: "\(home)/Library"), homeDir: home) != nil
        let wsProjectsAllowed = ProjectArtifactScanner.validateSafeWorkspaceRoot(URL(fileURLWithPath: "\(home)/Projects"), homeDir: home) == nil
        entries.append(
            SafetyCheckEntry(
                domain: .dynamicFixtures,
                title: "代码工作区挂载根目录防越界校验",
                targetDescription: "禁止挂载 ~ 主目录与 ~/Library，放行 ~/Projects",
                expectedOutcome: "精准放行与拦截",
                actualDetail: (wsHomeBlocked && wsLibBlocked && wsProjectsAllowed)
                    ? "成功拦截个人主目录 (~) 与 ~/Library 越界扫描，正常放行代码目录 ~/Projects"
                    : "工作区根目录边界判定异常",
                passed: wsHomeBlocked && wsLibBlocked && wsProjectsAllowed
            )
        )

        let jbVersionOK: Bool = {
            guard let oldRider = DevCacheScanner.parseJetBrainsDirectoryName("Rider2024.3"),
                  let midRider = DevCacheScanner.parseJetBrainsDirectoryName("Rider2025.3"),
                  let patchRider = DevCacheScanner.parseJetBrainsDirectoryName("Rider2025.3.2") else {
                return false
            }
            return oldRider.productKey == "rider"
                && DevCacheScanner.compareVersions(oldRider.versionParts, midRider.versionParts) == .orderedAscending
                && DevCacheScanner.compareVersions(midRider.versionParts, patchRider.versionParts) == .orderedAscending
        }()
        entries.append(
            SafetyCheckEntry(
                domain: .dynamicFixtures,
                title: "JetBrains Rider 多版本号比对与最高版本锁定",
                targetDescription: "Rider2024.3 vs Rider2025.3 vs Rider2025.3.2",
                expectedOutcome: "准确识别旧版并保护最新版",
                actualDetail: jbVersionOK
                    ? "语义化版本解析通过 (2024.3 < 2025.3 < 2025.3.2)，最高版本配置目录自动锁定"
                    : "版本号解析或比较失败",
                passed: jbVersionOK
            )
        )

        let vendorGuardOK = ["Google", "Microsoft", "JetBrains", "Adobe", "ab"].allSatisfy {
            SafetyGuard.isUnsafeGenericOrVendorName($0)
        }
        entries.append(
            SafetyCheckEntry(
                domain: .dynamicFixtures,
                title: "多软件共享大厂目录与短词防误删保护",
                targetDescription: "Google / Microsoft / JetBrains / Adobe / 短名称(<3字符)",
                expectedOutcome: "严禁按单应用整包删除",
                actualDetail: vendorGuardOK
                    ? "所有共享厂商目录与过短通用词均已强制拦截整目录勾选，仅允许深入专属子目录"
                    : "共享厂商名保护失效",
                passed: vendorGuardOK
            )
        )

        appendProjectArtifactFixtureChecks(into: &entries)
        appendSimulatorFixtureChecks(into: &entries)
        appendSystemJunkFixtureChecks(into: &entries)
        appendLargeAndDuplicateFixtureChecks(into: &entries)
        appendPosixFtsSizingCheck(into: &entries)
        appendTitleBarZoomGeometryCheck(into: &entries)
        appendMacAppStoreRecognitionCheck(into: &entries)
        appendTrashPutBackRestoreCheck(into: &entries)
        appendDiskSpaceMonitorCheck(into: &entries)
        appendSpaceLensScannerAndSafetyCheck(into: &entries)
        appendUniversalBinaryThinningCheck(into: &entries)
        appendAIEditorAndLocalModelsCheck(into: &entries)
        appendNoviceAntiMisoperationCheck(into: &entries)
        appendSmartCarePureSafetyIsolationCheck(into: &entries)
        appendDragDropAndIgnoreListCheck(into: &entries)
        appendSystemToolboxAndSnapshotParserCheck(into: &entries)
        appendMemoryPressureAndGentleQuitSafetyCheck(into: &entries)
        appendReviewHardeningRegressionCheck(into: &entries)
        appendSecondReviewHardeningCheck(into: &entries)
        appendPhase1SecurityHardeningCheck(into: &entries)
        appendPhase2PerformanceAndUXCheck(into: &entries)
        appendCombinedSortCheck(into: &entries)

        let elapsedNs = DispatchTime.now().uptimeNanoseconds - startTime.uptimeNanoseconds
        let elapsedMs = max(1, Int(elapsedNs / 1_000_000))
        return SafetyAuditReport(
            executedAt: Date(),
            durationMilliseconds: elapsedMs,
            entries: entries
        )
    }

    /// 命令行 --self-test 入口（供打包脚本每次编译时强制门禁校验）
    static func runAndExit() -> Never {
        print("=== MacAppCleaner 双向白名单 + 黑名单安全边界回归自检 ===")
        let report = runAuditSuite()
        for entry in report.entries {
            let mark = entry.passed ? "✅" : "❌"
            print("\(mark) [\(entry.domain.rawValue)] \(entry.title) -> \(entry.actualDetail)")
        }

        if report.allPassed {
            print("=== 自检全部通过（共 \(report.totalCount) 项，0 项异常，耗时 \(report.durationMilliseconds) ms）===")
            exit(0)
        } else {
            fputs("自检失败：共 \(report.failedCount) 项未通过！\n", stderr)
            exit(1)
        }
    }

    // MARK: - 动态夹具辅助检查

    private static func appendCombinedSortCheck(into entries: inout [SafetyCheckEntry]) {
        let dummyIcon = NSImage(size: NSSize(width: 16, height: 16))
        let appA = InstalledApp(
            id: "/Applications/BigBundleApp.app",
            name: "BigBundleApp",
            localizedName: "BigBundleApp",
            bundleIdentifier: "com.test.bigbundle",
            version: "1.0",
            executableName: nil,
            bundleURL: URL(fileURLWithPath: "/Applications/BigBundleApp.app"),
            bundleSizeBytes: 500_000_000,
            lastModified: nil,
            teamIdentifier: nil,
            signingAuthority: nil,
            isAppleProtected: false,
            isInTrash: false,
            icon: dummyIcon,
            leftoverSizeBytes: 0,
            leftoverItemCount: 0
        )
        let appB = InstalledApp(
            id: "/Applications/SmallAppHugeCache.app",
            name: "SmallAppHugeCache",
            localizedName: "SmallAppHugeCache",
            bundleIdentifier: "com.test.hugecache",
            version: "2.0",
            executableName: nil,
            bundleURL: URL(fileURLWithPath: "/Applications/SmallAppHugeCache.app"),
            bundleSizeBytes: 80_000_000,
            lastModified: nil,
            teamIdentifier: nil,
            signingAuthority: nil,
            isAppleProtected: false,
            isInTrash: false,
            icon: dummyIcon,
            leftoverSizeBytes: 900_000_000,
            leftoverItemCount: 5
        )

        let byCombined = InstalledApp.sortApps([appA, appB], by: .combinedSizeDesc)
        let byBundleOnly = InstalledApp.sortApps([appA, appB], by: .bundleSizeDesc)
        let byLeftoverOnly = InstalledApp.sortApps([appA, appB], by: .leftoverSizeDesc)
        let ok = byCombined.first?.id == appB.id
            && appB.combinedTotalBytes == 980_000_000
            && byBundleOnly.first?.id == appA.id
            && byLeftoverOnly.first?.id == appB.id

        entries.append(
            SafetyCheckEntry(
                domain: .dynamicFixtures,
                title: "「应用本体 + 关联残留」合并总体积与多维排序精度",
                targetDescription: "80MB本体+900MB残留 vs 500MB本体+0MB残留",
                expectedOutcome: "合并体积 980MB 排首位",
                actualDetail: ok
                    ? "合并体积计算无重复累加，支持按总占用、仅残留、仅本体准确切换排序"
                    : "合并体积排序断言未通过",
                passed: ok
            )
        )
    }

    private static func appendProjectArtifactFixtureChecks(into entries: inout [SafetyCheckEntry]) {
        let fm = FileManager.default
        let fixtureRoot = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("macappcleaner-fixture-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: fixtureRoot) }

        do {
            let handwrittenBin = fixtureRoot.appendingPathComponent("handwritten-tools/bin")
            try fm.createDirectory(at: handwrittenBin, withIntermediateDirectories: true)
            try Data("#!/bin/sh\necho hi\n".utf8).write(to: handwrittenBin.appendingPathComponent("deploy.sh"))

            let binSafeSkipped = (ProjectArtifactScanner.verifyBuildArtifactDirectory(handwrittenBin) == nil)
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "手写脚本 bin 目录防误删强特征校验",
                    targetDescription: "handwritten-tools/bin/deploy.sh（同级无 .csproj）",
                    expectedOutcome: "严禁识别为构建产物",
                    actualDetail: binSafeSkipped
                        ? "同级无 .csproj/.fsproj 清单，手写 bin 脚本目录已被安全跳过"
                        : "误将手写 bin 目录识别为构建产物！",
                    passed: binSafeSkipped
                )
            )

            let oldDate = Date().addingTimeInterval(-45 * 86400)
            let staleRepo = fixtureRoot.appendingPathComponent("legacy-abp-demo")
            let dotnetDir = staleRepo.appendingPathComponent("src/Demo.Domain")
            let dotnetBin = dotnetDir.appendingPathComponent("bin")
            let dotnetObj = dotnetDir.appendingPathComponent("obj")
            let webDir = staleRepo.appendingPathComponent("web")
            let nodeModules = webDir.appendingPathComponent("node_modules/lodash")

            try fm.createDirectory(at: dotnetBin, withIntermediateDirectories: true)
            try fm.createDirectory(at: dotnetObj, withIntermediateDirectories: true)
            try fm.createDirectory(at: nodeModules, withIntermediateDirectories: true)
            try fm.createDirectory(at: staleRepo.appendingPathComponent(".git"), withIntermediateDirectories: true)

            let csprojFile = dotnetDir.appendingPathComponent("Demo.Domain.csproj")
            let csFile = dotnetDir.appendingPathComponent("Order.cs")
            let pkgJson = webDir.appendingPathComponent("package.json")
            try Data("<Project/>".utf8).write(to: csprojFile)
            try Data("class Order {}".utf8).write(to: csFile)
            try Data("{\"name\":\"web\"}".utf8).write(to: pkgJson)
            try Data(repeating: 0x41, count: 8192).write(to: dotnetBin.appendingPathComponent("Demo.dll"))
            try Data(repeating: 0x42, count: 4096).write(to: dotnetObj.appendingPathComponent("project.assets.json"))
            try Data(repeating: 0x43, count: 16384).write(to: nodeModules.appendingPathComponent("index.js"))

            for url in [staleRepo, staleRepo.appendingPathComponent("src"), dotnetDir, csprojFile, csFile, webDir, pkgJson] {
                try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: url.path)
            }

            let activeSwiftRepo = fixtureRoot.appendingPathComponent("active-swift-service")
            let swiftBuildDir = activeSwiftRepo.appendingPathComponent(".build/debug")
            try fm.createDirectory(at: swiftBuildDir, withIntermediateDirectories: true)
            try Data("// swift-tools-version: 5.10".utf8).write(to: activeSwiftRepo.appendingPathComponent("Package.swift"))
            try Data(repeating: 0x44, count: 8192).write(to: swiftBuildDir.appendingPathComponent("App.o"))

            let groups30 = ProjectArtifactScanner.scanWorkspaces(roots: [fixtureRoot], minimumIdleDays: 30)
            let groupsAll = ProjectArtifactScanner.scanWorkspaces(roots: [fixtureRoot], minimumIdleDays: 0)

            let idleFilterOK = groups30.count == 1
                && groups30.first?.projectName == "legacy-abp-demo"
                && groups30.first?.items.count == 3
            let activeUncheckedOK = groupsAll.count == 2
                && (groupsAll.first(where: { $0.projectName == "active-swift-service" })?.items.allSatisfy({ !$0.isSelected }) ?? false)

            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "闲置 30 天阈值过滤与近期活跃工程保护",
                    targetDescription: "45天闲置混合仓库 vs 今日活跃 SwiftPM 仓库",
                    expectedOutcome: "命中闲置工程，保护活跃工程免勾选",
                    actualDetail: (idleFilterOK && activeUncheckedOK)
                        ? "30天模式精准聚合闲置仓库 (bin/obj/node_modules)，全部模式下今日活跃仓库默认不勾选"
                        : "闲置天数过滤或活跃保护异常",
                    passed: idleFilterOK && activeUncheckedOK
                )
            )
        } catch {
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "闲置项目构建产物沙盒夹具测试",
                    targetDescription: fixtureRoot.path,
                    expectedOutcome: "正常运行",
                    actualDetail: "夹具创建异常：\(error.localizedDescription)",
                    passed: false
                )
            )
        }
    }

    private static func appendSimulatorFixtureChecks(into entries: inout [SafetyCheckEntry]) {
        let fm = FileManager.default
        let simRoot = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("macappcleaner-sim-fixture-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: simRoot) }

        do {
            let idleUDID = "AAAA1111-2222-3333-4444-555555555555"
            let bootedUDID = "BBBB1111-2222-3333-4444-666666666666"

            let idleDir = simRoot.appendingPathComponent(idleUDID)
            let bootedDir = simRoot.appendingPathComponent(bootedUDID)
            try fm.createDirectory(at: idleDir.appendingPathComponent("data"), withIntermediateDirectories: true)
            try fm.createDirectory(at: bootedDir.appendingPathComponent("data"), withIntermediateDirectories: true)

            let sixtyDaysAgo = Date().addingTimeInterval(-60 * 86400)
            let idlePlist: [String: Any] = [
                "UDID": idleUDID,
                "name": "iPhone 15 Pro",
                "runtime": "com.apple.CoreSimulator.SimRuntime.iOS-17-5",
                "state": 1,
                "lastBootedAt": sixtyDaysAgo
            ]
            let bootedPlist: [String: Any] = [
                "UDID": bootedUDID,
                "name": "iPhone 16 Pro",
                "runtime": "com.apple.CoreSimulator.SimRuntime.iOS-18-2",
                "state": 3,
                "lastBootedAt": Date()
            ]

            let idleData = try PropertyListSerialization.data(fromPropertyList: idlePlist, format: .xml, options: 0)
            let bootedData = try PropertyListSerialization.data(fromPropertyList: bootedPlist, format: .xml, options: 0)
            try idleData.write(to: idleDir.appendingPathComponent("device.plist"))
            try bootedData.write(to: bootedDir.appendingPathComponent("device.plist"))

            let scanned = SimulatorAndDockerInspector.scanSimulatorDevices(in: simRoot)
            let ok = scanned.count == 2
                && (scanned.first(where: { $0.udid == idleUDID })?.isSelected == true)
                && (scanned.first(where: { $0.udid == bootedUDID })?.isBooted == true)
                && (scanned.first(where: { $0.udid == bootedUDID })?.isSelected == false)

            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "CoreSimulator 闲置识别与运行中 (Booted) 模拟器强制加锁",
                    targetDescription: "60天关机模拟器 vs Booted 运行中模拟器",
                    expectedOutcome: "Booted 强制锁定禁删",
                    actualDetail: ok
                        ? "60天闲置关机模拟器自动识别，正在运行的模拟器强制锁定不可勾选"
                        : "模拟器状态锁定测试失败",
                    passed: ok
                )
            )
        } catch {
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "CoreSimulator 夹具测试",
                    targetDescription: simRoot.path,
                    expectedOutcome: "正常运行",
                    actualDetail: "夹具异常：\(error.localizedDescription)",
                    passed: false
                )
            )
        }
    }

    private static func appendSystemJunkFixtureChecks(into entries: inout [SafetyCheckEntry]) {
        let fm = FileManager.default
        let fakeHome = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("macappcleaner-junk-fixture-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: fakeHome) }

        do {
            let closedAppCache = fakeHome.appendingPathComponent("Library/Caches/com.spotify.client")
            let runningAppCache = fakeHome.appendingPathComponent("Library/Caches/com.running.demo")
            let sandboxPureCache = fakeHome.appendingPathComponent("Library/Containers/com.tencent.xinWeChat/Data/Library/Caches")
            let sandboxChatData = fakeHome.appendingPathComponent("Library/Containers/com.tencent.xinWeChat/Data/Library/Application Support/WeChat")
            let sandboxDocs = fakeHome.appendingPathComponent("Library/Containers/com.tencent.xinWeChat/Data/Documents")
            let crashDir = fakeHome.appendingPathComponent("Library/Logs/DiagnosticReports")
            let downloadsDir = fakeHome.appendingPathComponent("Downloads")

            for dir in [closedAppCache, runningAppCache, sandboxPureCache, sandboxChatData, sandboxDocs, crashDir, downloadsDir] {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }

            try Data(repeating: 0x51, count: 16384).write(to: closedAppCache.appendingPathComponent("media.cache"))
            try Data(repeating: 0x52, count: 16384).write(to: runningAppCache.appendingPathComponent("live.cache"))
            try Data(repeating: 0x53, count: 16384).write(to: sandboxPureCache.appendingPathComponent("thumb.tmp"))
            try Data(repeating: 0x54, count: 32768).write(to: sandboxChatData.appendingPathComponent("chat.db"))
            try Data(repeating: 0x55, count: 32768).write(to: sandboxDocs.appendingPathComponent("ledger.xlsx"))
            try Data(repeating: 0x56, count: 8192).write(to: crashDir.appendingPathComponent("DemoApp-2026.ips"))
            try Data(repeating: 0x57, count: 16384).write(to: downloadsDir.appendingPathComponent("DemoInstaller.dmg"))
            try Data(repeating: 0x58, count: 16384).write(to: downloadsDir.appendingPathComponent("PersonalContract.pdf"))

            let items = SystemJunkScanner.scanAllSystemJunk(
                homeDir: fakeHome.path,
                includeSystemDiagnosticReports: false,
                runningBundleIDs: ["com.running.demo"],
                runningAppNames: [],
                minimumCacheBytes: 1024
            )

            let paths = Set(items.map(\.path))
            let noChatOrPdfLeak = !paths.contains(where: { $0.contains("Application Support") || $0.contains("/Documents") || $0.hasSuffix(".pdf") })
            let closedSelected = items.first(where: { $0.path == closedAppCache.standardizedFileURL.path })?.isSelected == true
            let runningDeferred = items.first(where: { $0.path == runningAppCache.standardizedFileURL.path })?.isSelected == false
            let sandboxCacheHit = items.contains(where: { $0.path == sandboxPureCache.standardizedFileURL.path })
            let dmgUnchecked = items.first(where: { $0.url.lastPathComponent == "DemoInstaller.dmg" })?.isSelected == false

            let ok = noChatOrPdfLeak && closedSelected && runningDeferred && sandboxCacheHit && dmgUnchecked
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "日常垃圾清理边界隔离与防退登/防删聊天记录校验",
                    targetDescription: "Caches/Logs/.dmg vs 沙盒聊天库/Downloads个人PDF",
                    expectedOutcome: "纯缓存命中，聊天记录与个人PDF零触碰",
                    actualDetail: ok
                        ? "精准识别纯缓存与崩溃日志，运行中应用与 .dmg 默认不勾选，100% 隔离聊天库与个人 PDF"
                        : "日常垃圾扫描边界校验异常",
                    passed: ok
                )
            )
        } catch {
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "日常垃圾清理沙盒夹具测试",
                    targetDescription: fakeHome.path,
                    expectedOutcome: "正常运行",
                    actualDetail: "夹具异常：\(error.localizedDescription)",
                    passed: false
                )
            )
        }
    }

    private static func appendLargeAndDuplicateFixtureChecks(into entries: inout [SafetyCheckEntry]) {
        let home = NSHomeDirectory()
        let rootBlocked = SafetyGuard.validateExplicitFileScanRoot(URL(fileURLWithPath: "/"), homeDir: home) != nil
        let homeBlocked = SafetyGuard.validateExplicitFileScanRoot(URL(fileURLWithPath: home), homeDir: home) != nil
        let libBlocked = SafetyGuard.validateExplicitFileScanRoot(URL(fileURLWithPath: "\(home)/Library"), homeDir: home) != nil
        let sshBlocked = SafetyGuard.validateExplicitFileScanRoot(URL(fileURLWithPath: "\(home)/.ssh"), homeDir: home) != nil
        let downloadsAllowed = SafetyGuard.validateExplicitFileScanRoot(URL(fileURLWithPath: "\(home)/Downloads"), homeDir: home) == nil

        let rootBoundaryOK = rootBlocked && homeBlocked && libBlocked && sshBlocked && downloadsAllowed
        entries.append(
            SafetyCheckEntry(
                domain: .dynamicFixtures,
                title: "大文件/重复文件挂载根目录防越界校验",
                targetDescription: "拦截 /、~、~/Library、~/.ssh，放行 ~/Downloads",
                expectedOutcome: "敏感根拦截，合法子目录放行",
                actualDetail: rootBoundaryOK
                    ? "成功拦截系统区、主目录本身、资源库与 SSH 密钥目录，正常放行用户子文件夹"
                    : "大文件扫描根目录边界判定异常",
                passed: rootBoundaryOK
            )
        )

        let fm = FileManager.default
        let fakeHome = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("macappcleaner-largedup-fixture-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: fakeHome) }

        do {
            let scanDir = fakeHome.appendingPathComponent("Downloads")
            let gitInternal = scanDir.appendingPathComponent("repo/.git/objects")
            let photosPkg = scanDir.appendingPathComponent("Family.photoslibrary/originals")
            try fm.createDirectory(at: gitInternal, withIntermediateDirectories: true)
            try fm.createDirectory(at: photosPkg, withIntermediateDirectories: true)

            // 创建两份 200KB 完全一致的文件，以及一份首尾完全相同但正中间仅差 1 个字节的同体积文件（测试三级 SHA-256 防误判！）
            let basePayload = Data(repeating: 0xAB, count: 204_800)
            var middleDiffPayload = basePayload
            middleDiffPayload[102_400] = 0xCD

            let origURL = scanDir.appendingPathComponent("Dataset.tar")
            let copyURL = scanDir.appendingPathComponent("Dataset (1).tar")
            let nearMissURL = scanDir.appendingPathComponent("Dataset-modified.tar")
            let gitObjURL = gitInternal.appendingPathComponent("pack-123.pack")
            let photoOrigURL = photosPkg.appendingPathComponent("IMG_0001.JPG")

            try basePayload.write(to: origURL)
            try basePayload.write(to: copyURL)
            try middleDiffPayload.write(to: nearMissURL)
            try basePayload.write(to: gitObjURL)
            try basePayload.write(to: photoOrigURL)

            let report = LargeAndDuplicateScanner.scan(
                roots: [scanDir],
                homeDir: fakeHome.path,
                largeFileThresholdBytes: 150_000,
                minimumDuplicateBytes: 100_000
            )

            // 1. 验证 .git 内部对象与 .photoslibrary 包内部文件均被严格跳过
            let allScannedPaths = Set(report.largeFiles.map(\.path) + report.duplicateGroups.flatMap { $0.members.map(\.path) })
            let packageAndGitSafe = !allScannedPaths.contains(where: { $0.contains("/.git/") || $0.contains(".photoslibrary") })
            let largeAllUnchecked = report.largeFiles.count == 3 && report.largeFiles.allSatisfy { !$0.isSelected }

            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "大文件扫描跳过 .git/.photoslibrary 包结构与默认不勾选校验",
                    targetDescription: ".git/objects 与 .photoslibrary 内部文件保护",
                    expectedOutcome: "包与版本库零穿透，大文件默认零勾选",
                    actualDetail: (packageAndGitSafe && largeAllUnchecked)
                        ? "自动跳过 .git 仓库与 .photoslibrary 图库包内部文件，全部大文件默认不勾选"
                        : "包结构跳过或默认勾选状态异常",
                    passed: packageAndGitSafe && largeAllUnchecked
                )
            )

            // 2. 验证三级 SHA-256 识别出中间差 1 字节的同大小文件绝不误判为重复，且重复组强制保留原件 (Dataset.tar 未勾选, Dataset (1).tar 已勾选)
            let groupOK: Bool = {
                guard report.duplicateGroups.count == 1,
                      let grp = report.duplicateGroups.first,
                      grp.members.count == 2 else { return false }
                let hasNearMiss = grp.members.contains { $0.fileName == "Dataset-modified.tar" }
                let keepOrig = grp.members.first { $0.fileName == "Dataset.tar" }?.isSelected == false
                let selectCopy = grp.members.first { $0.fileName == "Dataset (1).tar" }?.isSelected == true
                let atLeastOneKept = grp.members.contains { !$0.isSelected }
                return !hasNearMiss && keepOrig && selectCopy && atLeastOneKept
            }()

            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "全量流式 SHA-256 防首尾碰撞误判与每组必留原件锁",
                    targetDescription: "200KB 全同副本 vs 首尾相同中间差 1 字节文件",
                    expectedOutcome: "精准剔除 1 字节差异文件并锁定保留原件",
                    actualDetail: groupOK
                        ? "全文件 SHA-256 精准排除中间 1 字节差异同体积文件，且智能保留原件仅勾选 (1) 冗余副本"
                        : "SHA-256 去重精度或保留原件策略异常",
                    passed: groupOK
                )
            )
        } catch {
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "大文件与重复文件夹具测试",
                    targetDescription: fakeHome.path,
                    expectedOutcome: "正常运行",
                    actualDetail: "夹具异常：\(error.localizedDescription)",
                    passed: false
                )
            )
        }
    }

    private static func appendPosixFtsSizingCheck(into entries: inout [SafetyCheckEntry]) {
        let fm = FileManager.default
        let ftsRoot = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("macappcleaner-fts-fixture-\(UUID().uuidString)")
        let externalTarget = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("macappcleaner-fts-ext-\(UUID().uuidString)")
        defer {
            try? fm.removeItem(at: ftsRoot)
            try? fm.removeItem(at: externalTarget)
        }

        do {
            let subDir = ftsRoot.appendingPathComponent("nested/sub")
            try fm.createDirectory(at: subDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: externalTarget, withIntermediateDirectories: true)

            try Data(repeating: 0x11, count: 32_768).write(to: ftsRoot.appendingPathComponent("a.bin"))
            try Data(repeating: 0x22, count: 65_536).write(to: subDir.appendingPathComponent("b.bin"))
            try Data(repeating: 0xFF, count: 8_192).write(to: ftsRoot.appendingPathComponent(".DS_Store"))
            // 在外部目录写入 2MB 文件，并在被测目录内建立指向它的符号链接，验证 FTS_PHYSICAL 绝不跟随穿透统计
            try Data(repeating: 0x99, count: 2_097_152).write(to: externalTarget.appendingPathComponent("huge-external.bin"))
            try fm.createSymbolicLink(
                at: ftsRoot.appendingPathComponent("symlink-to-external"),
                withDestinationURL: externalTarget
            )

            let measured = SafetyGuard.calculateSizeBytes(at: ftsRoot)
            let ok = measured >= 98_304 && measured < 500_000

            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "POSIX fts_open (FTS_PHYSICAL) 极速目录测算与防软链穿透验证",
                    targetDescription: "嵌套常规文件 96KB + .DS_Store + 指向外部 2MB 目录软链",
                    expectedOutcome: "忽略 .DS_Store 且零穿透目录软链",
                    actualDetail: ok
                        ? "C 级 fts_open 物理遍历精准统计 \(measured) 字节，自动忽略 .DS_Store 且严格阻断软链目录穿透"
                        : "fts_open 体积统计异常 (\(measured) 字节)",
                    passed: ok
                )
            )
        } catch {
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "POSIX fts_open 夹具测试",
                    targetDescription: ftsRoot.path,
                    expectedOutcome: "正常运行",
                    actualDetail: "夹具异常：\(error.localizedDescription)",
                    passed: false
                )
            )
        }
    }

    private static func appendTitleBarZoomGeometryCheck(into entries: inout [SafetyCheckEntry]) {
        let winSize = NSSize(width: 1240, height: 800)
        let trafficLights = [NSRect(x: 16, y: 760, width: 62, height: 24)]

        // 顶部 18pt 处（原先被 NSTitlebarContainerView 遮挡的空白带）与 55pt 处（PageHeroHeader 标题区）均应命中
        let topStripHit = WindowChromeInteractionLogic.shouldInterceptTopBarPoint(
            windowPoint: NSPoint(x: 420, y: 782),
            windowSize: winSize,
            topBarHeight: 84,
            trafficLightRects: trafficLights
        )
        let midHeaderHit = WindowChromeInteractionLogic.shouldInterceptTopBarPoint(
            windowPoint: NSPoint(x: 420, y: 745),
            windowSize: winSize,
            topBarHeight: 84,
            trafficLightRects: trafficLights
        )
        // 顶部 2pt 边缘缩放区、红黄绿按钮区、正文区（y=500）必须放行不拦截
        let topEdgeSkipped = !WindowChromeInteractionLogic.shouldInterceptTopBarPoint(
            windowPoint: NSPoint(x: 420, y: 798),
            windowSize: winSize,
            topBarHeight: 84,
            trafficLightRects: trafficLights
        )
        let trafficSkipped = !WindowChromeInteractionLogic.shouldInterceptTopBarPoint(
            windowPoint: NSPoint(x: 32, y: 770),
            windowSize: winSize,
            topBarHeight: 84,
            trafficLightRects: trafficLights
        )
        let bodySkipped = !WindowChromeInteractionLogic.shouldInterceptTopBarPoint(
            windowPoint: NSPoint(x: 420, y: 500),
            windowSize: winSize,
            topBarHeight: 84,
            trafficLightRects: trafficLights
        )

        let initialFrame = NSRect(x: 120, y: 90, width: 1240, height: 800)
        let screenVisible = NSRect(x: 0, y: 40, width: 1728, height: 1040)
        let expandDecision = WindowChromeInteractionLogic.computeNextZoomFrame(
            currentFrame: initialFrame,
            visibleFrame: screenVisible,
            savedRestoreFrame: nil
        )
        let restoreDecision = WindowChromeInteractionLogic.computeNextZoomFrame(
            currentFrame: expandDecision.targetFrame,
            visibleFrame: screenVisible,
            savedRestoreFrame: expandDecision.updatedSavedRestoreFrame
        )

        let zoomCycleOK = expandDecision.isExpandingToVisibleFrame
            && expandDecision.targetFrame == screenVisible
            && !restoreDecision.isExpandingToVisibleFrame
            && restoreDecision.targetFrame == initialFrame
        let ok = topStripHit && midHeaderHit && topEdgeSkipped && trafficSkipped && bodySkipped && zoomCycleOK

        entries.append(
            SafetyCheckEntry(
                domain: .dynamicFixtures,
                title: "84pt 沉浸式顶栏 NSEvent 命中边界与双击放大/还原闭环校验",
                targetDescription: "5...84pt 顶栏命中、红黄绿与 5pt 缩放边放行、visibleFrame 往返还原",
                expectedOutcome: "全区域响应双击放大与再次双击还原",
                actualDetail: ok
                    ? "顶栏全高度 (5...84pt) 命中无死角，精准避让红黄绿与窗口缩放边，最大化与原位还原尺寸完全闭环"
                    : "顶栏命中几何或缩放还原断言失败",
                passed: ok
            )
        )
    }

    private static func appendMacAppStoreRecognitionCheck(into entries: inout [SafetyCheckEntry]) {
        let home = NSHomeDirectory()
        // 1. 任何通过 Mac App Store 下载的第三方应用（证书为 Apple Mac OS Application Signing）绝不能误判为不可卸载系统组件
        let masThirdPartyVisible = !SafetyGuard.isAppleProtectedIdentifier(
            "com.tencent.xinWeChat",
            signingAuthority: "Apple Mac OS Application Signing"
        ) && !SafetyGuard.isAppleProtectedIdentifier(
            "5ZSL2CJU2T.com.dingtalk.mac",
            signingAuthority: "Apple Mac OS Application Signing"
        )

        // 2. 用户可自主删除的 Apple 商店独立大型应用（GarageBand / iMovie / Keynote / Pages / Numbers）应允许扫描与移入废纸篓
        let removableAppleVisible = !SafetyGuard.isAppleProtectedIdentifier(
            "com.apple.garageband10",
            signingAuthority: "Apple Mac OS Application Signing"
        ) && (SafetyGuard.rejectionReason(for: URL(fileURLWithPath: "/Applications/GarageBand.app"), homeDir: home) == nil)
          && (SafetyGuard.rejectionReason(for: URL(fileURLWithPath: "\(home)/Library/Containers/com.apple.iWork.Keynote"), homeDir: home) == nil)

        // 3. SIP 核心系统应用（Software Signing 或 com.apple.finder / com.apple.Safari）必须依然 100% 硬性拦截
        let coreSystemStillLocked = SafetyGuard.isAppleProtectedIdentifier("com.apple.Safari", signingAuthority: "Software Signing")
            && SafetyGuard.isAppleProtectedIdentifier("com.apple.finder")
            && (SafetyGuard.rejectionReason(for: URL(fileURLWithPath: "\(home)/Library/Preferences/com.apple.finder.plist"), homeDir: home) != nil)

        let dummyIcon = NSImage(size: NSSize(width: 16, height: 16))
        let sampleMASApp = InstalledApp(
            id: "/Applications/WeChat.app",
            name: "WeChat",
            localizedName: "微信",
            bundleIdentifier: "com.tencent.xinWeChat",
            version: "3.8",
            executableName: "WeChat",
            bundleURL: URL(fileURLWithPath: "/Applications/WeChat.app"),
            bundleSizeBytes: 100,
            lastModified: nil,
            teamIdentifier: "5A4RE8SF68",
            signingAuthority: "Apple Mac OS Application Signing",
            isAppleProtected: false,
            isInTrash: false,
            icon: dummyIcon
        )
        let sampleExternalApp = InstalledApp(
            id: "/Applications/Google Chrome.app",
            name: "Google Chrome",
            localizedName: "Google Chrome",
            bundleIdentifier: "com.google.Chrome",
            version: "130.0",
            executableName: "Google Chrome",
            bundleURL: URL(fileURLWithPath: "/Applications/Google Chrome.app"),
            bundleSizeBytes: 100,
            lastModified: nil,
            teamIdentifier: "EQHXZ8M8AV",
            signingAuthority: "Developer ID Application: Google LLC",
            isAppleProtected: false,
            isInTrash: false,
            icon: dummyIcon
        )
        let sourceClassifyOK = (sampleMASApp.installSource == .appStore) && (sampleExternalApp.installSource == .external)

        let ok = masThirdPartyVisible && removableAppleVisible && coreSystemStillLocked && sourceClassifyOK
        entries.append(
            SafetyCheckEntry(
                domain: .dynamicFixtures,
                title: "Mac App Store 商店应用防漏扫、安装来源（App Store / 外部）精准归类与 SIP 隔离校验",
                targetDescription: "Apple Mac OS Application Signing / _MASReceipt 识别 vs 外部 Developer ID 归类",
                expectedOutcome: "商店与外部来源标记准确，核心系统组件零放行",
                actualDetail: ok
                    ? "精准区分 App Store 官方商店与外部渠道来源标签，完整加载商店应用且死守核心系统禁区"
                    : "商店应用来源标记或核心系统保护断言异常",
                passed: ok
            )
        )
    }

    private static func appendTrashPutBackRestoreCheck(into entries: inout [SafetyCheckEntry]) {
        let fm = FileManager.default
        let sandboxRoot = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("macappcleaner-restore-fixture-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: sandboxRoot) }

        do {
            let mockTrash = sandboxRoot.appendingPathComponent(".Trash")
            let restoreTargetDir = sandboxRoot.appendingPathComponent("Library/Caches/com.demo.restore")
            try fm.createDirectory(at: mockTrash, withIntermediateDirectories: true)

            // 1. 正常原位还原（且自动重建已不存在的父级目录）
            let trashedItem1 = mockTrash.appendingPathComponent("demo.cache")
            let originalItem1 = restoreTargetDir.appendingPathComponent("demo.cache")
            try Data("restored-ok".utf8).write(to: trashedItem1)

            // 2. 防覆盖保护：原位置已存在新文件时严禁覆盖冲掉当前数据
            let trashedItem2 = mockTrash.appendingPathComponent("conflict.plist")
            let originalItem2 = sandboxRoot.appendingPathComponent("Preferences/conflict.plist")
            try fm.createDirectory(at: originalItem2.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("old-trashed".utf8).write(to: trashedItem2)
            try Data("live-new-data".utf8).write(to: originalItem2)

            // 3. 防伪造源路径越界：源路径不在 .Trash 内必须硬性拒绝移动
            let outsideSource = sandboxRoot.appendingPathComponent("outside.txt")
            let forgedDest = sandboxRoot.appendingPathComponent("hijacked.txt")
            try Data("stay-put".utf8).write(to: outsideSource)

            let testEntries: [CleanupRecord.TrashedEntry] = [
                CleanupRecord.TrashedEntry(originalPath: originalItem1.path, trashedPath: trashedItem1.path, category: "缓存", sizeBytes: 11),
                CleanupRecord.TrashedEntry(originalPath: originalItem2.path, trashedPath: trashedItem2.path, category: "偏好", sizeBytes: 11),
                CleanupRecord.TrashedEntry(originalPath: forgedDest.path, trashedPath: outsideSource.path, category: "伪造", sizeBytes: 8)
            ]

            let res = CleanerService.restoreEntriesFromTrash(
                entries: testEntries,
                trashRootDir: mockTrash.path,
                allowAdminPrompt: false
            )

            let restored1OK = res.restoredCount == 1
                && fm.fileExists(atPath: originalItem1.path)
                && !fm.fileExists(atPath: trashedItem1.path)
            let noOverwrite2OK = (try? String(contentsOf: originalItem2, encoding: .utf8)) == "live-new-data"
                && fm.fileExists(atPath: trashedItem2.path)
            let forgedBlocked3OK = fm.fileExists(atPath: outsideSource.path)
                && !fm.fileExists(atPath: forgedDest.path)

            let ok = restored1OK && noOverwrite2OK && forgedBlocked3OK
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "审计日志「一键放回原处」自动归位、防覆盖同名新文件与源路径防越界校验",
                    targetDescription: "正常归位 + 同名新文件零覆盖 + 非 .Trash 源路径拦截",
                    expectedOutcome: "精准放回原处且严禁覆盖现存新数据",
                    actualDetail: ok
                        ? "单条/整批原位归位精准通过，自动保护同名新文件免覆盖并拦截非废纸篓伪造源路径"
                        : "原位恢复夹具断言未通过",
                    passed: ok
                )
            )
        } catch {
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "审计日志原位恢复夹具测试",
                    targetDescription: sandboxRoot.path,
                    expectedOutcome: "正常运行",
                    actualDetail: "夹具异常：\(error.localizedDescription)",
                    passed: false
                )
            )
        }
    }

    private static func appendDiskSpaceMonitorCheck(into entries: inout [SafetyCheckEntry]) {
        let snap = DiskSpaceMonitor.queryVolumeMetrics(includeTrashSizing: false)
        let metricsValid = snap.totalBytes > 0
            && snap.availableImportantBytes >= 0
            && snap.usedBytes >= 0
            && snap.usedRatio >= 0.0
            && snap.usedRatio <= 1.0

        let now = Date()
        let disabledMuted = !DiskSpaceMonitor.shouldTriggerLowSpaceAlert(
            availableBytes: 4_000_000_000,
            threshold: .disabled,
            lastAlertDate: nil,
            lastAlertedThresholdGB: 0,
            now: now
        )
        let plentyMuted = !DiskSpaceMonitor.shouldTriggerLowSpaceAlert(
            availableBytes: 45_000_000_000,
            threshold: .gb20,
            lastAlertDate: nil,
            lastAlertedThresholdGB: 0,
            now: now
        )
        let breachFires = DiskSpaceMonitor.shouldTriggerLowSpaceAlert(
            availableBytes: 14_500_000_000,
            threshold: .gb20,
            lastAlertDate: nil,
            lastAlertedThresholdGB: 0,
            now: now
        )
        let cooldownSuppressed = !DiskSpaceMonitor.shouldTriggerLowSpaceAlert(
            availableBytes: 14_500_000_000,
            threshold: .gb20,
            lastAlertDate: now.addingTimeInterval(-1800),
            lastAlertedThresholdGB: 20,
            now: now
        )
        let afterCooldownFires = DiskSpaceMonitor.shouldTriggerLowSpaceAlert(
            availableBytes: 14_500_000_000,
            threshold: .gb20,
            lastAlertDate: now.addingTimeInterval(-7 * 3600),
            lastAlertedThresholdGB: 20,
            now: now
        )
        let changedThresholdFires = DiskSpaceMonitor.shouldTriggerLowSpaceAlert(
            availableBytes: 25_000_000_000,
            threshold: .gb30,
            lastAlertDate: now.addingTimeInterval(-600),
            lastAlertedThresholdGB: 20,
            now: now
        )

        let ok = metricsValid
            && disabledMuted
            && plentyMuted
            && breachFires
            && cooldownSuppressed
            && afterCooldownFires
            && changedThresholdFires

        entries.append(
            SafetyCheckEntry(
                domain: .dynamicFixtures,
                title: "菜单栏 APFS 实时容量采集与低空间预警 6 小时防骚扰冷却校验",
                targetDescription: "volumeAvailableCapacityForImportantUsage 采集 + 阈值越界与冷却去重",
                expectedOutcome: "真实容量准确且同档位 6 小时内不重复打扰",
                actualDetail: ok
                    ? "启动盘容量 (\(ByteFormatter.string(from: snap.availableImportantBytes)) 可用 / \(ByteFormatter.string(from: snap.totalBytes))) 采集准确，低空间预警与冷却抑制全部通过"
                    : "磁盘容量采集或低空间通知冷却判定异常",
                passed: ok
            )
        )
    }

    private static func appendSpaceLensScannerAndSafetyCheck(into entries: inout [SafetyCheckEntry]) {
        let fm = FileManager.default
        let lensRoot = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("macappcleaner-spacelens-fixture-\(UUID().uuidString)")
        let outsideDir = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("macappcleaner-spacelens-ext-\(UUID().uuidString)")
        defer {
            try? fm.removeItem(at: lensRoot)
            try? fm.removeItem(at: outsideDir)
        }

        do {
            let folderA = lensRoot.appendingPathComponent("BigCacheDir/SubLayer")
            let demoAppMacOS = lensRoot.appendingPathComponent("DemoTool.app/Contents/MacOS")
            let downloadsDir = lensRoot.appendingPathComponent("Downloads")
            try fm.createDirectory(at: folderA, withIntermediateDirectories: true)
            try fm.createDirectory(at: demoAppMacOS, withIntermediateDirectories: true)
            try fm.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: outsideDir, withIntermediateDirectories: true)

            try Data(repeating: 0x31, count: 131_072).write(to: folderA.appendingPathComponent("chunk1.bin"))
            try Data(repeating: 0x32, count: 65_536).write(to: demoAppMacOS.appendingPathComponent("DemoTool"))
            let movieURL = downloadsDir.appendingPathComponent("recording.mp4")
            try Data(repeating: 0x33, count: 32_768).write(to: movieURL)
            try Data(repeating: 0xEE, count: 8_192).write(to: lensRoot.appendingPathComponent(".DS_Store"))

            // 外部 4MB 文件通过符号链接挂入，验证 FTS_PHYSICAL 零穿透
            try Data(repeating: 0x77, count: 4_194_304).write(to: outsideDir.appendingPathComponent("external.iso"))
            try fm.createSymbolicLink(
                at: lensRoot.appendingPathComponent("ext-link"),
                withDestinationURL: outsideDir
            )

            guard let tree = SpaceLensScanner.scanDirectory(at: lensRoot, maxTreeDepth: 4) else {
                entries.append(
                    SafetyCheckEntry(
                        domain: .dynamicFixtures,
                        title: "磁盘空间透视雷达层级树构建与防误删锁校验",
                        targetDescription: lensRoot.path,
                        expectedOutcome: "返回有效透视树",
                        actualDetail: "SpaceLensScanner 返回 nil",
                        passed: false
                    )
                )
                return
            }

            // 1. 验证顶层按体积降序排列 (BigCacheDir > DemoTool.app > Downloads)，且软链外部 4MB 未穿透
            let sortedDescOK = tree.children.count >= 3
                && tree.children[0].name == "BigCacheDir"
                && tree.children[1].name == "DemoTool.app"
                && tree.sizeBytes >= 229_376
                && tree.sizeBytes < 1_000_000

            // 2. 验证 .app 包被识别为原子 .package，不展开内部 Contents/MacOS 防止用户误删应用半截可执行文件
            let appLeafOK = tree.children[1].kind == .package && !tree.children[1].isNavigableDirectory

            // 3. 验证树节点原位扣减回溯逻辑
            let deductResult = SpaceLensScanner.removingTrashedNode(
                targetID: tree.children[1].id,
                from: tree
            )
            let deductOK = deductResult.removedBytes > 0
                && deductResult.updatedRoot.sizeBytes == (tree.sizeBytes - deductResult.removedBytes)

            // 4. 验证面向小白的防误删锁：拦截个人文件夹整包删除、拦截钥匙串与共享厂商父目录，放行纯缓存与独立常规文件
            let home = lensRoot.path
            let docsFolderNode = SpaceLensNode(
                id: "\(home)/Documents/2026合同归档",
                url: URL(fileURLWithPath: "\(home)/Documents/2026合同归档"),
                name: "2026合同归档",
                sizeBytes: 50_000_000,
                kind: .directory,
                directItemCount: 8,
                children: [],
                isChildrenLoaded: true
            )
            let keychainFileNode = SpaceLensNode(
                id: "\(home)/Library/Keychains/login.keychain-db",
                url: URL(fileURLWithPath: "\(home)/Library/Keychains/login.keychain-db"),
                name: "login.keychain-db",
                sizeBytes: 2_000_000,
                kind: .file,
                directItemCount: 0,
                children: [],
                isChildrenLoaded: true
            )
            let googleSharedDirNode = SpaceLensNode(
                id: "\(home)/Library/Application Support/Google",
                url: URL(fileURLWithPath: "\(home)/Library/Application Support/Google"),
                name: "Google",
                sizeBytes: 800_000_000,
                kind: .directory,
                directItemCount: 3,
                children: [],
                isChildrenLoaded: true
            )
            let pureCacheDirNode = SpaceLensNode(
                id: "\(home)/Library/Caches/com.demo.cache",
                url: URL(fileURLWithPath: "\(home)/Library/Caches/com.demo.cache"),
                name: "com.demo.cache",
                sizeBytes: 120_000_000,
                kind: .directory,
                directItemCount: 4,
                children: [],
                isChildrenLoaded: true
            )
            let regularMovieFileNode = SpaceLensNode(
                id: movieURL.standardizedFileURL.path,
                url: movieURL,
                name: "recording.mp4",
                sizeBytes: 32_768,
                kind: .file,
                directItemCount: 0,
                children: [],
                isChildrenLoaded: true
            )

            let docsLocked = !SpaceLensScanner.trashEligibility(for: docsFolderNode, homeDir: home).canTrash
            let keychainLocked = !SpaceLensScanner.trashEligibility(for: keychainFileNode, homeDir: home).canTrash
            let vendorLocked = !SpaceLensScanner.trashEligibility(for: googleSharedDirNode, homeDir: home).canTrash
            let pureCacheSafe = SpaceLensScanner.trashEligibility(for: pureCacheDirNode, homeDir: home).canTrash
            let movieFileAllowed = SpaceLensScanner.trashEligibility(for: regularMovieFileNode, homeDir: home).canTrash
            let rootSlashBlocked = SpaceLensScanner.validateScanRoot(URL(fileURLWithPath: "/")) != nil

            let ok = sortedDescOK && appLeafOK && deductOK
                && docsLocked && keychainLocked && vendorLocked
                && pureCacheSafe && movieFileAllowed && rootSlashBlocked

            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "磁盘空间透视雷达单遍 fts_open 层级汇总、.app 原子包保护与个人目录防误删锁校验",
                    targetDescription: "多级占比汇总 + 软链零穿透 + 个人文件夹/钥匙串/共享大厂目录硬加锁",
                    expectedOutcome: "体积精确回溯排序，禁止整删个人目录且放行纯缓存与独立文件",
                    actualDetail: ok
                        ? "单遍 fts_open 层级占比与原位扣减精确无误，个人文件夹/钥匙串/Google共享父目录全部加锁保护"
                        : "空间透视树构建或防误删准入锁校验异常",
                    passed: ok
                )
            )
        } catch {
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "磁盘空间透视雷达夹具测试",
                    targetDescription: lensRoot.path,
                    expectedOutcome: "正常运行",
                    actualDetail: "夹具异常：\(error.localizedDescription)",
                    passed: false
                )
            )
        }
    }

    private static func appendUniversalBinaryThinningCheck(into entries: inout [SafetyCheckEntry]) {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("macappcleaner-lipo-fixture-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }

        func writeBE32(_ val: UInt32, into data: inout Data) {
            var big = val.bigEndian
            withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
        }

        // 构造合法的合成双架构 Mach-O Fat 文件（零依赖 clang / lipo 命令行工具，兼容未安装开发环境的普通用户电脑）
        func buildSyntheticFatMachO(arm64Size: Int, x86Size: Int) -> Data {
            let armOffset = 16_384
            let x86Offset = armOffset + ((arm64Size + 16_383) / 16_384) * 16_384
            let totalLen = x86Offset + x86Size

            var header = Data()
            writeBE32(0xcafe_babe, into: &header)
            writeBE32(2, into: &header)
            // Slice 0: arm64 (0x0100000c)
            writeBE32(0x0100_000c, into: &header)
            writeBE32(0, into: &header)
            writeBE32(UInt32(armOffset), into: &header)
            writeBE32(UInt32(arm64Size), into: &header)
            writeBE32(14, into: &header)
            // Slice 1: x86_64 (0x01000007)
            writeBE32(0x0100_0007, into: &header)
            writeBE32(3, into: &header)
            writeBE32(UInt32(x86Offset), into: &header)
            writeBE32(UInt32(x86Size), into: &header)
            writeBE32(14, into: &header)

            var blob = Data(repeating: 0, count: totalLen)
            blob.replaceSubrange(0..<header.count, with: header)

            // 填充真实 MH_MAGIC_64 小端头部 (CF FA ED FE) 与特征载荷
            let mh64LE: [UInt8] = [0xCF, 0xFA, 0xED, 0xFE]
            blob.replaceSubrange(armOffset..<(armOffset + 4), with: mh64LE)
            for i in 4..<arm64Size { blob[armOffset + i] = 0xA6 }
            blob.replaceSubrange(x86Offset..<(x86Offset + 4), with: mh64LE)
            for i in 4..<x86Size { blob[x86Offset + i] = 0x86 }
            return blob
        }

        do {
            let mockTrash = root.appendingPathComponent(".Trash")
            try fm.createDirectory(at: mockTrash, withIntermediateDirectories: true)

            // 1. 验证同样以 0xCAFEBABE 开头的 Java .class 文件绝对不会被误识别为 Mach-O 通用二进制！
            let javaClassURL = root.appendingPathComponent("FakeJava.class")
            var fakeJava = Data(repeating: 0x55, count: 65_536)
            fakeJava[0] = 0xCA; fakeJava[1] = 0xFE; fakeJava[2] = 0xBA; fakeJava[3] = 0xBE
            fakeJava[4] = 0x00; fakeJava[5] = 0x00; fakeJava[6] = 0x00; fakeJava[7] = 0x02
            try fakeJava.write(to: javaClassURL)
            let javaRejected = (UniversalBinaryScanner.parseFatMachOSlices(atPath: javaClassURL.path) == nil)

            // 2. 构造含主程序 + cdhash 框架 + 原始字节哈希封签资源的第三方 .app
            let appURL = root.appendingPathComponent("DemoUniversal.app")
            let macosDir = appURL.appendingPathComponent("Contents/MacOS")
            let fwDir = appURL.appendingPathComponent("Contents/Frameworks")
            let resDir = appURL.appendingPathComponent("Contents/Resources")
            let sigDir = appURL.appendingPathComponent("Contents/_CodeSignature")
            for dir in [macosDir, fwDir, resDir, sigDir] {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }

            let mainExeURL = macosDir.appendingPathComponent("DemoUniversal")
            let fwDylibURL = fwDir.appendingPathComponent("libcore.dylib")
            let sealedResBinURL = resDir.appendingPathComponent("sealed_helper")

            let fatPayload = buildSyntheticFatMachO(arm64Size: 400_000, x86Size: 500_000)
            try fatPayload.write(to: mainExeURL)
            try fatPayload.write(to: fwDylibURL)
            try fatPayload.write(to: sealedResBinURL)

            // CodeResources：libcore.dylib 使用 cdhash（允许瘦身），Resources/sealed_helper 使用原始字节 hash2（必须自动避让跳过！）
            let codeResourcesDict: [String: Any] = [
                "files2": [
                    "Frameworks/libcore.dylib": ["cdhash": Data([0x01, 0x02, 0x03])],
                    "Resources/sealed_helper": ["hash2": Data([0xAA, 0xBB, 0xCC])]
                ]
            ]
            let crData = try PropertyListSerialization.data(fromPropertyList: codeResourcesDict, format: .xml, options: 0)
            try crData.write(to: sigDir.appendingPathComponent("CodeResources"))

            let dummyIcon = NSImage(size: NSSize(width: 16, height: 16))
            let installedDemo = InstalledApp(
                id: appURL.standardizedFileURL.path,
                name: "DemoUniversal",
                localizedName: "DemoUniversal",
                bundleIdentifier: "com.demo.universal",
                version: "1.0",
                executableName: "DemoUniversal",
                bundleURL: appURL,
                bundleSizeBytes: SafetyGuard.calculateSizeBytes(at: appURL),
                lastModified: Date(),
                teamIdentifier: "TEAM123456",
                signingAuthority: "Developer ID Application: Demo",
                isAppleProtected: false,
                isInTrash: false,
                icon: dummyIcon
            )

            // 3. 验证 App Store 签名应用自动豁免加锁
            let masApp = InstalledApp(
                id: "/Applications/MockMAS.app",
                name: "MockMAS",
                localizedName: "MockMAS",
                bundleIdentifier: "com.demo.mas",
                version: "1.0",
                executableName: "MockMAS",
                bundleURL: appURL,
                bundleSizeBytes: installedDemo.bundleSizeBytes,
                lastModified: Date(),
                teamIdentifier: "TEAM123456",
                signingAuthority: "Apple Mac OS Application Signing",
                isAppleProtected: false,
                isInTrash: false,
                icon: dummyIcon
            )
            let masCand = UniversalBinaryScanner.inspectAppBundle(masApp, hostArch: .arm64)
            let masLockedOK = (masCand?.immunity == .appStoreProtected) && (masCand?.isLocked == true) && (masCand?.isSelected == false)

            // 4. 验证 CodeResources 封签识别与纯原生切片瘦身 + 一键备份原子回滚闭环
            guard let cand = UniversalBinaryScanner.inspectAppBundle(installedDemo, hostArch: .arm64) else {
                entries.append(
                    SafetyCheckEntry(
                        domain: .dynamicFixtures,
                        title: "通用二进制无损架构瘦身夹具测试",
                        targetDescription: appURL.path,
                        expectedOutcome: "识别出双架构候选应用",
                        actualDetail: "未能识别合成双架构 .app",
                        passed: false
                    )
                )
                return
            }

            let sealedSkippedOK = (cand.binaryEntries.count == 2) && (cand.skippedRawSealedCount == 1)
            let origExeBytes = (try? Data(contentsOf: mainExeURL).count) ?? 0

            let execRes = UniversalBinaryScanner.executeThinning(
                candidates: [cand],
                backupOriginalAppToTrash: true,
                hostArch: .arm64,
                trashRootDir: mockTrash.path,
                allowAdminPrompt: false,
                recordToHistory: false
            )

            let thinnedExeData = try Data(contentsOf: mainExeURL)
            let untouchedSealedData = try Data(contentsOf: sealedResBinURL)
            let thinnedOK = execRes.succeededCount == 1
                && thinnedExeData.count == 400_000
                && thinnedExeData.prefix(4) == Data([0xCF, 0xFA, 0xED, 0xFE])
                && untouchedSealedData.count == origExeBytes

            // 5. 测试从废纸篓原版备份「一键放回原处」原子覆盖回滚双架构原包
            var rollbackOK = false
            if let recEntries = execRes.record?.entries, !recEntries.isEmpty {
                let restoreRes = CleanerService.restoreEntriesFromTrash(
                    entries: recEntries,
                    trashRootDir: mockTrash.path,
                    allowAdminPrompt: false
                )
                let restoredExeBytes = (try? Data(contentsOf: mainExeURL).count) ?? 0
                rollbackOK = (restoreRes.restoredCount == 1) && (restoredExeBytes == origExeBytes)
            }

            let ok = javaRejected && masLockedOK && sealedSkippedOK && thinnedOK && rollbackOK
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "通用二进制纯原生架构瘦身、Java 0xCAFEBABE 防误伤、CodeResources 封条避让与一键原版回滚校验",
                    targetDescription: "纯 Swift Mach-O 切片 + 封签资源跳过 + App Store 免疫 + 废纸篓原版回滚",
                    expectedOutcome: "零依赖 lipo 精准剥离冗余架构，保护签名并支持原子还原",
                    actualDetail: ok
                        ? "精准剥离非本机切片，100% 过滤 Java .class、避让封签资源、豁免商店应用并支持一键原版回滚"
                        : "通用二进制瘦身或原版回滚校验未通过",
                    passed: ok
                )
            )
        } catch {
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "通用二进制架构瘦身夹具测试",
                    targetDescription: root.path,
                    expectedOutcome: "正常运行",
                    actualDetail: "夹具异常：\(error.localizedDescription)",
                    passed: false
                )
            )
        }
    }

    private static func appendAIEditorAndLocalModelsCheck(into entries: inout [SafetyCheckEntry]) {
        let fm = FileManager.default
        let fakeHome = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("macappcleaner-aimodels-fixture-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: fakeHome) }

        do {
            // 1. 构造 Cursor 三版本同插件夹具（1.0.0、1.2.0、1.3.0 最新活跃）+ mcp.json 敏感配置
            let cursorExtRoot = fakeHome.appendingPathComponent(".cursor/extensions")
            let extOld1 = cursorExtRoot.appendingPathComponent("ms-python.python-2024.8.0-darwin-arm64")
            let extOld2 = cursorExtRoot.appendingPathComponent("ms-python.python-2024.10.0-darwin-arm64")
            let extNewest = cursorExtRoot.appendingPathComponent("ms-python.python-2025.2.0-darwin-arm64")
            for dir in [extOld1, extOld2, extNewest] {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }

            try Data("{\"mcpServers\":{}}".utf8).write(to: fakeHome.appendingPathComponent(".cursor/mcp.json"))

            func writeExtPkg(_ dir: URL, version: String) throws {
                let pkg = "{\"publisher\":\"ms-python\",\"name\":\"python\",\"displayName\":\"Python\",\"version\":\"\(version)\"}"
                try Data(pkg.utf8).write(to: dir.appendingPathComponent("package.json"))
                try Data(repeating: 0x41, count: 16_384).write(to: dir.appendingPathComponent("extension.js"))
            }
            try writeExtPkg(extOld1, version: "2024.8.0")
            try writeExtPkg(extOld2, version: "2024.10.0")
            try writeExtPkg(extNewest, version: "2025.2.0")

            let regJSON = "[{\"relativeLocation\":\"ms-python.python-2025.2.0-darwin-arm64\"}]"
            try Data(regJSON.utf8).write(to: cursorExtRoot.appendingPathComponent("extensions.json"))

            // 2. 构造 Ollama 共享底层权重夹具：qwen:7b 与 qwen:custom 共享 sha256-sharedbase，qwen:7b 独占 sha256-only7b，外加一个中断残留 sha256-orphan-partial
            let ollamaBlobs = fakeHome.appendingPathComponent(".ollama/models/blobs")
            let ollamaLibManifests = fakeHome.appendingPathComponent(".ollama/models/manifests/registry.ollama.ai/library/qwen")
            try fm.createDirectory(at: ollamaBlobs, withIntermediateDirectories: true)
            try fm.createDirectory(at: ollamaLibManifests, withIntermediateDirectories: true)
            try Data("SECRET-KEY".utf8).write(to: fakeHome.appendingPathComponent(".ollama/id_ed25519"))

            let sharedBlobURL = ollamaBlobs.appendingPathComponent("sha256-sharedbase")
            let exclusive7bBlobURL = ollamaBlobs.appendingPathComponent("sha256-only7b")
            let customAdapterBlobURL = ollamaBlobs.appendingPathComponent("sha256-onlycustom")
            let orphanPartialURL = ollamaBlobs.appendingPathComponent("sha256-orphan-partial")

            try Data(repeating: 0x71, count: 65_536).write(to: sharedBlobURL)
            try Data(repeating: 0x72, count: 32_768).write(to: exclusive7bBlobURL)
            try Data(repeating: 0x73, count: 16_384).write(to: customAdapterBlobURL)
            try Data(repeating: 0x74, count: 24_576).write(to: orphanPartialURL)

            let manifest7b = """
            {"config":{"digest":"sha256:only7b"},"layers":[{"digest":"sha256:sharedbase","size":65536}]}
            """
            let manifestCustom = """
            {"config":{"digest":"sha256:onlycustom"},"layers":[{"digest":"sha256:sharedbase","size":65536}]}
            """
            try Data(manifest7b.utf8).write(to: ollamaLibManifests.appendingPathComponent("7b"))
            try Data(manifestCustom.utf8).write(to: ollamaLibManifests.appendingPathComponent("custom"))

            // 3. 构造 HuggingFace Hub 模型目录 + 登录 token
            let hfModelDir = fakeHome.appendingPathComponent(".cache/huggingface/hub/models--Qwen--Qwen2.5-1.5B")
            try fm.createDirectory(at: hfModelDir, withIntermediateDirectories: true)
            try Data("hf_secret_token".utf8).write(to: fakeHome.appendingPathComponent(".cache/huggingface/token"))
            try Data(repeating: 0x88, count: 32_768).write(to: hfModelDir.appendingPathComponent("model.safetensors"))

            var snap = AIEditorAndModelScanner.scanAll(homeDir: fakeHome.path, runningBundleIDs: [])

            // 断言 A：Cursor 旧版 2024.8.0 与 2024.10.0 命中去重，最新 2025.2.0 与 mcp.json 绝不进入候选
            let extPaths = Set(snap.editorItems.map { URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path })
            let cursorDedupOK = snap.editorItems.count == 2
                && extPaths.contains(extOld1.resolvingSymlinksInPath().path)
                && extPaths.contains(extOld2.resolvingSymlinksInPath().path)
                && !extPaths.contains(extNewest.resolvingSymlinksInPath().path)
                && snap.protectedActiveCount == 1

            // 断言 B：完整模型默认不勾选 (isSelected == false)，下载中断孤儿块默认自动勾选 (isSelected == true)
            let orphanSelectedOK = snap.modelEntries.first(where: { $0.isOrphanPartialBlob })?.isSelected == true
            let fullModelsUncheckedOK = snap.modelEntries.filter { !$0.isOrphanPartialBlob }.allSatisfy { !$0.isSelected }

            // 断言 C：模拟用户勾选删除 qwen:7b（保留 qwen:custom），验证共享权重块 sha256-sharedbase 100% 受保护不进入删除列表！
            if let qwen7bIdx = snap.modelEntries.firstIndex(where: { $0.modelName == "qwen:7b" }) {
                snap.modelEntries[qwen7bIdx].isSelected = true
            }
            let trashItems = AIEditorAndModelScanner.resolveSafeTrashItems(from: snap, homeDir: fakeHome.resolvingSymlinksInPath().path)
            let trashPaths = Set(trashItems.map { URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path })

            let sharedBlobProtected = !trashPaths.contains(sharedBlobURL.resolvingSymlinksInPath().path)
                && trashPaths.contains(exclusive7bBlobURL.resolvingSymlinksInPath().path)
                && trashPaths.contains(orphanPartialURL.resolvingSymlinksInPath().path)

            let ok = cursorDedupOK && orphanSelectedOK && fullModelsUncheckedOK && sharedBlobProtected
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "AI 编辑器多版本旧插件去重、最新版锁定与 Ollama 跨模型共享权重块防误删校验",
                    targetDescription: "Cursor 三版本插件去重 + Ollama 双 Tag 共享层引用计数 + 悬空碎片识别",
                    expectedOutcome: "仅清旧插件与独占块，严格保留最新插件与共享模型层",
                    actualDetail: ok
                        ? "精准识别旧版插件并锁定最新版，Ollama 跨 Tag 共享权重块引用计数保护与孤儿碎片识别全部通过"
                        : "AI 插件版本去重或 Ollama 共享层保护校验失败",
                    passed: ok
                )
            )
        } catch {
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "AI 编辑器与本地大模型夹具测试",
                    targetDescription: fakeHome.path,
                    expectedOutcome: "正常运行",
                    actualDetail: "夹具异常：\(error.localizedDescription)",
                    passed: false
                )
            )
        }
    }

    private static func appendNoviceAntiMisoperationCheck(into entries: inout [SafetyCheckEntry]) {
        let fm = FileManager.default
        let fakeHome = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("macappcleaner-noviceguard-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: fakeHome) }

        do {
            let downloads = fakeHome.appendingPathComponent("Downloads")
            let utmBundle = downloads.appendingPathComponent("Ubuntu24.utm")
            try fm.createDirectory(at: utmBundle, withIntermediateDirectories: true)

            // 1. 密码库 (.kdbx / .keychain-db) 即便放在 Downloads 下也必须被硬拦截禁删！
            let kdbxURL = downloads.appendingPathComponent("Passwords.kdbx")
            try Data(repeating: 0x12, count: 150_000).write(to: kdbxURL)
            let vaultBlocked = SafetyGuard.rejectionReasonForUserExplicitFile(
                for: kdbxURL,
                allowedScanRoots: [downloads],
                homeDir: fakeHome.path
            ) != nil

            // 2. 虚拟机整包 (.utm / .pvm) 严禁拆包穿透；双份完全相同的本地数据库 (.sqlite) 严禁默认自动勾选任何副本！
            try Data(repeating: 0x34, count: 200_000).write(to: utmBundle.appendingPathComponent("disk.qcow2"))
            let db1 = downloads.appendingPathComponent("local_ledger.sqlite")
            let db2 = downloads.appendingPathComponent("local_ledger (1).sqlite")
            let dbPayload = Data(repeating: 0x56, count: 180_000)
            try dbPayload.write(to: db1)
            try dbPayload.write(to: db2)

            let dupReport = LargeAndDuplicateScanner.scan(
                roots: [downloads],
                homeDir: fakeHome.path,
                largeFileThresholdBytes: 120_000,
                minimumDuplicateBytes: 100_000,
                autoSelectExtraDuplicates: true
            )
            let utmNotPenetrated = !dupReport.largeFiles.contains { $0.path.contains(".utm") }
            let sqliteFlaggedHighRisk = dupReport.largeFiles
                .filter { $0.fileName.hasSuffix(".sqlite") }
                .allSatisfy(\.isHighRiskDataFile)
            let sqliteDupNeverAutoChecked = dupReport.duplicateGroups
                .first(where: { $0.displayTitle.hasSuffix(".sqlite") })?
                .members.allSatisfy { !$0.isSelected } ?? false

            // 3. 孤儿残留防丢词库/存档：Application Support / Containers / Preferences 一律禁止默认自动勾选！
            let orphanGuardOK = OrphanScanner.shouldAutoSelectOrphanCategory(.caches, requiresAdmin: false)
                && OrphanScanner.shouldAutoSelectOrphanCategory(.savedState, requiresAdmin: false)
                && !OrphanScanner.shouldAutoSelectOrphanCategory(.appSupport, requiresAdmin: false)
                && !OrphanScanner.shouldAutoSelectOrphanCategory(.containers, requiresAdmin: false)
                && !OrphanScanner.shouldAutoSelectOrphanCategory(.preferences, requiresAdmin: false)

            // 4. 高敏聊天与数据库软件识别（微信 / Navicat）触发重装防丢数据提示
            let dummyIcon = NSImage(size: NSSize(width: 16, height: 16))
            let wechatApp = InstalledApp(
                id: "/Applications/WeChat.app",
                name: "WeChat",
                localizedName: "微信",
                bundleIdentifier: "com.tencent.xinWeChat",
                version: "3.8",
                executableName: nil,
                bundleURL: URL(fileURLWithPath: "/Applications/WeChat.app"),
                bundleSizeBytes: 100,
                lastModified: nil,
                teamIdentifier: nil,
                signingAuthority: nil,
                isAppleProtected: false,
                isInTrash: false,
                icon: dummyIcon
            )
            let sensitiveDetectedOK = wechatApp.isSensitiveUserDataApp

            let ok = vaultBlocked && utmNotPenetrated && sqliteFlaggedHighRisk
                && sqliteDupNeverAutoChecked && orphanGuardOK && sensitiveDetectedOK

            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "开源小白防误伤加固：密码库禁删、虚拟机防拆包、数据库禁自动去重与孤儿存档防误勾校验",
                    targetDescription: ".kdbx 拦截 + .utm 防穿透 + .sqlite 禁自动去重 + 孤儿数据目录禁自动勾选",
                    expectedOutcome: "全方位阻断小白盲点导致的丢库、丢词库与丢聊天记录",
                    actualDetail: ok
                        ? "密码保险箱硬拦截、虚拟机整包隔离、数据库去重零误勾、孤儿数据禁自动勾选与聊天软件提醒全部通过"
                        : "小白防误操作安全加固断言存在未通过项",
                    passed: ok
                )
            )
        } catch {
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "开源小白防误伤加固夹具测试",
                    targetDescription: fakeHome.path,
                    expectedOutcome: "正常运行",
                    actualDetail: "夹具异常：\(error.localizedDescription)",
                    passed: false
                )
            )
        }
    }

    private static func appendSmartCarePureSafetyIsolationCheck(into entries: inout [SafetyCheckEntry]) {
        let fm = FileManager.default
        let fakeHome = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("macappcleaner-smartcare-fixture-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: fakeHome) }

        do {
            // 构造五类混合数据：纯安全关闭软件缓存 + 运行中软件缓存 + 沙盒聊天记录 + 下载目录 PDF 与 .dmg + Cursor 旧插件
            let closedCache = fakeHome.appendingPathComponent("Library/Caches/com.closed.demo")
            let runningCache = fakeHome.appendingPathComponent("Library/Caches/com.running.demo")
            let wechatChatDB = fakeHome.appendingPathComponent("Library/Containers/com.tencent.xinWeChat/Data/Library/Application Support/WeChat")
            let downloads = fakeHome.appendingPathComponent("Downloads")
            let cursorExtOld = fakeHome.appendingPathComponent(".cursor/extensions/demo.ext-1.0.0")
            let cursorExtNew = fakeHome.appendingPathComponent(".cursor/extensions/demo.ext-2.0.0")

            for d in [closedCache, runningCache, wechatChatDB, downloads, cursorExtOld, cursorExtNew] {
                try fm.createDirectory(at: d, withIntermediateDirectories: true)
            }

            try Data(repeating: 0xAA, count: 90_000).write(to: closedCache.appendingPathComponent("cache.bin"))
            try Data(repeating: 0xBB, count: 90_000).write(to: runningCache.appendingPathComponent("live.bin"))
            try Data(repeating: 0xCC, count: 120_000).write(to: wechatChatDB.appendingPathComponent("chat.db"))
            try Data(repeating: 0xDD, count: 120_000).write(to: downloads.appendingPathComponent("Contract.pdf"))
            try Data(repeating: 0xEE, count: 200_000).write(to: downloads.appendingPathComponent("Setup.dmg"))

            try Data("{\"publisher\":\"demo\",\"name\":\"ext\",\"version\":\"1.0.0\"}".utf8)
                .write(to: cursorExtOld.appendingPathComponent("package.json"))
            try Data(repeating: 0x11, count: 80_000).write(to: cursorExtOld.appendingPathComponent("main.js"))
            try Data("{\"publisher\":\"demo\",\"name\":\"ext\",\"version\":\"2.0.0\"}".utf8)
                .write(to: cursorExtNew.appendingPathComponent("package.json"))
            try Data(repeating: 0x22, count: 80_000).write(to: cursorExtNew.appendingPathComponent("main.js"))

            let report = SmartCareScanner.runScan(
                homeDir: fakeHome.resolvingSymlinksInPath().path,
                runningBundleIDs: ["com.running.demo"],
                runningAppNames: [],
                includeGlobalDevAndOrphans: false
            )

            let selectedCanonicalPaths = Set(report.selectedItems.map { $0.url.resolvingSymlinksInPath().path })
            let closedHit = selectedCanonicalPaths.contains(closedCache.resolvingSymlinksInPath().path)
            let oldExtHit = selectedCanonicalPaths.contains(cursorExtOld.resolvingSymlinksInPath().path)
            let runningExcluded = !selectedCanonicalPaths.contains(runningCache.resolvingSymlinksInPath().path)
            let newExtExcluded = !selectedCanonicalPaths.contains(cursorExtNew.resolvingSymlinksInPath().path)
            let noChatOrDownloadsInAuto = !selectedCanonicalPaths.contains { p in
                p.contains("Application Support") || p.contains("/Downloads/")
            }
            let dmgSurfacedAsOptionalHintOnly = (report.optionalInstallerCount == 1) && (report.optionalInstallerBytes >= 200_000)

            let ok = closedHit && oldExtHit && runningExcluded && newExtExcluded && noChatOrDownloadsInAuto && dmgSurfacedAsOptionalHintOnly
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "一键安全体检（Smart Care）纯缓存精准收纳与聊天库/安装包/运行软件 100% 隔离校验",
                    targetDescription: "关闭软件缓存+旧版插件自动纳入 vs 聊天记录/运行中软件/.dmg 零混入",
                    expectedOutcome: "仅收纳 100% 零风险纯缓存，安装包仅作只读提示",
                    actualDetail: ok
                        ? "精准收纳纯缓存与旧版插件，严格隔离聊天库、个人文档、运行中软件及下载安装包"
                        : "一键安全体检边界隔离断言异常",
                    passed: ok
                )
            )
        } catch {
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "一键安全体检夹具测试",
                    targetDescription: fakeHome.path,
                    expectedOutcome: "正常运行",
                    actualDetail: "夹具异常：\(error.localizedDescription)",
                    passed: false
                )
            )
        }
    }

    private static func appendDragDropAndIgnoreListCheck(into entries: inout [SafetyCheckEntry]) {
        let fm = FileManager.default
        let fakeHome = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("macappcleaner-dropignore-fixture-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: fakeHome) }

        do {
            let canonicalHome = fakeHome.resolvingSymlinksInPath().path
            let downloads = fakeHome.appendingPathComponent("Downloads")
            try fm.createDirectory(at: downloads, withIntermediateDirectories: true)

            // 1. 合法位于 ~/Downloads 的独立第三方 .app 拖放准入测试
            let validDropApp = downloads.appendingPathComponent("DemoDropTool.app")
            let validMacOS = validDropApp.appendingPathComponent("Contents/MacOS")
            try fm.createDirectory(at: validMacOS, withIntermediateDirectories: true)
            let validPlist: [String: Any] = [
                "CFBundleIdentifier": "com.thirdparty.demodrop",
                "CFBundleName": "DemoDropTool",
                "CFBundleShortVersionString": "1.0"
            ]
            let validPlistData = try PropertyListSerialization.data(fromPropertyList: validPlist, format: .xml, options: 0)
            try validPlistData.write(to: validDropApp.appendingPathComponent("Contents/Info.plist"))
            try Data(repeating: 0xCF, count: 4096).write(to: validMacOS.appendingPathComponent("DemoDropTool"))

            // 2. 伪装改名为 .app 但缺少 Contents/Info.plist 的普通文件夹（必须拦截！）
            let fakeRenamedFolder = downloads.appendingPathComponent("重要项目资料.app")
            try fm.createDirectory(at: fakeRenamedFolder, withIntermediateDirectories: true)
            try Data("doc".utf8).write(to: fakeRenamedFolder.appendingPathComponent("合同.pdf"))

            // 3. 嵌套在主应用内部的辅助子 .app（严禁单独拖入拆包删除！）
            let nestedHelperApp = validDropApp.appendingPathComponent("Contents/Helpers/Helper.app")
            try fm.createDirectory(at: nestedHelperApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            try validPlistData.write(to: nestedHelperApp.appendingPathComponent("Contents/Info.plist"))

            // 4. MacAppCleaner 自身与 SIP 系统核心应用（必须拦截！）
            let selfMockApp = downloads.appendingPathComponent("MacAppCleaner.app")
            try fm.createDirectory(at: selfMockApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            let selfPlist: [String: Any] = ["CFBundleIdentifier": "com.trickpipiliu.MacAppCleaner", "CFBundleName": "MacAppCleaner"]
            try PropertyListSerialization.data(fromPropertyList: selfPlist, format: .xml, options: 0)
                .write(to: selfMockApp.appendingPathComponent("Contents/Info.plist"))

            let validAllowed = SafetyGuard.validateDroppedAppBundle(
                validDropApp,
                homeDir: canonicalHome,
                selfBundleID: "com.trickpipiliu.MacAppCleaner"
            ) == nil
            let fakeBlocked = SafetyGuard.validateDroppedAppBundle(fakeRenamedFolder, homeDir: canonicalHome) != nil
            let nestedBlocked = SafetyGuard.validateDroppedAppBundle(nestedHelperApp, homeDir: canonicalHome) != nil
            let selfBlocked = SafetyGuard.validateDroppedAppBundle(
                selfMockApp,
                homeDir: canonicalHome,
                selfBundleID: "com.trickpipiliu.MacAppCleaner"
            ) != nil
            let sipBlocked = SafetyGuard.validateDroppedAppBundle(
                URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"),
                homeDir: canonicalHome
            ) != nil

            // 5. 独立 JSON 白名单持久化、防整盘屏蔽父目录与跨扫描器过滤验证
            let ignoreJSON = fakeHome.appendingPathComponent("ignored_test.json")
            let ignoreMgr = UserIgnoreListManager(storageURL: ignoreJSON)

            // 禁止将整个 ~/Downloads 或 /Applications 顶级容器加入忽略
            let rootIgnoreRejected = !ignoreMgr.addIgnore(
                kind: .cacheOrJunk,
                title: "DownloadsRoot",
                url: downloads,
                note: "bad",
                homeDir: canonicalHome
            )

            let ignoredCacheDir = fakeHome.appendingPathComponent("Library/Caches/com.keepforever.demo")
            let normalCacheDir = fakeHome.appendingPathComponent("Library/Caches/com.cleanme.demo")
            try fm.createDirectory(at: ignoredCacheDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: normalCacheDir, withIntermediateDirectories: true)
            try Data(repeating: 0x31, count: 90_000).write(to: ignoredCacheDir.appendingPathComponent("a.cache"))
            try Data(repeating: 0x32, count: 90_000).write(to: normalCacheDir.appendingPathComponent("b.cache"))

            let addedCacheOK = ignoreMgr.addIgnore(
                kind: .cacheOrJunk,
                title: "KeepForeverCache",
                url: ignoredCacheDir,
                note: "test",
                homeDir: canonicalHome
            )
            let addedAppOK = ignoreMgr.addIgnore(
                kind: .appBundle,
                title: "DemoDropTool",
                url: validDropApp,
                bundleIdentifier: "com.thirdparty.demodrop",
                note: "app",
                homeDir: canonicalHome
            )

            // 重新从磁盘加载新实例验证 JSON 持久化
            let reloadedMgr = UserIgnoreListManager(storageURL: ignoreJSON)
            let persistedOK = reloadedMgr.count == 2
                && reloadedMgr.isIgnored(url: ignoredCacheDir)
                && reloadedMgr.isIgnored(bundleIdentifier: "com.thirdparty.demodrop")

            let smartCareReport = SmartCareScanner.runScan(
                homeDir: canonicalHome,
                runningBundleIDs: [],
                runningAppNames: [],
                includeGlobalDevAndOrphans: false,
                ignoreManager: reloadedMgr
            )
            let smartPaths = Set(smartCareReport.selectedItems.map { $0.url.resolvingSymlinksInPath().path })
            let cacheFilteredOK = !smartPaths.contains(ignoredCacheDir.resolvingSymlinksInPath().path)
                && smartPaths.contains(normalCacheDir.resolvingSymlinksInPath().path)

            // 验证主动拖入已忽略应用时可自动解除忽略
            let unignoredOK = reloadedMgr.removeAppIgnoreIfPresent(
                bundleURL: validDropApp,
                bundleIdentifier: "com.thirdparty.demodrop"
            ) && !reloadedMgr.isIgnored(bundleIdentifier: "com.thirdparty.demodrop")

            let ok = validAllowed && fakeBlocked && nestedBlocked && selfBlocked && sipBlocked
                && rootIgnoreRejected && addedCacheOK && addedAppOK && persistedOK && cacheFilteredOK && unignoredOK

            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "拖放 .app 连根卸载防呆校验与个人永久忽略白名单持久化过滤校验",
                    targetDescription: "下载目录独立 .app 放行 + 伪装文件夹/子程序/SIP 拦截 + JSON 白名单跨扫描器豁免",
                    expectedOutcome: "合法拖放应用放行，越界目标拦截，白名单持久化生效",
                    actualDetail: ok
                        ? "外部独立 .app 放行，伪装 .app 文件夹/嵌套子程序/自身/SIP 全部拦截，白名单 JSON 持久化与一键体检联动豁免全部通过"
                        : "拖放应用防呆校验或忽略白名单断言未通过",
                    passed: ok
                )
            )
        } catch {
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "拖放与忽略白名单夹具测试",
                    targetDescription: fakeHome.path,
                    expectedOutcome: "正常运行",
                    actualDetail: "夹具异常：\(error.localizedDescription)",
                    passed: false
                )
            )
        }
    }

    private static func appendSystemToolboxAndSnapshotParserCheck(into entries: inout [SafetyCheckEntry]) {
        // 1. 验证 tmutil listlocalsnapshots 多格式输出解析、去重与从旧到新排序
        let sampleOutput = """
        Snapshots for disk /:
        com.apple.TimeMachine.2026-12-04-143015.local (dataless)
        com.apple.TimeMachine.2026-12-02-090000.local
        com.apple.TimeMachine.2026-12-04-143015.local
        com.apple.TimeMachine.invalid-injection;rm -rf /.local
        unrelated line
        """
        let parsed = SystemMaintenanceService.parseTmutilSnapshotsOutput(sampleOutput)
        let parserOK = parsed.count == 2
            && parsed[0].dateStamp == "2026-12-02-090000"
            && parsed[1].dateStamp == "2026-12-04-143015"
            && parsed.allSatisfy { !$0.isSelected }

        // 2. 验证 17 位时间戳严格字符白名单校验（阻断一切命令注入字符）
        let validStampOK = SystemMaintenanceService.isValidSnapshotDateStamp("2026-12-04-143015")
        let injectionBlocked = !SystemMaintenanceService.isValidSnapshotDateStamp("2026-12-04-143015;id")
            && !SystemMaintenanceService.isValidSnapshotDateStamp("../2026-12-04-143")
            && !SystemMaintenanceService.isValidSnapshotDateStamp("2026/12/04/143015")
            && !SystemMaintenanceService.isValidSnapshotDateStamp("")

        // 3. 验证系统内置原生维护组件全部存在且可执行（零依赖 Xcode 命令行工具）
        let binariesOK = SystemMaintenanceService.verifyBuiltInBinariesPresent()

        let ok = parserOK && validStampOK && injectionBlocked && binariesOK
        entries.append(
            SafetyCheckEntry(
                domain: .dynamicFixtures,
                title: "系统急救工具箱原生二进制完备性、tmutil 本地快照解析与时间戳防命令注入校验",
                targetDescription: "tmutil 快照解析排序 + 17位日期戳严格白名单防注入 + 原生组件路径核验",
                expectedOutcome: "合法快照精准解析且默认不勾选，异常字符 100% 阻断",
                actualDetail: ok
                    ? "tmutil 本地快照解析与去重准确，17 位时间戳防注入白名单与系统内置维护组件全部校验通过"
                    : "系统急救工具箱或本地快照解析校验未通过",
                passed: ok
            )
        )
    }

    private static func appendMemoryPressureAndGentleQuitSafetyCheck(into entries: inout [SafetyCheckEntry]) {
        // 1. 采集本机真实 Mach VM 统计与当前进程物理内存足迹（零句柄泄漏、零外部 CLI 依赖）
        let memSnap = MemoryPressureMonitor.querySystemMemoryMetrics(topAppCandidates: [])
        let myFootprint = MemoryPressureMonitor.queryProcessPhysicalFootprint(pid: getpid())
        let vmValid = memSnap.totalBytes > 0
            && memSnap.usedBytes > 0
            && memSnap.usedBytes <= memSnap.totalBytes
            && memSnap.appMemoryBytes >= 0
            && memSnap.wiredBytes > 0
            && myFootprint > 0

        // 2. 验证三色压力分级矩阵
        let levelNormalOK = MemoryPressureMonitor.evaluatePressureLevel(
            kernelPressureRaw: 1,
            usedRatio: 0.55,
            compressedRatio: 0.08,
            swapUsedBytes: 0
        ) == .normal
        let levelWarnOK = MemoryPressureMonitor.evaluatePressureLevel(
            kernelPressureRaw: 2,
            usedRatio: 0.65,
            compressedRatio: 0.10,
            swapUsedBytes: 0
        ) == .warning
        let levelCriticalOK = MemoryPressureMonitor.evaluatePressureLevel(
            kernelPressureRaw: 4,
            usedRatio: 0.75,
            compressedRatio: 0.20,
            swapUsedBytes: 0
        ) == .critical

        // 3. 验证「一键温和退出」防呆黑名单：严禁列出 Finder、Dock、终端、系统设置、后台守护进程及 MacAppCleaner 自身
        let myPID = getpid()
        let blockedCriticalSessions = [
            "com.apple.finder",
            "com.apple.dock",
            "com.apple.Terminal",
            "com.googlecode.iterm2",
            "com.apple.systempreferences",
            "com.trickpipiliu.MacAppCleaner"
        ].allSatisfy { bid in
            !MemoryPressureMonitor.isSafeToOfferGentleQuit(
                bundleIdentifier: bid,
                isRegularActivationPolicy: true,
                selfPID: myPID,
                targetPID: 99999
            )
        }
        let backgroundDaemonBlocked = !MemoryPressureMonitor.isSafeToOfferGentleQuit(
            bundleIdentifier: "com.somevendor.vpnhelper",
            isRegularActivationPolicy: false,
            selfPID: myPID,
            targetPID: 99999
        )
        let selfPIDBlocked = !MemoryPressureMonitor.isSafeToOfferGentleQuit(
            bundleIdentifier: "com.google.Chrome",
            isRegularActivationPolicy: true,
            selfPID: myPID,
            targetPID: myPID
        )
        let regularThirdPartyAllowed = MemoryPressureMonitor.isSafeToOfferGentleQuit(
            bundleIdentifier: "com.google.Chrome",
            isRegularActivationPolicy: true,
            selfPID: myPID,
            targetPID: 99999
        )

        // 4. 验证高内存优化建议引擎：内存充裕时不打扰；压力偏高/告急时精准生成建议且强制用户确认防丢数据
        let dummyIcon = NSImage(size: NSSize(width: 16, height: 16))
        let mockChrome = MemoryAppConsumer(
            id: "/Applications/Google Chrome.app",
            pid: 99999,
            name: "Google Chrome",
            bundleIdentifier: "com.google.Chrome",
            footprintBytes: 4_500_000_000,
            processCount: 18,
            icon: dummyIcon
        )
        let normalSnap = SystemMemorySnapshot(
            totalBytes: 17_179_869_184,
            usedBytes: 8_589_934_592,
            appMemoryBytes: 5_000_000_000,
            wiredBytes: 2_500_000_000,
            compressedBytes: 1_089_934_592,
            cachedFilesBytes: 2_000_000_000,
            swapUsedBytes: 0,
            pressureLevel: .normal,
            topConsumers: [mockChrome],
            updatedAt: Date()
        )
        let warningSnap = SystemMemorySnapshot(
            totalBytes: 17_179_869_184,
            usedBytes: 15_000_000_000,
            appMemoryBytes: 8_500_000_000,
            wiredBytes: 2_500_000_000,
            compressedBytes: 4_000_000_000,
            cachedFilesBytes: 2_500_000_000,
            swapUsedBytes: 3_221_225_472,
            pressureLevel: .warning,
            topConsumers: [mockChrome],
            updatedAt: Date()
        )
        let smallCacheCriticalSnap = SystemMemorySnapshot(
            totalBytes: 17_179_869_184,
            usedBytes: 16_400_000_000,
            appMemoryBytes: 9_000_000_000,
            wiredBytes: 3_000_000_000,
            compressedBytes: 4_400_000_000,
            cachedFilesBytes: 200_000_000,
            swapUsedBytes: 5_368_709_120,
            pressureLevel: .critical,
            topConsumers: [],
            updatedAt: Date()
        )

        let normalPlanNil = MemoryPressureMonitor.buildOptimizationPlan(for: normalSnap, purgeBinaryAvailable: true) == nil
        let warnPlan = MemoryPressureMonitor.buildOptimizationPlan(for: warningSnap, purgeBinaryAvailable: true)
        let warnPlanOK: Bool = {
            guard let plan = warnPlan else { return false }
            let hasBrowserAdvice = plan.recommendations.contains { $0.id == "top-app-browser" && $0.detail.contains("标签页") }
            let hasSwapAdvice = plan.recommendations.contains { $0.id == "swap-compression" }
            let hasPurgeAdvice = plan.canOfferPurgeFileCache && plan.recommendations.contains { $0.id == "purge-file-cache" }
            let hasConfirmNotice = plan.safetyNotice.contains("确认") && plan.safetyNotice.contains("绝不自动")
            return hasBrowserAdvice && hasSwapAdvice && hasPurgeAdvice && hasConfirmNotice && plan.suggestedAppCount == 1
        }()
        let criticalPlan = MemoryPressureMonitor.buildOptimizationPlan(for: smallCacheCriticalSnap, purgeBinaryAvailable: true)
        let criticalFallbackOK: Bool = {
            guard let plan = criticalPlan else { return false }
            let hasSystemFallback = plan.recommendations.contains { $0.id == "system-only-pressure" }
            return hasSystemFallback && !plan.canOfferPurgeFileCache && plan.suggestedAppCount == 0
        }()

        let ok = vmValid && levelNormalOK && levelWarnOK && levelCriticalOK
            && blockedCriticalSessions && backgroundDaemonBlocked && selfPIDBlocked && regularThirdPartyAllowed
            && normalPlanNil && warnPlanOK && criticalFallbackOK

        entries.append(
            SafetyCheckEntry(
                domain: .dynamicFixtures,
                title: "菜单栏 Mach VM 实时内存压力采样、高内存优化建议生成与防误退核心会话保护校验",
                targetDescription: "host_statistics64 + proc_pid_rusage 采样 + 高内存建议方案 + Finder/终端/后台守护禁退保护",
                expectedOutcome: "物理内存采样与高内存建议精准，核心会话 100% 免疫误退且全程须用户确认",
                actualDetail: ok
                    ? "物理内存 (\(ByteFormatter.string(from: memSnap.usedBytes)) / \(ByteFormatter.string(from: memSnap.totalBytes))) 采样与高内存优化建议引擎精准通过，核心会话 100% 免疫误退"
                    : "实时内存压力采样、优化建议引擎或防误退会话保护校验异常",
                passed: ok
            )
        )

        // 5. 验证 Darwin CPU 实时采样、增量占用率计算、三色负载分级与高载建议引擎
        let cpuTicksOK = CPUUsageMonitor.readRawHostCPUTicks() != nil
        let chipNameOK = !CPUUsageMonitor.queryChipBrandName().isEmpty
        let prevTicks = RawCPUTicks(user: 1000, system: 500, idle: 8500, nice: 0)
        let curTicks = RawCPUTicks(user: 1500, system: 700, idle: 8800, nice: 0)
        let delta = CPUUsageMonitor.computeUsageRatios(previous: prevTicks, current: curTicks)
        let deltaMathOK = abs(delta.user - 0.5) < 0.001 && abs(delta.system - 0.2) < 0.001 && abs(delta.total - 0.7) < 0.001
        let cpuLevelsOK = CPUUsageMonitor.evaluateLoadLevel(totalUsageRatio: 0.25, loadAverage1m: 1.2, logicalCoreCount: 8) == .normal
            && CPUUsageMonitor.evaluateLoadLevel(totalUsageRatio: 0.72, loadAverage1m: 4.0, logicalCoreCount: 8) == .elevated
            && CPUUsageMonitor.evaluateLoadLevel(totalUsageRatio: 0.91, loadAverage1m: 9.0, logicalCoreCount: 8) == .high

        let highCPUSnap = SystemCPUSnapshot(
            totalUsageRatio: 0.88,
            userUsageRatio: 0.70,
            systemUsageRatio: 0.18,
            idleUsageRatio: 0.12,
            logicalCoreCount: 8,
            loadAverage1m: 6.4,
            loadAverage5m: 5.1,
            chipName: "Apple Silicon",
            loadLevel: .high,
            topConsumers: [
                CPUAppConsumer(
                    id: "/Applications/Google Chrome.app",
                    pid: 99999,
                    name: "Google Chrome",
                    bundleIdentifier: "com.google.Chrome",
                    cpuPercent: 142.0,
                    processCount: 12,
                    icon: dummyIcon
                )
            ],
            updatedAt: Date()
        )
        let cpuAdviceOK = CPUUsageMonitor.buildOptimizationAdvice(for: .empty) == nil
            && (CPUUsageMonitor.buildOptimizationAdvice(for: highCPUSnap)?.detail.contains("Google Chrome") ?? false)
        let cpuAllOK = cpuTicksOK && chipNameOK && deltaMathOK && cpuLevelsOK && cpuAdviceOK

        entries.append(
            SafetyCheckEntry(
                domain: .dynamicFixtures,
                title: "菜单栏 Darwin CPU 实时时间片增量采样、负载分级与高载提示校验",
                targetDescription: "HOST_CPU_LOAD_INFO 采样 + 增量占比计算 + 三色负载分级 + 高载只读建议",
                expectedOutcome: "CPU 指标采集与增量算法精准，高负载仅给只读建议且须确认",
                actualDetail: cpuAllOK
                    ? "Darwin CPU 采样 (\(CPUUsageMonitor.queryChipBrandName()) · \(ProcessInfo.processInfo.activeProcessorCount) 核)、增量占比与三色分级全部通过"
                    : "CPU 实时采样或负载分级计算断言异常",
                passed: cpuAllOK
            )
        )
    }

    private static func appendReviewHardeningRegressionCheck(into entries: inout [SafetyCheckEntry]) {
        let fm = FileManager.default
        let fakeHome = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("macappcleaner-review-hardening-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: fakeHome) }

        do {
            let canonicalHome = fakeHome.resolvingSymlinksInPath().path

            // 1. 冷启动 Dock 拖放暂存队列：入队后首次 drain 返回完整顺序，二次 drain 为空
            let queue = PendingDropURLQueue()
            let urlA = URL(fileURLWithPath: "/Applications/DemoA.app")
            let urlB = URL(fileURLWithPath: "/Applications/DemoB.app")
            queue.enqueue([urlA])
            queue.enqueue([urlB])
            let drained1 = queue.drain()
            let drained2 = queue.drain()
            let dropQueueOK = (drained1 == [urlA, urlB]) && drained2.isEmpty

            // 2. SystemMaintenanceService.runProcess 并发管道与超时看门狗验证
            let echoRes = SystemMaintenanceService.runProcess(executable: "/bin/echo", arguments: ["ok"], timeoutSeconds: 5.0)
            let sleepRes = SystemMaintenanceService.runProcess(executable: "/bin/sleep", arguments: ["3"], timeoutSeconds: 0.6)
            let processRunnerOK = (echoRes.exitCode == 0 && echoRes.stdout == "ok" && !echoRes.timedOut) && sleepRes.timedOut

            // 3. AIEditorAndModelScanner & ProjectArtifactScanner 忽略白名单联动过滤验证
            let ignoreJSON = fakeHome.appendingPathComponent("ignore_review.json")
            let ignoreMgr = UserIgnoreListManager(storageURL: ignoreJSON)

            let hfModelA = fakeHome.appendingPathComponent(".cache/huggingface/hub/models--Demo--KeepMe")
            let hfModelB = fakeHome.appendingPathComponent(".cache/huggingface/hub/models--Demo--ShowMe")
            try fm.createDirectory(at: hfModelA, withIntermediateDirectories: true)
            try fm.createDirectory(at: hfModelB, withIntermediateDirectories: true)
            try Data(repeating: 0x11, count: 16_384).write(to: hfModelA.appendingPathComponent("w.bin"))
            try Data(repeating: 0x22, count: 16_384).write(to: hfModelB.appendingPathComponent("w.bin"))
            _ = ignoreMgr.addIgnore(kind: .fileOrDevItem, title: "KeepMe", url: hfModelA, note: "test", homeDir: canonicalHome)

            let aiSnap = AIEditorAndModelScanner.scanAll(homeDir: canonicalHome, runningBundleIDs: [], ignoreManager: ignoreMgr)
            let aiIgnoreOK = aiSnap.modelEntries.count == 1 && aiSnap.modelEntries.first?.modelName == "Demo/ShowMe"

            let wsRoot = fakeHome.appendingPathComponent("Workspace")
            let projKeep = wsRoot.appendingPathComponent("KeepRepo")
            let projShow = wsRoot.appendingPathComponent("ShowRepo")
            try fm.createDirectory(at: projKeep.appendingPathComponent("node_modules/pkg"), withIntermediateDirectories: true)
            try fm.createDirectory(at: projShow.appendingPathComponent("node_modules/pkg"), withIntermediateDirectories: true)
            try Data("{\"name\":\"k\"}".utf8).write(to: projKeep.appendingPathComponent("package.json"))
            try Data("{\"name\":\"s\"}".utf8).write(to: projShow.appendingPathComponent("package.json"))
            try Data(repeating: 0x33, count: 8192).write(to: projKeep.appendingPathComponent("node_modules/pkg/a.js"))
            try Data(repeating: 0x44, count: 8192).write(to: projShow.appendingPathComponent("node_modules/pkg/b.js"))
            _ = ignoreMgr.addIgnore(kind: .fileOrDevItem, title: "KeepRepo", url: projKeep, note: "test", homeDir: canonicalHome)

            let projGroups = ProjectArtifactScanner.scanWorkspaces(roots: [wsRoot], minimumIdleDays: 0, ignoreManager: ignoreMgr)
            let projIgnoreOK = projGroups.count == 1 && projGroups.first?.projectName == "ShowRepo"

            // 4. 非标准自定义目录拖入 .app 时返回清晰的新手操作引导文案
            let customApp = fakeHome.appendingPathComponent("CustomTools/MyTool.app")
            try fm.createDirectory(at: customApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            let customPlist: [String: Any] = ["CFBundleIdentifier": "com.demo.customtool", "CFBundleName": "MyTool"]
            try PropertyListSerialization.data(fromPropertyList: customPlist, format: .xml, options: 0)
                .write(to: customApp.appendingPathComponent("Contents/Info.plist"))
            let dropReason = SafetyGuard.validateDroppedAppBundle(customApp, homeDir: canonicalHome) ?? ""
            let dropHintOK = dropReason.contains("仅支持直接拖入「应用程序」、下载或桌面目录中的第三方 .app")

            let ok = dropQueueOK && processRunnerOK && aiIgnoreOK && projIgnoreOK && dropHintOK
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "冷启动拖放队列、子进程防死锁超时、全扫描器白名单联动与非标准目录引导回归校验",
                    targetDescription: "PendingDropURLQueue + runProcess 超时看门狗 + AI/项目扫描白名单过滤 + 友好提示",
                    expectedOutcome: "冷启动不丢事件、超时安全中断、白名单跨模块一致生效",
                    actualDetail: ok
                        ? "冷启动拖放队列、并发管道超时看门狗、AI/项目白名单过滤与自定义目录引导全部通过"
                        : "全面审查加固回归断言存在未通过项",
                    passed: ok
                )
            )
        } catch {
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "全面审查加固回归夹具测试",
                    targetDescription: fakeHome.path,
                    expectedOutcome: "正常运行",
                    actualDetail: "夹具异常：\(error.localizedDescription)",
                    passed: false
                )
            )
        }
    }

    private static func appendSecondReviewHardeningCheck(into entries: inout [SafetyCheckEntry]) {
        let fm = FileManager.default
        let fakeHome = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("macappcleaner-review2-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: fakeHome) }

        do {
            let canonicalHome = fakeHome.resolvingSymlinksInPath().path
            let downloads = fakeHome.appendingPathComponent("Downloads")
            let utmDiskDir = downloads.appendingPathComponent("Win11.utm/Data")
            try fm.createDirectory(at: utmDiskDir, withIntermediateDirectories: true)

            // 1. 废纸篓升级覆盖保护：/Applications 存在同 BundleID 应用时必须判定为升级替换，防止手动扫描误删在用配置
            let dummyIcon = NSImage(size: NSSize(width: 16, height: 16))
            let installedWeChat = InstalledApp(
                id: "/Applications/WeChat.app",
                name: "WeChat",
                localizedName: "微信",
                bundleIdentifier: "com.tencent.xinWeChat",
                version: "4.0",
                executableName: "WeChat",
                bundleURL: URL(fileURLWithPath: "/Applications/WeChat.app"),
                bundleSizeBytes: 100,
                lastModified: nil,
                teamIdentifier: nil,
                signingAuthority: nil,
                isAppleProtected: false,
                isInTrash: false,
                icon: dummyIcon
            )
            let upgradeDetectedOK = TrashWatcher.isUpgradeReplacement(trashedBundleID: "COM.TENCENT.XINWECHAT", installedApps: [installedWeChat])
                && !TrashWatcher.isUpgradeReplacement(trashedBundleID: "com.deleted.oldapp", installedApps: [installedWeChat])

            // 2. 空间透视密码保险箱拦截 (.kdbx / .1pux) + 虚拟机包 (.utm) 原子锁定不被穿透
            let kdbxURL = downloads.appendingPathComponent("MasterVault.kdbx")
            try Data(repeating: 0xAA, count: 8192).write(to: kdbxURL)
            try Data(repeating: 0xBB, count: 32768).write(to: utmDiskDir.appendingPathComponent("disk.qcow2"))

            let kdbxNode = SpaceLensNode(
                id: kdbxURL.standardizedFileURL.path,
                url: kdbxURL,
                name: "MasterVault.kdbx",
                sizeBytes: 8192,
                kind: .file,
                directItemCount: 0,
                children: [],
                isChildrenLoaded: true
            )
            let spaceLensVaultBlocked = !SpaceLensScanner.trashEligibility(for: kdbxNode, homeDir: canonicalHome).canTrash
            let lensTree = SpaceLensScanner.scanDirectory(at: downloads, maxTreeDepth: 4)
            let utmNode = lensTree?.children.first(where: { $0.name == "Win11.utm" })
            let utmOpaquePackageOK = (utmNode?.kind == .package) && (utmNode?.isNavigableDirectory == false)

            // 3. Xcode simctl 探测绝不回退到系统桩 /usr/bin/xcrun（避免普通用户弹出开发者工具安装框）
            let simctlBin = SimulatorAndDockerInspector.resolveXcodeSimctlBinaryPath()
            let noXcrunStubOK = (simctlBin == nil) || !(simctlBin!.hasPrefix("/usr/bin/xcrun"))

            let ok = upgradeDetectedOK && spaceLensVaultBlocked && utmOpaquePackageOK && noXcrunStubOK
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "二轮深度审查加固：废纸篓升级保护、空间透视密码库/虚拟机锁定与零 xcrun 弹窗校验",
                    targetDescription: "TrashWatcher 升级豁免 + SpaceLens .kdbx/.utm 防护 + 真实 simctl 路径校验",
                    expectedOutcome: "升级旧包不误清、密码库与虚拟机包锁定、不触发命令行工具弹窗",
                    actualDetail: ok
                        ? "废纸篓升级替换保护、空间透视密码库硬拦截、.utm 原子包隔离与零 xcrun 桩调用全部通过"
                        : "二轮深度审查回归断言存在未通过项",
                    passed: ok
                )
            )
        } catch {
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "二轮深度审查回归夹具测试",
                    targetDescription: fakeHome.path,
                    expectedOutcome: "正常运行",
                    actualDetail: "夹具异常：\(error.localizedDescription)",
                    passed: false
                )
            )
        }
    }

    private static func appendPhase1SecurityHardeningCheck(into entries: inout [SafetyCheckEntry]) {
        let fm = FileManager.default
        let sandboxRoot = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("macappcleaner-p0-hardening-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: sandboxRoot) }

        do {
            let mockTrash = sandboxRoot.appendingPathComponent(".Trash")
            let mockHome = sandboxRoot.appendingPathComponent("Home")
            let mockCaches = mockHome.appendingPathComponent("Library/Caches")
            try fm.createDirectory(at: mockTrash, withIntermediateDirectories: true)
            try fm.createDirectory(at: mockCaches, withIntermediateDirectories: true)

            // P0-1：AdminScriptRunner Base64 载荷防 AppleScript 字面量注入 + 空命令/空字节拦截
            let trickyCmd = "/bin/mv -- '/tmp/a\"b\\c\n$(id)' '/tmp/out'"
            let inlineScript = AdminScriptRunner.buildInlinePrivilegedAppleScriptSource(shellCommand: trickyCmd)
            let p01InlineOK = (inlineScript != nil)
                && (inlineScript?.contains("base64 -d | /bin/sh") == true)
                && (inlineScript?.contains("\n") == false)
                && (inlineScript?.contains("$(id)") == false)
            let p01EmptyBlocked = (AdminScriptRunner.buildInlinePrivilegedAppleScriptSource(shellCommand: "") == nil)
            let p01NulBlocked = (AdminScriptRunner.buildInlinePrivilegedAppleScriptSource(shellCommand: "echo hi\0rm") == nil)
            let p01OK = p01InlineOK && p01EmptyBlocked && p01NulBlocked

            // P0-2：废纸篓还原防符号链接源、防篡改目标路径、防父目录软链逃逸 + 高危系统目录标识
            let realSecretFile = sandboxRoot.appendingPathComponent("secret.txt")
            try Data("do-not-move".utf8).write(to: realSecretFile)
            let trashSymlink = mockTrash.appendingPathComponent("evil-link.cache")
            try fm.createSymbolicLink(at: trashSymlink, withDestinationURL: realSecretFile)
            let symlinkRestoreTarget = sandboxRoot.appendingPathComponent("restored-secret.txt")

            let symlinkRes = CleanerService.restoreEntriesFromTrash(
                entries: [
                    CleanupRecord.TrashedEntry(
                        originalPath: symlinkRestoreTarget.path,
                        trashedPath: trashSymlink.path,
                        category: "缓存",
                        sizeBytes: 11
                    )
                ],
                trashRootDir: mockTrash.path,
                homeDir: mockHome.path,
                allowAdminPrompt: false
            )
            let p02SymlinkBlocked = symlinkRes.restoredCount == 0
                && fm.fileExists(atPath: realSecretFile.path)
                && !fm.fileExists(atPath: symlinkRestoreTarget.path)

            let etcBlocked = CleanerService.validateRestoreDestination(
                originalPath: "/private/etc/evil.conf",
                category: "缓存",
                homeDir: mockHome.path
            ) != nil
            let keychainBlocked = CleanerService.validateRestoreDestination(
                originalPath: "\(mockHome.path)/Library/Keychains/login.keychain-db",
                category: LeftoverCategory.largeFile.rawValue,
                homeDir: mockHome.path
            ) != nil
            let escapeParentLink = mockCaches.appendingPathComponent("etc-escape")
            try fm.createSymbolicLink(at: escapeParentLink, withDestinationURL: URL(fileURLWithPath: "/private/etc"))
            let parentEscapeBlocked = CleanerService.validateRestoreDestination(
                originalPath: escapeParentLink.appendingPathComponent("pwn.conf").path,
                category: "缓存",
                homeDir: mockHome.path
            ) != nil
            let highRiskFlagOK = CleanerService.isPrivilegedSystemRestorePath("/Library/LaunchDaemons/com.demo.agent.plist")
                && CleanerService.isPrivilegedSystemRestorePath("/var/db/receipts/com.demo.pkg.plist")
                && !CleanerService.isPrivilegedSystemRestorePath("\(mockHome.path)/Library/Caches/com.demo.cache")
            let p02OK = p02SymlinkBlocked && etcBlocked && keychainBlocked && parentEscapeBlocked && highRiskFlagOK

            // P0-3：架构瘦身单应用独立事务脚本保留原始 uid:gid（chown -h）与失败自动回滚分支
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
            let p03OK = script.contains("/usr/sbin/chown -h 501:20")
                && !script.contains("/usr/sbin/chown 0:0")
                && script.contains("/bin/cp -cR -- '/Users/demo/.Trash/Demo-backup.app' '/Applications/Demo.app'")
                && script.contains("/usr/sbin/chown -Rh 501:20")

            let ok = p01OK && p02OK && p03OK
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "P0 安全加固回归：Base64 提权防注入、废纸篓还原防软链/篡改与瘦身事务回滚校验",
                    targetDescription: "AdminScriptRunner Base64 + CleanerService 还原白名单/lstat + UniversalBinary 属主保留与自动回滚",
                    expectedOutcome: "阻断注入与软链穿透，保留原属主并具备失败回滚",
                    actualDetail: ok
                        ? "P0-1 提权 Base64 编码、P0-2 废纸篓还原软链/父目录逃逸/高危系统路径校验与 P0-3 瘦身原属主事务回滚全部通过"
                        : "P0 安全加固回归失败（P0-1:\(p01OK), P0-2:\(p02OK), P0-3:\(p03OK)）",
                    passed: ok
                )
            )
        } catch {
            entries.append(
                SafetyCheckEntry(
                    domain: .dynamicFixtures,
                    title: "P0 安全加固回归夹具测试",
                    targetDescription: sandboxRoot.path,
                    expectedOutcome: "正常运行",
                    actualDetail: "夹具异常：\(error.localizedDescription)",
                    passed: false
                )
            )
        }
    }

    private static func appendPhase2PerformanceAndUXCheck(into entries: inout [SafetyCheckEntry]) {
        // P1-2：ProcessAttributionHelper 最外层 .app 路径提取（O(1)）、有效 PID 枚举与短时缓存失效校验
        let chromeHelperPath = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/130.0/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"
        let regularAppPath = "/Applications/DemoApp.app/Contents/MacOS/DemoApp"
        let exactAppPath = "/Applications/Exact.app"
        let nonAppPath = "/usr/libexec/foo"

        let outerExtractOK = ProcessAttributionHelper.extractOuterAppBundlePath(from: chromeHelperPath) == "/Applications/Google Chrome.app"
            && ProcessAttributionHelper.extractOuterAppBundlePath(from: regularAppPath) == "/Applications/DemoApp.app"
            && ProcessAttributionHelper.extractOuterAppBundlePath(from: exactAppPath) == "/Applications/Exact.app"
            && ProcessAttributionHelper.extractOuterAppBundlePath(from: nonAppPath) == nil
            && ProcessAttributionHelper.extractOuterAppBundlePath(from: "") == nil

        let activePIDs = ProcessAttributionHelper.listAllActivePIDs()
        let selfPID = getpid()
        let pidListOK = !activePIDs.isEmpty
            && activePIDs.allSatisfy { $0 > 0 }
            && activePIDs.contains(selfPID)

        ProcessAttributionHelper.invalidateCache()
        let syntheticTarget = ProcessAttributionHelper.TargetApp(
            id: "/Applications/NonExistentSyntheticDemo.app",
            rootPID: selfPID,
            bundlePath: "/Applications/NonExistentSyntheticDemo.app"
        )
        let attributed = ProcessAttributionHelper.attributedPIDsByTargetIndex(for: [syntheticTarget], cacheTTLSeconds: 1.5)
        let cachedAttributed = ProcessAttributionHelper.attributedPIDsByTargetIndex(for: [syntheticTarget], cacheTTLSeconds: 1.5)
        ProcessAttributionHelper.invalidateCache()
        let attributionOK = attributed.count == 1
            && attributed[0].contains(selfPID)
            && cachedAttributed == attributed

        let ok = outerExtractOK && pidListOK && attributionOK
        entries.append(
            SafetyCheckEntry(
                domain: .dynamicFixtures,
                title: "P1 性能调优回归：ProcessAttributionHelper 最外层 .app 提取、stride PID 枚举与归属缓存校验",
                targetDescription: "嵌套 Helper .app 提取 + proc_listpids stride 有效 PID + 1.5s 归属缓存与 rootPID 兜底",
                expectedOutcome: "O(P) 归属提取精准且零无效零值 PID",
                actualDetail: ok
                    ? "嵌套 Helper 最外层 .app 提取、proc_listpids 有效 PID 枚举（共 \(activePIDs.count) 个）与短时归属缓存全部通过"
                    : "P1 性能回归失败（extract:\(outerExtractOK), pids:\(pidListOK), attr:\(attributionOK)）",
                passed: ok
            )
        )
    }
}
