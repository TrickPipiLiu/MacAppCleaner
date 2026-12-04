import Foundation

/// 孤儿残留扫描引擎：对比全盘现存应用指纹，识别已卸载应用遗留在 ~/Library 与 /Library 的无主数据
enum OrphanScanner {

    private static let reverseDNSPrefixes: [String] = [
        "com.", "org.", "io.", "net.", "app.", "dev.", "me.", "co.", "tv.", "us.", "de.", "uk.", "jp.", "cn.", "cc.", "xyz.", "pro.", "studio.", "software."
    ]

    static func scanOrphans() -> [OrphanGroup] {
        let footprint = AppScanner.collectInstalledSystemFootprint()
        let fm = FileManager.default
        let home = NSHomeDirectory()

        let scanTargets: [(URL, LeftoverCategory)] = [
            (URL(fileURLWithPath: "\(home)/Library/Application Support"), .appSupport),
            (URL(fileURLWithPath: "\(home)/Library/Caches"), .caches),
            (URL(fileURLWithPath: "\(home)/Library/Preferences"), .preferences),
            (URL(fileURLWithPath: "\(home)/Library/Containers"), .containers),
            (URL(fileURLWithPath: "\(home)/Library/Saved Application State"), .savedState),
            (URL(fileURLWithPath: "\(home)/Library/HTTPStorages"), .httpWebKit),
            (URL(fileURLWithPath: "\(home)/Library/WebKit"), .httpWebKit),
            (URL(fileURLWithPath: "\(home)/Library/LaunchAgents"), .launchAgents),
            (URL(fileURLWithPath: "/Library/LaunchAgents"), .launchAgents),
            (URL(fileURLWithPath: "/Library/LaunchDaemons"), .launchDaemons),
            (URL(fileURLWithPath: "/Library/PrivilegedHelperTools"), .privilegedHelpers)
        ]

        var groupedItems: [String: [LeftoverItem]] = [:]
        var brokenLaunchGroupKeys = Set<String>()

        for (dirURL, category) in scanTargets {
            guard let children = try? fm.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for itemURL in children {
                guard SafetyGuard.isSafeToTrash(itemURL) else { continue }
                let rawName = itemURL.lastPathComponent
                let lowerName = rawName.lowercased()

                // 跳过系统与常见开发者 CLI 前缀
                if SafetyGuard.developerAndSystemIdentifierPrefixes.contains(where: { lowerName.hasPrefix($0) }) {
                    continue
                }
                // 排除自身
                if lowerName.contains("macappcleaner") {
                    continue
                }

                // 优先检查 LaunchAgents / LaunchDaemons 是否指向已不存在的可执行文件（铁证级孤儿自启项）
                if (category == .launchAgents || category == .launchDaemons), lowerName.hasSuffix(".plist") {
                    let parsed = PkgReceiptInspector.parseLaunchdPlist(at: itemURL)
                    if let execPath = parsed.executablePath,
                       !execPath.isEmpty,
                       !fm.fileExists(atPath: execPath) {
                        let baseKey = normalizeGroupKey(from: parsed.label ?? String(lowerName.dropLast(6)))
                        guard !matchesInstalledFootprint(candidateID: baseKey, footprint: footprint) else { continue }

                        let item = LeftoverItem(
                            id: itemURL.standardizedFileURL.path,
                            url: itemURL,
                            category: category,
                            confidence: .exact,
                            matchReason: "启动项指向的可执行文件已不存在 (\(execPath))",
                            sizeBytes: SafetyGuard.calculateSizeBytes(at: itemURL),
                            requiresAdmin: SafetyGuard.requiresAdminToModify(itemURL),
                            isSelected: true
                        )
                        groupedItems[baseKey, default: []].append(item)
                        brokenLaunchGroupKeys.insert(baseKey)
                        continue
                    }
                }

                // 仅对规范逆向域名格式条目进行孤儿比对，避免误报用户在 Application Support 自建的普通文件夹或 CLI 目录
                guard let extractedID = extractReverseDNSIdentifier(from: lowerName, category: category) else {
                    continue
                }
                if SafetyGuard.developerAndSystemIdentifierPrefixes.contains(where: { extractedID.hasPrefix($0) }) {
                    continue
                }

                // 若匹配任何现存已安装应用的 Bundle ID 或应用名，说明仍在使用中，跳过
                if matchesInstalledFootprint(candidateID: extractedID, footprint: footprint) {
                    continue
                }

                let groupKey = normalizeGroupKey(from: extractedID)
                // 对已卸载应用的沙盒容器与窗口保存状态赋予高置信度；单独偏好或缓存标记为可核对或高关联
                let confidence: MatchConfidence = {
                    switch category {
                    case .savedState, .containers:
                        return .high
                    case .launchAgents, .launchDaemons, .privilegedHelpers:
                        return .heuristic
                    default:
                        return .heuristic
                    }
                }()

                let size = SafetyGuard.calculateSizeBytes(at: itemURL)
                // 过滤掉 0 字节空壳或极小无意义系统占位
                if size == 0 && category == .preferences {
                    continue
                }

                let item = LeftoverItem(
                    id: itemURL.standardizedFileURL.path,
                    url: itemURL,
                    category: category,
                    confidence: confidence,
                    matchReason: "未在本机检测到关联的已安装应用 (\(extractedID))",
                    sizeBytes: size,
                    requiresAdmin: SafetyGuard.requiresAdminToModify(itemURL),
                    isSelected: confidence == .exact || confidence == .high
                )
                groupedItems[groupKey, default: []].append(item)
            }
        }

        var groups: [OrphanGroup] = []
        for (key, var items) in groupedItems {
            // 若同一个旧软件同时在 2 个及以上目录留下逆向域名痕迹（如既有 Preferences 又有 Caches/Application Support），提升置信度为高置信关联
            let hasBroken = brokenLaunchGroupKeys.contains(key)
            if items.count >= 2 && !hasBroken {
                items = items.map { existing in
                    var updated = existing
                    if updated.confidence == .heuristic && !existing.requiresAdmin {
                        updated = LeftoverItem(
                            id: existing.id,
                            url: existing.url,
                            category: existing.category,
                            confidence: .high,
                            matchReason: "多处目录同时遗留同一已卸载应用标识 (\(key))",
                            sizeBytes: existing.sizeBytes,
                            requiresAdmin: existing.requiresAdmin,
                            isSelected: true
                        )
                    }
                    return updated
                }
            }

            let sortedItems = items.sorted { $0.sizeBytes > $1.sizeBytes }
            let friendlyTitle = inferReadableName(fromGroupKey: key)
            groups.append(
                OrphanGroup(
                    id: key,
                    identifierHint: key,
                    displayTitle: friendlyTitle,
                    items: sortedItems,
                    hasBrokenLaunchItem: hasBroken
                )
            )
        }

        return groups.sorted { lhs, rhs in
            if lhs.hasBrokenLaunchItem != rhs.hasBrokenLaunchItem {
                return lhs.hasBrokenLaunchItem && !rhs.hasBrokenLaunchItem
            }
            if lhs.highestConfidence != rhs.highestConfidence {
                return lhs.highestConfidence < rhs.highestConfidence
            }
            return lhs.totalSizeBytes > rhs.totalSizeBytes
        }
    }

