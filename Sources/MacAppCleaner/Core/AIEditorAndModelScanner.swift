import Foundation
import AppKit

/// AI 编辑器旧版插件与扩展缓存条目
struct AIEditorRedundantItem: Identifiable, Hashable {
    enum ItemKind: String {
        case obsoleteExtensionVersion = "多版本冗余旧插件"
        case vsixAndCompileCache = "插件安装包与字节码缓存"
    }

    let id: String
    let editorName: String
    let title: String
    let subtitle: String
    let kind: ItemKind
    let url: URL
    let sizeBytes: Int64
    let isEditorRunning: Bool
    var isSelected: Bool

    var path: String { url.path }
}

/// 本地大模型所属平台生态
enum LocalModelProvider: String, CaseIterable, Identifiable {
    case ollama = "Ollama 本地模型库"
    case huggingFace = "HuggingFace Hub 缓存"
    case lmStudio = "LM Studio GGUF 模型"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .ollama:      return "brain.head.profile"
        case .huggingFace: return "cube.transparent.fill"
        case .lmStudio:    return "cpu.fill"
        }
    }
}

/// 本地大模型或悬空权重碎片条目
struct LocalAIModelEntry: Identifiable, Hashable {
    let id: String
    let provider: LocalModelProvider
    let modelName: String
    let detailSubtitle: String
    /// 主要定位路径（用于在访达中定位显示）
    let primaryURL: URL
    /// Ollama 模型：manifest 路径 + 所引用的全部 layer/config sha256 摘要集合；HF/LM Studio：为空（直接使用 primaryURL 整包移动）
    let ollamaManifestURL: URL?
    let ollamaReferencedDigests: Set<String>
    let isOrphanPartialBlob: Bool
    let logicalBytes: Int64
    let exclusiveBytes: Int64
    let sharedLayerCount: Int
    let lastModified: Date?
    let idleDays: Int
    var isSelected: Bool

    var displaySizeBytes: Int64 {
        isOrphanPartialBlob ? exclusiveBytes : logicalBytes
    }
}

/// AI 编辑器与本地大模型综合巡检快照
struct AIEditorAndModelSnapshot {
    var editorItems: [AIEditorRedundantItem]
    var modelEntries: [LocalAIModelEntry]
    let ollamaBlobURLByDigest: [String: (url: URL, sizeBytes: Int64)]
    let ollamaModelDigestsByID: [String: Set<String>]
    let protectedActiveCount: Int
}

/// 第 5 步核心引擎：AI 编辑器多版本旧插件去重 + Ollama / HuggingFace / LM Studio 本地大模型巡检与安全引用计数回收
enum AIEditorAndModelScanner {

    private struct EditorDescriptor {
        let name: String
        let dotFolder: String
        let appSupportFolder: String
        let bundleIDs: [String]
    }

    private static let supportedEditors: [EditorDescriptor] = [
        EditorDescriptor(
            name: "Cursor",
            dotFolder: ".cursor",
            appSupportFolder: "Cursor",
            bundleIDs: ["com.todesktop.230313mzl4w4u92", "com.cursor.cursor"]
        ),
        EditorDescriptor(
            name: "VS Code",
            dotFolder: ".vscode",
            appSupportFolder: "Code",
            bundleIDs: ["com.microsoft.vscode"]
        ),
        EditorDescriptor(
            name: "VS Code Insiders",
            dotFolder: ".vscode-insiders",
            appSupportFolder: "Code - Insiders",
            bundleIDs: ["com.microsoft.vscodeinsiders"]
        ),
        EditorDescriptor(
            name: "Windsurf",
            dotFolder: ".windsurf",
            appSupportFolder: "Windsurf",
            bundleIDs: ["com.exafunction.windsurf"]
        ),
        EditorDescriptor(
            name: "Trae",
            dotFolder: ".trae",
            appSupportFolder: "Trae",
            bundleIDs: ["com.bytedance.trae", "cn.trae.app"]
        )
    ]

