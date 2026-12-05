import Foundation

/// iOS Simulator 闲置模拟器设备与 Docker / OrbStack / Colima 容器空间检测引导引擎
enum SimulatorAndDockerInspector {

    static func inspectAll(now: Date = Date()) -> SimulatorAndDockerSnapshot {
        let home = NSHomeDirectory()
        let fm = FileManager.default

        let simctlInfo = querySimctlAvailability()
        let devicesRoot = URL(fileURLWithPath: "\(home)/Library/Developer/CoreSimulator/Devices")
        let devices = scanSimulatorDevices(
            in: devicesRoot,
            availabilityByUDID: simctlInfo.availabilityByUDID,
            now: now
        )

        let simCachesURL = URL(fileURLWithPath: "\(home)/Library/Developer/CoreSimulator/Caches")
        var simCachesBytes: Int64 = 0
        var validSimCacheURL: URL? = nil
        if fm.fileExists(atPath: simCachesURL.path), SafetyGuard.isSafeToTrash(simCachesURL) {
            let b = SafetyGuard.calculateSizeBytes(at: simCachesURL)
            if b > 0 {
                simCachesBytes = b
                validSimCacheURL = simCachesURL
            }
        }

        let dockerDisks = scanContainerEngineVirtualDisks(home: home)
        let dockerBin = locateDockerBinary(home: home)
        let dfOutcome: (running: Bool, rows: [DockerSpaceRow]) = {
            guard let bin = dockerBin else { return (false, []) }
            return queryDockerSystemDf(dockerBinaryPath: bin)
        }()

        return SimulatorAndDockerSnapshot(
            simulators: devices,
            simulatorCachesURL: validSimCacheURL,
            simulatorCachesBytes: simCachesBytes,
            selectSimulatorCaches: simCachesBytes > 0 && !devices.contains(where: \.isBooted),
            hasSimctlCLI: simctlInfo.simctlAvailable,
            dockerDisks: dockerDisks,
            dockerBinaryPath: dockerBin,
            isDockerDaemonRunning: dfOutcome.running,
            dockerSpaceRows: dfOutcome.rows
        )
    }

    static func scanSimulatorDevices(
        in devicesRootURL: URL,
        availabilityByUDID: [String: Bool] = [:],
        now: Date = Date()
    ) -> [SimulatorDeviceEntry] {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: devicesRootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let calendar = Calendar.current
        var results: [SimulatorDeviceEntry] = []

        for dirURL in children {
            let plistURL = dirURL.appendingPathComponent("device.plist")
            guard fm.fileExists(atPath: plistURL.path),
                  let data = try? Data(contentsOf: plistURL),
                  let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
                continue
            }

            let udid = (dict["UDID"] as? String) ?? dirURL.lastPathComponent
            let name = (dict["name"] as? String) ?? udid
            let rawRuntime = (dict["runtime"] as? String) ?? ""
            let runtimeLabel = formatSimulatorRuntime(rawRuntime)
            let stateCode = (dict["state"] as? Int) ?? 1
            let isBooted = (stateCode == 3)
            let isAvailable = availabilityByUDID[udid.uppercased()] ?? true

            let lastBootedDate: Date? = {
                if let d = dict["lastBootedAt"] as? Date {
                    return d
                }
                let dataDir = dirURL.appendingPathComponent("data")
                return (try? dataDir.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            }()

            let idleDays: Int? = lastBootedDate.map {
                max(0, calendar.dateComponents([.day], from: $0, to: now).day ?? 0)
            }

            let bytes = SafetyGuard.calculateSizeBytes(at: dirURL)
            let autoSelect: Bool = {
                if isBooted { return false }
                if !isAvailable { return true }
                if let d = idleDays, d >= 30 { return true }
                return false
            }()

            results.append(
                SimulatorDeviceEntry(
                    id: udid,
                    udid: udid,
                    name: name,
                    runtimeDisplayName: runtimeLabel,
                    isBooted: isBooted,
                    isAvailable: isAvailable,
                    lastUsedDate: lastBootedDate,
                    idleDays: idleDays,
                    directoryURL: dirURL,
                    sizeBytes: bytes,
                    isSelected: autoSelect
                )
            )
        }

        return results.sorted { lhs, rhs in
            if lhs.isAvailable != rhs.isAvailable {
                return !lhs.isAvailable && rhs.isAvailable
            }
            if lhs.sizeBytes != rhs.sizeBytes {
                return lhs.sizeBytes > rhs.sizeBytes
            }
            return (lhs.idleDays ?? 999) > (rhs.idleDays ?? 999)
        }
    }

    static func formatSimulatorRuntime(_ rawRuntime: String) -> String {
        let prefix = "com.apple.CoreSimulator.SimRuntime."
        var stripped = rawRuntime
        if stripped.hasPrefix(prefix) {
            stripped = String(stripped.dropFirst(prefix.count))
        }
        let parts = stripped.split(separator: "-").map(String.init)
        guard let osName = parts.first, parts.count >= 2 else {
            return stripped.isEmpty ? "未知系统版本" : stripped
        }
        let displayOS = (osName == "xrOS") ? "visionOS" : osName
        let ver = parts.dropFirst().joined(separator: ".")
        return "\(displayOS) \(ver)"
    }

