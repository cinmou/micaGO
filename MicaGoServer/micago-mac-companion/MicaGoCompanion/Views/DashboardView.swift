import SwiftUI
import Charts

// MARK: - Dashboard

struct DashboardPage: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var backend: BackendController

    var body: some View {
        if fdaNeeded(backend, model) {
            FullDiskAccessBanner()
        }

        DashboardStatusCard()
        MessageStatsCard()
        DashboardDevicesCard()
    }
}

// MARK: - Dashboard: Status card

private struct DashboardStatusCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var runtime: RuntimeMonitor
    @EnvironmentObject var backend: BackendController

    var body: some View {
        let state = displayState(backend, model)
        SectionCard {
            HStack(spacing: 10) {
                Text(L10n.tr("dashboard.status.title"))
                    .font(.title3).fontWeight(.semibold)
                Spacer()
                if model.syncNowBusy {
                    ProgressView().controlSize(.small)
                }
                Button {
                    Task { await model.runSyncNow() }
                } label: {
                    Label(L10n.tr("dashboard.syncNow"), systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(model.syncNowBusy || !model.reachable)
            }

            HStack(spacing: 10) {
                StatusDot(on: state.isHealthyDot)
                Text(state.label).font(.headline)
                Spacer()
                if let s = model.status {
                    Text(displayVersion(s.version))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            HStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text(L10n.tr("dashboard.messagesApp"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Circle()
                        .fill(runtime.messagesRunning ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(runtime.messagesRunning ? L10n.tr("dashboard.running") : L10n.tr("dashboard.notRunning"))
                        .font(.callout)
                        .foregroundStyle(runtime.messagesRunning ? Color.primary : Color.orange)
                    Spacer(minLength: 8)
                    if !runtime.messagesRunning {
                        Button(L10n.tr("dashboard.openMessages")) {
                            runtime.openMessages()
                        }
                        .controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 14)

                Divider().frame(height: 22)

                HStack(spacing: 8) {
                    Text(L10n.tr("dashboard.keepAwake"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Toggle("", isOn: Binding(
                        get: { runtime.keepAwakeActive },
                        set: { runtime.setKeepAwake($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 14)
            }
            .padding(.vertical, 2)

            let visibleLANs = model.visibleLANEndpoints
            let hasPublic = (model.urls?.public.enabled == true) && !(model.urls?.public.baseUrl.isEmpty ?? true)
            if !visibleLANs.isEmpty || hasPublic {
                Divider()
                ForEach(visibleLANs) { lan in
                    CopyableRow(
                        label: model.isVPN(lan.baseUrl) ? L10n.tr("endpoint.virtualLan") : L10n.localized("LAN address"),
                        value: lan.baseUrl
                    )
                }
                if let pub = model.urls?.public, pub.enabled, !pub.baseUrl.isEmpty {
                    CopyableRow(label: L10n.localized("Public URL"), value: pub.baseUrl)
                }
            }

            if case .failed(let reason) = backend.processState {
                Text(reason).font(.callout).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let next = backend.nextRestartInfo {
                Text(next).font(.caption).foregroundStyle(.secondary)
            }
            if let syncErr = model.syncDiagnostics?.lastSyncError, !syncErr.isEmpty {
                Text(syncErr).font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Dashboard: Message Statistics card

private struct DailyBarPoint: Identifiable {
    let date: String
    let label: String
    let series: String
    let count: Int
    var id: String { "\(date)|\(series)" }
}

/// Isolated subview so 3s uptime ticks only redraw the compact metadata label.
private struct StatsMetaLine: View {
    @ObservedObject var uptimeStore: ServerUptimeStore
    let lastCompletedAt: Int64?

    private var metaLine: String? {
        var parts: [String] = []
        if let seconds = uptimeStore.uptimeSeconds {
            parts.append(String(format: L10n.tr("dashboard.uptime"), formatUptime(seconds)))
        }
        if let ms = lastCompletedAt, ms > 0 {
            parts.append(String(format: L10n.tr("dashboard.lastSync"), AppDateFormatters.timeOfDay(unixMs: ms)))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func formatUptime(_ seconds: Int64) -> String {
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        return "\(seconds / 3600)h \((seconds % 3600) / 60)m"
    }

    var body: some View {
        if let meta = metaLine {
            Text(meta)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

private struct MessageStatsCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var contacts: ContactsStore
    @AppStorage(AppDefaultsKey.dashboardStatsShowIncoming) private var showIncoming = true
    @AppStorage(AppDefaultsKey.dashboardStatsShowOutgoing) private var showOutgoing = true
    @State private var hoveredDate: String?
    @State private var pinnedDate: String?

    private var activeDate: String? { hoveredDate ?? pinnedDate }

    private func toggleIncoming() {
        if showIncoming && !showOutgoing {
            showOutgoing = true
        } else {
            showIncoming.toggle()
            if !showIncoming && !showOutgoing { showOutgoing = true }
        }
    }

    private func toggleOutgoing() {
        if showOutgoing && !showIncoming {
            showIncoming = true
        } else {
            showOutgoing.toggle()
            if !showIncoming && !showOutgoing { showIncoming = true }
        }
    }

    var body: some View {
        SectionCard {
            HStack(spacing: 10) {
                Text(L10n.tr("stats.title"))
                    .font(.title3).fontWeight(.semibold)
                StatsMetaLine(
                    uptimeStore: model.uptimeStore,
                    lastCompletedAt: model.syncDiagnostics?.lastCompletedAt
                )
                Spacer()
                Picker("", selection: Binding(
                    get: { model.statsDays },
                    set: {
                        hoveredDate = nil
                        pinnedDate = nil
                        model.setStatsDays($0)
                    }
                )) {
                    Text(L10n.tr("stats.range.7d")).tag(7)
                    Text(L10n.tr("stats.range.30d")).tag(30)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)
                .disabled(!model.reachable)
            }

            if !model.reachable {
                Text(L10n.tr("stats.offline"))
                    .font(.caption).foregroundStyle(.secondary)
            } else if model.statsUnsupported {
                Text(L10n.tr("stats.unsupported"))
                    .font(.caption).foregroundStyle(.secondary)
            } else if let stats = model.stats {
                HStack(spacing: 0) {
                    StatSummaryCell(
                        title: L10n.tr("stats.today"),
                        value: "\(stats.todayCount)",
                        subtitle: nil,
                        leadingPadding: 0
                    )
                    Divider().frame(height: 34)
                    StatSummaryCell(
                        title: String(format: L10n.tr("stats.totalDays"), stats.days),
                        value: "\(stats.periodTotal)",
                        subtitle: String(format: L10n.tr("stats.inOut"), stats.incomingCount, stats.outgoingCount),
                        leadingPadding: 14
                    )
                    Divider().frame(height: 34)
                    StatSummaryCell(
                        title: L10n.tr("stats.activeChats"),
                        value: "\(stats.activeChats)",
                        subtitle: nil,
                        leadingPadding: 14
                    )
                }
                .padding(.vertical, 4)

                Divider()

                HStack(alignment: .top, spacing: 20) {
                    dailyChartColumn(stats)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Divider()
                    topContactsColumn(stats)
                        .frame(minWidth: 230, idealWidth: 270, maxWidth: 300, alignment: .leading)
                }
                .padding(.top, 2)
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L10n.tr("stats.loading"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func dailyChartColumn(_ stats: ServerStatsResponse) -> some View {
        let incomingLabel = L10n.tr("stats.incoming")
        let outgoingLabel = L10n.tr("stats.outgoing")
        let points = buildChartPoints(stats.daily, incomingLabel: incomingLabel, outgoingLabel: outgoingLabel)
        let visibleTicks = Set(xAxisLabels(for: stats.daily))
        let activeDay = activeDate.flatMap { date in stats.daily.first { $0.date == date } }
        let barRatio = stats.days <= 7 ? 0.46 : 0.68

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(L10n.tr("stats.dailyVolume"))
                    .font(.subheadline).fontWeight(.semibold)
                Spacer()
                SeriesFilterPill(
                    label: incomingLabel,
                    color: .blue,
                    active: showIncoming,
                    action: toggleIncoming
                )
                SeriesFilterPill(
                    label: outgoingLabel,
                    color: .green,
                    active: showOutgoing,
                    action: toggleOutgoing
                )
            }

            if stats.periodTotal == 0 {
                Text(L10n.tr("stats.empty"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 164, alignment: .center)
            } else {
                Chart {
                    ForEach(points) { point in
                        let isDimmed = activeDate != nil && activeDate != point.date
                        BarMark(
                            x: .value("Date", point.label),
                            y: .value("Count", point.count),
                            width: .ratio(barRatio)
                        )
                        .foregroundStyle(by: .value("Direction", point.series))
                        .opacity(isDimmed ? 0.38 : 0.92)
                        .cornerRadius(2)
                    }
                }
                .chartForegroundStyleScale([
                    incomingLabel: Color.blue,
                    outgoingLabel: Color.green,
                ])
                .chartLegend(.hidden)
                .chartXAxis {
                    AxisMarks { value in
                        if let label = value.as(String.self), visibleTicks.contains(label) {
                            AxisValueLabel {
                                Text(label)
                                    .font(.caption2.monospacedDigit())
                                    .fixedSize()
                            }
                        }
                    }
                }
                .id(stats.days)
                .chartYAxis {
                    AxisMarks(position: .leading) { _ in
                        AxisGridLine()
                        AxisValueLabel()
                            .font(.caption2)
                    }
                }
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        let plotRect = geo[proxy.plotAreaFrame]
                        let count = stats.daily.count

                        ZStack(alignment: .topLeading) {
                            if let activeDay,
                               let idx = stats.daily.firstIndex(where: { $0.date == activeDay.date }),
                               count > 0, plotRect.width > 0 {
                                let colWidth = plotRect.width / CGFloat(count)
                                let anchorX = plotRect.origin.x + (CGFloat(idx) + 0.5) * colWidth

                                Path { path in
                                    path.move(to: CGPoint(x: anchorX, y: plotRect.minY))
                                    path.addLine(to: CGPoint(x: anchorX, y: plotRect.maxY))
                                }
                                .stroke(
                                    Color.primary.opacity(0.22),
                                    style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                                )
                                .allowsHitTesting(false)

                                let tooltipWidth: CGFloat = (showIncoming && showOutgoing) ? 148 : 116
                                let clampedCenterX = min(
                                    max(anchorX, tooltipWidth / 2 + 4),
                                    max(tooltipWidth / 2 + 4, geo.size.width - tooltipWidth / 2 - 4)
                                )
                                ChartTooltipBubble(
                                    dateLabel: shortDateLabel(activeDay.date),
                                    incoming: activeDay.incoming,
                                    outgoing: activeDay.outgoing,
                                    showIncoming: showIncoming,
                                    showOutgoing: showOutgoing
                                )
                                .frame(width: tooltipWidth)
                                .position(x: clampedCenterX, y: max(24, plotRect.minY + 20))
                                .allowsHitTesting(false)
                            }

                            Rectangle()
                                .fill(.clear)
                                .contentShape(Rectangle())
                                .onContinuousHover(coordinateSpace: .local) { phase in
                                    switch phase {
                                    case .active(let location):
                                        let relX = location.x - plotRect.origin.x
                                        if count > 0, plotRect.width > 0,
                                           relX >= 0, relX <= plotRect.width,
                                           location.y >= plotRect.minY, location.y <= plotRect.maxY + 24 {
                                            let index = min(
                                                max(0, Int((relX / plotRect.width) * CGFloat(count))),
                                                count - 1
                                            )
                                            hoveredDate = stats.daily[index].date
                                        } else {
                                            hoveredDate = nil
                                        }
                                    case .ended:
                                        hoveredDate = nil
                                    }
                                }
                                .gesture(
                                    SpatialTapGesture(coordinateSpace: .local)
                                        .onEnded { value in
                                            let relX = value.location.x - plotRect.origin.x
                                            if count > 0, plotRect.width > 0,
                                               relX >= 0, relX <= plotRect.width {
                                                let index = min(
                                                    max(0, Int((relX / plotRect.width) * CGFloat(count))),
                                                    count - 1
                                                )
                                                let picked = stats.daily[index].date
                                                pinnedDate = (pinnedDate == picked) ? nil : picked
                                            } else {
                                                pinnedDate = nil
                                            }
                                        }
                                )
                        }
                    }
                }
                .frame(height: 164)
            }
        }
    }

    @ViewBuilder
    private func topContactsColumn(_ stats: ServerStatsResponse) -> some View {
        let maxCount = max(1, stats.topContacts.map(\.messageCount).max() ?? 1)
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.tr("stats.topContacts"))
                .font(.subheadline).fontWeight(.semibold)

            if stats.topContacts.isEmpty {
                Text(L10n.tr("stats.empty"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 164, alignment: .center)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(stats.topContacts.enumerated()), id: \.element.id) { idx, item in
                        let name = resolvedContactTitle(item)
                        let ratio = max(0.03, Double(item.messageCount) / Double(maxCount))
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text("\(idx + 1)")
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(idx == 0 ? Color.accentColor : Color.secondary)
                                    .frame(width: 14, alignment: .leading)
                                if item.isGroup {
                                    Image(systemName: "person.2.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Text(name)
                                    .font(.callout)
                                    .fontWeight(idx == 0 ? .semibold : .regular)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: 6)
                                Text(String(format: L10n.tr("stats.countUnit"), item.messageCount))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(idx == 0 ? Color.primary : Color.secondary)
                            }
                            GeometryReader { barGeo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.primary.opacity(0.08))
                                    Capsule()
                                        .fill(idx == 0 ? Color.accentColor : Color.accentColor.opacity(0.45))
                                        .frame(width: max(6, barGeo.size.width * ratio))
                                }
                            }
                            .frame(height: 5)
                        }
                    }
                }
            }
        }
    }

    private func resolvedContactTitle(_ item: TopContactStat) -> String {
        if !item.displayName.isEmpty {
            return item.displayName
        }
        if !item.identifier.isEmpty, let resolved = contacts.displayName(forHandle: item.identifier) {
            return resolved
        }
        return item.identifier.isEmpty ? item.chatGuid : item.identifier
    }

    private func shortDateLabel(_ yyyyMMdd: String) -> String {
        let parts = yyyyMMdd.split(separator: "-")
        guard parts.count == 3, let m = Int(parts[1]), let d = Int(parts[2]) else { return yyyyMMdd }
        return "\(m)/\(d)"
    }

    private func buildChartPoints(_ daily: [DailyMessageStat], incomingLabel: String, outgoingLabel: String) -> [DailyBarPoint] {
        var result: [DailyBarPoint] = []
        result.reserveCapacity(daily.count * 2)
        for day in daily {
            let label = shortDateLabel(day.date)
            if showIncoming {
                result.append(DailyBarPoint(date: day.date, label: label, series: incomingLabel, count: day.incoming))
            }
            if showOutgoing {
                result.append(DailyBarPoint(date: day.date, label: label, series: outgoingLabel, count: day.outgoing))
            }
        }
        return result
    }

    private func xAxisLabels(for daily: [DailyMessageStat]) -> [String] {
        let all = daily.map { shortDateLabel($0.date) }
        guard all.count > 10 else { return all }
        let step = max(1, (all.count - 1) / 5)
        var indices: [Int] = []
        var i = 0
        while i < all.count {
            indices.append(i)
            i += step
        }
        let last = all.count - 1
        if let prev = indices.last, prev != last {
            if last - prev < max(2, step / 2) {
                indices[indices.count - 1] = last
            } else {
                indices.append(last)
            }
        }
        return indices.map { all[$0] }
    }
}

private struct SeriesFilterPill: View {
    let label: String
    let color: Color
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Circle()
                    .fill(active ? color : Color.secondary.opacity(0.4))
                    .frame(width: 7, height: 7)
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(active ? Color.primary : Color.secondary)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(active ? color.opacity(0.14) : Color.secondary.opacity(0.08))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct ChartTooltipBubble: View {
    let dateLabel: String
    let incoming: Int
    let outgoing: Int
    let showIncoming: Bool
    let showOutgoing: Bool

    private var visibleTotal: Int {
        (showIncoming ? incoming : 0) + (showOutgoing ? outgoing : 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(dateLabel)
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                Spacer(minLength: 4)
                Text(String(format: L10n.tr("stats.tooltipTotal"), visibleTotal))
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                if showIncoming {
                    HStack(spacing: 3) {
                        Circle().fill(Color.blue).frame(width: 6, height: 6)
                        Text("\(L10n.tr("stats.incoming")) \(incoming)")
                            .font(.caption2)
                            .monospacedDigit()
                    }
                }
                if showOutgoing {
                    HStack(spacing: 3) {
                        Circle().fill(Color.green).frame(width: 6, height: 6)
                        Text("\(L10n.tr("stats.outgoing")) \(outgoing)")
                            .font(.caption2)
                            .monospacedDigit()
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7))
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.16), radius: 4, y: 2)
    }
}

private struct StatSummaryCell: View {
    let title: String
    let value: String
    let subtitle: String?
    var leadingPadding: CGFloat = 10

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value)
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, leadingPadding)
        .padding(.trailing, 10)
    }
}

// MARK: - Dashboard: Devices card

private struct DashboardDevicesCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var nav: NavState
    @State private var renamingDevice: DeviceInfo?

    private var onlineCount: Int {
        model.devices.filter(\.isConnected).count
    }

    var body: some View {
        SectionCard {
            HStack(spacing: 8) {
                Text(String(format: L10n.tr("devices.titleCount"), model.devices.count))
                    .font(.title3).fontWeight(.semibold)
                if onlineCount > 0 {
                    Text("· \(String(format: L10n.tr("devices.onlineCount"), onlineCount))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    nav.selection = .connections
                } label: {
                    Label(L10n.tr("devices.add"), systemImage: "plus")
                }
                .controlSize(.small)
            }

            if model.devices.isEmpty {
                if model.activeConnections.isEmpty {
                    Text(L10n.tr("devices.empty"))
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(Array(model.activeConnections.enumerated()), id: \.element.id) { index, connection in
                        ActiveConnectionRow(connection: connection)
                        if index < model.activeConnections.count - 1 {
                            Divider()
                        }
                    }
                }
            } else {
                ForEach(Array(model.devices.enumerated()), id: \.element.id) { index, device in
                    DeviceCardRow(device: device, onRename: { renamingDevice = device })
                    if index < model.devices.count - 1 {
                        Divider()
                    }
                }
            }
        }
        .sheet(item: $renamingDevice) { device in
            RenameDeviceSheet(device: device)
                .environmentObject(model)
        }
    }
}

private struct RenameDeviceSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let device: DeviceInfo
    @State private var draftName: String
    @State private var saving = false

    init(device: DeviceInfo) {
        self.device = device
        _draftName = State(initialValue: device.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.tr("devices.rename.title"))
                .font(.headline)
            TextField(L10n.tr("devices.rename.placeholder"), text: $draftName)
                .textFieldStyle(.roundedBorder)
                .onSubmit { save() }
            Text(L10n.tr("devices.rename.hint"))
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(L10n.tr("devices.rename.cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.tr("devices.rename.save")) { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(saving)
            }
        }
        .padding(20)
        .frame(width: 340)
    }

    private func save() {
        saving = true
        Task {
            let ok = await model.renameDevice(deviceID: device.id, name: draftName)
            saving = false
            if ok { dismiss() }
        }
    }
}

private struct ActiveConnectionRow: View {
    let connection: ActiveConnectionInfo

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "network")
                .foregroundStyle(.green)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(connection.displayTitle).fontWeight(.medium)
                Text(connection.subtitle)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                HStack(spacing: 5) {
                    Circle().fill(Color.green).frame(width: 8, height: 8)
                    Text("Connected").font(.caption).foregroundStyle(.green)
                }
                Text("since: \(connection.connectedLabel)")
                    .font(.caption2).foregroundStyle(.secondary)
                Text("seen: \(connection.lastSeenLabel)")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct DeviceCardRow: View {
    @EnvironmentObject var model: AppModel
    let device: DeviceInfo
    let onRename: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Group {
                if let asset = device.platformAssetName {
                    Image(asset)
                        .renderingMode(.original)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 22, height: 22)
                } else {
                    Image(systemName: device.platformSymbol)
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 24, height: 24, alignment: .center)

            VStack(alignment: .leading, spacing: 3) {
                Text(device.name).fontWeight(.medium)
                if !device.compactMetaLine.isEmpty {
                    Text(device.compactMetaLine)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(device.isConnected ? Color.green : Color.secondary)
                        .frame(width: 8, height: 8)
                    Text(device.awaitingRegistration ? L10n.tr("pairing.awaitingDevice") :
                         (device.isConnected ? L10n.localized("Connected") : L10n.localized("Disconnected")))
                        .font(.caption)
                        .foregroundStyle(device.isConnected ? Color.green : Color.secondary)
                }
                Text(device.lastConnectedLabel)
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Menu {
                Button {
                    onRename()
                } label: {
                    Label(L10n.tr("devices.rename"), systemImage: "pencil")
                }
                Divider()
                Button(role: .destructive) {
                    Task { await model.deleteDevice(deviceID: device.id) }
                } label: {
                    Label(L10n.tr("devices.revoke"), systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.vertical, 4)
    }
}