    /// 执行全量 AI 编辑器冗余旧插件、VSIX 缓存与本地大模型扫描（支持传入自定义 homeDir 与忽略白名单供沙盒回归单测验证）
    static func scanAll(
        homeDir: String = NSHomeDirectory(),
        runningBundleIDs: Set<String> = [],
        ignoreManager: UserIgnoreListManager = .shared
    ) -> AIEditorAndModelSnapshot {
        var editorItems: [AIEditorRedundantItem] = []
        var protectedActiveExtensions = 0

        // 1. 扫描所有 AI 编辑器重复旧版插件与安全安装包缓存
        for editor in supportedEditors {
            let isRunning = editor.bundleIDs.contains { runningBundleIDs.contains($0.lowercased()) }
            let extResult = scanEditorExtensions(
                editor: editor,
                homeDir: homeDir,
                isEditorRunning: isRunning
            )
            editorItems.append(contentsOf: extResult.redundant)
            protectedActiveExtensions += extResult.protectedCount

            let cacheItems = scanEditorSupportCaches(
                editor: editor,
                homeDir: homeDir,
                isEditorRunning: isRunning
            )
            editorItems.append(contentsOf: cacheItems)
        }

        editorItems = editorItems.filter { !ignoreManager.isIgnored(url: $0.url) }
        editorItems.sort { lhs, rhs in
            if lhs.kind != rhs.kind {
                return lhs.kind == .obsoleteExtensionVersion
            }
            return lhs.sizeBytes > rhs.sizeBytes
        }

        // 2. 扫描本地大模型（Ollama 跨模型共享层引用计数 + HuggingFace Hub + LM Studio）
        let ollamaScan = scanOllamaModels(homeDir: homeDir)
        let hfEntries = scanHuggingFaceHub(homeDir: homeDir)
        let lmsEntries = scanLMStudioModels(homeDir: homeDir)

        var allModels = (ollamaScan.entries + hfEntries + lmsEntries).filter { entry in
            if ignoreManager.isIgnored(url: entry.primaryURL) {
                return false
            }
            if let manifestURL = entry.ollamaManifestURL, ignoreManager.isIgnored(url: manifestURL) {
                return false
            }
            return true
        }
        allModels.sort { lhs, rhs in
            if lhs.isOrphanPartialBlob != rhs.isOrphanPartialBlob {
                return lhs.isOrphanPartialBlob
            }
            return lhs.displaySizeBytes > rhs.displaySizeBytes
        }

        return AIEditorAndModelSnapshot(
            editorItems: editorItems,
            modelEntries: allModels,
            ollamaBlobURLByDigest: ollamaScan.blobMap,
            ollamaModelDigestsByID: ollamaScan.modelDigestsByID,
            protectedActiveCount: protectedActiveExtensions
        )
    }

    /// 根据当前勾选的模型条目，精确计算可安全移入废纸篓的文件清单（对 Ollama 自动执行跨模型共享 Blob 引用计数保护！）
    static func resolveSafeTrashItems(
        from snapshot: AIEditorAndModelSnapshot,
        homeDir: String = NSHomeDirectory()
    ) -> [LeftoverItem] {
        var output: [LeftoverItem] = []
        var seenPaths = Set<String>()

        func appendItem(url: URL, category: LeftoverCategory, reason: String, bytes: Int64) {
            let std = url.standardizedFileURL.path
            guard SafetyGuard.rejectionReason(for: url, homeDir: homeDir) == nil,
                  seenPaths.insert(std).inserted else {
                return
            }
            output.append(
                LeftoverItem(
                    id: std,
                    url: url,
                    category: category,
                    confidence: .exact,
                    matchReason: reason,
                    sizeBytes: bytes,
                    requiresAdmin: false,
                    isSelected: true
                )
            )
        }

        // 1. 已选中的 AI 编辑器旧版插件与缓存
        for item in snapshot.editorItems where item.isSelected {
            appendItem(
                url: item.url,
                category: .aiExtensionAndCache,
                reason: "\(item.editorName) · \(item.title)",
                bytes: item.sizeBytes
            )
        }

        // 2. 已选中的本地模型与悬空权重块
        let selectedModels = snapshot.modelEntries.filter(\.isSelected)
        guard !selectedModels.isEmpty else { return output }

        // 统计所有「未被勾选保留」的 Ollama 模型仍在引用的 sha256 摘要集合 —— 凡在此集合中的权重块一律严禁删除！
        let selectedOllamaModelIDs = Set(
            selectedModels
                .filter { $0.provider == .ollama && !$0.isOrphanPartialBlob }
                .map(\.id)
        )
        var stillNeededDigests = Set<String>()
        for (modelID, digests) in snapshot.ollamaModelDigestsByID where !selectedOllamaModelIDs.contains(modelID) {
            stillNeededDigests.formUnion(digests)
        }

        var candidateReleaseDigests = Set<String>()
        for entry in selectedModels {
            if entry.isOrphanPartialBlob {
                appendItem(
                    url: entry.primaryURL,
                    category: .localAIModel,
                    reason: "Ollama 悬空/中断下载碎片 (\(entry.modelName))",
                    bytes: entry.exclusiveBytes
                )
                continue
            }

            switch entry.provider {
            case .huggingFace, .lmStudio:
                appendItem(
                    url: entry.primaryURL,
                    category: .localAIModel,
                    reason: "\(entry.provider.rawValue) · \(entry.modelName)",
                    bytes: entry.logicalBytes
                )
            case .ollama:
                if let manifestURL = entry.ollamaManifestURL {
                    let mSize = SafetyGuard.calculateSizeBytes(at: manifestURL)
                    appendItem(
                        url: manifestURL,
                        category: .localAIModel,
                        reason: "Ollama 模型清单 · \(entry.modelName)",
                        bytes: max(1024, mSize)
                    )
                }
                candidateReleaseDigests.formUnion(entry.ollamaReferencedDigests)
            }
        }

        // 仅释放不再被任何保留模型引用的 Ollama 权重块！
        for digest in candidateReleaseDigests.sorted() where !stillNeededDigests.contains(digest) {
            if let blobInfo = snapshot.ollamaBlobURLByDigest[digest] {
                appendItem(
                    url: blobInfo.url,
                    category: .localAIModel,
                    reason: "Ollama 独占模型权重块 (\(digest.prefix(19))...)",
                    bytes: blobInfo.sizeBytes
                )
            }
        }

        return output
    }

