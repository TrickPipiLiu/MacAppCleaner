import Foundation
import CryptoKit
import Darwin

/// 大文件雷达与三级流水线（字节大小初筛 -> 首尾采样指纹 -> 全文件流式 SHA-256）精准重复文件扫描器
/// 安全铁律：
/// 1. 自动跳过所有 macOS 包目录（.app / .photoslibrary / .xcodeproj 等）、隐藏目录、.git、node_modules 与未下载的 iCloud 云端占位文件；
/// 2. 大文件默认一律不勾选；
/// 3. 重复文件必须通过 100% 全量字节流 SHA-256 校验，且每组强制保留至少 1 份原件不可全删！
enum LargeAndDuplicateScanner {

    /// APFS SF_DATALESS 标志位（未下载到本地的 iCloud / FileProvider 云端占位文件）
    private static let sfDatalessFlag: UInt32 = 0x4000_0000

    struct ScanReport {
        let largeFiles: [LargeFileItem]
        let duplicateGroups: [DuplicateFileGroup]
    }

    private struct CandidateFile {
        let url: URL
        let logicalBytes: Int64
        let allocatedBytes: Int64
        let lastModified: Date?
    }

    private static let skippedDirectoryNames: Set<String> = [
        ".git", ".svn", ".hg", "node_modules", ".build", "deriveddata",
        "library", ".trash", "pods", ".gradle", "target", "bin", "obj"
    ]

    private static let skippedBundleExtensions: Set<String> = [
        "app", "photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary",
        "xcodeproj", "xcworkspace", "playground", "framework", "bundle",
        "savedstate", "band", "logicx", "fcpbundle", "sparsebundle",
        "pvm", "utm", "vmwarevm", "parallels", "vbox", "agilekeychain", "opvault"
    ]

