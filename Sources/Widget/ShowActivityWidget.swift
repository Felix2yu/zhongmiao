import ActivityKit
import SwiftUI
import WidgetKit
import ZhongmiaoCore

@main
struct ZhongmiaoWidgetBundle: WidgetBundle {
    var body: some Widget {
        ShowActivityWidget()
        TodayTasksWidget()
        PlantCareWidget()
        DownloadsWidget()
        CycleCountdownWidget()
    }
}

/// 演出实时活动：锁屏卡片 + 灵动岛。
///
/// 这个 target 只依赖 `ZhongmiaoCore`，属性值类型与主 App 共用同一份定义
/// （ActivityKit 要求两侧类型完全一致）。
///
/// 两个硬约束写在前面，改 UI 时别踩：
/// 1. 实时活动**不能联网、不能定位**，所有数据必须来自开岛时传入的 attributes / state；
/// 2. 整份载荷上限 4KB，所以不放封面图，连座位都只在有值时才写进 state。
struct ShowActivityWidget: Widget {

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ShowActivityAttributes.self) { context in
            LockScreenShowView(
                attributes: context.attributes,
                state: context.state,
                isStale: context.isStale
            )
                .activityBackgroundTint(Color(red: 0.16, green: 0.10, blue: 0.24))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.attributes.name)
                            .font(.headline)
                            .lineLimit(1)
                        if let venue = context.attributes.venue, !venue.isEmpty {
                            Text(venue)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    CountdownView(
                        attributes: context.attributes,
                        state: context.state,
                        isStale: context.isStale
                    )
                }
                DynamicIslandExpandedRegion(.bottom) {
                    BottomRowView(
                        attributes: context.attributes,
                        state: context.state,
                        isStale: context.isStale
                    )
                }
            } compactLeading: {
                Image(systemName: "theatermasks")
                    .foregroundStyle(.purple)
            } compactTrailing: {
                CompactCountdownView(
                    attributes: context.attributes,
                    state: context.state,
                    isStale: context.isStale
                )
                .foregroundStyle(.purple)
            } minimal: {
                Image(systemName: "theatermasks")
                    .foregroundStyle(.purple)
            }
        }
    }
}

// MARK: - 锁屏

private struct LockScreenShowView: View {
    let attributes: ShowActivityAttributes
    let state: ShowActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "theatermasks")
                .font(.title2)
                .foregroundStyle(.purple)

            VStack(alignment: .leading, spacing: 3) {
                Text(attributes.name)
                    .font(.headline)
                    .lineLimit(2)

                if let venue = attributes.venue, !venue.isEmpty {
                    Text(venue)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                CountdownView(attributes: attributes, state: state, isStale: isStale)
                    .font(.subheadline.weight(.medium))
            }

            Spacer(minLength: 0)

            if let seat = attributes.seat, !seat.isEmpty {
                Text(seat)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.purple.opacity(0.25), in: .capsule)
            }
        }
        .padding(12)
    }
}

// MARK: - 岛内片段

/// 倒计时。三态共用这一个视图，避免四处各写一份判断。
private struct CountdownView: View {
    let attributes: ShowActivityAttributes
    let state: ShowActivityAttributes.ContentState
    let isStale: Bool

    private var phase: ShowPhase { isStale ? state.phase.afterStale : state.phase }

    var body: some View {
        switch phase {
        case .scheduled:
            HStack(spacing: 4) {
                Text("距开演")
                BoundedCountdown(target: attributes.startsAt)
            }
            .monospacedDigit()
            .foregroundStyle(.primary)
        case .ongoing:
            // 没有填时长的演出给不出散场倒计时，只能说「演出中」。
            Group {
                if let endsAt = state.endsAt, !isStale {
                    HStack(spacing: 4) {
                        Text("距散场")
                        BoundedCountdown(target: endsAt)
                    }
                    .monospacedDigit()
                } else {
                    Text("演出中")
                }
            }
            .foregroundStyle(.orange)
        case .ended:
            Text("已结束")
                .foregroundStyle(.secondary)
        }
    }
}

/// 紧凑态右侧：与展开态同一套阶段判断，避免开演后还在正计时。
private struct CompactCountdownView: View {
    let attributes: ShowActivityAttributes
    let state: ShowActivityAttributes.ContentState
    let isStale: Bool