    /// 实时计算当前勾选组合真正可释放的物理字节数（自动扣除与未选 Ollama 模型共享的底层权重层）
    static func calculateEffectiveSelectedBytes(for snapshot: AIEditorAndModelSnapshot) -> (count: Int, totalBytes: Int64) {
        let editorSelected = snapshot.editorItems.filter(\.isSelected)
        let modelSelected = snapshot.modelEntries.filter(\.isSelected)
        let count = editorSelected.count + modelSelected.count
        guard count > 0 else { return (0, 0) }

        var bytes = editorSelected.reduce(Int64(0)) { $0 + $1.sizeBytes }

        let selectedOllamaModelIDs = Set(
            modelSelected
                .filter { $0.provider == .ollama && !$0.isOrphanPartialBlob }
                .map(\.id)
        )
        var stillNeededDigests = Set<String>()
        for (modelID, digests) in snapshot.ollamaModelDigestsByID where !selectedOllamaModelIDs.contains(modelID) {
            stillNeededDigests.formUnion(digests)
        }

        var releasedOllamaDigests = Set<String>()
        for m in modelSelected {
            if m.isOrphanPartialBlob {
                bytes += m.exclusiveBytes
            } else if m.provider == .ollama {
                releasedOllamaDigests.formUnion(m.ollamaReferencedDigests)
            } else {
                bytes += m.logicalBytes
            }
        }

        for digest in releasedOllamaDigests where !stillNeededDigests.contains(digest) {
            if let blob = snapshot.ollamaBlobURLByDigest[digest] {
                bytes += blob.sizeBytes
            }
        }

        return (count, bytes)
    }

    // MARK: - 1. AI 编辑器多版本插件去重扫描

    private struct ParsedExtensionFolder {
        let url: URL
        let dirName: String
        let extensionKey: String
        let displayName: String
        let versionString: String
        let versionParts: [Int]
    }