    private static func extractReverseDNSIdentifier(from lowerName: String, category: LeftoverCategory) -> String? {
        guard reverseDNSPrefixes.contains(where: { lowerName.hasPrefix($0) }) else {
            return nil
        }
        var cleaned = lowerName
        let suffixes = [".savedstate", ".plist", ".binarycookies", ".sfl2", ".sfl3"]
        for suffix in suffixes where cleaned.hasSuffix(suffix) {
            cleaned = String(cleaned.dropLast(suffix.count))
            break
        }
        let parts = cleaned.split(separator: ".")
        guard parts.count >= 3 else { return nil }

        // 跳过共享大厂的通用守护组件（如 com.microsoft.autoupdate2, com.google.keystone 等在仍有同厂应用时容易共享）
        if SafetyGuard.sharedVendorFolderNames.contains(String(parts[1])) {
            let third = String(parts[2])
            let sharedKeywords = ["keystone", "autoupdate", "updater", "licensing", "ipc", "oneauth", "crashreporter", "helper"]
            if sharedKeywords.contains(where: { third.contains($0) }) {
                return nil
            }
        }
        return cleaned
    }

    private static func matchesInstalledFootprint(candidateID: String, footprint: InstalledSystemFootprint) -> Bool {
        let lower = candidateID.lowercased()
        if footprint.bundleIdentifiers.contains(lower) {
            return true
        }
        for installedID in footprint.bundleIdentifiers {
            if lower.hasPrefix(installedID + ".") || installedID.hasPrefix(lower + ".") {
                return true
            }
            // 同反转域名三段前缀一致视为已安装应用的辅助模块（如 com.spotify.client 与 com.spotify.client.startuphelper）
            let candParts = lower.split(separator: ".")
            let instParts = installedID.split(separator: ".")
            if candParts.count >= 3 && instParts.count >= 3,
               candParts[0] == instParts[0] && candParts[1] == instParts[1] && candParts[2] == instParts[2] {
                return true
            }
        }

        // 最后一段名称与已安装应用名比对
        let segments = lower.split(separator: ".").map(String.init)
        if let lastSeg = segments.last {
            let norm = AppScanner.normalizeToken(lastSeg)
            if norm.count >= 4 && footprint.normalizedAppNames.contains(norm) {
                return true
            }
        }
        if segments.count >= 3 {
            let thirdNorm = AppScanner.normalizeToken(segments[2])
            if thirdNorm.count >= 4 && footprint.normalizedAppNames.contains(thirdNorm) {
                return true
            }
        }
        return false
    }

    private static func normalizeGroupKey(from rawID: String) -> String {
        let parts = rawID.lowercased().split(separator: ".").map(String.init)
        if parts.count >= 3 {
            return "\(parts[0]).\(parts[1]).\(parts[2])"
        }
        return rawID.lowercased()
    }

    private static func inferReadableName(fromGroupKey key: String) -> String {
        let parts = key.split(separator: ".").map(String.init)
        guard parts.count >= 3 else { return key }
        let vendor = parts[1].capitalized
        let appPart = parts[2].replacingOccurrences(of: "-", with: " ").capitalized
        if vendor.lowercased() == appPart.lowercased() {
            return appPart
        }
        return "\(appPart) (\(vendor))"
    }
}
