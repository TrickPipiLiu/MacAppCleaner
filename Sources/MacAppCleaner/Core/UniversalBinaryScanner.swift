import Foundation
import AppKit
import Darwin

/// 本机芯片原生指令集架构描述
enum HostCPUArchitecture: String {
    case arm64 = "arm64"
    case x86_64 = "x86_64"

    static var current: HostCPUArchitecture {
        #if arch(arm64)
        return .arm64
        #else
        return .x86_64
        #endif
    }

    var nativeCPUType: Int32 {
        switch self {
        case .arm64:  return 0x0100_000c // CPU_TYPE_ARM64
        case .x86_64: return 0x0100_0007 // CPU_TYPE_X86_64
        }
    }

    var foreignCPUType: Int32 {
        switch self {
        case .arm64:  return 0x0100_0007 // 剥离冗余 Intel x86_64 切片
        case .x86_64: return 0x0100_000c // 剥离冗余 Apple Silicon arm64 切片
        }
    }

    var chipDisplayName: String {
        switch self {
        case .arm64:  return "Apple Silicon (arm64)"
        case .x86_64: return "Intel (x86_64)"
        }
    }

    var redundantArchDisplayName: String {
        switch self {
        case .arm64:  return "Intel (x86_64)"
        case .x86_64: return "Apple Silicon (arm64)"
        }
    }
}

/// 单个 Mach-O Fat 架构切片偏移信息
struct FatSliceDescriptor: Equatable {
    let cpuType: Int32
    let cpuSubtype: Int32
    let offset: UInt64
    let size: UInt64
    let align: UInt32
}

/// 应用包内单个可安全剥离冗余架构的 Mach-O 文件条目
struct UniversalBinaryFileEntry: Hashable {
    let relativePath: String
    let fullPath: String
    let originalBytes: Int64
    let nativeBytes: Int64
    let reclaimableBytes: Int64
}

/// 应用架构瘦身准入与豁免分类
enum UniversalAppImmunityKind: Equatable {
    case eligible
    case appStoreProtected
}

/// 单个已安装应用的通用二进制巡检结果
struct UniversalThinCandidateApp: Identifiable, Hashable {
    let id: String
    let app: InstalledApp
    let immunity: UniversalAppImmunityKind
    let isRunning: Bool
    let requiresAdmin: Bool
    /// 是否包含 Electron Framework / app.asar 等常见内置自校验运行时（提示用户若瘦身后报自检异常可在审计日志一键还原）
    let hasSelfCheckRuntimeHint: Bool
    let binaryEntries: [UniversalBinaryFileEntry]
    let skippedRawSealedCount: Int
    let totalAppBytes: Int64
    let reclaimableBytes: Int64
    var isSelected: Bool

    var estimatedAfterBytes: Int64 {
        max(0, totalAppBytes - reclaimableBytes)
    }

    var savingsPercentage: Int {
        guard totalAppBytes > 0, reclaimableBytes > 0 else { return 0 }
        return max(1, Int((Double(reclaimableBytes) / Double(totalAppBytes) * 100.0).rounded()))
    }

    var isLocked: Bool {
        immunity != .eligible
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(isSelected)
        hasher.combine(reclaimableBytes)
    }

    static func == (lhs: UniversalThinCandidateApp, rhs: UniversalThinCandidateApp) -> Bool {
        lhs.id == rhs.id && lhs.isSelected == rhs.isSelected && lhs.reclaimableBytes == rhs.reclaimableBytes
    }
}

/// 通用二进制巡检汇总报告
struct UniversalScanReport {
    let hostArch: HostCPUArchitecture
    let candidates: [UniversalThinCandidateApp]
    let alreadySingleArchCount: Int
}

/// 纯原生 Swift Mach-O 通用二进制解析与无损架构剥离引擎（零依赖 /usr/bin/lipo，未装 Xcode 命令行工具的小白电脑开箱即用）
enum UniversalBinaryScanner {

    private static let fatMagic32: UInt32 = 0xcafe_babe
    private static let fatMagic64: UInt32 = 0xcafe_babf

    // 单架构 Mach-O 魔数（用于二次核验切片真实性，100% 杜绝误伤同样以 0xCAFEBABE 开头的 Java .class 字节码文件！）
    private static let mhMagic64LE: UInt32 = 0xcffa_edfe // 0xfeedfacf 小端字节序在磁盘上的大端读值
    private static let mhMagic64BE: UInt32 = 0xfeed_facf
    private static let mhMagic32LE: UInt32 = 0xcefa_edfe // 0xfeedface 小端字节序
    private static let mhMagic32BE: UInt32 = 0xfeed_face