    private var phase: ShowPhase { isStale ? state.phase.afterStale : state.phase }

    var body: some View {
        switch phase {
        case .scheduled:
            BoundedCountdown(target: attributes.startsAt)
                .monospacedDigit()
        case .ongoing:
            Text("演出中")
                .font(.caption2.weight(.semibold))
        case .ended:
            Text("已结束")
                .font(.caption2.weight(.semibold))
        }
    }
}

/// 有界倒计时：到达目标时间就停在 0，不会越过目标变成正计时。
///
/// Live Activity 不能在 App 不运行时自行更新状态，所以倒计时必须由系统驱动，
/// 而且范围要封口。8 小时与灵动岛的最大提前量一致。
private struct BoundedCountdown: View {
    let target: Date

    var body: some View {
        Text(
            timerInterval: target.addingTimeInterval(-ShowReminder.islandMaxLead)...target,
            countsDown: true
        )
    }
}

/// 展开态底栏：座位与开演时刻，都是开岛时就定死的静态信息。
private struct BottomRowView: View {
    let attributes: ShowActivityAttributes
    let state: ShowActivityAttributes.ContentState
    let isStale: Bool

    private var phase: ShowPhase { isStale ? state.phase.afterStale : state.phase }

    var body: some View {
        HStack(spacing: 10) {
            Label(ShowActivityWidget.clock(attributes.startsAt), systemImage: "clock")
            if let seat = attributes.seat, !seat.isEmpty {
                Label(seat, systemImage: "seat")
            }
            Spacer(minLength: 0)
            Text(phase.title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

extension ShowActivityWidget {
    static func clock(_ date: Date) -> String {
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        let hour = components.hour ?? 0
        let minute = components.minute ?? 0
        return String(format: "%d:%02d", hour, minute)
    }
}

extension ShowPhase {
    var title: String {
        switch self {
        case .scheduled: "待开演"
        case .ongoing: "演出中"
        case .ended: "已结束"
        }
    }
}

// MARK: - 主屏小组件

private struct WidgetSnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

private struct WidgetSnapshotProvider: TimelineProvider {

    func placeholder(in context: Context) -> WidgetSnapshotEntry {
        WidgetSnapshotEntry(date: .now, snapshot: .placeholder)
    }

    func getSnapshot(
        in context: Context,
        completion: @escaping (WidgetSnapshotEntry) -> Void
    ) {
        completion(WidgetSnapshotEntry(
            date: .now,
            snapshot: WidgetSnapshotStore.load() ?? .placeholder
        ))
    }

    func getTimeline(
        in context: Context,
        completion: @escaping (Timeline<WidgetSnapshotEntry>) -> Void
    ) {
        let entry = WidgetSnapshotEntry(
            date: .now,
            snapshot: WidgetSnapshotStore.load() ?? .placeholder
        )
        // 数据由主 App 刷新时写入；这里只做低频兜底重载。
        let next = Date().addingTimeInterval(30 * 60)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

/// 慎始：今天与逾期任务。
struct TodayTasksWidget: Widget {

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TodayTasksWidget", provider: WidgetSnapshotProvider()) { entry in
            TodayTasksView(snapshot: entry.snapshot)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("今日任务")
        .description("慎始里今天与逾期的任务，点开直达原生页。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

/// 青野集：最近要做的养护。
struct PlantCareWidget: Widget {

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PlantCareWidget", provider: WidgetSnapshotProvider()) { entry in
            PlantCareView(snapshot: entry.snapshot)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("植物养护")
        .description("青野集里即将到期的浇水、施肥与喷雾。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

/// 蜂巢：下载进度。
struct DownloadsWidget: Widget {

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DownloadsWidget", provider: WidgetSnapshotProvider()) { entry in
            DownloadsView(snapshot: entry.snapshot)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("下载进度")
        .description("蜂巢的活动任务数与当前上下行速度。")
        .supportedFamilies([.systemSmall])
    }
}

/// 月汐：下一次经期倒计时。
struct CycleCountdownWidget: Widget {

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CycleCountdownWidget", provider: WidgetSnapshotProvider()) { entry in
            CycleCountdownView(snapshot: entry.snapshot)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("经期倒计时")
        .description("月汐预测的下一次经期与剩余天数，点开直达原生页。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct CycleCountdownView: View {

    let snapshot: WidgetSnapshot

    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(
                title: "经期",
                symbol: "heart.circle",
                badge: nil
            )

            if snapshot.cycles.isEmpty {
                Text("还没有周期预测")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                ForEach(Array(snapshot.cycles.prefix(family == .systemSmall ? 1 : 2))) { cycle in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(cycle.name)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("\(cycle.daysLeft)")
                                .font(family == .systemSmall ? .system(size: 30, weight: .semibold) : .title2)
                                .monospacedDigit()
                                .foregroundStyle(cycle.daysLeft <= 3 ? .pink : .primary)
                            Text(cycle.daysLeft <= 0 ? "预测日已到" : "天后")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 2)
                            if let date = cycle.nextDate {
                                Text(date, format: .dateTime.month().day())
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .widgetURL(URL(string: "zhongmiao://service/yuexi"))
    }
}

private struct TodayTasksView: View {

    let snapshot: WidgetSnapshot

    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(
                title: "今日任务",
                symbol: "checklist",
                badge: snapshot.tasks.isEmpty ? nil : "\(snapshot.tasks.count)"
            )

            if snapshot.tasks.isEmpty {
                Text("今天没有待办")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                ForEach(Array(snapshot.tasks.prefix(family == .systemSmall ? 3 : 5))) { task in
                    HStack(spacing: 6) {
                        Image(systemName: task.isOverdue ? "exclamationmark.circle.fill" : "circle")
                            .font(.caption2)
                            .foregroundStyle(task.isOverdue ? .orange : .secondary)
                        Text(task.title)
                            .font(.caption)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        if let due = task.dueLabel {
                            Text(due)
                                .font(.caption2)
                                .foregroundStyle(task.isOverdue ? .orange : .secondary)
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .widgetURL(URL(string: "zhongmiao://service/shenshi"))
    }
}

private struct PlantCareView: View {

    let snapshot: WidgetSnapshot

    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(
                title: "植物养护",
                symbol: "leaf",
                badge: snapshot.plants.isEmpty ? nil : "\(snapshot.plants.count)"
            )

            if snapshot.plants.isEmpty {
                Text("最近没有养护任务")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                ForEach(Array(snapshot.plants.prefix(family == .systemSmall ? 3 : 5))) { item in
                    HStack(spacing: 6) {
                        Image(systemName: item.isOverdue ? "drop.fill" : "drop")
                            .font(.caption2)
                            .foregroundStyle(item.isOverdue ? .orange : .green)
                        Text(item.plantName)
                            .font(.caption)
                            .lineLimit(1)
                        Text(item.action)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 2)
                        if let due = item.dueLabel {
                            Text(due)
                                .font(.caption2)
                                .foregroundStyle(item.isOverdue ? .orange : .secondary)
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .widgetURL(URL(string: "zhongmiao://service/qingye"))
    }
}

private struct DownloadsView: View {

    let snapshot: WidgetSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(
                title: "下载",
                symbol: "arrow.down.circle",
                badge: nil
            )

            if let downloads = snapshot.downloads {
                Text("\(downloads.activeCount) 个活动任务")
                    .font(.headline)
                    .monospacedDigit()
                Text("共 \(downloads.totalCount) 个")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 2)
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down")
                        .font(.caption2)
                    Text(widgetSpeed(downloads.downloadSpeed))
                        .font(.caption)
                        .monospacedDigit()
                }
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up")
                        .font(.caption2)
                    Text(widgetSpeed(downloads.uploadSpeed))
                        .font(.caption)
                        .monospacedDigit()
                }
                .foregroundStyle(.secondary)
            } else {
                Text("还没有下载数据")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
        .widgetURL(URL(string: "zhongmiao://service/qbhive"))
    }
}

private struct WidgetHeader: View {

    let title: String
    let symbol: String
    let badge: String?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.caption2)
            Text(title)
                .font(.caption.weight(.semibold))
            Spacer(minLength: 2)
            if let badge {
                Text(badge)
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.secondary)
    }
}

private func widgetSpeed(_ value: Double) -> String {
    if value <= 0 { return "0 KB/s" }
    let megabytes = value / 1_048_576
    if megabytes >= 1 {
        return String(format: "%.1f MB/s", megabytes)
    }
    return String(format: "%.0f KB/s", value / 1024)
}
