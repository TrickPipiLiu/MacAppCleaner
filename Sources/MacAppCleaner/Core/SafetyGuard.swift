import Foundation
import Darwin

/// 核心防误删安全引擎：采用「正向作用域白名单 (Allowlist) + 系统核心禁区黑名单 (Blocklist)」双层铁闸
enum SafetyGuard {

    /// 第一层硬黑名单：任何情况下绝对禁止触碰的系统、配置与包管理安装根路径前缀
    static let forbiddenPathPrefixes: [String] = [
        "/System",
        "/usr/bin",
        "/usr/sbin",
        "/usr/lib",
        "/usr/libexec",
        "/usr/share",
        "/bin",
        "/sbin",
        "/private/etc",
        "/etc",
        "/dev",
        "/cores",
        "/opt/homebrew",
        "/usr/local/Cellar",
        "/usr/local/Homebrew",
        "/usr/local/bin",
        "/Library/Apple",
        "/Library/Extensions",
        "/Library/SystemExtensions",
        "/Library/KernelCollections",
        "/Library/Keychains",
        "/Library/Security",
        "/Library/Frameworks",
        "/Library/Filesystems",
        "/Library/Fonts",
        "/Library/Updates",
        "/Library/Preferences/SystemConfiguration",
        "/private/var/vm",
        "/private/var/root",
        "/private/var/folders"
    ]

