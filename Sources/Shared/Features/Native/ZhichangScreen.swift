import Charts
import Foundation
import SwiftUI
import ZhongmiaoCore

/// 知常原生看板（只读）：今日概览、指标趋势、睡眠、运动、数据来源与同步状态。
struct ZhichangScreen: View {

    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let service: ServiceDefinition
    let baseURL: URL
    let definition: IntegrationDefinition

    @State private var store: IntegrationSnapshotModel<ZhichangSnapshot>
    @State private var selectedMetric: String?
    @State private var showCredential = false
    @State private var selectedNight: ZhichangSleepRow?
    @State private var selectedWorkout: ZhichangWorkoutRow?

    init(
        service: ServiceDefinition,
        baseURL: URL,
        definition: IntegrationDefinition,
        center: IntegrationCenter
    ) {
        self.service = service
        self.baseURL = baseURL
        self.definition = definition
        _store = State(
            initialValue: IntegrationSnapshotModel(
                serviceID: "zhichang",
                baseURL: baseURL,
                center: center,
                loader: {
                    let client = ZhichangClient(
                        baseURL: baseURL,
                        token: center.credential(for: "zhichang")?.token
                    )
                    let to = IntegrationDate.dayString(.now)
                    let from = IntegrationDate.dayString(daysAgo: 29)
                    async let metrics = client.metrics()
                    async let summary = client.summary()
                    async let daily = client.daily(metrics: [], from: from, to: to)
                    async let sleep = client.sleep(from: from, to: to)
                    async let workouts = client.workouts(from: from, to: to)
                    async let sources = client.sources()
                    async let sync = client.syncStatus(days: 30)
                    async let baseline = client.baseline()
                    async let coverage = client.coverage(days: 30)
                    async let ecg = client.ecg()
                    let fetchedMetrics = try await metrics
                    let fetchedSummary = try await summary
                    let fetchedDaily = try await daily
                    let fetchedSleep = try await sleep
                    let fetchedWorkouts = try await workouts
                    let fetchedSources = (try? await sources) ?? ZhichangSourcesResponse(sources: [])
                    let fetchedSync = try? await sync
                    let fetchedBaseline = try? await baseline
                    let fetchedCoverage = try? await coverage
                    let fetchedECG = try? await ecg
                    return ZhichangSnapshot(
                        metrics: fetchedMetrics.metrics,
                        summary: fetchedSummary.items,
                        summaryDate: fetchedSummary.date,
                        daily: fetchedDaily.series,
                        sleep: fetchedSleep.rows,
                        workouts: fetchedWorkouts.rows,
                        sources: fetchedSources.sources,
                        sync: fetchedSync,
                        baseline: fetchedBaseline?.items,
                        coverage: fetchedCoverage?.rows,
                        ecg: fetchedECG?.records
                    )
                }
            ))
    }

    var body: some View {
        IntegrationSplitLayout(
            sidebar: {
                if isExpanded {
                    sidebarContent
                } else {
                    sidebarContent
                        .sheet(item: $selectedNight) { night in
                            ZhichangNightDetail(
                                service: service,
                                baseURL: baseURL,
                                night: night,
                                metrics: store.snapshot?.metrics ?? [],
                                token: store.center.credential(for: "zhichang")?.token
                            )
                        }
                        .sheet(item: $selectedWorkout) { workout in
                            ZhichangWorkoutDetail(
                                service: service,
                                baseURL: baseURL,
                                workout: workout,
                                token: store.center.credential(for: "zhichang")?.token
                            )
                        }
                }
            },
            detail: {
                if let night = selectedNight {
                    ZhichangNightDetail(
                        service: service,
                        baseURL: baseURL,
                        night: night,
                        showsDismiss: false,
                        metrics: store.snapshot?.metrics ?? [],
                        token: store.center.credential(for: "zhichang")?.token
                    )
                    .id(night.localDate)
                } else if let workout = selectedWorkout {
                    ZhichangWorkoutDetail(
                        service: service,
                        baseURL: baseURL,
                        workout: workout,
                        showsDismiss: false,
                        token: store.center.credential(for: "zhichang")?.token
                    )
                    .id(workout.id)
                } else {
                    IntegrationSplitPlaceholder(title: service.name)
                }
            }
        )
    }

    private var isExpanded: Bool {
        IntegrationSplitRule.isExpanded(horizontalSizeClass)
    }