    private static func scanEditorExtensions(
        editor: EditorDescriptor,
        homeDir: String,
        isEditorRunning: Bool
    ) -> (redundant: [AIEditorRedundantItem], protectedCount: Int) {
        let fm = FileManager.default
        let extRoot = URL(fileURLWithPath: "\(homeDir)/\(editor.dotFolder)/extensions")
        guard let children = try? fm.contentsOfDirectory(
            at: extRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return ([], 0)
        }

        // 读取 extensions.json 中当前注册激活的插件目录名集合
        var activeDirNames = Set<String>()
        let registryURL = extRoot.appendingPathComponent("extensions.json")
        if let regData = try? Data(contentsOf: registryURL),
           let regArray = try? JSONSerialization.jsonObject(with: regData) as? [[String: Any]] {
            for entry in regArray {
                if let rel = entry["relativeLocation"] as? String, !rel.isEmpty {
                    activeDirNames.insert(rel)
                } else if let loc = entry["location"] as? [String: Any],
                          let path = loc["path"] as? String {
                    activeDirNames.insert(URL(fileURLWithPath: path).lastPathComponent)
                }
            }
        }

        var byExtensionKey: [String: [ParsedExtensionFolder]] = [:]
        for childURL in children {
            let vals = try? childURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard vals?.isDirectory == true, vals?.isSymbolicLink != true else { continue }
            guard let parsed = parseSingleExtensionDirectory(childURL) else { continue }
            byExtensionKey[parsed.extensionKey, default: []].append(parsed)
        }

        var redundantItems: [AIEditorRedundantItem] = []
        var protectedTotal = 0

        for (_, versions) in byExtensionKey {
            guard versions.count >= 2 else {
                protectedTotal += versions.count
                continue
            }

            // 找出语义化版本号最高的目录作为硬性保留保底（同时保留 extensions.json 明确登记的活跃目录）
            let sortedAsc = versions.sorted { lhs, rhs in
                let cmp = DevCacheScanner.compareVersions(lhs.versionParts, rhs.versionParts)
                if cmp != .orderedSame {
                    return cmp == .orderedAscending
                }
                return lhs.dirName < rhs.dirName
            }
            guard let newest = sortedAsc.last else { continue }

            for item in sortedAsc {
                let isNewest = (item.url.standardizedFileURL.path == newest.url.standardizedFileURL.path)
                let isRegisteredActive = activeDirNames.contains(item.dirName)
                if isNewest || isRegisteredActive {
                    protectedTotal += 1
                    continue
                }

                let size = SafetyGuard.calculateSizeBytes(at: item.url)
                guard size > 0 else { continue }

                redundantItems.append(
                    AIEditorRedundantItem(
                        id: item.url.standardizedFileURL.path,
                        editorName: editor.name,
                        title: "\(editor.name) 旧版插件：\(item.displayName) v\(item.versionString)",
                        subtitle: "本机已安装更新版本 v\(newest.versionString)（自动锁定保留），该历史残留旧版可安全移入废纸篓",
                        kind: .obsoleteExtensionVersion,
                        url: item.url,
                        sizeBytes: size,
                        isEditorRunning: isEditorRunning,
                        isSelected: !isEditorRunning
                    )
                )
            }
        }

        return (redundantItems, protectedTotal)
    }

    private static func parseSingleExtensionDirectory(_ dirURL: URL) -> ParsedExtensionFolder? {
        let dirName = dirURL.lastPathComponent
        let pkgURL = dirURL.appendingPathComponent("package.json")

        if let data = try? Data(contentsOf: pkgURL),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let name = json["name"] as? String,
           let version = json["version"] as? String,
           !name.isEmpty, !version.isEmpty {
            let publisher = (json["publisher"] as? String) ?? "unknown"
            let rawDisp = (json["displayName"] as? String) ?? name
            // 若 displayName 是类似 "%displayName%" 的 NLS 占位符，回退使用插件标识名
            let cleanDisplay = (rawDisp.hasPrefix("%") && rawDisp.hasSuffix("%")) ? name : rawDisp
            let parts = parseVersionParts(version)
            guard !parts.isEmpty else { return nil }

            // 注意含平台后缀的多架构插件（如 darwin-arm64），统一归入同一 publisher.name 进行版本对比
            return ParsedExtensionFolder(
                url: dirURL,
                dirName: dirName,
                extensionKey: "\(publisher.lowercased()).\(name.lowercased())",
                displayName: cleanDisplay,
                versionString: version,
                versionParts: parts
            )
        }

        // 目录名兜底解析：<publisher>.<name>-<major>.<minor>.<patch>[-platform]
        guard let dashIdx = dirName.firstIndex(of: "-") else { return nil }
        let prefixID = String(dirName[..<dashIdx]).lowercased()
        let rest = String(dirName[dirName.index(after: dashIdx)...])
        guard prefixID.contains("."), let firstCh = rest.first, firstCh.isNumber else { return nil }
        let verStr = String(rest.prefix { $0.isNumber || $0 == "." })
        let parts = parseVersionParts(verStr)
        guard !parts.isEmpty else { return nil }

        return ParsedExtensionFolder(
            url: dirURL,
            dirName: dirName,
            extensionKey: prefixID,
            displayName: prefixID,
            versionString: verStr,
            versionParts: parts
        )
    }

