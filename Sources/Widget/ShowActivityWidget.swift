import ActivityKit
import SwiftUI
import WidgetKit
import ZhongmiaoCore

@main
struct ZhongmiaoWidgetBundle: WidgetBundle {
    var body: some Widget {
        ShowActivityWidget()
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