    private var sidebarContent: some View {
        List {
            overviewSection

            if let error = store.error {
                Section {
                    IntegrationStatusBanner(
                        state: store.center.state(for: "zhichang"),
                        error: error,
                        onConfigure: { showCredential = true },
                        onRetry: { Task { await store.refresh() } },
                        isOffline: !model.network.isOnline
                    )
                    .listRowInsets(EdgeInsets())
                }
            }

            baselineSection
            trendSection
            sleepSection
            workoutSection
            ecgSection
            sourceSection
            coverageSection
            syncSection

            Section {
                Text("原生页只读展示今日概览、指标基线、指标趋势、睡眠（含分期与夜间指标）、运动（含心率曲线）、心电记录、来源与数据覆盖；设置写入与原始样本仍在网页版。")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .navigationTitle(service.name)
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .integrationOfflineBanner(model.network.isOnline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                IntegrationScreenMenu(service: service, definition: definition) {
                    Task { await store.refresh() }
                }
            }
        }
        .refreshable {
            await store.refresh()
        }
        .task {
            await store.loadCache()
            await store.refreshIfNeeded()
        }
        .refreshWhenIntegrationReady(center: store.center, serviceID: "zhichang") {
            Task { await store.refresh() }
        }
        .onChange(of: model.network.isOnline) { _, online in
            if online { Task { await store.refresh() } }
        }
        .sheet(isPresented: $showCredential) {
            CredentialSheet(definition: definition, service: service)
        }
        .sheet(item: $selectedNight) { night in
            ZhichangNightDetail(
                service: service,
                baseURL: baseURL,
                night: night,
                metrics: store.snapshot?.metrics ?? [],
                token: store.center.credential(for: "zhichang")?.token
            )
        }
        .sheet(item: $selectedWorkout) { workout in
            ZhichangWorkoutDetail(
                service: service,
                baseURL: baseURL,
                workout: workout,
                token: store.center.credential(for: "zhichang")?.token
            )
        }
    }

    // MARK: - 今日概览

    @ViewBuilder
    private var overviewSection: some View {
        let items = (store.snapshot?.summary ?? []).filter { $0.value != nil }
        Section {
            if store.snapshot == nil, store.isLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在加载今日概览…")
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if items.isEmpty {
                Text(store.snapshot == nil ? "尚未同步到数据" : "今天还没有汇总数据")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                    spacing: 10
                ) {
                    ForEach(items) { item in
                        summaryCard(item)
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            HStack {
                Text("今日概览")
                Spacer()
                if let date = store.snapshot?.summaryDate, !date.isEmpty {
                    Text(IntegrationDate.dayHeader(date))
                        .zmFont(.caption2, weight: .regular)
                        .foregroundStyle(.tertiary)
                }
            }
        } footer: {
            if let snapshot = store.snapshot, !snapshot.summary.isEmpty {
                Text("取自知常日级聚合（\(snapshot.summaryDate)）；「较昨日」对比前一日同指标。")
            }
        }
    }

    private func summaryCard(_ item: ZhichangSummaryItem) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.title)
                .zmFont(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(ZhichangFormat.value(item.value, unit: item.unit))
                .zmFont(.subheadline, weight: .semibold, monospacedDigit: true)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let delta = ZhichangFormat.delta(item) {
                HStack(spacing: 2) {
                    Image(systemName: (item.delta ?? 0) > 0 ? "arrow.up" : "arrow.down")
                        .zmFont(.caption2, weight: .semibold)
                    Text(delta)
                        .zmFont(.caption2, monospacedDigit: true)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .foregroundStyle(.secondary)
            } else if let prev = item.prevValue {
                Text("昨日 \(ZhichangFormat.value(prev, unit: item.unit))")
                    .zmFont(.caption2, monospacedDigit: true)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.zmCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - 指标基线

    @ViewBuilder
    private var baselineSection: some View {
        let items = (store.snapshot?.baseline ?? []).filter { $0.value != nil }
        Section {
            if items.isEmpty {
                Text(store.snapshot == nil ? "正在加载指标基线…" : "暂无基线对比数据（需要至少几天的历史）")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                    spacing: 10
                ) {
                    ForEach(items) { item in
                        baselineCard(item)
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("基线对比")
        } footer: {
            if let items = store.snapshot?.baseline, let window = items.first?.windowDays {
                Text("常态取最近 \(window) 天天级值的中位数；偏离百分比相对常态。")
            }
        }
    }

    private func baselineCard(_ item: ZhichangBaselineItem) -> some View {
        let metric = enabledMetrics.first(where: { $0.metric == item.metric })
        let title = metric?.title ?? item.metric
        let unit = metric?.resolvedUnit ?? ""
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(title)
                    .zmFont(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let direction = item.deviationDirection {
                    Image(systemName: direction > 0 ? "arrow.up.right" : "arrow.down.right")
                        .zmFont(.caption2, weight: .semibold)
                        .foregroundStyle(direction > 0 ? Color.orange : Color.blue)
                }
            }
            Text(ZhichangFormat.value(item.value, unit: unit))
                .zmFont(.subheadline, weight: .semibold, monospacedDigit: true)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let baseline = item.baseline {
                Text("常态 \(ZhichangFormat.value(baseline, unit: unit))")
                    .zmFont(.caption2, monospacedDigit: true)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            } else {
                Text("常态样本不足")
                    .zmFont(.caption2)
                    .foregroundStyle(.tertiary)
            }
            if let pct = item.deviationPct, pct != 0 {
                Text("\(pct > 0 ? "+" : "")\(String(format: "%.0f", pct))% vs 常态")
                    .zmFont(.caption2, monospacedDigit: true)
                    .foregroundStyle(item.deviationDirection == 1 ? Color.orange : Color.blue)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.zmCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - 指标趋势

    private var enabledMetrics: [ZhichangMetric] {
        (store.snapshot?.metrics ?? [])
            .filter(\.enabled)
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    private var activeMetric: ZhichangMetric? {
        if let selectedMetric,
            let match = enabledMetrics.first(where: { $0.metric == selectedMetric })
        {
            return match
        }
        if let step = enabledMetrics.first(where: { $0.metric == "step_count" }) {
            return step
        }
        return enabledMetrics.first
    }

    @ViewBuilder
    private var trendSection: some View {
        let metrics = enabledMetrics
        let metric = activeMetric
        let points = metric.flatMap { store.snapshot?.daily[$0.metric] } ?? []
        Section {
            if let metric {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(metrics) { item in
                            Button {
                                selectedMetric = item.metric
                            } label: {
                                Text(item.title)
                                    .zmFont(
                                        .caption,
                                        weight: item.metric == metric.metric ? .semibold : .regular
                                    )
                                    .foregroundStyle(
                                        item.metric == metric.metric ? Color.accentColor : .secondary
                                    )
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        item.metric == metric.metric
                                            ? Color.accentColor.opacity(0.14)
                                            : Color.secondary.opacity(0.1),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))

                if points.isEmpty {
                    Text("「\(metric.title)」近 30 天没有日级数据")
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    trendChart(points, metric: metric)
                    trendStats(points, metric: metric)
                }
            } else if store.snapshot == nil, store.isLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在加载指标字典…")
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("指标字典为空")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            HStack {
                Text("指标趋势")
                Spacer()
                if let metric = activeMetric {
                    Text("\(metric.title) · 近 30 天")
                        .zmFont(.caption2, weight: .regular)
                        .foregroundStyle(.tertiary)
                }
            }
        } footer: {
            Text("日级聚合来自 daily 接口；空白天表示当天没有采样。心电波形与原始样本仍在网页版。")
        }
    }

    @ViewBuilder
    private func trendChart(_ points: [ZhichangDailyPoint], metric: ZhichangMetric) -> some View {
        let unit = ZhichangFormat.unit(metric.resolvedUnit)
        Group {
            if metric.usesBarChart {
                Chart(points, id: \.date) { point in
                    BarMark(
                        x: .value("日期", point.date),
                        y: .value("数值", point.value)
                    )
                    .foregroundStyle(Color.accentColor)
                }
            } else {
                Chart(points, id: \.date) { point in
                    LineMark(
                        x: .value("日期", point.date),
                        y: .value("数值", point.value)
                    )
                    .foregroundStyle(Color.accentColor)
                    .interpolationMethod(.catmullRom)

                    PointMark(
                        x: .value("日期", point.date),
                        y: .value("数值", point.value)
                    )
                    .foregroundStyle(Color.accentColor)
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4))
        }
        .modifier(ChartUnitLabel(unit: unit))
        .frame(height: 170)
        .padding(.vertical, 4)
    }

    private func trendStats(_ points: [ZhichangDailyPoint], metric: ZhichangMetric) -> some View {
        let latest = points.last?.value
        let average = points.map(\.value).reduce(0, +) / Double(points.count)
        let maximum = points.map(\.value).max()
        return HStack(spacing: 10) {
            statCell("最近", value: ZhichangFormat.value(latest, unit: metric.resolvedUnit))
            statCell("日均", value: ZhichangFormat.value(average, unit: metric.resolvedUnit))
            statCell("最高", value: ZhichangFormat.value(maximum, unit: metric.resolvedUnit))
        }
        .padding(.vertical, 2)
    }

    private func statCell(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .zmFont(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .zmFont(.caption, weight: .semibold, monospacedDigit: true)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 睡眠

    @ViewBuilder
    private var sleepSection: some View {
        let rows = (store.snapshot?.sleep ?? [])
            .sorted { $0.localDate > $1.localDate }
            .prefix(10)
        Section {
            if rows.isEmpty {
                Text(store.snapshot == nil ? "正在加载睡眠记录…" : "近 30 天没有睡眠记录")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(rows)) { row in
                    Button {
                        selectedNight = row
                    } label: {
                        sleepRow(row)
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text("睡眠 · 近 30 天")
        } footer: {
            Text("显示最近 10 晚；点击查看当晚分期时间线与夜间生理指标。")
        }
    }

    private func sleepRow(_ row: ZhichangSleepRow) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(IntegrationDate.dayHeader(row.localDate))
                    .zmFont(.subheadline, weight: .medium)
                if let range = row.timeRange {
                    Text(range)
                        .zmFont(.caption2, monospacedDigit: true)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text(ZhichangFormat.hours(row.totalSleepHr))
                    .zmFont(.subheadline, weight: .semibold, monospacedDigit: true)
            }
            HStack(spacing: 6) {
                if let source = row.source.isEmpty ? nil : row.source {
                    CapsuleTag(text: source, tint: .secondary)
                }
                if let awakeCount = row.awakeCount, awakeCount > 0 {
                    CapsuleTag(text: "醒 \(awakeCount) 次", tint: .orange)
                }
                Spacer(minLength: 0)
            }
            if !row.stages.isEmpty {
                Text(stagesText(row))
                    .zmFont(.caption2, monospacedDigit: true)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(.vertical, 1)
    }

    private func stagesText(_ row: ZhichangSleepRow) -> String {
        row.stages.compactMap { stage in
            guard let hours = ZhichangFormat.shortHours(stage.hours) else { return nil }
            return "\(stage.title) \(hours)"
        }
        .joined(separator: " · ")
    }

    // MARK: - 运动

    @ViewBuilder
    private var workoutSection: some View {
        let rows = Array((store.snapshot?.workouts ?? []).prefix(8))
        Section {
            if rows.isEmpty {
                Text(store.snapshot == nil ? "正在加载运动记录…" : "近 30 天没有运动记录")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(rows) { row in
                    Button {
                        selectedWorkout = row
                    } label: {
                        workoutRow(row)
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text("运动 · 近 30 天")
        } footer: {
            Text("显示最近 8 条；点击查看心率曲线。轨迹地图仍在网页版。")
        }
    }

    private func workoutRow(_ row: ZhichangWorkoutRow) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(row.name.isEmpty ? "运动" : row.name)
                    .zmFont(.subheadline, weight: .medium)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(IntegrationDate.dayHeader(row.localDate))
                    .zmFont(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(workoutSummary(row))
                .zmFont(.caption, monospacedDigit: true)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if let start = row.startDate {
                Text("开始 \(IntegrationDate.time(start))\(row.source.isEmpty ? "" : " · \(row.source)")")
                    .zmFont(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 1)
    }

    private func workoutSummary(_ row: ZhichangWorkoutRow) -> String {
        var parts: [String] = []
        let minutes = Int(row.durationMin.rounded())
        parts.append(minutes >= 60 ? "\(minutes / 60) 小时 \(minutes % 60) 分" : "\(minutes) 分钟")
        if let energy = row.totalEnergy, energy > 0 {
            let unit = row.energyUnit.isEmpty ? "kcal" : ZhichangFormat.unit(row.energyUnit)
            parts.append("\(ZhichangFormat.number(energy)) \(unit)")
        }
        if let distance = row.totalDistance, distance > 0 {
            let unit = row.distanceUnit.isEmpty ? "km" : row.distanceUnit
            parts.append("\(ZhichangFormat.number(distance)) \(unit)")
        }
        if let avgHR = row.avgHR, let maxHR = row.maxHR {
            parts.append("心率 \(ZhichangFormat.number(avgHR))/\(ZhichangFormat.number(maxHR))")
        } else if let avgHR = row.avgHR {
            parts.append("心率 \(ZhichangFormat.number(avgHR))")
        }
        if let effort = row.effortScore, effort > 0 {
            parts.append("用力 \(ZhichangFormat.number(effort))")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - 心电记录

    @ViewBuilder
    private var ecgSection: some View {
        let rows = (store.snapshot?.ecg ?? []).sorted { $0.localDate > $1.localDate }
        Section {
            if rows.isEmpty {
                Text(store.snapshot == nil ? "正在加载心电记录…" : "近 90 天没有心电记录")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(rows.prefix(6))) { record in
                    ecgRow(record)
                }
            }
        } header: {
            Text("心电记录 · 近 90 天")
        } footer: {
            Text("显示最近 6 条；结论为 Apple Watch 单导联分类的归一措辞。心电波形与逐拍分析仍在网页版。")
        }
    }

    private func ecgRow(_ record: ZhichangECGRecord) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(IntegrationDate.dayHeader(record.localDate))
                    .zmFont(.subheadline, weight: .medium)
                Spacer(minLength: 4)
                Text(record.durationText)
                    .zmFont(.caption2, monospacedDigit: true)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                CapsuleTag(
                    text: record.classification.isEmpty ? "未见分类" : record.classification,
                    tint: record.classification.contains("窦性") ? .green : .secondary
                )
                if let hr = record.averageHeartRate {
                    Text("平均心率 \(ZhichangFormat.number(hr)) bpm")
                        .zmFont(.caption2, monospacedDigit: true)
                        .foregroundStyle(.secondary)
                }
                if let date = record.startDate {
                    Text(IntegrationDate.time(date))
                        .zmFont(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.vertical, 1)
    }

    // MARK: - 数据来源

    @ViewBuilder
    private var sourceSection: some View {
        let sources = store.snapshot?.sources ?? []
        Section {
            if sources.isEmpty {
                Text(store.snapshot == nil ? "正在加载数据来源…" : "尚未登记数据来源")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(sources.prefix(8))) { source in
                    sourceRow(source)
                }
            }
        } header: {
            Text("数据来源")
        } footer: {
            if !sources.isEmpty {
                Text("共 \(sources.count) 个来源；样本数与最近写入时间来自知常。")
            }
        }
    }

    private func sourceRow(_ source: ZhichangSource) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: sourceSymbol(source.deviceClass))
                .zmFont(.subheadline)
                .foregroundStyle(.tint)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(source.source)
                        .zmFont(.subheadline, weight: .medium)
                        .lineLimit(1)
                    if source.preferred {
                        CapsuleTag(text: "首选", tint: .green)
                    }
                    if !source.deviceClass.isEmpty {
                        CapsuleTag(text: deviceClassTitle(source.deviceClass), tint: .secondary)
                    }
                }
                HStack(spacing: 6) {
                    Text("\(ZhichangFormat.number(Double(source.samples))) 条样本")
                        .zmFont(.caption2, monospacedDigit: true)
                        .foregroundStyle(.secondary)
                    if let last = IntegrationDate.parse(source.lastSeen) {
                        Text("· 最近 \(RelativeTime.short(last))")
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.vertical, 1)
    }

    private func sourceSymbol(_ deviceClass: String) -> String {
        switch deviceClass.lowercased() {
        case "watch", "applewatch": "applewatch"
        case "phone", "iphone": "iphone"
        case "scale": "scalemass"
        case "ring": "circle.dashed"
        default: "sensor.tag.radiowaves.forward"
        }
    }

    private func deviceClassTitle(_ raw: String) -> String {
        switch raw.lowercased() {
        case "watch": "手表"
        case "phone": "手机"
        case "scale": "体脂秤"
        case "ring": "戒指"
        default: raw
        }
    }

    // MARK: - 数据覆盖

    @ViewBuilder
    private var coverageSection: some View {
        let rows = (store.snapshot?.coverage ?? []).sorted {
            if $0.days != $1.days { return $0.days > $1.days }
            return $0.metric < $1.metric
        }
        Section {
            if rows.isEmpty {
                Text(store.snapshot == nil ? "正在加载数据覆盖…" : "窗口内没有已接入的指标")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(rows.prefix(10))) { row in
                    coverageRow(row)
                }
            }
        } header: {
            HStack {
                Text("数据覆盖")
                Spacer()
                Text("近 30 天")
                    .zmFont(.caption2, weight: .regular)
                    .foregroundStyle(.tertiary)
            }
        } footer: {
            Text("有数据天数 / 30 天；「今天」表示最后写入日期距今。没接入的指标不会出现在列表里。")
        }
    }

    private func coverageRow(_ row: ZhichangCoverageItem) -> some View {
        let metric = enabledMetrics.first(where: { $0.metric == row.metric })
        let ratio = row.days > 0 ? Double(row.days) / 30.0 : 0
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(metric?.title ?? row.metric)
                    .zmFont(.subheadline)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if row.lastDate.isEmpty {
                        Text("无数据")
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                    } else if row.daysSince == 0 {
                        Text("最后写入 今天")
                            .zmFont(.caption2)
                            .foregroundStyle(.green)
                    } else if row.daysSince > 0 {
                        Text("最后写入 \(row.daysSince) 天前")
                            .zmFont(.caption2)
                            .foregroundStyle(row.daysSince > 3 ? .orange : .secondary)
                    }
                    Spacer(minLength: 0)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(row.days)/30")
                    .zmFont(.caption, weight: .semibold, monospacedDigit: true)
                ProgressView(value: min(max(ratio, 0), 1))
                    .frame(width: 64)
            }
        }
        .padding(.vertical, 1)
    }

    // MARK: - 同步状态

    @ViewBuilder
    private var syncSection: some View {
        let sync = store.snapshot?.sync
        Section {
            if let sync {
                if let last = sync.lastRun {
                    HStack(spacing: 6) {
                        CapsuleTag(
                            text: last.statusTitle,
                            tint: last.status == "ok" ? .green : (last.status == "error" ? .red : .orange)
                        )
                        if let date = IntegrationDate.parse(last.receivedAt) {
                            Text("最近同步 \(IntegrationDate.display(date))")
                                .zmFont(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("最近同步 \(last.receivedAt)")
                                .zmFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    Text(
                        "收到 \(last.sampleCount) 条样本，入库 \(last.inserted)；运动 \(last.workouts)、睡眠 \(last.sleep)、心电 \(last.ecg)"
                    )
                    .zmFont(.caption2, monospacedDigit: true)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    if let error = last.error, !error.isEmpty {
                        Text(error)
                            .zmFont(.caption2)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text("还没有同步记录")
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 6) {
                    if sync.missingDays.isEmpty {
                        CapsuleTag(text: "近 30 天无缺口", systemImage: "checkmark.circle", tint: .green)
                    } else {
                        CapsuleTag(
                            text: "缺口 \(sync.missingDays.count) 天",
                            systemImage: "exclamationmark.triangle",
                            tint: .orange
                        )
                    }
                    Text("水位 \(sync.watermarks.count) 条")
                        .zmFont(.caption2, monospacedDigit: true)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                if !sync.missingDays.isEmpty {
                    Text(
                        "缺口日期：\(sync.missingDays.suffix(6).joined(separator: "、"))\(sync.missingDays.count > 6 ? " 等" : "")"
                    )
                    .zmFont(.caption2, monospacedDigit: true)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                if !sync.recentRuns.isEmpty {
                    Divider()
                    ForEach(sync.recentRuns.prefix(3)) { run in
                        runRow(run)
                    }
                }
            } else if store.snapshot == nil {
                Text("正在加载同步状态…")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("同步状态暂不可用")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("同步状态")
        } footer: {
            if let tz = sync?.homeTimezone, !tz.isEmpty {
                Text("家庭时区 \(tz)；最近 3 次摄入记录。")
            } else {
                Text("最近 3 次摄入记录。")
            }
        }
    }

    private func runRow(_ run: ZhichangRunBrief) -> some View {
        HStack(alignment: .top, spacing: 8) {
            CapsuleTag(
                text: run.statusTitle,
                tint: run.status == "ok" ? .green : (run.status == "error" ? .red : .orange)
            )
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(run.transport.isEmpty ? "同步" : run.transport)
                        .zmFont(.caption, weight: .medium)
                        .lineLimit(1)
                    if let automation = run.automationID, !automation.isEmpty {
                        Text(automation)
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if let date = IntegrationDate.parse(run.receivedAt) {
                        Text(IntegrationDate.display(date))
                            .zmFont(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(
                    "样本 \(run.sampleCount) · 入库 \(run.inserted) · 重复 \(run.duplicates) · 运动 \(run.workouts) · 睡眠 \(run.sleep)"
                )
                .zmFont(.caption2, monospacedDigit: true)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            }
        }
        .padding(.vertical, 1)
    }
}

/// 只在单位非空时给 Y 轴加标签，避免空串占位。
private struct ChartUnitLabel: ViewModifier {
    let unit: String

    @ViewBuilder
    func body(content: Content) -> some View {
        if unit.isEmpty {
            content
        } else {
            content.chartYAxisLabel(unit)
        }
    }
}

/// 单晚睡眠详情：分期时间线 + 阶段合计 + 夜间生理指标。
private struct ZhichangNightDetail: View {
    @Environment(\.dismiss) private var dismiss

    let service: ServiceDefinition
    let baseURL: URL
    let night: ZhichangSleepRow

    /// 窄屏 sheet 呈现（需要关闭按钮）；双栏右栏传 false——右栏里 dismiss
    /// 会把整个服务页从外层栈 pop 掉，且不需要手动关闭。
    var showsDismiss = true

    let metrics: [ZhichangMetric]
    let token: String?

    @State private var stages: ZhichangSleepStagesResponse?
    @State private var nightMetrics: [ZhichangNightMetricRow] = []
    @State private var error: String?
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if isLoading {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在加载当晚数据…")
                                .zmFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if let error {
                        Text(error)
                            .zmFont(.caption)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        if let stages { stageBar(stages) }
                        totalsSection
                        nightMetricSection
                    }
                } header: {
                    Text("分期时间线")
                } footer: {
                    Text("时间轴以当晚本地 00:00 为起点；分段宽度按时长。")
                }
            }
            .navigationTitle(night.localDate)
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if showsDismiss {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                    }
                }
            }
            .task { await load() }
        }
    }

    private func load() async {
        let client = ZhichangClient(baseURL: baseURL, token: token)
        do {
            async let stagesTask = client.sleepStages(date: night.localDate)
            async let metricsTask = client.nightMetrics(from: night.localDate, to: night.localDate)
            let fetchedStages = try await stagesTask
            let fetchedMetrics = try? await metricsTask
            stages = fetchedStages
            nightMetrics = fetchedMetrics?.rows ?? []
            isLoading = false
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            isLoading = false
        }
    }

    @ViewBuilder
    private func stageBar(_ stages: ZhichangSleepStagesResponse) -> some View {
        let segments = stages.segments.filter { $0.durationMin > 0 }
        let totalMinutes = max(segments.reduce(0) { $0 + $1.durationMin }, 1)
        GeometryReader { proxy in
            HStack(spacing: 1) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                    Rectangle()
                        .fill(stageColor(seg.stage))
                        .frame(width: max(proxy.size.width * seg.durationMin / totalMinutes, 2))
                }
            }
        }
        .frame(height: 14)
        .clipShape(Capsule())
        .padding(.vertical, 2)

        HStack(spacing: 8) {
            ForEach(["deep", "core", "rem", "awake"], id: \.self) { stage in
                HStack(spacing: 3) {
                    Circle().fill(stageColor(stage)).frame(width: 7, height: 7)
                    Text(stageTitle(stage))
                        .zmFont(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var totalsSection: some View {
        let totals = stages?.totals ?? [:]
        let order = ["deep", "core", "rem", "awake", "asleep", "inbed"]
        let rows: [(String, Double)] = order.compactMap { key in
            guard let hours = totals[key], hours > 0 else { return nil }
            return (stageTitle(key), hours)
        }
        if !rows.isEmpty {
            Divider()
            ForEach(rows, id: \.0) { title, hours in
                HStack {
                    Text(title).zmFont(.subheadline)
                    Spacer()
                    Text(ZhichangFormat.hours(hours))
                        .zmFont(.subheadline, weight: .medium, monospacedDigit: true)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var nightMetricSection: some View {
        let rows = Dictionary(grouping: nightMetrics, by: \.metric)
        let keys = rows.keys.sorted()
        if !keys.isEmpty {
            Divider()
            ForEach(keys, id: \.self) { key in
                let metric = metrics.first(where: { $0.metric == key })
                let samples = rows[key]?.first
                HStack {
                    Text(metric?.title ?? key)
                        .zmFont(.subheadline)
                    Spacer()
                    if let samples {
                        Text(
                            "均 \(ZhichangFormat.number(samples.avg)) / 低 \(ZhichangFormat.number(samples.min)) / 高 \(ZhichangFormat.number(samples.max))"
                        )
                        .zmFont(.caption, weight: .medium, monospacedDigit: true)
                        .foregroundStyle(.secondary)
                    }
                }
            }
        } else {
            Divider()
            Text("当晚入睡窗口内没有生理指标样本")
                .zmFont(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func stageColor(_ stage: String) -> Color {
        switch stage {
        case "deep": .indigo
        case "core": .blue
        case "rem": .purple
        case "awake": .orange
        case "asleep": .gray
        case "inbed": Color.secondary.opacity(0.5)
        default: Color.secondary.opacity(0.35)
        }
    }

    private func stageTitle(_ stage: String) -> String {
        switch stage {
        case "deep": "深睡"
        case "core": "核心"
        case "rem": "REM"
        case "awake": "清醒"
        case "asleep": "睡眠"
        case "inbed": "在床"
        default: "其他"
        }
    }
}

/// 单次运动详情：心率随时间的折线。
private struct ZhichangWorkoutDetail: View {
    @Environment(\.dismiss) private var dismiss

    let service: ServiceDefinition
    let baseURL: URL
    let workout: ZhichangWorkoutRow

    /// 窄屏 sheet 呈现（需要关闭按钮）；双栏右栏传 false——右栏里 dismiss
    /// 会把整个服务页从外层栈 pop 掉，且不需要手动关闭。
    var showsDismiss = true

    let token: String?

    @State private var series: ZhichangWorkoutSeries?
    @State private var error: String?
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            List {
                Section {
                    infoRow("类型", workout.name.isEmpty ? "运动" : workout.name)
                    infoRow("日期", IntegrationDate.dayHeader(workout.localDate))
                    if let start = workout.startDate {
                        infoRow("开始", IntegrationDate.time(start))
                    }
                    if let avg = workout.avgHR {
                        infoRow("平均心率", "\(ZhichangFormat.number(avg)) bpm")
                    }
                    if let max = workout.maxHR {
                        infoRow("最高心率", "\(ZhichangFormat.number(max)) bpm")
                    }
                    if let series {
                        infoRow("轨迹", series.hasRoute ? "有（\(series.routePoints) 点，网页版可看地图）" : "无轨迹数据")
                    }
                } header: {
                    Text("概要")
                }

                Section {
                    if isLoading {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在加载心率数据…")
                                .zmFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if let error {
                        Text(error)
                            .zmFont(.caption)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let series, !series.heartRatePoints.isEmpty {
                        Chart(series.heartRatePoints, id: \.minute) { point in
                            LineMark(
                                x: .value("时间（分）", point.minute),
                                y: .value("心率", point.bpm)
                            )
                            .foregroundStyle(Color.red)
                            .interpolationMethod(.catmullRom)
                        }
                        .chartXAxis {
                            AxisMarks(values: .automatic(desiredCount: 4))
                        }
                        .frame(height: 170)
                        .padding(.vertical, 4)
                    } else {
                        Text("这次运动没有心率采样")
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("心率曲线")
                } footer: {
                    if let series, !series.heartRatePoints.isEmpty {
                        Text("采样 \(series.heartRatePoints.count) 点；横轴为开始后的分钟数。")
                    }
                }
            }
            .navigationTitle("运动详情")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if showsDismiss {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                    }
                }
            }
            .task { await load() }
        }
    }

    private func load() async {
        let client = ZhichangClient(baseURL: baseURL, token: token)
        do {
            series = try await client.workoutSeries(id: workout.id)
            isLoading = false
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            isLoading = false
        }
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).zmFont(.subheadline)
            Spacer()
            Text(value)
                .zmFont(.subheadline, weight: .medium)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}