    /// 绝对禁止整目录删除的一级容器根路径与开发者敏感凭证
    static func protectedContainerRoots(homeDir: String = NSHomeDirectory()) -> Set<String> {
        let roots: [String] = [
            "/",
            "/Applications",
            "/Applications/Utilities",
            "/Library",
            "/Library/Application Support",
            "/Library/Caches",
            "/Library/Preferences",
            "/Library/LaunchAgents",
            "/Library/LaunchDaemons",
            "/Library/PrivilegedHelperTools",
            "/Library/Logs",
            "/Users",
            "/Volumes",
            "/var",
            "/private/var",
            "/private/var/db",
            "/private/var/db/receipts",
            "/var/db/receipts",
            homeDir,
            "\(homeDir)/Applications",
            "\(homeDir)/Desktop",
            "\(homeDir)/Documents",
            "\(homeDir)/Downloads",
            "\(homeDir)/Movies",
            "\(homeDir)/Music",
            "\(homeDir)/Pictures",
            "\(homeDir)/Public",
            "\(homeDir)/.Trash",
            "\(homeDir)/.ssh",
            "\(homeDir)/.gnupg",
            "\(homeDir)/.aws",
            "\(homeDir)/.kube",
            "\(homeDir)/.zshrc",
            "\(homeDir)/.bashrc",
            "\(homeDir)/.zprofile",
            "\(homeDir)/.gitconfig",
            "\(homeDir)/.npm",
            "\(homeDir)/.npmrc",
            "\(homeDir)/.yarnrc",
            "\(homeDir)/.yarnrc.yml",
            "\(homeDir)/.netrc",
            "\(homeDir)/.nuget",
            "\(homeDir)/.cocoapods",
            "\(homeDir)/.orbstack",
            "\(homeDir)/.colima",
            "\(homeDir)/.cursor",
            "\(homeDir)/.cursor/extensions",
            "\(homeDir)/.cursor/extensions/extensions.json",
            "\(homeDir)/.cursor/mcp.json",
            "\(homeDir)/.vscode",
            "\(homeDir)/.vscode/extensions",
            "\(homeDir)/.vscode/extensions/extensions.json",
            "\(homeDir)/.vscode-insiders",
            "\(homeDir)/.vscode-insiders/extensions",
            "\(homeDir)/.vscode-insiders/extensions/extensions.json",
            "\(homeDir)/.windsurf",
            "\(homeDir)/.windsurf/extensions",
            "\(homeDir)/.windsurf/extensions/extensions.json",
            "\(homeDir)/.trae",
            "\(homeDir)/.trae/extensions",
            "\(homeDir)/.trae/extensions/extensions.json",
            "\(homeDir)/.ollama",
            "\(homeDir)/.ollama/id_ed25519",
            "\(homeDir)/.ollama/id_ed25519.pub",
            "\(homeDir)/.ollama/models",
            "\(homeDir)/.ollama/models/manifests",
            "\(homeDir)/.ollama/models/blobs",
            "\(homeDir)/.cache",
            "\(homeDir)/.cache/huggingface",
            "\(homeDir)/.cache/huggingface/token",
            "\(homeDir)/.cache/huggingface/hub",
            "\(homeDir)/.cache/lm-studio",
            "\(homeDir)/.cache/lm-studio/models",
            "\(homeDir)/.lmstudio",
            "\(homeDir)/.lmstudio/models",
            "\(homeDir)/Library",
            "\(homeDir)/Library/org.swift.swiftpm",
            "\(homeDir)/Library/Developer",
            "\(homeDir)/Library/Developer/Xcode",
            "\(homeDir)/Library/Developer/CoreSimulator",
            "\(homeDir)/Library/Developer/CoreSimulator/Devices",
            "\(homeDir)/Library/Application Support",
            "\(homeDir)/Library/Application Support/JetBrains",
            "\(homeDir)/Library/Caches",
            "\(homeDir)/Library/Caches/JetBrains",
            "\(homeDir)/Library/Preferences",
            "\(homeDir)/Library/Containers",
            "\(homeDir)/Library/Group Containers",
            "\(homeDir)/Library/Saved Application State",
            "\(homeDir)/Library/LaunchAgents",
            "\(homeDir)/Library/Logs",
            "\(homeDir)/Library/Logs/JetBrains",
            "\(homeDir)/Library/HTTPStorages",
            "\(homeDir)/Library/WebKit",
            "\(homeDir)/Library/Keychains",
            "\(homeDir)/Library/Mail",
            "\(homeDir)/Library/Messages",
            "\(homeDir)/Library/Safari",
            "\(homeDir)/Library/Photos",
            "\(homeDir)/Library/Calendars",
            "\(homeDir)/Library/Contacts",
            "\(homeDir)/Library/Notes",
            "\(homeDir)/Library/Reminders",
            "\(homeDir)/Library/Passwords",
            "\(homeDir)/Library/Mobile Documents",
            "\(homeDir)/Library/CloudStorage"
        ]
        return Set(roots.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
    }

    /// 正向白名单：允许清理的 ~/Library 与 /Library 精确子目录作用域（未在此白名单内的子目录如 Keychains、Mobile Documents/iCloud、Mail、Notes 等一律整树锁死拦截！）
    private static func allowedLibrarySubtreePrefixes(homeDir: String) -> [String] {
        let rawPrefixes = [
            "\(homeDir)/Library/Application Support/",
            "\(homeDir)/Library/Caches/",
            "\(homeDir)/Library/Preferences/",
            "\(homeDir)/Library/Containers/",
            "\(homeDir)/Library/Group Containers/",
            "\(homeDir)/Library/Saved Application State/",
            "\(homeDir)/Library/HTTPStorages/",
            "\(homeDir)/Library/WebKit/",
            "\(homeDir)/Library/Logs/",
            "\(homeDir)/Library/LaunchAgents/",
            "\(homeDir)/Library/Developer/Xcode/DerivedData",
            "\(homeDir)/Library/Developer/CoreSimulator/Devices/",
            "\(homeDir)/Library/Developer/CoreSimulator/Caches",
            "/Library/Application Support/",
            "/Library/Caches/",
            "/Library/Preferences/",
            "/Library/Logs/",
            "/Library/LaunchAgents/",
            "/Library/LaunchDaemons/",
            "/Library/PrivilegedHelperTools/"
        ]
        return rawPrefixes.map { path in
            let hasSlash = path.hasSuffix("/")
            let std = URL(fileURLWithPath: path).standardizedFileURL.path
            return hasSlash && !std.hasSuffix("/") ? std + "/" : std
        }
    }

    /// 正向白名单：允许清理的用户隐藏开发缓存目录
    private static func allowedExactDotCachePaths(homeDir: String) -> Set<String> {
        let paths = [
            "\(homeDir)/.npm/_cacache",
            "\(homeDir)/.npm/_logs",
            "\(homeDir)/.local/share/NuGet/v3-cache",
            "\(homeDir)/.local/share/NuGet/http-cache"
        ]
        return Set(paths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
    }

    /// 本地密码保险箱与钥匙串数据库受保护后缀（全模块统一硬拦截，防误删密码库）
    static let protectedVaultExtensions: Set<String> = [
        "keychain", "keychain-db", "kdbx", "kdb", "opvault", "agilekeychain", "1pif", "1pux"
    ]

    /// 绝对禁止强制退出的核心桌面与终端会话进程 Bundle ID
    static let protectedRunningProcessBundleIDs: Set<String> = [
        "com.apple.finder",
        "com.apple.dock",
        "com.apple.systemuiserver",
        "com.apple.loginwindow",
        "com.apple.terminal",
        "com.googlecode.iterm2",
        "dev.warp.warp-stable",
        "com.trickpipiliu.macappcleaner"
    ]

    static let sharedVendorFolderNames: Set<String> = [
        "apple", "google", "microsoft", "adobe", "jetbrains", "mozilla",
        "autodesk", "valve", "steam", "epic", "oracle", "sun", "java",
        "chromium", "electron", "cef", "unity", "unrealengine", "steinberg",
        "native instruments", "logitech", "razer", "synology", "dropbox",
        "tencent", "alibaba", "bytedance", "netease", "homebrew"
    ]

    static let developerAndSystemIdentifierPrefixes: [String] = [
        "com.apple.",
        "group.com.apple.",
        "systemgroup.com.apple.",
        "org.cups.",
        "org.openbsd.",
        "org.x.",
        "com.openssh.",
        "org.swift.",
        "org.llvm.",
        "io.flutter.",
        "org.cocoapods.",
        "sh.brew.",
        "homebrew."
    ]

    /// 用户可自主从 /Applications 卸载清理的 Apple 商店独立应用白名单（如 GarageBand、iMovie、Pages/Numbers/Keynote、Xcode、Final Cut Pro 等）
    /// 核心系统应用（Finder、Safari、Mail、Notes、Messages、System Settings 等）绝不在此列表中，始终受硬性保护
    static let removableAppleAppIdentifierPrefixes: [String] = [
        "com.apple.garageband10",
        "com.apple.imovieapp",
        "com.apple.keynote",
        "com.apple.iwork.keynote",
        "com.apple.numbers",
        "com.apple.iwork.numbers",
        "com.apple.pages",
        "com.apple.iwork.pages",
        "com.apple.dt.xcode",
        "com.apple.finalcut",
        "com.apple.finalcuttrial",
        "com.apple.logic10",
        "com.apple.motionapp",
        "com.apple.compressor",
        "com.apple.mainstage3",
        "com.apple.playgroundsmac",
        "com.apple.testflight",
        "com.apple.transporterapp",
        "com.apple.wwdc-release"
    ]

    static func isRemovableAppleAppIdentifier(_ rawIdentifier: String) -> Bool {
        var lower = rawIdentifier.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if lower.hasPrefix("group.") {
            lower = String(lower.dropFirst("group.".count))
        }
        return removableAppleAppIdentifierPrefixes.contains { prefix in
            lower == prefix
                || lower == "\(prefix).plist"
                || lower == "\(prefix).savedstate"
                || lower == "\(prefix).binarycookies"
                || lower.hasPrefix("\(prefix).")
        }
    }

    static func isAppleProtectedIdentifier(_ identifier: String, signingAuthority: String? = nil) -> Bool {
        if let authority = signingAuthority, authority == "Software Signing" {
            return true
        }
        let lower = identifier.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if isRemovableAppleAppIdentifier(lower) {
            return false
        }
        if lower.hasPrefix("com.apple.") || lower.hasPrefix("group.com.apple.") || lower.hasPrefix("systemgroup.com.apple.") {
            return true
        }
        return false
    }

    static func isUnsafeGenericOrVendorName(_ folderName: String) -> Bool {
        let trimmed = folderName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.count < 3 {
            return true
        }
        if sharedVendorFolderNames.contains(trimmed) {
            return true
        }
        let genericWords: Set<String> = [
            "app", "apps", "application", "cache", "caches", "config", "data",
            "default", "defaults", "common", "shared", "plugins", "extensions",
            "logs", "log", "temp", "tmp", "trash", "user", "users", "system",
            "library", "helper", "helpers", "updater", "update", "crashreporter",
            "webkit", "httpstorages", "preferences", "containers"
        ]
        return genericWords.contains(trimmed)
    }

    /// 核心双向校验（黑名单拦截 + 正向白名单准入）：返回 nil 表示安全；非 nil 表示越界拦截原因
    static func rejectionReason(for url: URL, homeDir: String = NSHomeDirectory()) -> String? {
        let standardizedPath = url.standardizedFileURL.path
        if standardizedPath.isEmpty || standardizedPath == "/" {
            return "根目录受硬性保护"
        }

        if protectedContainerRoots(homeDir: homeDir).contains(standardizedPath) {
            return "系统、用户核心父目录或开发者凭证受保护，禁止整目录移除"
        }

        // 拦截容器引擎底层虚拟磁盘文件（防止数据库卷丢失）
        let lowerPath = standardizedPath.lowercased()
        if lowerPath.hasSuffix("/docker.raw")
            || lowerPath.hasSuffix("/docker.qcow2")
            || lowerPath.contains("/com.docker.docker/data/vms/")
            || lowerPath.contains(".dev.orbstack/data/")
            || lowerPath.contains("/dev.orbstack/data/")
            || lowerPath.contains("/.orbstack/data")
            || lowerPath.contains("/.colima/")
            || lowerPath.contains("/.lima/colima/") {
            return "容器虚拟磁盘镜像受硬性保护，请通过 Docker 无损指令回收空间"
        }

        // 拦截黑名单路径前缀
        for prefix in forbiddenPathPrefixes {
            if standardizedPath == prefix || standardizedPath.hasPrefix(prefix + "/") {
                return "命中 macOS 核心系统或配置保护禁区 (\(prefix))"
            }
        }

        // 拦截 Apple 原生核心系统命名空间条目（放行明确白名单内的可卸载商店独立应用如 GarageBand / iMovie / Pages / Keynote）
        let lastComponent = url.lastPathComponent.lowercased()
        if (lastComponent.hasPrefix("com.apple.") || lastComponent.hasPrefix("group.com.apple.") || lastComponent.hasPrefix("systemgroup.com.apple."))
            && !isRemovableAppleAppIdentifier(lastComponent) {
            return "Apple 原生系统组件受保护"
        }

        // 非符号链接需额外校验解析后的真实物理路径，防止软链指向受保护目录
        let isSymlink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
        let effectiveCheckPath: String
        if !isSymlink {
            let resolvedPath = url.resolvingSymlinksInPath().path
            if protectedContainerRoots(homeDir: homeDir).contains(resolvedPath) {
                return "真实路径指向核心保护目录"
            }
            for prefix in forbiddenPathPrefixes {
                if resolvedPath == prefix || resolvedPath.hasPrefix(prefix + "/") {
                    return "真实路径位于系统保护区 (\(prefix))"
                }
            }
            effectiveCheckPath = resolvedPath
        } else {
            effectiveCheckPath = standardizedPath
        }

        // 第二道铁闸：正向白名单作用域准入检查（不在准入作用域内的任何用户文稿、iCloud、钥匙串、邮件、外部磁盘一律拒绝！）
        if !matchesPositiveAllowedScope(standardizedPath: standardizedPath, resolvedPath: effectiveCheckPath, url: url, homeDir: homeDir) {
            return "超出允许清理的安全目录白名单作用域 (\(standardizedPath))"
        }

        return nil
    }

    private static func matchesPositiveAllowedScope(
        standardizedPath: String,
        resolvedPath: String,
        url: URL,
        homeDir: String
    ) -> Bool {
        // 1. 应用程序包：允许 /Applications 或 ~/Applications 下的 .app 包本体（严禁拆包删除内部嵌套子程序）
        let canonicalHomeForApp = URL(fileURLWithPath: homeDir).resolvingSymlinksInPath().path
        let appRoots = Set(["/Applications/", "\(homeDir)/Applications/", "\(canonicalHomeForApp)/Applications/"])
        if appRoots.contains(where: { standardizedPath.hasPrefix($0) || resolvedPath.hasPrefix($0) }) {
            return url.pathExtension.lowercased() == "app"
                && !standardizedPath.dropLast(4).lowercased().contains(".app/")
        }

        // 1b. 用户从「下载」或「桌面」拖放卸载的独立第三方 .app 应用包：必须具备真实 Contents/Info.plist 应用结构（防止普通文件夹伪装改名为 .app 被误删）
        let userExternalAppRoots = Set([homeDir, canonicalHomeForApp].flatMap {
            ["\($0)/Downloads/", "\($0)/Desktop/"]
        })
        if url.pathExtension.lowercased() == "app",
           userExternalAppRoots.contains(where: { standardizedPath.hasPrefix($0) || resolvedPath.hasPrefix($0) }),
           !standardizedPath.dropLast(4).lowercased().contains(".app/") {
            let isSymlink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
            let infoPlistPath = url.appendingPathComponent("Contents/Info.plist").path
            if !isSymlink && FileManager.default.fileExists(atPath: infoPlistPath) {
                return true
            }
        }

        // 2. 精确授权的用户隐藏开发缓存目录
        let dotCaches = allowedExactDotCachePaths(homeDir: homeDir)
        if dotCaches.contains(standardizedPath) || dotCaches.contains(resolvedPath) {
            return true
        }

        // 2b. 下载目录顶层残留安装包：仅放行 ~/Downloads 直接子级（深度=1）且后缀严格为 .dmg 或 .pkg 的非符号链接安装包，严禁触碰任何个人文档、压缩包、图片或子目录
        let downloadsRoot = URL(fileURLWithPath: "\(homeDir)/Downloads").standardizedFileURL.path
        if url.deletingLastPathComponent().standardizedFileURL.path == downloadsRoot {
            let isSymlink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
            let ext = url.pathExtension.lowercased()
            if !isSymlink && (ext == "dmg" || ext == "pkg") {
                return true
            }
        }

        // 3. /var/db/receipts 安装收据（仅允许 .plist 与 .bom 收据文件）
        let receiptPrefixes = ["/var/db/receipts/", "/private/var/db/receipts/"]
        if receiptPrefixes.contains(where: { standardizedPath.hasPrefix($0) || resolvedPath.hasPrefix($0) }) {
            let ext = url.pathExtension.lowercased()
            return ext == "plist" || ext == "bom"
        }

        // 4. ~/Library 与 /Library 下的受控白名单子目录（自动拦截 Keychains、Mobile Documents/iCloud、Mail、Notes、Fonts、Frameworks 等）
        for allowedPrefix in allowedLibrarySubtreePrefixes(homeDir: homeDir) {
            if allowedPrefix.hasSuffix("/") {
                if standardizedPath.hasPrefix(allowedPrefix) || resolvedPath.hasPrefix(allowedPrefix) {
                    return true
                }
            } else {
                if standardizedPath == allowedPrefix || resolvedPath == allowedPrefix
                    || standardizedPath.hasPrefix(allowedPrefix + "/") || resolvedPath.hasPrefix(allowedPrefix + "/") {
                    return true
                }
            }
        }

        // 5. 本地开发工程构建产物：必须同时通过 ProjectArtifactScanner 的同级工程清单文件强特征验证（如存在 .csproj / package.json / Package.swift）
        //    并且绝对不能位于个人隐私文稿媒体目录（Documents/Pictures/Movies/Music/Desktop 根目录等除外）或系统目录
        if ProjectArtifactScanner.verifyBuildArtifactDirectory(url) != nil {
            let bannedPersonalPrefixes = [
                "\(homeDir)/Library/",
                "\(homeDir)/Pictures/",
                "\(homeDir)/Movies/",
                "\(homeDir)/Music/",
                "\(homeDir)/.ssh/",
                "\(homeDir)/.gnupg/"
            ]
            if !bannedPersonalPrefixes.contains(where: { standardizedPath.hasPrefix($0) || resolvedPath.hasPrefix($0) }) {
                return true
            }
        }

        // 5b. AI 编辑器（Cursor / VS Code / Windsurf / Trae）的独立旧版本插件子目录（严禁触碰 extensions.json、mcp.json 及隐藏元数据文件）
        let canonicalHome = URL(fileURLWithPath: homeDir).resolvingSymlinksInPath().path
        let editorExtParents = Set([homeDir, canonicalHome].flatMap { h in
            [
                "\(h)/.cursor/extensions",
                "\(h)/.vscode/extensions",
                "\(h)/.vscode-insiders/extensions",
                "\(h)/.windsurf/extensions",
                "\(h)/.trae/extensions"
            ].flatMap { [URL(fileURLWithPath: $0).standardizedFileURL.path, URL(fileURLWithPath: $0).resolvingSymlinksInPath().path] }
        })
        let parentStd = url.deletingLastPathComponent().standardizedFileURL.path
        let parentResolved = url.deletingLastPathComponent().resolvingSymlinksInPath().path
        let itemName = url.lastPathComponent
        if (editorExtParents.contains(parentStd) || editorExtParents.contains(parentResolved))
            && !itemName.hasPrefix(".")
            && !itemName.lowercased().hasSuffix(".json") {
            return true
        }

        // 5c. 本地大模型权重与清单目录（HuggingFace models--*/datasets--*、LM Studio <pub>/<model>、Ollama 指定 manifest 与 sha256-* 块，严禁触碰 token 与密钥）
        let hfHubPaths = Set([homeDir, canonicalHome].flatMap { h in
            let p = "\(h)/.cache/huggingface/hub"
            return [URL(fileURLWithPath: p).standardizedFileURL.path, URL(fileURLWithPath: p).resolvingSymlinksInPath().path]
        })
        if (hfHubPaths.contains(parentStd) || hfHubPaths.contains(parentResolved))
            && (itemName.hasPrefix("models--") || itemName.hasPrefix("datasets--")) {
            return true
        }

        let lmsRoots = Set([homeDir, canonicalHome].flatMap { h in
            ["\(h)/.cache/lm-studio/models", "\(h)/.lmstudio/models"].flatMap {
                [URL(fileURLWithPath: $0).standardizedFileURL.path, URL(fileURLWithPath: $0).resolvingSymlinksInPath().path]
            }
        })
        let grandParentStd = url.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL.path
        let grandParentResolved = url.deletingLastPathComponent().deletingLastPathComponent().resolvingSymlinksInPath().path
        if (lmsRoots.contains(grandParentStd) || lmsRoots.contains(grandParentResolved)) && !itemName.hasPrefix(".") {
            return true
        }

        let ollamaBlobRoots = Set([homeDir, canonicalHome].flatMap { h in
            let p = "\(h)/.ollama/models/blobs"
            return [URL(fileURLWithPath: p).standardizedFileURL.path, URL(fileURLWithPath: p).resolvingSymlinksInPath().path]
        })
        if (ollamaBlobRoots.contains(parentStd) || ollamaBlobRoots.contains(parentResolved)) && itemName.hasPrefix("sha256-") {
            return true
        }

        let ollamaManifestPrefixes = Set([homeDir, canonicalHome].flatMap { h in
            let p = "\(h)/.ollama/models/manifests"
            return [
                URL(fileURLWithPath: p).standardizedFileURL.path + "/",
                URL(fileURLWithPath: p).resolvingSymlinksInPath().path + "/"
            ]
        })
        if ollamaManifestPrefixes.contains(where: { standardizedPath.hasPrefix($0) || resolvedPath.hasPrefix($0) })
            && !itemName.hasPrefix(".") {
            return true
        }

        // 6. 单元测试临时夹具目录（仅限系统临时目录下的 macappcleaner 专用夹具）
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).standardizedFileURL.path
        if standardizedPath.hasPrefix(tmpDir + "/macappcleaner-") {
            return true
        }

        return false
    }

    static func isSafeToTrash(_ url: URL) -> Bool {
        rejectionReason(for: url) == nil
    }

    /// 基于 Darwin 内核级 POSIX fts_open (FTS_PHYSICAL) 的零对象分配极速体积统计引擎
    /// 相比 FileManager.enumerator 消除数十万次 NSURL / URLResourceValues 堆内存分配与 ARC 开销，提速 15x~30x，且绝不穿透符号链接
    static func calculateSizeBytes(at url: URL) -> Int64 {
        let path = url.path
        guard !path.isEmpty else { return 0 }

        var st = stat()
        guard lstat(path, &st) == 0 else { return 0 }

        let modeType = st.st_mode & S_IFMT
        if modeType == S_IFLNK {
            return Int64(st.st_size)
        }
        if modeType == S_IFREG {
            let allocated = Int64(st.st_blocks) * 512
            return allocated > 0 ? allocated : Int64(st.st_size)
        }
        guard modeType == S_IFDIR else {
            return 0
        }

        return path.withCString { cPath -> Int64 in
            guard let dupPath = strdup(cPath) else { return 0 }
            defer { free(dupPath) }

            var pathArray: [UnsafeMutablePointer<CChar>?] = [dupPath, nil]
            guard let fts = fts_open(&pathArray, FTS_PHYSICAL | FTS_NOCHDIR, nil) else {
                return 0
            }
            defer { fts_close(fts) }

            var total: Int64 = 0
            let slashChar = Int32(UInt8(ascii: "/"))

            while let ent = fts_read(fts) {
                let info = Int32(ent.pointee.fts_info)
                if info == FTS_F {
                    if let fullPathPtr = ent.pointee.fts_path {
                        let basePtr: UnsafePointer<CChar> = {
                            if let slashPtr = strrchr(fullPathPtr, slashChar) {
                                return UnsafePointer(slashPtr.advanced(by: 1))
                            }
                            return UnsafePointer(fullPathPtr)
                        }()
                        if strcmp(basePtr, ".DS_Store") == 0 {
                            continue
                        }
                    }
                    if let statPtr = ent.pointee.fts_statp {
                        let allocated = Int64(statPtr.pointee.st_blocks) * 512
                        let logical = Int64(statPtr.pointee.st_size)
                        total += (allocated > 0 ? allocated : logical)
                    }
                }
            }
            return total
        }
    }

    static func requiresAdminToModify(_ url: URL) -> Bool {
        let fm = FileManager.default
        let parentPath = url.deletingLastPathComponent().path
        if !fm.isWritableFile(atPath: parentPath) {
            return true
        }
        if let attrs = try? fm.attributesOfItem(atPath: url.path),
           let ownerID = attrs[.ownerAccountID] as? NSNumber,
           ownerID.uint32Value == 0 && getuid() != 0 {
            return true
        }
        return false
    }

    // MARK: - 用户显式授权的「大文件与重复文件」单文件级安全防线

    /// 校验用户在大文件/重复文件模块中挂载的扫描根目录：严禁直接挂载系统区、主目录本身 (~) 或 ~/Library / ~/.ssh 等配置库
    static func validateExplicitFileScanRoot(_ url: URL, homeDir: String = NSHomeDirectory()) -> String? {
        let stdPath = url.standardizedFileURL.path
        let stdHome = URL(fileURLWithPath: homeDir).standardizedFileURL.path

        if stdPath.isEmpty || stdPath == "/" || stdPath == "/Users" || stdPath == "/Volumes" {
            return "禁止直接挂载系统根级目录 (\(stdPath))"
        }
        if stdPath == stdHome {
            return "禁止直接挂载整个用户主目录 (~)，请选择具体的子文件夹（如 ~/Downloads 或 ~/Movies）"
        }

        let bannedRoots: [String] = forbiddenPathPrefixes + [
            "/Applications",
            "/Library",
            "/var",
            "/private/var",
            "\(stdHome)/Library",
            "\(stdHome)/Applications",
            "\(stdHome)/.Trash",
            "\(stdHome)/.ssh",
            "\(stdHome)/.gnupg",
            "\(stdHome)/.aws",
            "\(stdHome)/.kube",
            "\(stdHome)/.npm",
            "\(stdHome)/.nuget",
            "\(stdHome)/.cocoapods"
        ]

        for banned in bannedRoots {
            let clean = URL(fileURLWithPath: banned).standardizedFileURL.path
            if stdPath == clean || stdPath.hasPrefix(clean + "/") {
                return "禁止将系统、资源库或敏感凭证目录纳入大文件/重复文件扫描 (\(clean))"
            }
        }
        return nil
    }

    /// 针对用户显式勾选的大文件/重复文件执行 6 层单文件安全校验（严禁目录、严禁软链、严禁 Bundle 包与 .git 内部对象）
    static func rejectionReasonForUserExplicitFile(
        for url: URL,
        allowedScanRoots: [URL],
        homeDir: String = NSHomeDirectory()
    ) -> String? {
        let stdPath = url.standardizedFileURL.path
        let stdHome = URL(fileURLWithPath: homeDir).standardizedFileURL.path

        if stdPath.isEmpty || stdPath == "/" {
            return "根目录受硬性保护"
        }

        // 1. 校验扫描根目录本身合法且目标文件严格位于用户授权的扫描目录树内
        let validRoots = allowedScanRoots.filter { validateExplicitFileScanRoot($0, homeDir: homeDir) == nil }
        guard !validRoots.isEmpty else {
            return "缺少合法的用户授权扫描根目录"
        }
        let resolvedPath = url.resolvingSymlinksInPath().path
        let insideAllowedRoot = validRoots.contains { root in
            let rootStd = root.standardizedFileURL.path
            let rootResolved = root.resolvingSymlinksInPath().path
            return (stdPath.hasPrefix(rootStd + "/") || resolvedPath.hasPrefix(rootResolved + "/"))
        }
        if !insideAllowedRoot {
            return "目标文件不在用户显式授权的扫描目录范围内 (\(stdPath))"
        }

        // 2. 拦截系统禁区与 ~/Library / ~/.ssh / .git / node_modules 内部文件
        for prefix in forbiddenPathPrefixes {
            if stdPath == prefix || stdPath.hasPrefix(prefix + "/")
                || resolvedPath == prefix || resolvedPath.hasPrefix(prefix + "/") {
                return "命中系统保护禁区 (\(prefix))"
            }
        }

        let bannedSubtrees = [
            "\(stdHome)/Library/",
            "\(stdHome)/.Trash/",
            "\(stdHome)/.ssh/",
            "\(stdHome)/.gnupg/",
            "\(stdHome)/.aws/",
            "\(stdHome)/.kube/"
        ]
        if bannedSubtrees.contains(where: { stdPath.hasPrefix($0) || resolvedPath.hasPrefix($0) }) {
            return "禁止在大文件/重复文件模块中触碰资源库或密钥文件"
        }

        let pathComponents = Set(url.pathComponents.map { $0.lowercased() })
        if !pathComponents.isDisjoint(with: [".git", ".svn", "node_modules", ".build"]) {
            return "禁止直接删除版本控制库 (.git) 或构建依赖内部碎片文件"
        }

        // 3. 拦截本地密码保险箱与钥匙串数据库后缀（防止小白在大文件/重复文件或透视模块误删密码库！）
        if Self.protectedVaultExtensions.contains(url.pathExtension.lowercased()) {
            return "密码保险箱与钥匙串文件受硬性保护，禁止作为普通文件清理"
        }

        // 4. 严格限制仅允许普通独立文件（禁止文件夹、禁止符号链接、禁止 .app / .photoslibrary 等 macOS 包目录）
        guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]) else {
            return "无法读取文件元数据属性"
        }
        if vals.isSymbolicLink == true {
            return "禁止通过大文件/重复文件清理移除符号链接"
        }
        if vals.isDirectory == true || vals.isPackage == true || vals.isRegularFile != true {
            return "仅允许移入独立常规文件，禁止移除文件夹或应用/照片图库包"
        }