    private static func scanEditorSupportCaches(
        editor: EditorDescriptor,
        homeDir: String,
        isEditorRunning: Bool
    ) -> [AIEditorRedundantItem] {
        let baseSupport = URL(fileURLWithPath: "\(homeDir)/Library/Application Support/\(editor.appSupportFolder)")
        let cacheTargets: [(subpath: String, label: String, desc: String)] = [
            ("CachedExtensionVSIXs", "历史插件安装包缓存 (CachedExtensionVSIXs)", "插件下载安装完成后遗留的 .vsix 压缩包，100% 不影响已装插件与聊天记录"),
            ("CachedData", "V8 引擎编译字节码缓存 (CachedData)", "旧版编辑器遗留的 JS 字节码加速缓存，清理不伤任何配置、工作区或 AI 对话记录")
        ]

        var items: [AIEditorRedundantItem] = []
        for target in cacheTargets {
            let url = baseSupport.appendingPathComponent(target.subpath)
            guard FileManager.default.fileExists(atPath: url.path),
                  SafetyGuard.rejectionReason(for: url, homeDir: homeDir) == nil else {
                continue
            }
            let bytes = SafetyGuard.calculateSizeBytes(at: url)
            guard bytes >= 512 * 1024 else { continue }

            items.append(
                AIEditorRedundantItem(
                    id: url.standardizedFileURL.path,
                    editorName: editor.name,
                    title: "\(editor.name) · \(target.label)",
                    subtitle: target.desc,
                    kind: .vsixAndCompileCache,
                    url: url,
                    sizeBytes: bytes,
                    isEditorRunning: isEditorRunning,
                    isSelected: !isEditorRunning
                )
            )
        }
        return items
    }

    // MARK: - 2. Ollama 模型与悬空权重块扫描（支持跨 Tag 共享层引用计数！）

    private static func scanOllamaModels(
        homeDir: String
    ) -> (
        entries: [LocalAIModelEntry],
        blobMap: [String: (url: URL, sizeBytes: Int64)],
        modelDigestsByID: [String: Set<String>]
    ) {
        let fm = FileManager.default
        let modelsRoot = URL(fileURLWithPath: "\(homeDir)/.ollama/models")
        let blobsDir = modelsRoot.appendingPathComponent("blobs")
        let manifestsDir = modelsRoot.appendingPathComponent("manifests")

        guard fm.fileExists(atPath: modelsRoot.path) else {
            return ([], [:], [:])
        }

        // 1. 建立所有物理权重块索引：digest ("sha256-xxxx") -> (url, sizeBytes)
        var blobMap: [String: (url: URL, sizeBytes: Int64)] = [:]
        if let blobFiles = try? fm.contentsOfDirectory(
            at: blobsDir,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) {
            for bURL in blobFiles where bURL.lastPathComponent.hasPrefix("sha256-") {
                let vals = try? bURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard vals?.isRegularFile == true, vals?.isSymbolicLink != true else { continue }
                let sz = SafetyGuard.calculateSizeBytes(at: bURL)
                guard sz > 0 else { continue }
                blobMap[bURL.lastPathComponent] = (bURL, sz)
            }
        }

        // 2. 遍历 manifests 目录解析每个已拉取模型的 config + layers 引用关系
        struct RawOllamaManifest {
            let modelID: String
            let displayTitle: String
            let manifestURL: URL
            let digests: Set<String>
            let modDate: Date?
        }

        var rawManifests: [RawOllamaManifest] = []
        var digestRefCounts: [String: Int] = [:]

        if let enumerator = fm.enumerator(
            at: manifestsDir,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            let basePath = manifestsDir.standardizedFileURL.path + "/"
            for case let fileURL as URL in enumerator {
                let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
                guard vals?.isRegularFile == true,
                      let data = try? Data(contentsOf: fileURL),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    continue
                }

                var digests = Set<String>()
                if let cfg = json["config"] as? [String: Any],
                   let d = cfg["digest"] as? String {
                    digests.insert(d.replacingOccurrences(of: ":", with: "-"))
                }
                if let layers = json["layers"] as? [[String: Any]] {
                    for layer in layers {
                        if let d = layer["digest"] as? String {
                            digests.insert(d.replacingOccurrences(of: ":", with: "-"))
                        }
                    }
                }
                guard !digests.isEmpty else { continue }

                let stdFile = fileURL.standardizedFileURL.path
                let relPath = stdFile.hasPrefix(basePath) ? String(stdFile.dropFirst(basePath.count)) : fileURL.lastPathComponent
                let displayName = formatOllamaModelName(fromRelativeManifestPath: relPath)

                for d in digests {
                    digestRefCounts[d, default: 0] += 1
                }

                rawManifests.append(
                    RawOllamaManifest(
                        modelID: stdFile,
                        displayTitle: displayName,
                        manifestURL: fileURL,
                        digests: digests,
                        modDate: vals?.contentModificationDate
                    )
                )
            }
        }

