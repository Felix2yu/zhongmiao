import Charts
import SwiftUI
import ZhongmiaoCore

/// 拾帧集：年度观看热力图 + 观看分析 + 按日下钻。
struct BiliHistoryAnalysisView: View {

    let baseURL: URL

    @State private var year = Calendar.current.component(.year, from: .now)
    @State private var heatmap: BiliHeatmapData?
    @State private var stats: BiliViewingStats?
    @State private var selectedDate: String?
    @State private var dayStats: BiliDailyCountStats?
    @State private var isLoading = true
    @State private var error: String?
    @State private var dayError: String?
    @State private var isLoadingDay = false

    private let client: BiliHistoryClient
    private let weekdaySymbols = ["日", "一", "二", "三", "四", "五", "六"]

    init(baseURL: URL) {
        self.baseURL = baseURL
        self.client = BiliHistoryClient(baseURL: baseURL)
    }

    var body: some View {
        List {
            Section {
                Picker("年份", selection: $year) {
                    ForEach((year - 6)...year, id: \.self) { item in
                        Text("\(item) 年").tag(item)
                    }
                }
                .pickerStyle(.segmented)
            }

            if let error {
                Section {
                    Text(error)
                        .zmFont(.caption)
                        .foregroundStyle(.red)
                }
            }

            if isLoading {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在加载观看分析…").zmFont(.caption).foregroundStyle(.secondary)
                    }
                }
            } else if let heatmap {
                heatmapSection(heatmap)

                if let selectedDate {
                    dayDrillSection(selectedDate)
                }
            }

