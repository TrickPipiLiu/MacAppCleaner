import Foundation

/// 预加载内存目录与收据快照：将 N 款应用批量预扫描时的 O(N × 19) 目录枚举与 plist 解析压缩为单次 O(1) 内存读取
struct LeftoverEnvironmentSnapshot {
    struct IndexedEntry {
        let url: URL
        let itemLower: String
        let baseWithoutPlist: String
        let normalizedBase: String
        let isDiagnosticReportDir: Bool
    }

    struct TargetBucket {
        let category: LeftoverCategory
        let isDiagnosticReportDir: Bool
        let entries: [IndexedEntry]
        let vendorSubEntries: [String: [(url: URL, subLower: String, normalizedSub: String)]]
    }

    let buckets: [TargetBucket]
    let launchdExecutableByPath: [String: String]
    let thirdPartyReceipts: [PkgReceiptMetadata]
    let allBundleIDsByTwoSegPrefix: [String: [String]]
}

/// 多维指纹关联残留扫描引擎（支持单应用即时扫描与全量预索引快照高速批量扫描）
enum LeftoverScanner {

    private struct SearchTarget {
        let directory: URL
        let category: LeftoverCategory
    }

    private static func standardTargets(home: String) -> [SearchTarget] {
        [
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/Application Support"), category: .appSupport),
            SearchTarget(directory: URL(fileURLWithPath: "/Library/Application Support"), category: .appSupport),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/Caches"), category: .caches),
            SearchTarget(directory: URL(fileURLWithPath: "/Library/Caches"), category: .caches),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/Preferences"), category: .preferences),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/Preferences/ByHost"), category: .preferences),
            SearchTarget(directory: URL(fileURLWithPath: "/Library/Preferences"), category: .preferences),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/Containers"), category: .containers),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/Group Containers"), category: .groupContainers),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/Saved Application State"), category: .savedState),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/HTTPStorages"), category: .httpWebKit),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/WebKit"), category: .httpWebKit),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/Logs"), category: .logsAndCrash),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/Logs/DiagnosticReports"), category: .logsAndCrash),
            SearchTarget(directory: URL(fileURLWithPath: "/Library/Logs"), category: .logsAndCrash),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/LaunchAgents"), category: .launchAgents),
            SearchTarget(directory: URL(fileURLWithPath: "/Library/LaunchAgents"), category: .launchAgents),
            SearchTarget(directory: URL(fileURLWithPath: "/Library/LaunchDaemons"), category: .launchDaemons),
            SearchTarget(directory: URL(fileURLWithPath: "/Library/PrivilegedHelperTools"), category: .privilegedHelpers)
        ]
    }

    /// 一次性采集全机 Library 目录树索引、Launchd Plist 目标与收据快照（耗时 < 25ms，供全量并发预扫共享只读访问）
    static func captureEnvironmentSnapshot(installedApps: [InstalledApp]) -> LeftoverEnvironmentSnapshot {
        let home = NSHomeDirectory()
        let targets = standardTargets(home: home)

        var buckets: [LeftoverEnvironmentSnapshot.TargetBucket] = []
        buckets.reserveCapacity(targets.count)
        var launchdExecMap: [String: String] = [:]

        for target in targets {
            guard let children = try? FileManager.default.contentsOfDirectory(
                at: target.directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }

            let isDiag = (target.directory.lastPathComponent == "DiagnosticReports")
            var indexed: [LeftoverEnvironmentSnapshot.IndexedEntry] = []
            indexed.reserveCapacity(children.count)
            var vendorSubMap: [String: [(url: URL, subLower: String, normalizedSub: String)]] = [:]

            for itemURL in children {
                let itemLower = itemURL.lastPathComponent.lowercased()
                if SafetyGuard.isAppleProtectedIdentifier(itemLower) {
                    continue
                }

                if (target.category == .appSupport || target.category == .caches || target.category == .logsAndCrash),
                   SafetyGuard.sharedVendorFolderNames.contains(itemLower) {
                    if let subItems = try? FileManager.default.contentsOfDirectory(at: itemURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                        vendorSubMap[itemURL.path] = subItems.map { subURL in
                            let sLower = subURL.lastPathComponent.lowercased()
                            return (subURL, sLower, AppScanner.normalizeToken(sLower))
                        }
                    }
                    indexed.append(
                        LeftoverEnvironmentSnapshot.IndexedEntry(
                            url: itemURL,
                            itemLower: itemLower,
                            baseWithoutPlist: itemLower,
                            normalizedBase: itemLower,
                            isDiagnosticReportDir: isDiag
                        )
                    )
                    continue
                }

                if (target.category == .launchAgents || target.category == .launchDaemons),
                   itemLower.hasSuffix(".plist") {
                    if let execPath = PkgReceiptInspector.parseLaunchdPlist(at: itemURL).executablePath, !execPath.isEmpty {
                        launchdExecMap[itemURL.path] = execPath
                    }
                }

                let baseNoPlist = itemLower.hasSuffix(".plist") ? String(itemLower.dropLast(6)) : itemLower
                let normBase = isDiag ? "" : AppScanner.normalizeToken(baseNoPlist)

                indexed.append(
                    LeftoverEnvironmentSnapshot.IndexedEntry(
                        url: itemURL,
                        itemLower: itemLower,
                        baseWithoutPlist: baseNoPlist,
                        normalizedBase: normBase,
                        isDiagnosticReportDir: isDiag
                    )
                )
            }

            buckets.append(
                LeftoverEnvironmentSnapshot.TargetBucket(
                    category: target.category,
                    isDiagnosticReportDir: isDiag,
                    entries: indexed,
                    vendorSubEntries: vendorSubMap
                )
            )
        }

        var prefixMap: [String: [String]] = [:]
        for app in installedApps {
            let bid = app.bundleIdentifier.lowercased()
            guard !bid.isEmpty else { continue }
            let key = twoSegmentPrefix(of: bid)
            prefixMap[key, default: []].append(bid)
        }

        let receipts = PkgReceiptInspector.loadAllThirdPartyReceipts()
        return LeftoverEnvironmentSnapshot(
            buckets: buckets,
            launchdExecutableByPath: launchdExecMap,
            thirdPartyReceipts: receipts,
            allBundleIDsByTwoSegPrefix: prefixMap
        )
    }

    static func scanLeftovers(
        for app: InstalledApp,
        includeAppBundleItself: Bool,
        otherInstalledApps: [InstalledApp] = [],
        snapshot: LeftoverEnvironmentSnapshot? = nil
    ) -> [LeftoverItem] {
        if app.isAppleProtected {
            return []
        }

        let env = snapshot ?? captureEnvironmentSnapshot(installedApps: otherInstalledApps)
        let fm = FileManager.default
        var results: [LeftoverItem] = []
        var seenPaths = Set<String>()

        func appendCandidate(url: URL, category: LeftoverCategory, confidence: MatchConfidence, reason: String, precomputedSize: Int64? = nil) {
            let stdPath = url.standardizedFileURL.path
            guard seenPaths.insert(stdPath).inserted,
                  fm.fileExists(atPath: stdPath),
                  SafetyGuard.isSafeToTrash(url) else {
                return
            }
            let size = precomputedSize ?? SafetyGuard.calculateSizeBytes(at: url)
            let needsAdmin = SafetyGuard.requiresAdminToModify(url)
            results.append(
                LeftoverItem(
                    id: stdPath,
                    url: url,
                    category: category,
                    confidence: confidence,
                    matchReason: reason,
                    sizeBytes: size,
                    requiresAdmin: needsAdmin,
                    isSelected: confidence.defaultSelected
                )
            )
        }

        if includeAppBundleItself && !app.isInTrash {
            let knownSize: Int64? = app.bundleSizeBytes > 0 ? app.bundleSizeBytes : nil
            appendCandidate(
                url: app.bundleURL,
                category: .appBundle,
                confidence: .exact,
                reason: "目标应用主程序包",
                precomputedSize: knownSize
            )
        }

        let bundleID = app.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleIDLower = bundleID.lowercased()
        let teamIDLower = app.teamIdentifier?.lowercased()
        let appBundlePathSlash = app.bundleURL.path + "/"
        let lastSegmentOfBundleID = bundleIDLower.split(separator: ".").last.map(String.init) ?? ""

        // 兼容 App Store / 企业包前置 10 位 TeamID 的 Bundle ID（如 5ZSL2CJU2T.com.dingtalk.mac -> com.dingtalk.mac）及 iWork 套件容器别名
        var candidateBundleIDs: [String] = []
        if !bundleIDLower.isEmpty {
            candidateBundleIDs.append(bundleIDLower)
            let parts = bundleIDLower.split(separator: ".").map(String.init)
            if parts.count >= 4, parts[0].count == 10, parts[0].allSatisfy({ $0.isLetter || $0.isNumber }) {
                let stripped = parts.dropFirst().joined(separator: ".")
                if !stripped.isEmpty {
                    candidateBundleIDs.append(stripped)
                }
            }
            switch bundleIDLower {
            case "com.apple.keynote":
                candidateBundleIDs.append("com.apple.iwork.keynote")
            case "com.apple.pages":
                candidateBundleIDs.append("com.apple.iwork.pages")
            case "com.apple.numbers":
                candidateBundleIDs.append("com.apple.iwork.numbers")
            default:
                break
            }
        }

        let otherHasSameTeam: Bool = {
            guard let tid = teamIDLower, !tid.isEmpty else { return false }
            return otherInstalledApps.contains { $0.id != app.id && $0.teamIdentifier?.lowercased() == tid }
        }()

        let vendorThreeSegPrefix: String? = {
            let parts = bundleIDLower.split(separator: ".").map(String.init)
            guard parts.count >= 3, !SafetyGuard.sharedVendorFolderNames.contains(parts[1]) else { return nil }
            let p = "\(parts[0]).\(parts[1]).\(parts[2])"
            return p.count >= 10 ? p : nil
        }()

        var exactSafeNames = Set<String>()
        for candidateName in [
            app.name,
            app.localizedName,
            app.bundleURL.deletingPathExtension().lastPathComponent
        ] {
            let trimmed = candidateName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !SafetyGuard.isUnsafeGenericOrVendorName(trimmed) {
                exactSafeNames.insert(trimmed.lowercased())
                let compact = AppScanner.normalizeToken(trimmed)
                if compact.count >= 4 && !SafetyGuard.isUnsafeGenericOrVendorName(compact) {
                    exactSafeNames.insert(compact)
                }
            }
        }

        for bucket in env.buckets {
            for entry in bucket.entries {
                let itemURL = entry.url
                let itemLower = entry.itemLower

                // 1. 共享大厂父目录子项匹配
                if let subList = bucket.vendorSubEntries[itemURL.path] {
                    guard !exactSafeNames.isEmpty else { continue }
                    let vendorDisplay = itemURL.lastPathComponent
                    for sub in subList {
                        if exactSafeNames.contains(sub.subLower) || exactSafeNames.contains(sub.normalizedSub) {
                            appendCandidate(
                                url: sub.url,
                                category: bucket.category,
                                confidence: .high,
                                reason: "共享厂商目录 (\(vendorDisplay)) 下的专属应用子目录"
                            )
                            continue
                        }

                        var matchedVersioned = false
                        for safeName in exactSafeNames where safeName.count >= 4 {
                            if sub.normalizedSub.hasPrefix(safeName) {
                                let suffix = sub.normalizedSub.dropFirst(safeName.count)
                                if !suffix.isEmpty && suffix.allSatisfy({ $0.isNumber || $0 == "." }) {
                                    appendCandidate(
                                        url: sub.url,
                                        category: bucket.category,
                                        confidence: .high,
                                        reason: "共享厂商目录 (\(vendorDisplay)) 下的带版本号专属目录"
                                    )
                                    matchedVersioned = true
                                    break
                                }
                            }
                        }
                        if matchedVersioned { continue }

                        if lastSegmentOfBundleID.count >= 5 && sub.subLower == lastSegmentOfBundleID {
                            appendCandidate(
                                url: sub.url,
                                category: bucket.category,
                                confidence: .heuristic,
                                reason: "共享厂商目录下疑似子目录，建议核对后再勾选"
                            )
                        }
                    }
                    continue
                }

                // 2. O(1) 同前缀哈希桶快速排除属于本机其他同厂兄弟软件的目录
                if belongsToAnotherSiblingFast(
                    itemLower: itemLower,
                    targetBundleID: bundleIDLower,
                    bundleIDsByPrefix: env.allBundleIDsByTwoSegPrefix
                ) {
                    continue
                }

                // 3. Bundle ID（含去 TeamID 前缀与套件容器别名）与 Group Container 精确匹配
                if !candidateBundleIDs.isEmpty {
                    var matchedExactID: String?
                    for candID in candidateBundleIDs {
                        if itemLower == candID
                            || itemLower == "\(candID).plist"
                            || itemLower == "\(candID).savedstate"
                            || itemLower == "\(candID).binarycookies"
                            || itemLower.hasPrefix("\(candID).") {
                            matchedExactID = candID
                            break
                        }
                    }
                    if let hitID = matchedExactID {
                        appendCandidate(
                            url: itemURL,
                            category: bucket.category,
                            confidence: .exact,
                            reason: "匹配应用唯一标识符 (\(hitID))"
                        )
                        continue
                    }

                    if bucket.category == .groupContainers {
                        if candidateBundleIDs.contains(where: { itemLower == "group.\($0)" || itemLower.hasPrefix("group.\($0).") }) {
                            appendCandidate(
                                url: itemURL,
                                category: .groupContainers,
                                confidence: .exact,
                                reason: "匹配应用专属 Group Container"
                            )
                            continue
                        }
                        if let tid = teamIDLower, !tid.isEmpty {
                            if candidateBundleIDs.contains(where: { itemLower == "\(tid).\($0)" || itemLower.hasPrefix("\(tid).\($0).") }) {
                                appendCandidate(
                                    url: itemURL,
                                    category: .groupContainers,
                                    confidence: .exact,
                                    reason: "匹配签名团队 ID (\(app.teamIdentifier ?? "")) 与 Bundle ID"
                                )
                                continue
                            }
                            if itemLower.hasPrefix("\(tid).") {
                                if !otherHasSameTeam {
                                    appendCandidate(
                                        url: itemURL,
                                        category: .groupContainers,
                                        confidence: .heuristic,
                                        reason: "同开发者团队签名容器 (\(app.teamIdentifier ?? ""))，请确认是否独享"
                                    )
                                }
                                continue
                            }
                        }
                    }
                }

                // 4. LaunchAgents / LaunchDaemons 预解析缓存匹配
                if (bucket.category == .launchAgents || bucket.category == .launchDaemons),
                   let execPath = env.launchdExecutableByPath[itemURL.path],
                   execPath.hasPrefix(appBundlePathSlash) {
                    appendCandidate(
                        url: itemURL,
                        category: bucket.category,
                        confidence: .exact,
                        reason: "服务启动路径直接指向 \(app.bundleURL.lastPathComponent)"
                    )
                    continue
                }

                // 5. DiagnosticReports 崩溃转储前缀匹配
                if bucket.isDiagnosticReportDir {
                    for safeName in exactSafeNames where safeName.count >= 4 {
                        if itemLower.hasPrefix(safeName + "-") || itemLower.hasPrefix(safeName + "_") {
                            appendCandidate(
                                url: itemURL,
                                category: .logsAndCrash,
                                confidence: .high,
                                reason: "应用历史崩溃诊断日志"
                            )
                            break
                        }
                    }
                    continue
                }

                // 6. 精确安全名称匹配
                if exactSafeNames.contains(entry.baseWithoutPlist) || exactSafeNames.contains(entry.normalizedBase) {
                    appendCandidate(
                        url: itemURL,
                        category: bucket.category,
                        confidence: .high,
                        reason: "目录或配置文件名与应用名称一致"
                    )
                    continue
                }

                // 7. 逆向域名三段前缀启发式匹配
                if let prefix3 = vendorThreeSegPrefix, itemLower.hasPrefix(prefix3) {
                    appendCandidate(
                        url: itemURL,
                        category: bucket.category,
                        confidence: .heuristic,
                        reason: "共享域名前缀 (\(prefix3))，默认不勾选请人工核实"
                    )
                }
            }
        }

        let receiptItems = PkgReceiptInspector.findAssociatedReceiptItems(
            for: app,
            otherInstalledApps: otherInstalledApps,
            preloadedReceipts: env.thirdPartyReceipts
        )
        for rItem in receiptItems {
            if seenPaths.insert(rItem.url.standardizedFileURL.path).inserted {
                results.append(rItem)
            }
        }

        return results.sorted { lhs, rhs in
            if lhs.category == .appBundle && rhs.category != .appBundle { return true }
            if rhs.category == .appBundle && lhs.category != .appBundle { return false }
            if lhs.confidence != rhs.confidence {
                return lhs.confidence < rhs.confidence
            }
            return lhs.sizeBytes > rhs.sizeBytes
        }
    }

    private static func twoSegmentPrefix(of lowerID: String) -> String {
        var dotCount = 0
        var endIdx = lowerID.startIndex
        for idx in lowerID.indices {
            if lowerID[idx] == "." {
                dotCount += 1
                if dotCount == 2 {
                    endIdx = idx
                    break
                }
            }
        }
        if dotCount >= 2 {
            return String(lowerID[..<endIdx])
        }
        return lowerID
    }

    private static func belongsToAnotherSiblingFast(
        itemLower: String,
        targetBundleID: String,
        bundleIDsByPrefix: [String: [String]]
    ) -> Bool {
        let key = twoSegmentPrefix(of: itemLower)
        guard let bucket = bundleIDsByPrefix[key] else { return false }
        for sib in bucket where sib != targetBundleID {
            if itemLower == sib || itemLower == "\(sib).plist" || itemLower.hasPrefix("\(sib).") {
                if targetBundleID.isEmpty || !sib.hasPrefix(targetBundleID + ".") {
                    return true
                }
            }
        }
        return false
    }
}