        var entries: [LocalAIModelEntry] = []
        var modelDigestsByID: [String: Set<String>] = [:]
        let now = Date()

        for m in rawManifests {
            modelDigestsByID[m.modelID] = m.digests
            var logicalTotal: Int64 = 0
            var exclusiveTotal: Int64 = 0
            var sharedLayers = 0

            for d in m.digests {
                if let info = blobMap[d] {
                    logicalTotal += info.sizeBytes
                    if (digestRefCounts[d] ?? 0) <= 1 {
                        exclusiveTotal += info.sizeBytes
                    } else {
                        sharedLayers += 1
                    }
                }
            }
            guard logicalTotal > 0 else { continue }

            let idleDays = m.modDate.map { max(0, Int(now.timeIntervalSince($0) / 86400.0)) } ?? 0
            let sharedNote = sharedLayers > 0
                ? "含 \(sharedLayers) 个与其他模型共享的权重层（单独清理本模型时将自动保留共享层不误删）"
                : "全部权重层均为该模型独占，默认不勾选，确认不再使用后可安全移入废纸篓"

            entries.append(
                LocalAIModelEntry(
                    id: m.modelID,
                    provider: .ollama,
                    modelName: m.displayTitle,
                    detailSubtitle: sharedNote,
                    primaryURL: m.manifestURL,
                    ollamaManifestURL: m.manifestURL,
                    ollamaReferencedDigests: m.digests,
                    isOrphanPartialBlob: false,
                    logicalBytes: logicalTotal,
                    exclusiveBytes: exclusiveTotal,
                    sharedLayerCount: sharedLayers,
                    lastModified: m.modDate,
                    idleDays: idleDays,
                    isSelected: false
                )
            )
        }

        // 3. 识别没有任何 manifest 引用的悬空/下载中断残余权重块（如 sha256-xxx-partial 或异常残留孤儿块）
        let allReferencedDigests = Set(digestRefCounts.keys)
        for (blobName, info) in blobMap where !allReferencedDigests.contains(blobName) {
            let modDate = (try? info.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            let idleDays = modDate.map { max(0, Int(now.timeIntervalSince($0) / 86400.0)) } ?? 0
            let isPartial = blobName.contains("-partial")

            entries.append(
                LocalAIModelEntry(
                    id: info.url.standardizedFileURL.path,
                    provider: .ollama,
                    modelName: isPartial ? "下载中断残留碎片 (\(blobName.prefix(20))...)" : "无清单引用的悬空权重块 (\(blobName.prefix(20))...)",
                    detailSubtitle: "当前没有任何已安装 Ollama 模型引用该文件，属于拉取中断或残留孤儿块（推荐安全清理）",
                    primaryURL: info.url,
                    ollamaManifestURL: nil,
                    ollamaReferencedDigests: [],
                    isOrphanPartialBlob: true,
                    logicalBytes: info.sizeBytes,
                    exclusiveBytes: info.sizeBytes,
                    sharedLayerCount: 0,
                    lastModified: modDate,
                    idleDays: idleDays,
                    isSelected: true
                )
            )
        }

        return (entries, blobMap, modelDigestsByID)
    }

    private static func formatOllamaModelName(fromRelativeManifestPath rel: String) -> String {
        // 例如: registry.ollama.ai/library/qwen2.5-coder/7b -> qwen2.5-coder:7b
        let parts = rel.split(separator: "/").map(String.init)
        if parts.count >= 4, parts[0] == "registry.ollama.ai", parts[1] == "library" {
            let name = parts[2..<(parts.count - 1)].joined(separator: "/")
            return "\(name):\(parts.last ?? "latest")"
        } else if parts.count >= 3 {
            let tag = parts.last ?? "latest"
            let repo = parts.dropFirst().dropLast().joined(separator: "/")
            return "\(repo):\(tag)"
        }
        return rel
    }

    // MARK: - 3. HuggingFace Hub 本地缓存模型与数据集扫描

