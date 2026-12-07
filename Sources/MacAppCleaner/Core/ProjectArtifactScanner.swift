import Foundation

/// 闲置开发项目构建产物扫描引擎
/// 严格通过同级工程特征文件验证产物身份，并限制工作区根目录边界（禁止挂载 ~ 主目录本身、~/Library 或隐私媒体库）
enum ProjectArtifactScanner {

    static func defaultDetectedWorkspaceDirectories() -> [URL] {
        let home = NSHomeDirectory()
        let candidates = [
            "\(home)/RiderProjects",
            "\(home)/Projects",
            "\(home)/Developer",
            "\(home)/Code",
            "\(home)/Workspace",
            "\(home)/WebstormProjects",
            "\(home)/IdeaProjects",
            "\(home)/Repos",
            "\(home)/GitHub"
        ]
        let fm = FileManager.default
        var isDir: ObjCBool = false
        return candidates.compactMap { path in
            if fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                return URL(fileURLWithPath: path).standardizedFileURL
            }
            return nil
        }
    }

    /// 校验用户添加的代码工作区目录是否越界；返回 nil 表示合规，非 nil 为拦截提示
    static func validateSafeWorkspaceRoot(_ url: URL, homeDir: String = NSHomeDirectory()) -> String? {
        let std = url.standardizedFileURL.path
        let homeStd = URL(fileURLWithPath: homeDir).standardizedFileURL.path
        let disallowedExactRoots: Set<String> = [
            "/", "/Users", "/Volumes", "/Applications", "/Library", "/System", "/var", "/private",
            homeStd,
            "\(homeStd)/Applications",
            "\(homeStd)/Library",
            "\(homeStd)/Pictures",
            "\(homeStd)/Movies",
            "\(homeStd)/Music",
            "\(homeStd)/.Trash",
            "\(homeStd)/.ssh"
        ]
        if disallowedExactRoots.contains(std) {
            return "禁止将系统目录、个人主目录 (~) 或隐私媒体目录直接作为扫描根路径，请选择具体的代码目录（如 ~/Projects）"
        }
        for prefix in SafetyGuard.forbiddenPathPrefixes {
            if std == prefix || std.hasPrefix(prefix + "/") {
                return "目录位于受保护系统路径 (\(prefix))"
            }
        }
        if std.hasPrefix("\(homeStd)/Library/") {
            return "禁止将 ~/Library 下的系统与沙盒目录作为代码工作区扫描"
        }
        return nil
    }

    private static let skipTraversalNames: Set<String> = [
        ".git", ".svn", ".hg", ".idea", ".vs", ".vscode",
        "Pods", "DerivedData", "venv", ".venv", "__pycache__",
        "Library", "Pictures", "Movies", "Music", ".Trash"
    ]

    private static let candidateArtifactFolderNames: Set<String> = [
        "node_modules", "bin", "obj", ".build", ".next", ".nuxt", "target", ".gradle"
    ]

    static func verifyBuildArtifactDirectory(_ dirURL: URL) -> (kind: ProjectArtifactKind, proof: String)? {
        let folderName = dirURL.lastPathComponent
        guard candidateArtifactFolderNames.contains(folderName) else {
            return nil
        }

        let fm = FileManager.default
        let parentURL = dirURL.deletingLastPathComponent()

        switch folderName {
        case "node_modules":
            let pkgJSON = parentURL.appendingPathComponent("package.json").path
            let pnpmWS = parentURL.appendingPathComponent("pnpm-workspace.yaml").path
            if fm.fileExists(atPath: pkgJSON) {
                return (.nodeModules, "同级存在 package.json（可由 npm/pnpm/yarn 完整重建）")
            }
            if fm.fileExists(atPath: pnpmWS) {
                return (.nodeModules, "同级存在 pnpm-workspace.yaml")
            }
            return nil

        case "bin", "obj":
            guard let siblings = try? fm.contentsOfDirectory(atPath: parentURL.path) else {
                return nil
            }
            let dotnetProjectExtensions = [".csproj", ".fsproj", ".vbproj"]
            if let matchedProj = siblings.first(where: { name in
                let lower = name.lowercased()
                return dotnetProjectExtensions.contains(where: { lower.hasSuffix($0) })
            }) {
                let kind: ProjectArtifactKind = (folderName == "bin") ? .dotnetBin : .dotnetObj
                return (kind, "同级存在 \(matchedProj)（dotnet build 自动生成）")
            }
            return nil

        case ".build":
            let pkgSwift = parentURL.appendingPathComponent("Package.swift").path
            if fm.fileExists(atPath: pkgSwift) {
                return (.swiftBuild, "同级存在 Package.swift（swift build 自动生成）")
            }
            return nil

        case ".next":
            let pkgJSON = parentURL.appendingPathComponent("package.json").path
            let nextConfigs = ["next.config.js", "next.config.mjs", "next.config.ts", "next.config.cjs"]
            if fm.fileExists(atPath: pkgJSON),
               nextConfigs.contains(where: { fm.fileExists(atPath: parentURL.appendingPathComponent($0).path) }) {
                return (.frontendCache, "同级存在 Next.js 配置文件与 package.json")
            }
            return nil

        case ".nuxt":
            let pkgJSON = parentURL.appendingPathComponent("package.json").path
            let nuxtConfigs = ["nuxt.config.ts", "nuxt.config.js"]
            if fm.fileExists(atPath: pkgJSON),
               nuxtConfigs.contains(where: { fm.fileExists(atPath: parentURL.appendingPathComponent($0).path) }) {
                return (.frontendCache, "同级存在 Nuxt 配置文件与 package.json")
            }
            return nil

        case "target":
            let cargoToml = parentURL.appendingPathComponent("Cargo.toml").path
            if fm.fileExists(atPath: cargoToml) {
                return (.rustOrJvmTarget, "同级存在 Cargo.toml（cargo build 自动生成）")
            }
            let pomXML = parentURL.appendingPathComponent("pom.xml").path
            if fm.fileExists(atPath: pomXML) {
                return (.rustOrJvmTarget, "同级存在 pom.xml（Maven 构建输出）")
            }
            return nil

        case ".gradle":
            let gradleFiles = ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]
            if gradleFiles.contains(where: { fm.fileExists(atPath: parentURL.appendingPathComponent($0).path) }) {
                return (.rustOrJvmTarget, "同级存在 Gradle 构建配置")
            }
            return nil

        default:
            return nil
        }
    }

    static func scanWorkspaces(
        roots: [URL],
        minimumIdleDays: Int,
        now: Date = Date(),
        ignoreManager: UserIgnoreListManager = .shared
    ) -> [ProjectArtifactGroup] {
        let fm = FileManager.default
        var rawArtifactsByProjectRoot: [URL: [(url: URL, kind: ProjectArtifactKind, proof: String)]] = [:]
        var seenArtifactPaths = Set<String>()

        let tmpFixturePrefix = URL(fileURLWithPath: NSTemporaryDirectory()).standardizedFileURL.path + "/macappcleaner-"

        for rawRoot in roots {
            let rootURL = rawRoot.standardizedFileURL
            guard fm.fileExists(atPath: rootURL.path) else { continue }
            if !rootURL.path.hasPrefix(tmpFixturePrefix),
               validateSafeWorkspaceRoot(rootURL) != nil {
                continue
            }

            collectCandidateArtifacts(
                in: rootURL,
                workspaceRoot: rootURL,
                currentDepth: 0,
                maxDepth: 7,
                seenPaths: &seenArtifactPaths,
                grouped: &rawArtifactsByProjectRoot
            )
        }

        let projectEntries = Array(rawArtifactsByProjectRoot)
        guard !projectEntries.isEmpty else { return [] }

        var slots = Array<ProjectArtifactGroup?>(repeating: nil, count: projectEntries.count)
        let slotsLock = NSLock()

        // 多核并行统计每个代码仓库的最新源码活动时间与各构建产物目录体积
        SystemResourceThrottle.parallelForEach(count: projectEntries.count) { idx in
            let (projectRootURL, artifactTuples) = projectEntries[idx]
            guard !ignoreManager.isIgnored(url: projectRootURL) else { return }
            let localFM = FileManager.default
            let localCalendar = Calendar.current

            let lastActive = latestSourceActivityDate(in: projectRootURL)
            let days = max(0, localCalendar.dateComponents([.day], from: lastActive, to: now).day ?? 0)

            if minimumIdleDays > 0 && days < minimumIdleDays {
                return
            }

            let isSelfCleaner = projectRootURL.lastPathComponent == "MacAppCleaner"
                && localFM.fileExists(atPath: projectRootURL.appendingPathComponent("Sources/MacAppCleaner").path)

            let shouldAutoSelect = !isSelfCleaner && (minimumIdleDays > 0 ? true : days >= 30)

            var builtItems: [ProjectArtifactItem] = []
            let rootPrefix = projectRootURL.path + "/"

            for tuple in artifactTuples {
                guard !ignoreManager.isIgnored(url: tuple.url),
                      SafetyGuard.isSafeToTrash(tuple.url) else { continue }
                let bytes = SafetyGuard.calculateSizeBytes(at: tuple.url)
                guard bytes > 0 else { continue }

                let fullPath = tuple.url.standardizedFileURL.path
                let relPath = fullPath.hasPrefix(rootPrefix)
                    ? String(fullPath.dropFirst(rootPrefix.count))
                    : tuple.url.lastPathComponent

                builtItems.append(
                    ProjectArtifactItem(
                        id: fullPath,
                        url: tuple.url,
                        relativePath: relPath,
                        kind: tuple.kind,
                        markerProof: tuple.proof,
                        sizeBytes: bytes,
                        isSelected: shouldAutoSelect
                    )
                )
            }

            guard !builtItems.isEmpty else { return }
            builtItems.sort { $0.sizeBytes > $1.sizeBytes }

            let group = ProjectArtifactGroup(
                id: projectRootURL.standardizedFileURL.path,
                projectName: projectRootURL.lastPathComponent,
                projectRootURL: projectRootURL,
                lastSourceModifiedDate: lastActive,
                idleDays: days,
                isSelfCleanerRepo: isSelfCleaner,
                items: builtItems
            )
            slotsLock.lock()
            slots[idx] = group
            slotsLock.unlock()
        }

        return slots.compactMap { $0 }.sorted { lhs, rhs in
            if lhs.totalSizeBytes != rhs.totalSizeBytes {
                return lhs.totalSizeBytes > rhs.totalSizeBytes
            }
            return lhs.idleDays > rhs.idleDays
        }
    }

    private static func collectCandidateArtifacts(
        in directory: URL,
        workspaceRoot: URL,
        currentDepth: Int,
        maxDepth: Int,
        seenPaths: inout Set<String>,
        grouped: inout [URL: [(url: URL, kind: ProjectArtifactKind, proof: String)]]
    ) {
        guard currentDepth <= maxDepth else { return }
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: []
        ) else {
            return
        }

        for child in children {
            let name = child.lastPathComponent
            if name == ".DS_Store" || skipTraversalNames.contains(name) {
                continue
            }
            guard let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  values.isSymbolicLink != true,
                  values.isDirectory == true else {
                continue
            }

            if child.pathExtension.lowercased() == "app" {
                continue
            }

            if let verified = verifyBuildArtifactDirectory(child) {
                let std = child.standardizedFileURL.path
                if seenPaths.insert(std).inserted {
                    let projRoot = resolveProjectRoot(from: child.deletingLastPathComponent(), workspaceRoot: workspaceRoot)
                    grouped[projRoot, default: []].append((child, verified.kind, verified.proof))
                }
                continue
            }

            if name.hasPrefix(".") {
                continue
            }

            if currentDepth < maxDepth {
                collectCandidateArtifacts(
                    in: child,
                    workspaceRoot: workspaceRoot,
                    currentDepth: currentDepth + 1,
                    maxDepth: maxDepth,
                    seenPaths: &seenPaths,
                    grouped: &grouped
                )
            }
        }
    }

    private static func resolveProjectRoot(from artifactParent: URL, workspaceRoot: URL) -> URL {
        let fm = FileManager.default
        let rootStd = workspaceRoot.standardizedFileURL.path
        var cursor = artifactParent.standardizedFileURL
        var bestMatch = cursor

        for _ in 0..<6 {
            if cursor.path == rootStd || !cursor.path.hasPrefix(rootStd + "/") {
                break
            }
            if fm.fileExists(atPath: cursor.appendingPathComponent(".git").path) {
                return cursor
            }
            if let items = try? fm.contentsOfDirectory(atPath: cursor.path) {
                let hasSolutionOrWorkspace = items.contains { name in
                    let lower = name.lowercased()
                    return lower.hasSuffix(".sln") || lower.hasSuffix(".slnx") || lower == "pnpm-workspace.yaml"
                }
                if hasSolutionOrWorkspace {
                    bestMatch = cursor
                }
            }
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path || parent.path == rootStd {
                break
            }
            cursor = parent
        }
        return bestMatch
    }

    static func latestSourceActivityDate(in projectRoot: URL) -> Date {
        let fm = FileManager.default
        var latest: Date = (try? projectRoot.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast

        func consider(_ url: URL) {
            if let d = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               d > latest {
                latest = d
            }
        }

        for gitMeta in [".git/index", ".git/HEAD", ".git/COMMIT_EDITMSG"] {
            let u = projectRoot.appendingPathComponent(gitMeta)
            if fm.fileExists(atPath: u.path) {
                consider(u)
            }
        }

        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        guard let enumerator = fm.enumerator(
            at: projectRoot,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else {
            return latest
        }

        let ignoredSubtrees: Set<String> = candidateArtifactFolderNames.union(skipTraversalNames).union(["dist", "out", "coverage"])
        var inspectedCount = 0

        for case let itemURL as URL in enumerator {
            let name = itemURL.lastPathComponent
            if name == ".DS_Store" { continue }

            let values = try? itemURL.resourceValues(forKeys: Set(keys))
            if values?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if values?.isDirectory == true {
                if ignoredSubtrees.contains(name) || name.hasPrefix(".") {
                    enumerator.skipDescendants()
                }
                continue
            }

            if let mod = values?.contentModificationDate, mod > latest {
                latest = mod
            }

            inspectedCount += 1
            if inspectedCount >= 3500 {
                break
            }
        }

        return latest
    }
}