        return nil
    }

    // MARK: - 拖放 .app 连根卸载专属防呆校验

    /// 校验用户拖入窗口或 Dock 图标的 .app 应用包是否允许执行连根卸载分析（返回 nil 表示合法放行；非 nil 为拦截原因）
    static func validateDroppedAppBundle(
        _ url: URL,
        homeDir: String = NSHomeDirectory(),
        selfBundleID: String? = Bundle.main.bundleIdentifier
    ) -> String? {
        let fm = FileManager.default
        let stdPath = url.standardizedFileURL.path

        guard url.pathExtension.lowercased() == "app" else {
            return "仅支持拖入 macOS 应用程序包 (.app)"
        }
        guard fm.fileExists(atPath: stdPath) else {
            return "未找到该应用程序包，可能已被移动或移除"
        }

        let vals = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .volumeIsReadOnlyKey])
        if vals?.isSymbolicLink == true {
            return "不支持直接拖入替身或符号链接快捷方式，请拖入真实的 .app 应用程序包"
        }
        if vals?.isDirectory != true {
            return "目标不是有效的 macOS 应用程序包目录"
        }
        if vals?.volumeIsReadOnly == true {
            return "该应用位于只读安装镜像 (.dmg) 内，请先在访达推出镜像后再清理对应的 .dmg 安装包"
        }
        if stdPath.dropLast(4).lowercased().contains(".app/") {
            return "禁止单独拆除应用内部嵌套的辅助子程序，请拖入外层完整的主应用 (.app)"
        }

        let stdHome = URL(fileURLWithPath: homeDir).standardizedFileURL.path
        let trashPrefix = "\(stdHome)/.Trash/"
        if stdPath.hasPrefix(trashPrefix) {
            return "该应用已位于废纸篓中，请前往「废纸篓监听与自启」模块直接清理其遗留数据"
        }

        let blockedAppContainers = ["/System/", "/Library/", "\(stdHome)/Library/"]
        if blockedAppContainers.contains(where: { stdPath.hasPrefix($0) }) {
            return "系统组件与资源库内部插件包受防误删保护，不支持作为普通应用拖入卸载"
        }

        let infoPlistURL = url.appendingPathComponent("Contents/Info.plist")
        guard let plistData = try? Data(contentsOf: infoPlistURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any] else {
            return "未检测到合法的 Contents/Info.plist 应用结构，已自动拦截防止误删普通文件夹"
        }

        let rawBundleID = ((plist["CFBundleIdentifier"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawName = (plist["CFBundleName"] as? String) ?? url.deletingPathExtension().lastPathComponent
        if (!rawBundleID.isEmpty && rawBundleID.lowercased() == (selfBundleID ?? "com.trickpipiliu.macappcleaner").lowercased())
            || rawName == "MacAppCleaner" {
            return "禁止在运行过程中卸载 MacAppCleaner 自身"
        }

        let signInfo = CodeSignInspector.inspect(bundleURL: url)
        let effectiveID = rawBundleID.isEmpty ? (signInfo.identifier ?? "") : rawBundleID
        if isAppleProtectedIdentifier(effectiveID, signingAuthority: signInfo.authorityName) || signInfo.isAppleSigned {
            return "Apple 原生核心系统应用受 SIP 与安全基线保护，禁止卸载"
        }

        if let guardReason = rejectionReason(for: url, homeDir: homeDir) {
            if guardReason.contains("超出允许清理的安全目录白名单作用域") {
                return "仅支持直接拖入「应用程序」、下载或桌面目录中的第三方 .app；若应用位于其他自定义文件夹，请先移入「应用程序」或直接拖进废纸篓由废纸篓监听自动清理残留。"
            }
            return guardReason
        }
        return nil
    }
}