    private static func scanHuggingFaceHub(homeDir: String) -> [LocalAIModelEntry] {
        let fm = FileManager.default
        let hubRoot = URL(fileURLWithPath: "\(homeDir)/.cache/huggingface/hub")
        guard let children = try? fm.contentsOfDirectory(
            at: hubRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var entries: [LocalAIModelEntry] = []
        let now = Date()

        for dirURL in children {
            let dirName = dirURL.lastPathComponent
            let isModel = dirName.hasPrefix("models--")
            let isDataset = dirName.hasPrefix("datasets--")
            guard isModel || isDataset else { continue }

            let vals = try? dirURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey])
            guard vals?.isDirectory == true, vals?.isSymbolicLink != true else { continue }

            let bytes = SafetyGuard.calculateSizeBytes(at: dirURL)
            guard bytes > 0 else { continue }

            let rawRepo = isModel ? String(dirName.dropFirst("models--".count)) : String(dirName.dropFirst("datasets--".count))
            let readableRepo = rawRepo.replacingOccurrences(of: "--", with: "/")
            let prefixTag = isDataset ? "[数据集] " : ""
            let modDate = vals?.contentModificationDate
            let idleDays = modDate.map { max(0, Int(now.timeIntervalSince($0) / 86400.0)) } ?? 0

            entries.append(
                LocalAIModelEntry(
                    id: dirURL.standardizedFileURL.path,
                    provider: .huggingFace,
                    modelName: "\(prefixTag)\(readableRepo)",
                    detailSubtitle: "位于 ~/.cache/huggingface/hub（默认不勾选，100% 保留 ~/.cache/huggingface/token 登录凭证）",
                    primaryURL: dirURL,
                    ollamaManifestURL: nil,
                    ollamaReferencedDigests: [],
                    isOrphanPartialBlob: false,
                    logicalBytes: bytes,
                    exclusiveBytes: bytes,
                    sharedLayerCount: 0,
                    lastModified: modDate,
                    idleDays: idleDays,
                    isSelected: false
                )
            )
        }

        return entries
    }

    // MARK: - 4. LM Studio 本地 GGUF 模型扫描

    private static func scanLMStudioModels(homeDir: String) -> [LocalAIModelEntry] {
        let fm = FileManager.default
        let roots = [
            URL(fileURLWithPath: "\(homeDir)/.cache/lm-studio/models"),
            URL(fileURLWithPath: "\(homeDir)/.lmstudio/models")
        ]
        var seen = Set<String>()
        var entries: [LocalAIModelEntry] = []
        let now = Date()

        for root in roots {
            guard let publishers = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for pubURL in publishers {
                let pVals = try? pubURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard pVals?.isDirectory == true, pVals?.isSymbolicLink != true else { continue }

                guard let repos = try? fm.contentsOfDirectory(
                    at: pubURL,
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }

                for repoURL in repos {
                    let std = repoURL.standardizedFileURL.path
                    guard seen.insert(std).inserted else { continue }
                    let rVals = try? repoURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey])
                    guard rVals?.isDirectory == true, rVals?.isSymbolicLink != true else { continue }

                    let bytes = SafetyGuard.calculateSizeBytes(at: repoURL)
                    guard bytes > 0 else { continue }

                    let modDate = rVals?.contentModificationDate
                    let idleDays = modDate.map { max(0, Int(now.timeIntervalSince($0) / 86400.0)) } ?? 0

                    entries.append(
                        LocalAIModelEntry(
                            id: std,
                            provider: .lmStudio,
                            modelName: "\(pubURL.lastPathComponent)/\(repoURL.lastPathComponent)",
                            detailSubtitle: "LM Studio 本地 GGUF 模型目录（默认不勾选，移入废纸篓后支持随时一键放回原处）",
                            primaryURL: repoURL,
                            ollamaManifestURL: nil,
                            ollamaReferencedDigests: [],
                            isOrphanPartialBlob: false,
                            logicalBytes: bytes,
                            exclusiveBytes: bytes,
                            sharedLayerCount: 0,
                            lastModified: modDate,
                            idleDays: idleDays,
                            isSelected: false
                        )
                    )
                }
            }
        }

        return entries
    }

    private static func parseVersionParts(_ raw: String) -> [Int] {
        let clean = raw.prefix { $0.isNumber || $0 == "." }
        return clean.split(separator: ".").compactMap { Int($0) }
    }
}
