import SwiftUI
import ZhongmiaoCore

/// 演出点位与场馆概览。原生侧聚合展示 `/api/map/points` 与 `/api/venues`，
/// 底图渲染交由幕间网页版（使用用户配置的合规地图源）承载，避免内嵌地图密钥。
struct MujianPlacesView: View {

    let service: ServiceDefinition
    let baseURL: URL
    let token: String

    @State private var points: [MujianMapPoint] = []
    @State private var venues: [MujianVenue] = []
    @State private var cityFilter = "全部"
    @State private var query = ""
    @State private var isLoading = false
    @State private var error: String?

    private var cities: [String] {
        let set = Set(
            points.compactMap { $0.city?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty })
        return ["全部"] + set.sorted()
    }

    private var filteredPoints: [MujianMapPoint] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return points.filter { point in
            if cityFilter != "全部", point.city != cityFilter { return false }
            guard !keyword.isEmpty else { return true }
            return [point.name, point.city, point.address, point.categoryName, point.dateText]
                .compactMap { $0 }
                .joined(separator: " ")
                .lowercased()
                .contains(keyword)
        }
    }

    private var clusters: [PlaceCluster] {
        var groups: [String: [MujianMapPoint]] = [:]
        for point in filteredPoints {
            let key = point.coordinateKey ?? "addr:\(point.city ?? ""):\(point.address ?? point.name)"
            groups[key, default: []].append(point)
        }
        return groups.map { key, items in
            PlaceCluster(
                id: key,
                title: items.first?.address ?? items.first?.name ?? "未填写地点",
                city: items.first?.city,
                coordinate: items.first?.coordinateLabel,
                points: items.sorted { ($0.dateText ?? "") > ($1.dateText ?? "") }
            )
        }
        .sorted { lhs, rhs in
            if lhs.city != rhs.city { return (lhs.city ?? "") < (rhs.city ?? "") }
            return lhs.points.count != rhs.points.count
                ? lhs.points.count > rhs.points.count
                : lhs.title < rhs.title
        }
    }

    private var duplicateVenues: [MujianVenue] {
        venues.filter { ($0.dupGroup ?? 0) > 0 }
            .sorted { ($0.recordCount ?? 0) > ($1.recordCount ?? 0) }
    }

    var body: some View {
        List {
            if let error {
                Section {
                    Text(error).zmFont(.caption).foregroundStyle(.red)
                }
            }

            Section {
                NavigationLink {
                    ServiceScreen(service: service, initialURL: baseURL)
                } label: {
                    Label("在网页版打开演出地图", systemImage: "map")
                }
            } footer: {
                Text("共 \(points.count) 个带坐标的演出点位，按地点聚合展示。底图与坐标纠偏可在网页版地图中设置。")
            }

            if !filteredPoints.isEmpty || !query.isEmpty {
                Section {
                    TextField("搜索地点、剧名或日期", text: $query)
                        .zmPlainTextInput()
                    Picker("城市", selection: $cityFilter) {
                        ForEach(cities, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.menu)
                }
            }

            if clusters.isEmpty && !isLoading {
                Section {
                    EmptyStateView(
                        symbol: "mappin.and.ellipse",
                        title: "暂无可定位的演出",
                        message: points.isEmpty
                            ? "为演出填写地址并解析坐标后，点位会出现在这里。"
                            : "没有匹配当前筛选条件的点位。"
                    )
                }
            }

            ForEach(clusters) { cluster in
                Section {
                    DisclosureGroup {
                        ForEach(cluster.points) { point in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(point.name).zmFont(.subheadline, weight: .medium)
                                    if let rating = point.rating, rating > 0 {
                                        CapsuleTag(text: "\(rating) 分", tint: .orange)
                                    }
                                }
                                if let date = point.dateText, !date.isEmpty {
                                    Text(date).zmFont(.caption2).foregroundStyle(.secondary)
                                }
                                if let category = point.categoryName, !category.isEmpty {
                                    Text(category).zmFont(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(cluster.title).zmFont(.subheadline, weight: .medium)
                                Spacer(minLength: 4)
                                Text("\(cluster.points.count) 场")
                                    .zmFont(.caption2, monospacedDigit: true)
                                    .foregroundStyle(.secondary)
                            }
                            HStack(spacing: 8) {
                                if let city = cluster.city, !city.isEmpty {
                                    Text(city).zmFont(.caption).foregroundStyle(.secondary)
                                }
                                if let coordinate = cluster.coordinate {
                                    Text(coordinate)
                                        .zmFont(.caption2, design: .monospaced)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                }
            }

            if !duplicateVenues.isEmpty {
                Section {
                    ForEach(duplicateVenues) { venue in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(venue.name).zmFont(.subheadline)
                                if let aliases = venue.aliases, !aliases.isEmpty {
                                    Text(aliases.joined(separator: "、"))
                                        .zmFont(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if let count = venue.recordCount, count > 0 {
                                Text("\(count) 场")
                                    .zmFont(.caption2, monospacedDigit: true)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("疑似重复场馆")
                } footer: {
                    Text("可在「主数据合并」中把重复场馆并入规范场馆。")
                }
            }
        }
        .navigationTitle("演出点位")
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await load() }
        .refreshable { await load() }
        .overlay {
            if isLoading && points.isEmpty && venues.isEmpty {
                ProgressView()
            }
        }
    }

    private func load() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        let client = MujianClient(baseURL: baseURL, token: token)
        async let pointList = client.mapPoints()
        async let venueList = client.venues()
        do {
            points = try await pointList
            venues = try await venueList
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}

private struct PlaceCluster: Identifiable, Sendable {
    let id: String
    let title: String
    let city: String?
    let coordinate: String?
    let points: [MujianMapPoint]
}
