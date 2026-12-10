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

/// 生产态轻量只读安全边界审计服务（零磁盘写入、零 /tmp 临时夹具，Release 与 Debug 构建始终可用）
enum SafetyAuditService {

    /// 执行纯只读安全边界规则审计并返回报告
    static func runReadOnlyAudit() -> SafetyAuditReport {
        let startTime = DispatchTime.now()
        var entries: [SafetyCheckEntry] = []
        appendReadOnlyChecks(into: &entries)
        let elapsedNs = DispatchTime.now().uptimeNanoseconds - startTime.uptimeNanoseconds
        let elapsedMs = max(1, Int(elapsedNs / 1_000_000))
        return SafetyAuditReport(
            executedAt: Date(),
            durationMilliseconds: elapsedMs,
            entries: entries
        )
    }

    /// 追加全部纯只读静态规则与纯内存边界校验项
    static func appendReadOnlyChecks(into entries: inout [SafetyCheckEntry]) {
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

        // 纯内存规则与排序边界核验（零磁盘 I/O）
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

        appendCombinedSortCheck(into: &entries)
    }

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
}