    /// 仅定位真实存在的 Xcode simctl 二进制（严禁在未装 Xcode 的普通用户电脑上触发 /usr/bin/xcrun 命令行工具安装弹窗！）
    static func resolveXcodeSimctlBinaryPath() -> String? {
        let fm = FileManager.default
        var candidates: [String] = []
        if let devDir = ProcessInfo.processInfo.environment["DEVELOPER_DIR"], !devDir.isEmpty {
            candidates.append("\(devDir)/usr/bin/simctl")
        }
        candidates.append(contentsOf: [
            "/Applications/Xcode.app/Contents/Developer/usr/bin/simctl",
            "/Applications/Xcode-beta.app/Contents/Developer/usr/bin/simctl"
        ])
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private static func querySimctlAvailability() -> (simctlAvailable: Bool, availabilityByUDID: [String: Bool]) {
        guard let simctlBin = resolveXcodeSimctlBinaryPath() else {
            return (false, [:])
        }
        let outcome = runCommandWithTimeout(
            executablePath: simctlBin,
            arguments: ["list", "devices", "-j"],
            timeoutSeconds: 3.0
        )
        guard outcome.succeeded,
              let jsonData = outcome.stdout.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let devicesMap = root["devices"] as? [String: [[String: Any]]] else {
            return (false, [:])
        }

        var map: [String: Bool] = [:]
        for (_, list) in devicesMap {
            for item in list {
                if let udid = item["udid"] as? String {
                    let avail = (item["isAvailable"] as? Bool) ?? true
                    map[udid.uppercased()] = avail
                }
            }
        }
        return (true, map)
    }

    static func deleteUnavailableSimulatorsViaCLI() -> (succeeded: Bool, message: String) {
        guard let simctlBin = resolveXcodeSimctlBinaryPath() else {
            return (false, "当前未安装完整 Xcode simctl 组件，可直接勾选列表中的闲置模拟器移入废纸篓。")
        }
        let res = runCommandWithTimeout(
            executablePath: simctlBin,
            arguments: ["delete", "unavailable"],
            timeoutSeconds: 15.0
        )
        if res.succeeded {
            return (true, "已通过 Xcode simctl 清理所有不可用旧系统模拟器实例。")
        } else {
            let err = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return (false, err.isEmpty ? "当前未安装完整 Xcode simctl 组件，可直接勾选列表中的闲置模拟器移入废纸篓。" : err)
        }
    }

    static func eraseSimulatorDeviceViaCLI(udid: String) -> (succeeded: Bool, message: String) {
        guard let simctlBin = resolveXcodeSimctlBinaryPath() else {
            return (false, "当前未安装完整 Xcode 工具链，无法执行 simctl erase。")
        }
        let res = runCommandWithTimeout(
            executablePath: simctlBin,
            arguments: ["erase", udid],
            timeoutSeconds: 15.0
        )
        if res.succeeded {
            return (true, "已重置清空该模拟器内部数据。")
        } else {
            let err = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return (false, err.isEmpty ? "执行 simctl erase 失败，请确认已安装 Xcode 工具链且模拟器已关机。" : err)
        }
    }

    private static func scanContainerEngineVirtualDisks(home: String) -> [DockerVirtualDiskInfo] {
        let candidates: [(engine: String, path: String)] = [
            ("Docker Desktop", "\(home)/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw"),
            ("Docker Desktop (Qcow2)", "\(home)/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.qcow2"),
            ("Docker Desktop (Group)", "\(home)/Library/Group Containers/group.com.docker/Data/vms/0/data/Docker.raw"),
            ("OrbStack", "\(home)/Library/Group Containers/HUAQ24HBR6.dev.orbstack/data/data.img"),
            ("Colima (Lima)", "\(home)/.lima/colima/diffdisk"),
            ("Colima", "\(home)/.colima/_lima/colima/diffdisk")
        ]

        let fm = FileManager.default
        var disks: [DockerVirtualDiskInfo] = []
        var seen = Set<String>()

        for cand in candidates {
            guard fm.fileExists(atPath: cand.path) else { continue }
            let url = URL(fileURLWithPath: cand.path).standardizedFileURL
            guard seen.insert(url.path).inserted else { continue }

            if let vals = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]) {
                let allocated = Int64(vals.totalFileAllocatedSize ?? vals.fileAllocatedSize ?? vals.fileSize ?? 0)
                let logical = Int64(vals.fileSize ?? 0)
                if allocated > 0 || logical > 0 {
                    disks.append(
                        DockerVirtualDiskInfo(
                            id: url.path,
                            engineName: cand.engine,
                            diskURL: url,
                            allocatedPhysicalBytes: allocated,
                            logicalCapBytes: max(allocated, logical)
                        )
                    )
                }
            }
        }
        return disks
    }

    static func locateDockerBinary(home: String) -> String? {
        let paths = [
            "/usr/local/bin/docker",
            "/opt/homebrew/bin/docker",
            "/Applications/Docker.app/Contents/Resources/bin/docker",
            "\(home)/.orbstack/bin/docker"
        ]
        for p in paths where FileManager.default.isExecutableFile(atPath: p) {
            return p
        }
        return nil
    }

    private static func queryDockerSystemDf(dockerBinaryPath: String) -> (running: Bool, rows: [DockerSpaceRow]) {
        let res = runCommandWithTimeout(
            executablePath: dockerBinaryPath,
            arguments: ["system", "df", "--format", "{{json .}}"],
            timeoutSeconds: 2.5
        )
        guard res.succeeded else {
            return (false, [])
        }

        var rows: [DockerSpaceRow] = []
        for line in res.stdout.split(whereSeparator: \.isNewline) {
            guard let data = String(line).data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            let rawType = (obj["Type"] as? String) ?? ""
            let totalCount = "\(obj["TotalCount"] ?? "0")"
            let active = "\(obj["Active"] ?? "0")"
            let sizeText = (obj["Size"] as? String) ?? "0B"
            let reclaimable = (obj["Reclaimable"] as? String) ?? "0B"

            let localized: String
            let isVol: Bool
            switch rawType {
            case "Images":
                localized = "容器镜像 (Images)"
                isVol = false
            case "Containers":
                localized = "容器读写层 (Containers)"
                isVol = false
            case "Local Volumes":
                localized = "持久化数据卷 (Volumes · 含数据库数据)"
                isVol = true
            case "Build Cache":
                localized = "构建层缓存 (BuildKit Cache)"
                isVol = false
            default:
                localized = rawType
                isVol = false
            }

            rows.append(
                DockerSpaceRow(
                    id: rawType,
                    rawType: rawType,
                    localizedTitle: localized,
                    totalCount: totalCount,
                    activeCount: active,
                    sizeText: sizeText,
                    reclaimableText: reclaimable,
                    isVolumeWarning: isVol
                )
            )
        }
        return (true, rows)
    }

    static func runSafeDockerDanglingAndBuildCachePrune(dockerBinaryPath: String) -> (succeeded: Bool, summary: String) {
        let imgRes = runCommandWithTimeout(
            executablePath: dockerBinaryPath,
            arguments: ["image", "prune", "-f"],
            timeoutSeconds: 30.0
        )
        let buildRes = runCommandWithTimeout(
            executablePath: dockerBinaryPath,
            arguments: ["builder", "prune", "-f"],
            timeoutSeconds: 30.0
        )

        if !imgRes.succeeded && !buildRes.succeeded {
            return (false, "Docker 守护进程未响应，请先启动 Docker Desktop 或 OrbStack 后再执行一键瘦身。")
        }

        let combinedLines = (imgRes.stdout + "\n" + buildRes.stdout)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .filter { $0.lowercased().contains("total reclaimed space") }

        let reclaimedInfo = combinedLines.isEmpty
            ? "已完成悬空镜像与构建缓存清理（所有容器、有标签镜像与 Volumes 数据卷均完好无损）。"
            : "清理完成（\(combinedLines.joined(separator: " · "))），所有 Volumes 数据卷完好无损。"
        return (true, reclaimedInfo)
    }

    /// 并发异步排空管道 + 超时看门狗，彻底消除 >64KB 内核管道缓冲区阻塞死锁隐患
    private static func runCommandWithTimeout(
        executablePath: String,
        arguments: [String],
        timeoutSeconds: Double
    ) -> (succeeded: Bool, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments

        var env = ProcessInfo.processInfo.environment
        let extraPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = extraPath + ":" + (env["PATH"] ?? "")
        process.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let doneSemaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            doneSemaphore.signal()
        }

        do {
            try process.run()
        } catch {
            return (false, "", error.localizedDescription)
        }

        var outData = Data()
        var errData = Data()
        let ioGroup = DispatchGroup()

        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            ioGroup.leave()
        }

        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            ioGroup.leave()
        }

        let deadline = DispatchTime.now() + max(0.5, timeoutSeconds)
        if doneSemaphore.wait(timeout: deadline) == .timedOut {
            process.terminate()
            if doneSemaphore.wait(timeout: .now() + 0.5) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = doneSemaphore.wait(timeout: .now() + 0.5)
            }
            _ = ioGroup.wait(timeout: .now() + 1.0)
            return (false, "", "命令响应超时")
        }

        _ = ioGroup.wait(timeout: .now() + 1.5)
        let outStr = String(data: outData, encoding: .utf8) ?? ""
        let errStr = String(data: errData, encoding: .utf8) ?? ""
        return (process.terminationStatus == 0, outStr, errStr)
    }
}