    /// 判断应用是否属于 Mac App Store 商店分发签名应用（含 _MASReceipt 或 Apple Mac OS Application Signing 证书）
    static func isMacAppStoreApp(_ app: InstalledApp) -> Bool {
        if let auth = app.signingAuthority, auth == "Apple Mac OS Application Signing" {
            return true
        }
        let receiptURL = app.bundleURL.appendingPathComponent("Contents/_MASReceipt/receipt")
        return FileManager.default.fileExists(atPath: receiptURL.path)
    }

    /// 多核并行扫描所有已安装应用中的 Universal 通用二进制可瘦身空间
    static func scanAllInstalledApps(
        hostArch: HostCPUArchitecture = .current,
        runningBundleIDs: Set<String>,
        runningBundlePaths: Set<String>,
        ignoreManager: UserIgnoreListManager = .shared
    ) -> UniversalScanReport {
        let installedApps = AppScanner.scanInstalledApps(includeAppleAppsInApplicationsFolder: false)
            .filter { !ignoreManager.isIgnored(url: $0.bundleURL, bundleIdentifier: $0.bundleIdentifier) }
        guard !installedApps.isEmpty else {
            return UniversalScanReport(hostArch: hostArch, candidates: [], alreadySingleArchCount: 0)
        }

        var slots = Array<UniversalThinCandidateApp?>(repeating: nil, count: installedApps.count)
        var singleArchCount = 0
        let lock = NSLock()

        SystemResourceThrottle.parallelForEach(count: installedApps.count) { idx in
            let app = installedApps[idx]
            let result = inspectAppBundle(
                app,
                hostArch: hostArch,
                runningBundleIDs: runningBundleIDs,
                runningBundlePaths: runningBundlePaths
            )
            lock.lock()
            if let cand = result {
                slots[idx] = cand
            } else {
                singleArchCount += 1
            }
            lock.unlock()
        }

        let sorted = slots.compactMap { $0 }.sorted { lhs, rhs in
            if lhs.isLocked != rhs.isLocked {
                return !lhs.isLocked
            }
            return lhs.reclaimableBytes > rhs.reclaimableBytes
        }

        return UniversalScanReport(
            hostArch: hostArch,
            candidates: sorted,
            alreadySingleArchCount: singleArchCount
        )
    }

    /// 分析单个 .app 包内所有未受原始字节哈希锁定的 Universal Mach-O 二进制
    static func inspectAppBundle(
        _ app: InstalledApp,
        hostArch: HostCPUArchitecture = .current,
        runningBundleIDs: Set<String> = [],
        runningBundlePaths: Set<String> = []
    ) -> UniversalThinCandidateApp? {
        guard !app.isAppleProtected else { return nil }
        let appStdPath = app.bundleURL.standardizedFileURL.path
        let contentsPath = app.bundleURL.appendingPathComponent("Contents").standardizedFileURL.path
        guard FileManager.default.fileExists(atPath: contentsPath) else { return nil }

        let isMAS = isMacAppStoreApp(app)
        let rawSealedPaths = collectRawSealedPaths(inAppBundle: app.bundleURL)

        var entries: [UniversalBinaryFileEntry] = []
        var skippedSealed = 0

        contentsPath.withCString { cPath in
            guard let dup = strdup(cPath) else { return }
            defer { free(dup) }

            var roots: [UnsafeMutablePointer<CChar>?] = [dup, nil]
            guard let fts = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return }
            defer { fts_close(fts) }

            while let ent = fts_read(fts) {
                guard Int32(ent.pointee.fts_info) == FTS_F,
                      let pathPtr = ent.pointee.fts_path,
                      let statPtr = ent.pointee.fts_statp else {
                    continue
                }

                let fileSize = Int64(statPtr.pointee.st_size)
                guard fileSize >= 4096 else { continue }

                let filePath = String(cString: pathPtr)
                let stdFilePath = URL(fileURLWithPath: filePath).standardizedFileURL.path

                guard let slices = parseFatMachOSlices(atPath: stdFilePath, fileSize: UInt64(fileSize)) else {
                    continue
                }

                let nativeSlices = slices.filter { $0.cpuType == hostArch.nativeCPUType }
                let foreignSlices = slices.filter { $0.cpuType != hostArch.nativeCPUType }
                guard !nativeSlices.isEmpty, !foreignSlices.isEmpty else {
                    continue
                }

                if rawSealedPaths.contains(stdFilePath) {
                    skippedSealed += 1
                    continue
                }

                let nativeBytes = nativeSlices.reduce(Int64(0)) { $0 + Int64($1.size) }
                let reclaim = max(0, fileSize - nativeBytes)
                guard reclaim >= 4096 else { continue }

                let rel: String = {
                    if stdFilePath.hasPrefix(appStdPath + "/") {
                        return String(stdFilePath.dropFirst(appStdPath.count + 1))
                    }
                    return URL(fileURLWithPath: stdFilePath).lastPathComponent
                }()

                entries.append(
                    UniversalBinaryFileEntry(
                        relativePath: rel,
                        fullPath: stdFilePath,
                        originalBytes: fileSize,
                        nativeBytes: nativeBytes,
                        reclaimableBytes: reclaim
                    )
                )
            }
        }