    /// 识别一旦误删极易造成整机虚拟机或本地数据库丢失的高敏单文件后缀
    static func isHighRiskDatabaseOrVMFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        let highRiskExts: Set<String> = [
            "vmdk", "qcow2", "vdi", "vhd", "vhdx", "hdd", "sparseimage",
            "sqlite", "sqlite3", "db", "realm", "mdb", "accdb", "pst", "mbox"
        ]
        return highRiskExts.contains(ext)
    }

    static func defaultScanDirectories(homeDir: String = NSHomeDirectory()) -> [URL] {
        let downloads = URL(fileURLWithPath: "\(homeDir)/Downloads").standardizedFileURL
        if FileManager.default.fileExists(atPath: downloads.path) {
            return [downloads]
        }
        return []
    }

    static func scan(
        roots: [URL],
        homeDir: String = NSHomeDirectory(),
        largeFileThresholdBytes: Int64,
        minimumDuplicateBytes: Int64 = 1_048_576,
        autoSelectExtraDuplicates: Bool = true,
        ignoreManager: UserIgnoreListManager = .shared,
        shouldCancel: (() -> Bool)? = nil
    ) -> ScanReport {
        if shouldCancel?() == true {
            return ScanReport(largeFiles: [], duplicateGroups: [])
        }

        let validRoots = roots
            .map(\.standardizedFileURL)
            .filter { SafetyGuard.validateExplicitFileScanRoot($0, homeDir: homeDir) == nil }

        guard !validRoots.isEmpty else {
            return ScanReport(largeFiles: [], duplicateGroups: [])
        }

        let candidates = enumerateSafeRegularFiles(
            in: validRoots,
            homeDir: homeDir,
            minInterestedBytes: min(largeFileThresholdBytes, minimumDuplicateBytes),
            ignoreManager: ignoreManager,
            shouldCancel: shouldCancel
        )

        if shouldCancel?() == true {
            return ScanReport(largeFiles: [], duplicateGroups: [])
        }

        let now = Date()

        // 1. 提取大文件清单（默认一律 isSelected = false）
        let largeItems: [LargeFileItem] = candidates
            .filter { $0.allocatedBytes >= largeFileThresholdBytes || $0.logicalBytes >= largeFileThresholdBytes }
            .map { cand in
                let displayBytes = max(cand.allocatedBytes, cand.logicalBytes)
                let idle = cand.lastModified.map { max(0, Int(now.timeIntervalSince($0) / 86400)) } ?? 0
                return LargeFileItem(
                    id: cand.url.path,
                    url: cand.url,
                    fileName: cand.url.lastPathComponent,
                    category: classifyFileCategory(cand.url),
                    sizeBytes: displayBytes,
                    lastModified: cand.lastModified,
                    idleDays: idle,
                    isSelected: false,
                    isHighRiskDataFile: isHighRiskDatabaseOrVMFile(cand.url)
                )
            }
            .sorted { $0.sizeBytes > $1.sizeBytes }

        if shouldCancel?() == true {
            return ScanReport(largeFiles: [], duplicateGroups: [])
        }

        // 2. 三阶段零误判重复文件检测（多核并发首尾采样 + 多核并发全文件流式 SHA-256）
        let dupCandidates = candidates.filter { $0.logicalBytes >= minimumDuplicateBytes }
        let duplicateGroups = detectExactDuplicates(
            candidates: dupCandidates,
            autoSelectExtraDuplicates: autoSelectExtraDuplicates,
            shouldCancel: shouldCancel
        )

        if shouldCancel?() == true {
            return ScanReport(largeFiles: [], duplicateGroups: [])
        }

        return ScanReport(largeFiles: largeItems, duplicateGroups: duplicateGroups)
    }

    // MARK: - 安全常规文件枚举（自动跳过软链、隐藏目录与一切 macOS 包结构）

    /// 判断文件是否为未下载到本地的 iCloud / FileProvider 云端占位文件（避免哈希读取触发后台隐式下载）
    private static func isCloudDatalessPlaceholder(url: URL, resourceValues: URLResourceValues) -> Bool {
        if resourceValues.ubiquitousItemDownloadingStatus == .notDownloaded {
            return true
        }
        var st = stat()
        if lstat(url.path, &st) == 0, (st.st_flags & sfDatalessFlag) != 0 {
            return true
        }
        return false
    }

    private static func enumerateSafeRegularFiles(
        in roots: [URL],
        homeDir: String,
        minInterestedBytes: Int64,
        ignoreManager: UserIgnoreListManager,
        shouldCancel: (() -> Bool)? = nil
    ) -> [CandidateFile] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [
            .isRegularFileKey,
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .isPackageKey,
            .fileSizeKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
            .contentModificationDateKey,
            .ubiquitousItemDownloadingStatusKey
        ]

        var seenPaths = Set<String>()
        var results: [CandidateFile] = []

        for root in roots {
            if shouldCancel?() == true { return [] }
            guard let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in true }
            ) else { continue }

            for case let url as URL in enumerator {
                if shouldCancel?() == true { return [] }
                guard let vals = try? url.resourceValues(forKeys: Set(keys)) else { continue }

                if vals.isSymbolicLink == true {
                    enumerator.skipDescendants()
                    continue
                }

                let nameLower = url.lastPathComponent.lowercased()
                let extLower = url.pathExtension.lowercased()

                if vals.isDirectory == true {
                    if vals.isPackage == true
                        || skippedDirectoryNames.contains(nameLower)
                        || skippedBundleExtensions.contains(extLower) {
                        enumerator.skipDescendants()
                    }
                    continue
                }

                guard vals.isRegularFile == true, vals.isPackage != true else { continue }

                let logicalSize = Int64(vals.fileSize ?? 0)
                let allocSize = Int64(vals.totalFileAllocatedSize ?? vals.fileAllocatedSize ?? vals.fileSize ?? 0)
                guard max(logicalSize, allocSize) >= minInterestedBytes else { continue }

                let std = url.standardizedFileURL
                guard !seenPaths.contains(std.path) else { continue }
                // 跳过未下载到本地的 iCloud 云端占位文件，绝不触发隐式下载流量
                guard !isCloudDatalessPlaceholder(url: std, resourceValues: vals) else { continue }
                guard !ignoreManager.isIgnored(url: std) else { continue }
                guard SafetyGuard.rejectionReasonForUserExplicitFile(for: std, allowedScanRoots: roots, homeDir: homeDir) == nil else {
                    continue
                }

                seenPaths.insert(std.path)
                results.append(
                    CandidateFile(
                        url: std,
                        logicalBytes: logicalSize,
                        allocatedBytes: allocSize,
                        lastModified: vals.contentModificationDate
                    )
                )
            }
        }

        return results
    }

    // MARK: - 三级流水线精确去重（字节大小分组 -> 多核并发首尾 64KB 预哈希 -> 多核并发全量流式 SHA-256）

    private static func detectExactDuplicates(
        candidates: [CandidateFile],
        autoSelectExtraDuplicates: Bool,
        shouldCancel: (() -> Bool)? = nil
    ) -> [DuplicateFileGroup] {
        if shouldCancel?() == true { return [] }

        // 阶段 1：按逻辑精确字节数分组（唯一字节大小直接 O(1) 排除，零磁盘读取）
        var byExactSize: [Int64: [CandidateFile]] = [:]
        for cand in candidates where cand.logicalBytes > 0 {
            byExactSize[cand.logicalBytes, default: []].append(cand)
        }

        // 展平所有同大小组，集中并行计算首尾 64KB 采样指纹
        var stage2Inputs: [(exactSize: Int64, file: CandidateFile)] = []
        for (exactSize, sameSizeFiles) in byExactSize where sameSizeFiles.count >= 2 {
            for f in sameSizeFiles {
                stage2Inputs.append((exactSize, f))
            }
        }
        guard !stage2Inputs.isEmpty, shouldCancel?() != true else { return [] }

        var stage2Hashes = Array<String?>(repeating: nil, count: stage2Inputs.count)
        let stage2Lock = NSLock()
        SystemResourceThrottle.parallelForEach(count: stage2Inputs.count) { idx in
            if shouldCancel?() == true { return }
            let entry = stage2Inputs[idx]
            if let h = computeHeadTailSampleHash(url: entry.file.url, fileSize: entry.exactSize) {
                stage2Lock.lock()
                stage2Hashes[idx] = "\(entry.exactSize):\(h)"
                stage2Lock.unlock()
            }
        }
        if shouldCancel?() == true { return [] }

        var byPartialKey: [String: (exactSize: Int64, files: [CandidateFile])] = [:]
        for idx in stage2Inputs.indices {
            guard let key = stage2Hashes[idx] else { continue }
            let entry = stage2Inputs[idx]
            var bucket = byPartialKey[key] ?? (entry.exactSize, [])
            bucket.files.append(entry.file)
            byPartialKey[key] = bucket
        }

        // 阶段 3：仅对通过首尾采样初筛的候选文件多核并发执行 1MB 流式全文件 SHA-256（发挥 Apple Silicon 硬件 SHA 指令集与 NVMe 并发带宽）
        var stage3Inputs: [(exactSize: Int64, file: CandidateFile)] = []
        for (_, bucket) in byPartialKey where bucket.files.count >= 2 {
            for f in bucket.files {
                stage3Inputs.append((bucket.exactSize, f))
            }
        }
        guard !stage3Inputs.isEmpty, shouldCancel?() != true else { return [] }

        var stage3FullSHA = Array<String?>(repeating: nil, count: stage3Inputs.count)
        let stage3Lock = NSLock()
        SystemResourceThrottle.parallelForEach(count: stage3Inputs.count) { idx in
            if shouldCancel?() == true { return }
            let entry = stage3Inputs[idx]
            if let sha = computeFullStreamSHA256(url: entry.file.url, shouldCancel: shouldCancel) {
                stage3Lock.lock()
                stage3FullSHA[idx] = sha
                stage3Lock.unlock()
            }
        }
        if shouldCancel?() == true { return [] }

        var byFullSHA256: [String: (exactSize: Int64, files: [CandidateFile])] = [:]
        for idx in stage3Inputs.indices {
            guard let shaHex = stage3FullSHA[idx] else { continue }
            let entry = stage3Inputs[idx]
            var bucket = byFullSHA256[shaHex] ?? (entry.exactSize, [])
            bucket.files.append(entry.file)
            byFullSHA256[shaHex] = bucket
        }

        var confirmedGroups: [DuplicateFileGroup] = []
        for (shaHex, bucket) in byFullSHA256 where bucket.files.count >= 2 {
            let identicalFiles = bucket.files
            let exactSize = bucket.exactSize

            // 挑选最适合作为保留原件的一份：优先不含 "(1)" / "copy" / "副本" 字样、其次修改时间最早、路径最短的文件
            let sortedForKeep = identicalFiles.sorted { lhs, rhs in
                let lCopyPenalty = looksLikeCopyFileName(lhs.url.deletingPathExtension().lastPathComponent) ? 1 : 0
                let rCopyPenalty = looksLikeCopyFileName(rhs.url.deletingPathExtension().lastPathComponent) ? 1 : 0
                if lCopyPenalty != rCopyPenalty {
                    return lCopyPenalty < rCopyPenalty
                }
                let lDate = lhs.lastModified ?? .distantFuture
                let rDate = rhs.lastModified ?? .distantFuture
                if lDate != rDate {
                    return lDate < rDate
                }
                return lhs.url.path.count < rhs.url.path.count
            }

            let isHighRiskGroup = isHighRiskDatabaseOrVMFile(sortedForKeep[0].url)
            let members: [DuplicateFileMember] = sortedForKeep.enumerated().map { idx, cand in
                let isKeepOriginal = (idx == 0)
                // 若是本地数据库 (.sqlite/.db) 或虚拟机磁盘镜像 (.vmdk/.qcow2)，可能归属不同工程实例，严禁默认自动勾选副本！
                let shouldAutoCheck = (!isKeepOriginal) && autoSelectExtraDuplicates && (!isHighRiskGroup)
                return DuplicateFileMember(
                    id: cand.url.path,
                    url: cand.url,
                    fileName: cand.url.lastPathComponent,
                    lastModified: cand.lastModified,
                    isRecommendedKeep: isKeepOriginal,
                    isSelected: shouldAutoCheck
                )
            }

            let displayBytes = max(sortedForKeep[0].allocatedBytes, exactSize)
            confirmedGroups.append(
                DuplicateFileGroup(
                    id: shaHex,
                    sha256Hex: shaHex,
                    displayTitle: sortedForKeep[0].url.lastPathComponent,
                    eachSizeBytes: displayBytes,
                    members: members
                )
            )
        }

        return confirmedGroups.sorted { lhs, rhs in
            if lhs.reclaimableBytes != rhs.reclaimableBytes {
                return lhs.reclaimableBytes > rhs.reclaimableBytes
            }
            return lhs.eachSizeBytes > rhs.eachSizeBytes
        }
    }

    private static func computeHeadTailSampleHash(url: URL, fileSize: Int64) -> String? {
        let sampleLen = 65_536
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }

        var hasher = SHA256()
        var sizeLE = fileSize.littleEndian
        withUnsafeBytes(of: &sizeLE) { hasher.update(bufferPointer: $0) }

        if fileSize <= Int64(sampleLen * 2) {
            guard let allData = try? fh.readToEnd() else { return nil }
            hasher.update(data: allData)
        } else {
            guard let headData = try? fh.read(upToCount: sampleLen) else { return nil }
            hasher.update(data: headData)
            let tailOffset = UInt64(fileSize - Int64(sampleLen))
            try? fh.seek(toOffset: tailOffset)
            guard let tailData = try? fh.read(upToCount: sampleLen) else { return nil }
            hasher.update(data: tailData)
        }

        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func computeFullStreamSHA256(url: URL, shouldCancel: (() -> Bool)? = nil) -> String? {
        if shouldCancel?() == true { return nil }
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }

        var hasher = SHA256()
        let chunkSize = 1_048_576 // 1 MB 流式分块，恒定极低内存占用
        while true {
            if shouldCancel?() == true { return nil }
            let chunk: Data? = autoreleasepool {
                try? fh.read(upToCount: chunkSize)
            }
            guard let data = chunk, !data.isEmpty else { break }
            hasher.update(data: data)
        }

        if shouldCancel?() == true { return nil }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func looksLikeCopyFileName(_ stem: String) -> Bool {
        let lower = stem.lowercased()
        if lower.contains("副本") || lower.contains(" copy") || lower.hasSuffix("-copy") {
            return true
        }
        if lower.range(of: #"\s*\(\d+\)$"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    private static func classifyFileCategory(_ url: URL) -> LargeFileCategory {
        let ext = url.pathExtension.lowercased()
        let videoAudioExts: Set<String> = ["mp4", "mov", "mkv", "avi", "webm", "m4v", "flv", "ts", "mp3", "wav", "flac", "m4a"]
        let diskInstallerExts: Set<String> = ["dmg", "pkg", "iso", "img", "ipsw", "ova", "vmdk", "qcow2"]
        let archiveExts: Set<String> = ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "zst"]

        if videoAudioExts.contains(ext) { return .videoAndAudio }
        if diskInstallerExts.contains(ext) { return .diskAndInstaller }
        if archiveExts.contains(ext) { return .archiveBundle }
        return .documentAndData
    }
}
