import SwiftUI
import AppKit

// MARK: - 子工作台 C：iOS Simulator 闲置模拟器与 Docker 空间引导

struct SimulatorsAndDockerSubView: View {
    @ObservedObject var store: DevCleanerStore

    private var selectedSimulatorBytes: Int64 {
        guard let snap = store.simDockerSnapshot else { return 0 }
        let devBytes = snap.simulators.filter { $0.isSelected && !$0.isBooted }.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let cacheBytes = snap.selectSimulatorCaches ? snap.simulatorCachesBytes : 0
        return devBytes + cacheBytes
    }

    private var selectedSimulatorCount: Int {
        guard let snap = store.simDockerSnapshot else { return 0 }
        let devCount = snap.simulators.filter { $0.isSelected && !$0.isBooted }.count
        return devCount + (snap.selectSimulatorCaches && snap.simulatorCachesURL != nil ? 1 : 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("自动检测 CoreSimulator 虚拟机实例及 Docker / OrbStack / Colima 容器虚拟磁盘占用", systemImage: "iphone.and.arrow.forward")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)

                Spacer()

                Button {
                    Task { await store.runSimulatorsAndDockerScan() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("重新巡检")
                    }
                }
                .buttonStyle(BrandPrimaryButtonStyle())
                .disabled(store.isScanningSimDocker)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 11)
            .background(AppTheme.headerFooterSurface)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(AppTheme.dividerLine)
                    .frame(height: 1)
            }

            if store.isScanningSimDocker {
                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.large)
                    Text("正在读取 CoreSimulator 设备快照与 Docker 虚拟磁盘物理块占用...")
                        .font(.system(size: 12.5))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let snap = store.simDockerSnapshot {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        // 卡片区块 1：iOS Simulator
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Label("Apple 平台模拟器实例与共享缓存 (CoreSimulator)", systemImage: "iphone.gen3")
                                    .font(.system(size: 14.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(AppTheme.textPrimary)

                                Spacer()

                                if snap.hasSimctlCLI {
                                    Button("一键清理淘汰旧系统设备 (simctl delete unavailable)") {
                                        Task { await store.deleteUnavailableSimulatorsViaSimctl() }
                                    }
                                    .buttonStyle(SubtleSecondaryButtonStyle())
                                    .disabled(store.isExecutingCleanup)
                                }
                            }

                            if snap.simulatorCachesURL == nil && snap.simulators.isEmpty {
                                HStack(spacing: 12) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 17))
                                        .foregroundStyle(AppTheme.sage)
                                    Text("当前本机未发现占用空间的 iOS Simulator 设备数据或 dyld 缓存。")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(AppTheme.textSecondary)
                                    Spacer()
                                }
                                .elevatedCard(padding: 16, cornerRadius: 12)
                            } else {
                                VStack(spacing: 0) {
                                    if let cacheURL = snap.simulatorCachesURL {
                                        HStack(spacing: 12) {
                                            CheckToggleBox(
                                                isChecked: snap.selectSimulatorCaches,
                                                isLocked: snap.simulators.contains(where: \.isBooted)
                                            ) {
                                                store.toggleSimulatorDyldCacheSelection()
                                            }

                                            VStack(alignment: .leading, spacing: 3) {
                                                HStack(spacing: 8) {
                                                    Text("CoreSimulator dyld 共享符号缓存")
                                                        .font(.system(size: 13, weight: .semibold))
                                                        .foregroundStyle(AppTheme.textPrimary)
                                                    StatusTagPill(text: "安全纯缓存", tone: .emerald)
                                                }
                                                Text("\(cacheURL.path) · 清理不丢模拟器数据，下次启动模拟器时自动生成")
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .foregroundStyle(AppTheme.textTertiary)
                                                    .lineLimit(1)
                                            }

                                            Spacer()

                                            Text(ByteFormatter.string(from: snap.simulatorCachesBytes))
                                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                                .monospacedDigit()
                                                .foregroundStyle(AppTheme.textPrimary)
                                        }
                                        .padding(14)

                                        if !snap.simulators.isEmpty {
                                            Rectangle()
                                                .fill(AppTheme.dividerLine)
                                                .frame(height: 1)
                                                .padding(.leading, 48)
                                        }
                                    }

                                    ForEach(Array(snap.simulators.enumerated()), id: \.element.id) { index, sim in
                                        HStack(spacing: 12) {
                                            CheckToggleBox(isChecked: sim.isSelected, isLocked: sim.isBooted) {
                                                store.toggleSimulatorSelection(udid: sim.udid)
                                            }

                                            VStack(alignment: .leading, spacing: 3) {
                                                HStack(spacing: 8) {
                                                    Text(sim.name)
                                                        .font(.system(size: 13, weight: .semibold))
                                                        .foregroundStyle(AppTheme.textPrimary)
                                                    StatusTagPill(text: sim.runtimeDisplayName, tone: .slate)
                                                    StatusTagPill(text: sim.statusLabel, tone: simTone(sim))
                                                }
                                                Text("UDID: \(sim.udid)")
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .foregroundStyle(AppTheme.textTertiary)
                                            }

                                            Spacer()

                                            if snap.hasSimctlCLI && !sim.isBooted && sim.isAvailable {
                                                Button("重置净空") {
                                                    store.requestEraseSingleSimulator(sim)
                                                }
                                                .buttonStyle(SubtleSecondaryButtonStyle())
                                                .help("保留模拟器壳子，仅清空内部安装的测试 App 与缓存（将弹出二次确认）")
                                            }

                                            Text(ByteFormatter.string(from: sim.sizeBytes))
                                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                                .monospacedDigit()
                                                .foregroundStyle(AppTheme.textPrimary)

                                            FinderRevealButton(path: sim.directoryURL.path)
                                        }
                                        .padding(14)

                                        if index < snap.simulators.count - 1 {
                                            Rectangle()
                                                .fill(AppTheme.dividerLine)
                                                .frame(height: 1)
                                                .padding(.leading, 48)
                                        }
                                    }
                                }
                                .elevatedCard(padding: 0, cornerRadius: 12)

                                HStack {
                                    Spacer()
                                    Button {
                                        store.showSimulatorTrashConfirm = true
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "trash.fill")
                                                .font(.system(size: 12, weight: .semibold))
                                            Text("将已选模拟器与缓存移入废纸篓 (\(selectedSimulatorCount) 项 · \(ByteFormatter.string(from: selectedSimulatorBytes)))")
                                        }
                                    }
                                    .buttonStyle(BrandPrimaryButtonStyle(isDestructive: true))
                                    .disabled(selectedSimulatorCount == 0 || store.isExecutingCleanup)
                                }
                            }
                        }

                        // 卡片区块 2：Docker / OrbStack / Colima
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Label("Docker / 容器引擎虚拟磁盘检测与无损瘦身引导", systemImage: "shippingbox.and.arrow.backward.fill")
                                    .font(.system(size: 14.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(AppTheme.textPrimary)

                                Spacer()

                                StatusTagPill(
                                    text: snap.isDockerDaemonRunning ? "Docker 引擎在线" : "Docker 守护进程未运行",
                                    icon: snap.isDockerDaemonRunning ? "checkmark.circle.fill" : "moon.zzz.fill",
                                    tone: snap.isDockerDaemonRunning ? .emerald : .amber
                                )
                            }

                            HStack(spacing: 10) {
                                Image(systemName: "lock.shield.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(AppTheme.sage)
                                Text("防毁库保护：直接删除 Docker.raw 会导致所有本地容器与 MySQL / Redis / Postgres 数据卷永久丢失。SafetyGuard 已硬编码锁死底层虚拟磁盘文件，请使用下方无损指令安全释放悬空空间。")
                                    .font(.system(size: 12))
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(AppTheme.sage.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(AppTheme.sage.opacity(0.18), lineWidth: 1)
                            }

                            if snap.dockerDisks.isEmpty && snap.dockerBinaryPath == nil {
                                HStack(spacing: 12) {
                                    Image(systemName: "info.circle.fill")
                                        .font(.system(size: 17))
                                        .foregroundStyle(AppTheme.textTertiary)
                                    Text("当前本机未检测到 Docker Desktop、OrbStack 或 Colima 虚拟磁盘镜像。")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(AppTheme.textSecondary)
                                    Spacer()
                                }
                                .elevatedCard(padding: 16, cornerRadius: 12)
                            } else {
                                if !snap.dockerDisks.isEmpty {
                                    VStack(spacing: 0) {
                                        ForEach(Array(snap.dockerDisks.enumerated()), id: \.element.id) { idx, disk in
                                            HStack(spacing: 12) {
                                                VStack(alignment: .leading, spacing: 4) {
                                                    HStack(spacing: 8) {
                                                        Text("\(disk.engineName) 虚拟磁盘镜像")
                                                            .font(.system(size: 13, weight: .semibold))
                                                            .foregroundStyle(AppTheme.textPrimary)
                                                        StatusTagPill(text: "硬锁定保护", icon: "lock.fill", tone: .emerald)
                                                    }
                                                    Text(disk.diskURL.path)
                                                        .font(.system(size: 11, design: .monospaced))
                                                        .foregroundStyle(AppTheme.textTertiary)
                                                        .lineLimit(1)
                                                        .truncationMode(.middle)
                                                }

                                                Spacer()

                                                VStack(alignment: .trailing, spacing: 2) {
                                                    Text("实际物理占用：\(ByteFormatter.string(from: disk.allocatedPhysicalBytes))")
                                                        .font(.system(size: 13, weight: .bold, design: .rounded))
                                                        .monospacedDigit()
                                                        .foregroundStyle(AppTheme.textPrimary)
                                                    Text("稀疏逻辑上限：\(ByteFormatter.string(from: disk.logicalCapBytes))")
                                                        .font(.system(size: 11, design: .monospaced))
                                                        .foregroundStyle(AppTheme.textTertiary)
                                                }

                                                FinderRevealButton(path: disk.diskURL.path)
                                            }
                                            .padding(14)

                                            if idx < snap.dockerDisks.count - 1 {
                                                Rectangle()
                                                    .fill(AppTheme.dividerLine)
                                                    .frame(height: 1)
                                                    .padding(.leading, 14)
                                            }
                                        }
                                    }
                                    .elevatedCard(padding: 0, cornerRadius: 12)
                                }

                                if snap.isDockerDaemonRunning && !snap.dockerSpaceRows.isEmpty {
                                    VStack(spacing: 0) {
                                        ForEach(Array(snap.dockerSpaceRows.enumerated()), id: \.element.id) { idx, row in
                                            HStack(spacing: 12) {
                                                VStack(alignment: .leading, spacing: 3) {
                                                    HStack(spacing: 8) {
                                                        Text(row.localizedTitle)
                                                            .font(.system(size: 13, weight: .semibold))
                                                            .foregroundStyle(AppTheme.textPrimary)
                                                        if row.isVolumeWarning {
                                                            StatusTagPill(text: "含持久化库数据 · 禁加 --volumes", icon: "exclamationmark.triangle.fill", tone: .amber)
                                                        }
                                                    }
                                                    Text("总数 \(row.totalCount)  ·  活跃中 \(row.activeCount)")
                                                        .font(.system(size: 11.5))
                                                        .foregroundStyle(AppTheme.textSecondary)
                                                }

                                                Spacer()

                                                VStack(alignment: .trailing, spacing: 2) {
                                                    Text("总占用 \(row.sizeText)")
                                                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                                        .monospacedDigit()
                                                        .foregroundStyle(AppTheme.textPrimary)
                                                    Text("可安全回收 \(row.reclaimableText)")
                                                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                                                        .foregroundStyle(row.isVolumeWarning ? AppTheme.ochre : AppTheme.sage)
                                                }
                                            }
                                            .padding(14)

                                            if idx < snap.dockerSpaceRows.count - 1 {
                                                Rectangle()
                                                    .fill(AppTheme.dividerLine)
                                                    .frame(height: 1)
                                                    .padding(.leading, 14)
                                            }
                                        }
                                    }
                                    .elevatedCard(padding: 0, cornerRadius: 12)
                                }

                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 10) {
                                        if snap.isDockerDaemonRunning {
                                            Button {
                                                store.showDockerPruneConfirm = true
                                            } label: {
                                                HStack(spacing: 6) {
                                                    Image(systemName: "sparkles")
                                                        .font(.system(size: 12, weight: .semibold))
                                                    Text(
                                                        store.isRunningDockerPrune
                                                            ? "正在安全清理悬空镜像与构建缓存..."
                                                            : "一键清理悬空镜像与构建缓存（不伤数据卷）"
                                                    )
                                                }
                                            }
                                            .buttonStyle(BrandPrimaryButtonStyle())
                                            .fixedSize(horizontal: true, vertical: false)
                                            .disabled(store.isRunningDockerPrune)
                                        } else {
                                            Button {
                                                NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Docker.app"))
                                            } label: {
                                                HStack(spacing: 6) {
                                                    Image(systemName: "play.fill")
                                                        .font(.system(size: 11.5, weight: .semibold))
                                                    Text("启动 Docker.app 查看实时明细")
                                                }
                                            }
                                            .buttonStyle(BrandPrimaryButtonStyle())
                                            .fixedSize(horizontal: true, vertical: false)
                                        }

                                        Button("复制无损瘦身命令") {
                                            store.copyCommandToClipboard("docker image prune -f && docker builder prune -f", label: "Docker 无损瘦身")
                                        }
                                        .buttonStyle(SubtleSecondaryButtonStyle())

                                        Button("复制深度镜像清理命令") {
                                            store.copyCommandToClipboard("docker system prune -a", label: "清理所有未运行容器关联镜像（不含数据卷）")
                                        }
                                        .buttonStyle(SubtleSecondaryButtonStyle())
                                    }
                                }
                            }
                        }
                    }
                    .padding(24)
                }
            } else {
                Spacer()
            }
        }
        .task {
            if store.simDockerSnapshot == nil {
                await store.runSimulatorsAndDockerScan()
            }
        }
        .confirmationDialog(
            "确认将选中的 \(selectedSimulatorCount) 项模拟器闲置实例或共享缓存移入废纸篓？",
            isPresented: $store.showSimulatorTrashConfirm,
            titleVisibility: .visible
        ) {
            Button("安全移入废纸篓（释放 \(ByteFormatter.string(from: selectedSimulatorBytes))）", role: .destructive) {
                Task { await store.executeSelectedSimulatorsMoveToTrash() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("正在运行中的模拟器已自动锁定排除；移入废纸篓的数据如有需要可随时放回原处。")
        }
        .confirmationDialog(
            "确认重置清空模拟器「\(store.pendingEraseSimulator?.name ?? "")」的所有内部数据？",
            isPresented: $store.showEraseSimulatorConfirm,
            titleVisibility: .visible
        ) {
            Button("确认重置净空（不可通过废纸篓还原）", role: .destructive) {
                Task { await store.confirmErasePendingSimulator() }
            }
            Button("取消", role: .cancel) {
                store.pendingEraseSimulator = nil
            }
        } message: {
            Text("该操作调用 xcrun simctl erase 直接将模拟器恢复出厂设置，模拟器内安装的测试应用与本地测试数据将直接抹除且不进入废纸篓。")
        }
        .confirmationDialog(
            "确认执行 Docker 悬空镜像与构建缓存安全清理？",
            isPresented: $store.showDockerPruneConfirm,
            titleVisibility: .visible
        ) {
            Button("执行安全清理 (docker image prune -f && docker builder prune -f)") {
                Task { await store.executeSafeDockerPrune() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅移除无标签悬空镜像与 BuildKit 构建缓存，绝不删除任何有标签镜像、容器或本地 Volumes 数据库卷。")
        }
    }

    private func simTone(_ sim: SimulatorDeviceEntry) -> SemanticTone {
        if sim.isBooted { return .emerald }
        if !sim.isAvailable { return .crimson }
        if (sim.idleDays ?? 0) >= 30 { return .amber }
        return .ocean
    }
}