            if let stats {
                overviewSection(stats)
            }
        }
        .navigationTitle("观看分析")
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: year) {
            await load()
        }
    }

    private func load() async {
        isLoading = true
        error = nil
        selectedDate = nil
        dayStats = nil
        defer { isLoading = false }
        do {
            async let heat = client.heatmap(year: year)
            async let view = client.viewingStats(year: year)
            heatmap = try await heat
            stats = try? await view
        } catch {
            heatmap = nil
            stats = nil
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func heatmapSection(_ data: BiliHeatmapData) -> some View {
        let maxCount = data.data.values.max() ?? 0
        let weeks = buildWeeks(year: data.year)
        return Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 3) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(weekdaySymbols.indices, id: \.self) { index in
                            Text(weekdaySymbols[index])
                                .zmFont(.caption2)
                                .foregroundStyle(.secondary)
                                .frame(width: 18, height: 12)
                        }
                    }
                    ForEach(weeks.indices, id: \.self) { weekIndex in
                        VStack(spacing: 3) {
                            ForEach(0..<7, id: \.self) { weekday in
                                cell(at: weeks[weekIndex][weekday], data: data, maxCount: maxCount)
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            HStack(spacing: 6) {
                Text("少")
                    .zmFont(.caption2)
                    .foregroundStyle(.secondary)
                ForEach(0..<5, id: \.self) { level in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(heatTint(level: level))
                        .frame(width: 11, height: 11)
                }
                Text("多")
                    .zmFont(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("全年 \(data.total) 次")
                    .zmFont(.caption2, weight: .medium)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("观看热力图")
        } footer: {
            Text("点选任意日期下钻当天观看统计；空白格表示当天无记录。")
        }
    }

    @ViewBuilder
    private func cell(at date: String?, data: BiliHeatmapData, maxCount: Int) -> some View {
        if let date {
            let count = data.data[date] ?? 0
            let level = heatLevel(count: count, maxCount: maxCount)
            Button {
                selectedDate = date
                Task { await loadDay(date) }
            } label: {
                RoundedRectangle(cornerRadius: 2.5)
                    .fill(count == 0 ? Color.secondary.opacity(0.12) : heatTint(level: level))
                    .frame(width: 12, height: 12)
            }
            .buttonStyle(.plain)
            .help("\(date)：\(count) 次观看")
            .accessibilityLabel("\(date)，\(count) 次观看")
        } else {
            RoundedRectangle(cornerRadius: 2.5)
                .fill(Color.clear)
                .frame(width: 12, height: 12)
        }
    }

    private func heatLevel(count: Int, maxCount: Int) -> Int {
        guard count > 0, maxCount > 0 else { return 0 }
        let ratio = Double(count) / Double(maxCount)
        if ratio > 0.75 { return 4 }
        if ratio > 0.5 { return 3 }
        if ratio > 0.25 { return 2 }
        return 1
    }

    private func heatTint(level: Int) -> Color {
        // 图例用固定 5 档，格子按相对占比落到对应档
        switch level {
        case 0: .blue.opacity(0.16)
        case 1: .blue.opacity(0.34)
        case 2: .blue.opacity(0.55)
        case 3: .blue.opacity(0.78)
        default: .blue
        }
    }

    /// 返回按周分组的日期数组（周日为每周起点），空位为 nil。
    private func buildWeeks(year: Int) -> [[String?]] {
        let calendar = Calendar(identifier: .gregorian)
        guard let first = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
            let last = calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1))
        else { return [] }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        var weeks: [[String?]] = []
        var current: [String?] = Array(repeating: nil, count: 7)
        var date = first
        while date < last {
            let weekday = calendar.component(.weekday, from: date) - 1
            current[weekday] = formatter.string(from: date)
            if weekday == 6 {
                weeks.append(current)
                current = Array(repeating: nil, count: 7)
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { break }
            date = next
        }
        if current.contains(where: { $0 != nil }) { weeks.append(current) }
        return weeks
    }

    private func loadDay(_ date: String) async {
        isLoadingDay = true
        dayError = nil
        dayStats = nil
        defer { isLoadingDay = false }
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return }
        do {
            dayStats = try await client.dailyStats(month: parts[1], day: parts[2], year: parts[0])
        } catch {
            dayError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func dayDrillSection(_ date: String) -> some View {
        Section {
            if isLoadingDay {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在加载当日统计…").zmFont(.caption).foregroundStyle(.secondary)
                }
            } else if let dayError {
                Text(dayError).zmFont(.caption).foregroundStyle(.red)
            } else if let day = dayStats {
                LabeledContent("观看次数", value: "\(day.totalCount)")
                LabeledContent("观看时长", value: durationText(day.totalWatchSeconds))
                LabeledContent("视频数", value: "\(day.totalVideos)")
                LabeledContent("独立 UP 主", value: "\(day.uniqueAuthors)")
                LabeledContent("完播视频", value: "\(day.completedVideos)")
                if !day.typeCounts.isEmpty {
                    LabeledContent(
                        "分区",
                        value: day.typeCounts
                            .sorted { $0.value > $1.value }
                            .prefix(3)
                            .map { "\($0.key) \($0.value)" }
                            .joined(separator: " · "))
                }
                if !day.tagDistribution.isEmpty {
                    LabeledContent(
                        "高频标签",
                        value: day.tagDistribution
                            .sorted { $0.value > $1.value }
                            .prefix(4)
                            .map { "\($0.key) \($0.value)" }
                            .joined(separator: " · "))
                }
                ForEach(day.insights.prefix(3), id: \.self) { insight in
                    Text(insight)
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("\(date) 当日下钻")
        }
    }

    private func overviewSection(_ stats: BiliViewingStats) -> some View {
        let hours = Double(stats.totalWatchTime) / 3600
        return Section {
            LabeledContent("总观看时长", value: String(format: "%.1f 小时", hours))
            LabeledContent("视频总数", value: "\(stats.totalVideos)")
            LabeledContent("日均观看", value: String(format: "%.1f 分钟", stats.avgWatchTimePerDay / 60))
            LabeledContent("高峰日", value: stats.peakDay.isEmpty ? "—" : "\(stats.peakDay)（\(stats.peakDayCount) 次）")

            if !stats.timeDistribution.isEmpty {
                chartSection("时段分布", data: sortedPairs(stats.timeDistribution))
            }
            if !stats.weekdayDistribution.isEmpty {
                chartSection("星期分布", data: sortedPairs(stats.weekdayDistribution))
            }
        } header: {
            Text("年度概览")
        }
    }

    private func chartSection(_ title: String, data: [(String, Int)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .zmFont(.caption, weight: .medium)
                .foregroundStyle(.secondary)
            Chart(data, id: \.0) { item in
                BarMark(
                    x: .value("分组", item.0),
                    y: .value("次数", item.1)
                )
                .foregroundStyle(.blue)
            }
            .frame(height: 90)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 8)) { _ in
                    AxisValueLabel().font(.caption2)
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                    AxisValueLabel().font(.caption2)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func sortedPairs(_ dict: [String: Int]) -> [(String, Int)] {
        dict.sorted { $0.key < $1.key }
    }

    private func durationText(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) 秒" }
        if seconds < 3600 { return "\(seconds / 60) 分钟" }
        return String(format: "%.1f 小时", Double(seconds) / 3600)
    }
}
