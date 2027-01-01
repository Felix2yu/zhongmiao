import Charts
import SwiftUI
import ZhongmiaoCore

/// 流霞：历史归档检索、统计与城市对比、导出。
struct LiuxiaArchiveView: View {

    let baseURL: URL

    @State private var city = ""
    @State private var eventType = ""
    @State private var startDate = Calendar.current.date(byAdding: .year, value: -1, to: .now) ?? .now
    @State private var endDate = Date.now
    @State private var tab = 0

    @State private var records: [LiuxiaArchiveRecord] = []
    @State private var stats: LiuxiaStatistics?
    @State private var comparison: [LiuxiaCityComparison] = []
    @State private var cities: [String] = []
    @State private var isLoading = true
    @State private var error: String?
    @State private var exportURL: URL?

    private let client: LiuxiaClient
    private let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    init(baseURL: URL) {
        self.baseURL = baseURL
        self.client = LiuxiaClient(baseURL: baseURL)
    }

    var body: some View {
        List {
            Section {
                Picker("城市", selection: $city) {
                    Text("全部城市").tag("")
                    ForEach(cities, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                Picker("类型", selection: $eventType) {
                    Text("全部").tag("")
                    Text("朝霞").tag("morning")
                    Text("晚霞").tag("evening")
                }
                .pickerStyle(.segmented)
                DatePicker("起始日期", selection: $startDate, displayedComponents: .date)
                DatePicker("结束日期", selection: $endDate, displayedComponents: .date)
                Picker("视图", selection: $tab) {
                    Text("历史").tag(0)
                    Text("统计").tag(1)
                    Text("城市对比").tag(2)
                }
                .pickerStyle(.segmented)
            }

            if let error {
                Section {
                    Text(error).zmFont(.caption).foregroundStyle(.red)
                }
            }

            if isLoading {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在加载归档…").zmFont(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                switch tab {
                case 0: recordsSection
                case 1: statsSection
                default: comparisonSection
                }
            }
        }
        .navigationTitle("历史归档与对比")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            if let loaded = try? await client.cities() { cities = loaded }
            await load()
        }
        .onChange(of: city) { _, _ in Task { await load() } }
        .onChange(of: eventType) { _, _ in Task { await load() } }
        .onChange(of: startDate) { _, _ in Task { await load() } }
        .onChange(of: endDate) { _, _ in Task { await load() } }
    }

    private var recordsSection: some View {
        Section {
            if records.isEmpty {
                Text("所选条件下没有归档记录。").zmFont(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(records.reversed()) { record in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(record.date ?? "—")
                                .zmFont(.subheadline, weight: .medium, monospacedDigit: true)
                            if let time = record.time {
                                Text(time).zmFont(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            CapsuleTag(text: record.eventTitle, tint: record.eventType == "morning" ? .orange : .pink)
                        }
                        HStack(spacing: 10) {
                            if let city = record.city, !city.isEmpty { Text(city) }
                            if let score = record.score {
                                Text(String(format: "评分 %.0f", score))
                            }
                            if let aod = record.aod {
                                Text(String(format: "AOD %.2f", aod))
                            }
                            if let grade = record.grade, !grade.isEmpty { Text(grade) }
                            if let clarity = record.clarity, !clarity.isEmpty { Text(clarity) }
                        }
                        .zmFont(.caption2)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }

            Button {
                Task { await exportCSV() }
            } label: {
                Label("导出当前筛选为 CSV", systemImage: "square.and.arrow.up")
            }
            if let exportURL {
                ShareLink(item: exportURL) {
                    Label("分享或保存 \(exportURL.lastPathComponent)", systemImage: "doc.text")
                }
            }
        } header: {
            Text("历史记录 · \(records.count) 条")
        }
    }

    private var statsSection: some View {
        Section {
            LabeledContent("总记录数", value: "\(stats?.totalRecords ?? 0)")
            if let monthly = stats?.monthly, !monthly.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("月度数量").zmFont(.caption, weight: .medium).foregroundStyle(.secondary)
                    Chart(monthly) { item in
                        BarMark(
                            x: .value("月份", item.month),
                            y: .value("条数", item.count ?? 0)
                        )
                        .foregroundStyle(.orange)
                    }
                    .frame(height: 110)
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                            AxisValueLabel().font(.caption2)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            ForEach(stats?.models ?? []) { model in
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.model).zmFont(.caption, weight: .medium)
                    Text([
                        model.eventType.map { $0 == "morning" ? "朝霞" : "晚霞" },
                        model.count.map { "\($0) 条" },
                        model.avgAOD.map { String(format: "平均 AOD %.2f", $0) },
                        model.avgScore.map { String(format: "平均评分 %.0f", $0) }
                    ].compactMap { $0 }.joined(separator: " · "))
                        .zmFont(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("统计")
        }
    }

    private var comparisonSection: some View {
        Section {
            if comparison.isEmpty {
                Text("没有可对比的城市数据。").zmFont(.caption).foregroundStyle(.secondary)
            } else {
                let ranked = comparison.sorted { ($0.avgScore ?? $0.avgAOD ?? 0) > ($1.avgScore ?? $1.avgAOD ?? 0) }
                Chart(ranked.prefix(12)) { item in
                    BarMark(
                        x: .value("均值", item.avgScore ?? item.avgAOD ?? 0),
                        y: .value("城市", item.city)
                    )
                    .foregroundStyle(.orange)
                }
                .frame(height: CGFloat(min(ranked.count, 12) * 28 + 20))
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisValueLabel().font(.caption2)
                    }
                }
                ForEach(ranked) { item in
                    HStack {
                        Text(item.city).zmFont(.caption, weight: .medium)
                        Spacer()
                        Text([
                            item.count.map { "\($0) 条" },
                            item.avgScore.map { String(format: "评分 %.0f", $0) },
                            item.avgAOD.map { String(format: "AOD %.2f", $0) }
                        ].compactMap { $0 }.joined(separator: " · "))
                            .zmFont(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("城市对比")
        } footer: {
            Text("按平均评分（无评分时按平均 AOD）降序排列。")
        }
    }

    private func load() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        let start = dateFormatter.string(from: startDate)
        let end = dateFormatter.string(from: endDate)
        do {
            async let list = client.archiveRecords(city: city, eventType: eventType, start: start, end: end)
            async let stat = client.statistics(city: city, eventType: eventType, start: start, end: end)
            async let comp = client.cityComparison(eventType: eventType, start: start, end: end)
            records = try await list
            stats = try? await stat
            comparison = (try? await comp) ?? []
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func exportCSV() async {
        error = nil
        do {
            let data = try await client.exportData(
                format: "csv",
                city: city,
                eventType: eventType,
                start: dateFormatter.string(from: startDate),
                end: dateFormatter.string(from: endDate)
            )
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("liuxia_data.csv")
            try data.write(to: url, options: .atomic)
            exportURL = url
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}