        let totalReclaim = entries.reduce(Int64(0)) { $0 + $1.reclaimableBytes }
        guard totalReclaim >= 512 * 1024 else {
            return nil
        }

        let isRunning = (!app.bundleIdentifier.isEmpty && runningBundleIDs.contains(app.bundleIdentifier.lowercased()))
            || runningBundlePaths.contains(where: { $0 == appStdPath || $0.hasPrefix(appStdPath + "/") })
        let immunity: UniversalAppImmunityKind = isMAS ? .appStoreProtected : .eligible
        let needsAdmin = SafetyGuard.requiresAdminToModify(app.bundleURL)
            || entries.contains(where: { !FileManager.default.isWritableFile(atPath: $0.fullPath) })

        let fm = FileManager.default
        let hasSelfCheckHint = fm.fileExists(atPath: app.bundleURL.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path)
            || fm.fileExists(atPath: app.bundleURL.appendingPathComponent("Contents/Resources/app.asar").path)
            || fm.fileExists(atPath: app.bundleURL.appendingPathComponent("Contents/Frameworks/Chromium Embedded Framework.framework").path)

        // 面向小白防误操作铁律：架构瘦身涉及修改 .app 二进制，默认一律不自动勾选（isSelected = false），由用户按需显式勾选并强制生成废纸篓原版备份！
        return UniversalThinCandidateApp(
            id: appStdPath,
            app: app,
            immunity: immunity,
            isRunning: isRunning,
            requiresAdmin: needsAdmin,
            hasSelfCheckRuntimeHint: hasSelfCheckHint,
            binaryEntries: entries.sorted { $0.reclaimableBytes > $1.reclaimableBytes },
            skippedRawSealedCount: skippedSealed,
            totalAppBytes: max(app.bundleSizeBytes, totalReclaim),
            reclaimableBytes: totalReclaim,
            isSelected: false
        )
    }

    /// 收集 .app 及其所有嵌套 Framework / Helper / PlugIn 内被 _CodeSignature/CodeResources 以原始字节哈希锁定的文件路径集合
    /// （跳过此类文件可确保瘦身后 Developer ID 原厂签名与资源封条 100% 完好通过严格校验！）
    static func collectRawSealedPaths(inAppBundle bundleURL: URL) -> Set<String> {
        var sealed = Set<String>()
        let stdRoot = bundleURL.standardizedFileURL.path

        stdRoot.withCString { cPath in
            guard let dup = strdup(cPath) else { return }
            defer { free(dup) }

            var roots: [UnsafeMutablePointer<CChar>?] = [dup, nil]
            guard let fts = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return }
            defer { fts_close(fts) }

            let targetSuffix = "/_CodeSignature/CodeResources"
            while let ent = fts_read(fts) {
                guard Int32(ent.pointee.fts_info) == FTS_F,
                      let pathPtr = ent.pointee.fts_path else { continue }
                let filePath = String(cString: pathPtr)
                guard filePath.hasSuffix(targetSuffix) else { continue }

                let crURL = URL(fileURLWithPath: filePath)
                let bundleBaseURL = crURL.deletingLastPathComponent().deletingLastPathComponent()
                guard let data = try? Data(contentsOf: crURL),
                      let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
                    continue
                }

                for sectionKey in ["files", "files2"] {
                    guard let sectionDict = plist[sectionKey] as? [String: Any] else { continue }
                    for (relKey, val) in sectionDict {
                        // 在 Apple CodeResources 规范中：含 "cdhash" 键的字典代表按架构独立校验签名的嵌套 Mach-O；
                        // 直接为 Data 或仅含 "hash"/"hash2" 的字典代表按全文件字节 SHA 封签的静态资源（不可改动任何字节）
                        if let dictVal = val as? [String: Any], dictVal["cdhash"] != nil {
                            continue
                        }
                        let absPath = bundleBaseURL.appendingPathComponent(relKey).standardizedFileURL.path
                        sealed.insert(absPath)
                    }
                }
            }
        }
        return sealed
    }

    /// 使用底层 pread 读取前 512 字节解析真实 Mach-O Fat Header，并校验每个切片头部的单架构 Mach-O 魔数（100% 排除 Java .class 文件）
    static func parseFatMachOSlices(atPath path: String, fileSize: UInt64? = nil) -> [FatSliceDescriptor]? {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        let totalSize: UInt64 = {
            if let given = fileSize { return given }
            var st = stat()
            guard fstat(fd, &st) == 0, st.st_size > 0 else { return 0 }
            return UInt64(st.st_size)
        }()
        guard totalSize >= 64 else { return nil }

        var headerBuf = [UInt8](repeating: 0, count: 400)
        let bytesRead = pread(fd, &headerBuf, headerBuf.count, 0)
        guard bytesRead >= 28 else { return nil }

        let magic = readUInt32BE(headerBuf, offset: 0)
        guard magic == fatMagic32 || magic == fatMagic64 else { return nil }

        let is64 = (magic == fatMagic64)
        let nfat = readUInt32BE(headerBuf, offset: 4)
        guard nfat >= 2, nfat <= 12 else { return nil }

        let entryStride = is64 ? 32 : 20
        let tableEnd = 8 + Int(nfat) * entryStride
        guard bytesRead >= tableEnd else { return nil }

        var slices: [FatSliceDescriptor] = []
        slices.reserveCapacity(Int(nfat))

        for i in 0..<Int(nfat) {
            let base = 8 + i * entryStride
            let cpuType = Int32(bitPattern: readUInt32BE(headerBuf, offset: base))
            let cpuSubtype = Int32(bitPattern: readUInt32BE(headerBuf, offset: base + 4))
            let sliceOffset: UInt64
            let sliceSize: UInt64
            let align: UInt32

            if is64 {
                sliceOffset = readUInt64BE(headerBuf, offset: base + 8)
                sliceSize = readUInt64BE(headerBuf, offset: base + 16)
                align = readUInt32BE(headerBuf, offset: base + 24)
            } else {
                sliceOffset = UInt64(readUInt32BE(headerBuf, offset: base + 8))
                sliceSize = UInt64(readUInt32BE(headerBuf, offset: base + 12))
                align = readUInt32BE(headerBuf, offset: base + 16)
            }

            guard sliceOffset >= UInt64(tableEnd),
                  sliceSize >= 32,
                  sliceOffset <= totalSize,
                  sliceSize <= totalSize - sliceOffset else {
                return nil
            }

            // 核验每个切片起始处的 4 字节确实为合法的 Mach-O 单架构魔数（彻底过滤 Java .class 0xCAFEBABE）
            var sliceMagicBuf = [UInt8](repeating: 0, count: 4)
            guard pread(fd, &sliceMagicBuf, 4, off_t(sliceOffset)) == 4 else {
                return nil
            }
            let sliceMagic = readUInt32BE(sliceMagicBuf, offset: 0)
            guard sliceMagic == mhMagic64LE
                || sliceMagic == mhMagic64BE
                || sliceMagic == mhMagic32LE
                || sliceMagic == mhMagic32BE else {
                return nil
            }

            slices.append(
                FatSliceDescriptor(
                    cpuType: cpuType,
                    cpuSubtype: cpuSubtype,
                    offset: sliceOffset,
                    size: sliceSize,
                    align: min(align, 20)
                )
            )
        }

        return slices
    }

    /// 纯原生流式提取本机芯片切片写入目标文件（单切片直接输出与 lipo -thin 100% 字节级一致的薄二进制；多子架构如 arm64+arm64e 则重建对齐 Fat 头）
    static func extractNativeArchitectureFile(
        sourcePath: String,
        destinationPath: String,
        hostArch: HostCPUArchitecture = .current
    ) throws -> Int64 {
        guard let slices = parseFatMachOSlices(atPath: sourcePath) else {
            throw NSError(domain: "UniversalBinaryScanner", code: 1, userInfo: [NSLocalizedDescriptionKey: "非通用二进制文件"])
        }

        let nativeSlices = slices.filter { $0.cpuType == hostArch.nativeCPUType }
        guard !nativeSlices.isEmpty else {
            throw NSError(domain: "UniversalBinaryScanner", code: 2, userInfo: [NSLocalizedDescriptionKey: "未包含本机原生架构切片"])
        }

        var srcStat = stat()
        guard lstat(sourcePath, &srcStat) == 0 else {
            throw NSError(domain: "UniversalBinaryScanner", code: 3, userInfo: [NSLocalizedDescriptionKey: "无法读取原文件权限属性"])
        }
        let modeBits = srcStat.st_mode & 0o7777

        let inFD = open(sourcePath, O_RDONLY)
        guard inFD >= 0 else {
            throw NSError(domain: "UniversalBinaryScanner", code: 4, userInfo: [NSLocalizedDescriptionKey: "无法打开源二进制文件"])
        }
        defer { close(inFD) }

        unlink(destinationPath)
        let outFD = open(destinationPath, O_WRONLY | O_CREAT | O_TRUNC, modeBits)
        guard outFD >= 0 else {
            throw NSError(domain: "UniversalBinaryScanner", code: 5, userInfo: [NSLocalizedDescriptionKey: "无法创建临时瘦身输出文件"])
        }

        var succeeded = false
        defer {
            close(outFD)
            if !succeeded {
                unlink(destinationPath)
            }
        }

        if nativeSlices.count == 1 {
            // 标准单本机切片：直接按原始字节范围流式写出（与 /usr/bin/lipo -thin SHA-256 100% 完全一致）
            let target = nativeSlices[0]
            try copyByteRange(inFD: inFD, outFD: outFD, sourceOffset: target.offset, byteCount: target.size, destOffset: 0)
            fchmod(outFD, modeBits)
            succeeded = true
            return Int64(target.size)
        } else {
            // 罕见双原生子架构（如同时含 arm64 与 arm64e）：构造仅保留原生切片的 32 位 Fat Header
            var currentOutOffset: UInt64 = UInt64(8 + nativeSlices.count * 20)
            var rebuiltHeader = Data()
            appendUInt32BE(fatMagic32, to: &rebuiltHeader)
            appendUInt32BE(UInt32(nativeSlices.count), to: &rebuiltHeader)

            var placements: [(src: FatSliceDescriptor, dstOffset: UInt64)] = []
            for slice in nativeSlices {
                let alignment = UInt64(1) << UInt64(max(14, slice.align))
                let rem = currentOutOffset % alignment
                if rem != 0 {
                    currentOutOffset += (alignment - rem)
                }
                placements.append((slice, currentOutOffset))
                appendUInt32BE(UInt32(bitPattern: slice.cpuType), to: &rebuiltHeader)
                appendUInt32BE(UInt32(bitPattern: slice.cpuSubtype), to: &rebuiltHeader)
                appendUInt32BE(UInt32(currentOutOffset), to: &rebuiltHeader)
                appendUInt32BE(UInt32(slice.size), to: &rebuiltHeader)
                appendUInt32BE(slice.align, to: &rebuiltHeader)
                currentOutOffset += slice.size
            }

            try rebuiltHeader.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return }
                let written = pwrite(outFD, base, rawBuf.count, 0)
                if written != rawBuf.count {
                    throw NSError(domain: "UniversalBinaryScanner", code: 6, userInfo: [NSLocalizedDescriptionKey: "写入 Fat 头失败"])
                }
            }

            for item in placements {
                try copyByteRange(inFD: inFD, outFD: outFD, sourceOffset: item.src.offset, byteCount: item.src.size, destOffset: item.dstOffset)
            }

            fchmod(outFD, modeBits)
            succeeded = true
            return Int64(currentOutOffset)
        }
    }

    // MARK: - 批量无损架构瘦身执行器（支持 APFS 零拷贝废纸篓原版备份 + 单应用独立事务提权替换与自动回滚）

    struct PrivilegedFileSwap {
        let stagedTempPath: String
        let targetDestPath: String
        let originalUID: uid_t
        let originalGID: gid_t
    }

    /// 为单款应用构造独立事务脚本：先 APFS 克隆备份，再逐文件替换并保留原属主 uid:gid（chown -h）；任一步失败自动从备份无损回滚且不连坐其他应用
    static func buildPrivilegedAppThinningScript(
        appPath: String,
        backupPath: String?,
        fileSwaps: [PrivilegedFileSwap],
        backupOwnerUID: uid_t,
        backupOwnerGID: gid_t
    ) -> String {
        var lines: [String] = []
        lines.append("(")
        lines.append("  app_ok=1")

        if let backupPath {
            lines.append("  if (/bin/cp -cR -- \(shellQuote(appPath)) \(shellQuote(backupPath)) || /bin/cp -R -- \(shellQuote(appPath)) \(shellQuote(backupPath))); then")
            lines.append("    /usr/sbin/chown -Rh \(backupOwnerUID):\(backupOwnerGID) -- \(shellQuote(backupPath)) >/dev/null 2>&1 || true")
            lines.append("  else")
            lines.append("    app_ok=0")
            lines.append("  fi")
        }

        let swapSteps = fileSwaps.map { swap in
            "(/bin/mv -f -- \(shellQuote(swap.stagedTempPath)) \(shellQuote(swap.targetDestPath)) && (/usr/sbin/chown -h \(swap.originalUID):\(swap.originalGID) -- \(shellQuote(swap.targetDestPath)) >/dev/null 2>&1 || true))"
        }
        let swapChain = swapSteps.joined(separator: " && ")

        lines.append("  if [ \"$app_ok\" -eq 1 ]; then")
        lines.append("    if ! (\(swapChain)); then")
        if let backupPath {
            lines.append("      /bin/rm -rf -- \(shellQuote(appPath)) >/dev/null 2>&1 || true")
            lines.append("      if (/bin/cp -cR -- \(shellQuote(backupPath)) \(shellQuote(appPath)) || /bin/cp -R -- \(shellQuote(backupPath)) \(shellQuote(appPath))) >/dev/null 2>&1; then")
            lines.append("        /bin/rm -rf -- \(shellQuote(backupPath)) >/dev/null 2>&1 || true")
            lines.append("      fi")
        }
        lines.append("    fi")
        lines.append("  fi")
        lines.append(")")
        return lines.joined(separator: "\n")
    }

    static func executeThinning(
        candidates: [UniversalThinCandidateApp],
        backupOriginalAppToTrash: Bool,
        hostArch: HostCPUArchitecture = .current,
        trashRootDir: String = "\(NSHomeDirectory())/.Trash",
        allowAdminPrompt: Bool = true,
        recordToHistory: Bool = true
    ) -> CleanupExecutionResult {
        let fm = FileManager.default
        let stagingRoot = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("macappcleaner-lipo-\(UUID().uuidString)")
        try? fm.createDirectory(
            at: stagingRoot,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        _ = chmod(stagingRoot.path, 0o700)
        defer { try? fm.removeItem(at: stagingRoot) }

        let stamp = Int(Date().timeIntervalSince1970)
        var historyEntries: [CleanupRecord.TrashedEntry] = []
        var failedItems: [(String, String)] = []
        var totalSavedBytes: Int64 = 0
        var succeededAppsCount = 0

        struct PrivilegedAppPlan {
            let candidate: UniversalThinCandidateApp
            let backupDestPath: String?
            let fileSwaps: [PrivilegedFileSwap]
            let savedBytes: Int64
        }
        var privilegedPlans: [PrivilegedAppPlan] = []

        for (appIdx, cand) in candidates.enumerated() where cand.immunity == .eligible {
            let appURL = cand.app.bundleURL.standardizedFileURL
            guard fm.fileExists(atPath: appURL.path) else { continue }
            if SafetyGuard.isAppleProtectedIdentifier(cand.app.bundleIdentifier, signingAuthority: cand.app.signingAuthority)
                || isMacAppStoreApp(cand.app) {
                failedItems.append((appURL.path, "安全拦截：系统或 App Store 签名应用免于架构修改"))
                continue
            }

            // 1. 先在 0700 私有暂存目录把所有待瘦身 Mach-O 切片全部提取并校验成功，若任一文件异常则整款应用零改动回退
            let appStageDir = stagingRoot.appendingPathComponent("app-\(appIdx)")
            try? fm.createDirectory(
                at: appStageDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            _ = chmod(appStageDir.path, 0o700)

            var stagedPairs: [(stagedPath: String, destPath: String, saved: Int64, origUID: uid_t, origGID: gid_t)] = []
            var stageFailedReason: String? = nil

            for (binIdx, binEntry) in cand.binaryEntries.enumerated() {
                var origStat = stat()
                guard lstat(binEntry.fullPath, &origStat) == 0 else {
                    stageFailedReason = "无法读取原二进制文件属主属性：\(binEntry.relativePath)"
                    break
                }
                if (origStat.st_mode & S_IFMT) == S_IFLNK {
                    continue
                }

                let stagedFile = appStageDir.appendingPathComponent("thin-\(binIdx)").path
                do {
                    let newSize = try extractNativeArchitectureFile(
                        sourcePath: binEntry.fullPath,
                        destinationPath: stagedFile,
                        hostArch: hostArch
                    )
                    let saved = max(0, binEntry.originalBytes - newSize)
                    guard saved > 0 else { continue }
                    stagedPairs.append((stagedFile, binEntry.fullPath, saved, origStat.st_uid, origStat.st_gid))
                } catch {
                    stageFailedReason = error.localizedDescription
                    break
                }
            }

            if let err = stageFailedReason {
                failedItems.append((appURL.path, err))
                continue
            }
            guard !stagedPairs.isEmpty else { continue }

            let appSavedBytes = stagedPairs.reduce(Int64(0)) { $0 + $1.saved }
            let backupName = "\(cand.app.displayName)-瘦身前原版备份-\(stamp)-\(appIdx).app"
            let backupTrashPath = "\(trashRootDir)/\(backupName)"

            // 2. 判断是否可直接以当前用户权限原地替换
            let canWriteDirectly = !cand.requiresAdmin
                && fm.isWritableFile(atPath: appURL.path)
                && stagedPairs.allSatisfy {
                    fm.isWritableFile(atPath: $0.destPath)
                        && fm.isWritableFile(atPath: URL(fileURLWithPath: $0.destPath).deletingLastPathComponent().path)
                }

            if canWriteDirectly {
                if backupOriginalAppToTrash {
                    if !cloneBundleUsingAPFS(sourcePath: appURL.path, destinationPath: backupTrashPath) {
                        failedItems.append((appURL.path, "无法在废纸篓创建瘦身前备份副本，已取消修改原应用"))
                        continue
                    }
                }

                var replaceError: String? = nil
                for pair in stagedPairs {
                    let sibTmp = pair.destPath + ".macappcleaner-swap"
                    unlink(sibTmp)
                    do {
                        try fm.moveItem(atPath: pair.stagedPath, toPath: sibTmp)
                        if rename(sibTmp, pair.destPath) != 0 {
                            unlink(sibTmp)
                            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "原子替换失败 (errno \(errno))"])
                        }
                    } catch {
                        unlink(sibTmp)
                        replaceError = error.localizedDescription
                        break
                    }
                }

                if let repErr = replaceError {
                    // 若中途替换异常且存在备份，立即用备份无损回滚！
                    if backupOriginalAppToTrash, fm.fileExists(atPath: backupTrashPath) {
                        try? fm.removeItem(atPath: appURL.path)
                        try? fm.moveItem(atPath: backupTrashPath, toPath: appURL.path)
                    }
                    failedItems.append((appURL.path, repErr))
                    continue
                }

                succeededAppsCount += 1
                totalSavedBytes += appSavedBytes
                if backupOriginalAppToTrash {
                    historyEntries.append(
                        CleanupRecord.TrashedEntry(
                            originalPath: appURL.path,
                            trashedPath: backupTrashPath,
                            category: LeftoverCategory.universalBinaryBackup.rawValue,
                            sizeBytes: appSavedBytes
                        )
                    )
                }
            } else if allowAdminPrompt {
                privilegedPlans.append(
                    PrivilegedAppPlan(
                        candidate: cand,
                        backupDestPath: backupOriginalAppToTrash ? backupTrashPath : nil,
                        fileSwaps: stagedPairs.map {
                            PrivilegedFileSwap(
                                stagedTempPath: $0.stagedPath,
                                targetDestPath: $0.destPath,
                                originalUID: $0.origUID,
                                originalGID: $0.origGID
                            )
                        },
                        savedBytes: appSavedBytes
                    )
                )
            } else {
                failedItems.append((appURL.path, "需要管理员权限写入 /Applications 下的受保护应用包"))
            }
        }

        // 3. 对需要 root 权限写入的应用合并发起单次系统密码授权（单应用独立事务 + 保留原 uid:gid + 失败自动回滚）
        if !privilegedPlans.isEmpty && allowAdminPrompt {
            let uid = getuid()
            let gid = getgid()
            var appScripts: [String] = []

            for plan in privilegedPlans {
                let appPath = plan.candidate.app.bundleURL.standardizedFileURL.path
                appScripts.append(
                    buildPrivilegedAppThinningScript(
                        appPath: appPath,
                        backupPath: plan.backupDestPath,
                        fileSwaps: plan.fileSwaps,
                        backupOwnerUID: uid,
                        backupOwnerGID: gid
                    )
                )
            }

            let fullCmd = appScripts.joined(separator: "\n") + "\ntrue"
            let adminRes = AdminScriptRunner.executeWithAdminPrivileges(shellCommand: fullCmd)
            let authErr = adminRes.errorMessage ?? "管理员授权已取消或瘦身事务已自动回滚"

            for plan in privilegedPlans {
                let appPath = plan.candidate.app.bundleURL.standardizedFileURL.path
                let allMoved = plan.fileSwaps.allSatisfy { !fm.fileExists(atPath: $0.stagedTempPath) }
                let backupIntact = plan.backupDestPath.map { fm.fileExists(atPath: $0) } ?? true
                if allMoved && backupIntact {
                    succeededAppsCount += 1
                    totalSavedBytes += plan.savedBytes
                    if let backupPath = plan.backupDestPath {
                        historyEntries.append(
                            CleanupRecord.TrashedEntry(
                                originalPath: appPath,
                                trashedPath: backupPath,
                                category: LeftoverCategory.universalBinaryBackup.rawValue,
                                sizeBytes: plan.savedBytes
                            )
                        )
                    }
                } else {
                    failedItems.append((appPath, authErr))
                }
            }
        }

        var savedRecord: CleanupRecord? = nil
        if !historyEntries.isEmpty {
            let title = succeededAppsCount == 1
                ? "架构无损瘦身：\(candidates.first?.app.displayName ?? "应用")"
                : "通用二进制架构瘦身 (\(succeededAppsCount) 款应用)"
            let rec = CleanupRecord(
                id: UUID(),
                timestamp: Date(),
                targetName: title,
                bundleIdentifier: nil,
                operationType: "应用架构无损瘦身",
                totalFreedBytes: totalSavedBytes,
                entries: historyEntries
            )
            if recordToHistory {
                CleanerService.appendHistoryRecord(rec)
            }
            savedRecord = rec
        }

        return CleanupExecutionResult(
            record: savedRecord,
            succeededCount: succeededAppsCount,
            failedItems: failedItems,
            freedBytes: totalSavedBytes
        )
    }

    // MARK: - 底层字节拷贝与端序辅助

    private static func cloneBundleUsingAPFS(sourcePath: String, destinationPath: String) -> Bool {
        // 优先调用系统 /bin/cp -cR 利用 APFS Copy-on-Write 毫秒级零额外空间克隆；非 APFS 卷（如 /tmp 沙盒测试）自动无缝回退 /bin/cp -R
        for flag in ["-cR", "-R"] {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/cp")
            proc.arguments = [flag, "--", sourcePath, destinationPath]
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            do {
                try proc.run()
                proc.waitUntilExit()
                if proc.terminationStatus == 0 && FileManager.default.fileExists(atPath: destinationPath) {
                    return true
                }
            } catch {
                continue
            }
        }
        return false
    }

    private static func copyByteRange(
        inFD: Int32,
        outFD: Int32,
        sourceOffset: UInt64,
        byteCount: UInt64,
        destOffset: UInt64
    ) throws {
        let chunkSize = 1_048_576 // 1 MB 流式块缓冲，峰值内存 < 1 MB
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        var remaining = byteCount
        var curIn = off_t(sourceOffset)
        var curOut = off_t(destOffset)

        while remaining > 0 {
            let toRead = Int(min(UInt64(chunkSize), remaining))
            let r = pread(inFD, &buffer, toRead, curIn)
            if r <= 0 {
                throw NSError(domain: "UniversalBinaryScanner", code: 10, userInfo: [NSLocalizedDescriptionKey: "读取源架构切片异常中断"])
            }
            var writtenTotal = 0
            while writtenTotal < r {
                let w = buffer.withUnsafeBytes { rawPtr -> Int in
                    guard let base = rawPtr.baseAddress else { return -1 }
                    return pwrite(outFD, base.advanced(by: writtenTotal), r - writtenTotal, curOut + off_t(writtenTotal))
                }
                if w <= 0 {
                    throw NSError(domain: "UniversalBinaryScanner", code: 11, userInfo: [NSLocalizedDescriptionKey: "写入目标架构切片失败"])
                }
                writtenTotal += w
            }
            curIn += off_t(r)
            curOut += off_t(r)
            remaining -= UInt64(r)
        }
    }

    private static func readUInt32BE(_ bytes: [UInt8], offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }

    private static func readUInt64BE(_ bytes: [UInt8], offset: Int) -> UInt64 {
        (UInt64(readUInt32BE(bytes, offset: offset)) << 32)
            | UInt64(readUInt32BE(bytes, offset: offset + 4))
    }

    private static func appendUInt32BE(_ value: UInt32, to data: inout Data) {
        var big = value.bigEndian
        withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
    }

    private static func shellQuote(_ raw: String) -> String {
        "'" + raw.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
