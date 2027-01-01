import Foundation
import ZhongmiaoCore

struct MujianClient: Sendable {

    private let http: IntegrationHTTP

    init(baseURL: URL, token: String) {
        self.http = IntegrationHTTP(baseURL: baseURL, basePath: "/api", token: token)
    }

    func dashboard() async throws -> MujianDashboard {
        try await decode("/dashboard", label: "幕间看板")
    }

    /// 某月的日历事件。
    func calendar(year: Int, month: Int) async throws -> [MujianCalendarEvent] {
        try await decode(
            "/calendar",
            query: [
                URLQueryItem(name: "year", value: String(year)),
                URLQueryItem(name: "month", value: String(month))
            ],
            label: "幕间日历"
        )
    }

    /// 年度观演报告。
    func yearlyReport(year: Int) async throws -> MujianYearlyReport {
        try await decode(
            "/analytics/yearly",
            query: [URLQueryItem(name: "year", value: String(year))],
            label: "幕间年度报告"
        )
    }

    /// 演出列表。`query` 走服务端过滤，分页用 limit/offset。
    func records(query: String = "", limit: Int = 30, offset: Int = 0) async throws -> MujianRecordList {
        var items = [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset))
        ]
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            items.append(URLQueryItem(name: "q", value: trimmed))
        }
        return try await decode("/records", query: items, label: "幕间演出列表")
    }

    func record(id: String) async throws -> MujianRecord {
        try await decode("/records/\(id)", label: "幕间演出详情")
    }

    /// 全量记录。用于离线镜像——列表接口只分页，离线时没有“下一页”可翻。
    /// 返回的是完整记录（评分、演员、备注都在），离线详情无需再请求。
    func allRecords() async throws -> [MujianRecord] {
        let data = try await http.data("/records/all", timeout: 30)
        return try decodeRecordLike(data, label: "幕间全部记录")
    }

    /// 只改「已观看」。
    ///
    /// 服务端的 `PUT /records/{id}` 虽然注释写着「部分更新」，实际只对 `date` 生效：
    /// 没带的字段会被写成零值（实测只发 `{"watched":true}` 会把剧目名、座位、分类全清空）。
    /// 所以这里先取原始 JSON，只改 `watched` 再整份回写，未识别的字段也一并保留。
    func setWatched(id: String, watched: Bool) async throws -> MujianRecord {
        try await update(id: id, watched: watched, label: "幕间更新观看状态")
    }

    /// 读—改—写一组可离线修改的字段（观看状态、评分）。
    ///
    /// 离线草稿补发也走这里：先拿服务端最新对象，只覆盖草稿里的字段，
    /// 其余字段（包括客户端不认识的新字段）原样回写。
    func update(
        id: String,
        watched: Bool? = nil,
        rating: Int? = nil,
        label: String = "幕间更新演出"
    ) async throws -> MujianRecord {
        var object = try await rawRecord(id: id)
        if let watched { object["watched"] = watched }
        if let rating { object["rating"] = rating }
        return try await put(id: id, object: object, label: label)
    }

    /// 编辑一场演出。同样走读—改—写，只覆盖表单里改过的字段。
    func update(id: String, draft: MujianRecordDraft) async throws -> MujianRecord {
        var object = try await rawRecord(id: id)
        object["name"] = draft.name
        object["date"] = draft.dateUnix
        object["city"] = draft.city
        object["address"] = draft.venue
        object["seat"] = draft.seat
        object["remark"] = draft.remark
        object["categoryNames"] = draft.categoryNames
        object["duration"] = draft.duration
        object["rating"] = draft.rating
        object["price"] = draft.price ?? NSNull()
        return try await put(id: id, object: object, label: "幕间编辑演出")
    }

    private func rawRecord(id: String) async throws -> [String: Any] {
        let raw = try await http.data("/records/\(id)")
        guard let object = try JSONSerialization.jsonObject(with: raw) as? [String: Any] else {
            throw IntegrationAPIError.decoding("幕间演出详情不是 JSON 对象")
        }
        return object
    }

    private func put(id: String, object: [String: Any], label: String) async throws -> MujianRecord {
        let body = try JSONSerialization.data(withJSONObject: object)
        let data = try await http.data("/records/\(id)", method: "PUT", body: body)
        return try decodeRecord(data, label: label)
    }

    /// 录入一场演出。`date` 用 unix 秒，服务端要求 name 与 date 至少有一个。
    func create(_ draft: MujianRecordDraft) async throws -> MujianRecord {
        var payload: [String: Any] = ["name": draft.name, "date": draft.dateUnix]
        if !draft.city.isEmpty { payload["city"] = draft.city }
        if !draft.venue.isEmpty { payload["address"] = draft.venue }
        if !draft.seat.isEmpty { payload["seat"] = draft.seat }
        if !draft.remark.isEmpty { payload["remark"] = draft.remark }
        if !draft.categoryNames.isEmpty { payload["categoryNames"] = draft.categoryNames }
        if draft.duration > 0 { payload["duration"] = draft.duration }
        if draft.rating > 0 { payload["rating"] = draft.rating }
        if let price = draft.price { payload["price"] = price }

        let body = try JSONSerialization.data(withJSONObject: payload)
        let data = try await http.data("/records", method: "POST", body: body)
        return try decodeRecord(data, label: "幕间录入演出")
    }

    func categories() async throws -> [MujianCategory] {
        try await decode("/categories", label: "幕间剧种")
    }

    // MARK: - 照片

    func photos(recordID: String) async throws -> [MujianPhoto] {
        let list: MujianPhotoList = try await decode("/records/\(recordID)/photos", label: "幕间记录照片")
        return list.photos
    }

    /// 先上传图片拿存储 key，再把它关联到记录上。
    func uploadImage(_ data: Data) async throws -> MujianUploadResult {
        let raw = try await http.multipart(
            "/upload",
            fileField: "file",
            fileName: "photo.jpg",
            mimeType: "image/jpeg",
            fileData: data
        )
        do {
            return try JSONDecoder().decode(MujianUploadResult.self, from: raw)
        } catch {
            throw IntegrationAPIError.decoding("幕间上传图片：\(error.localizedDescription)")
        }
    }

    func addPhoto(recordID: String, key: String) async throws -> MujianPhoto {
        let body = try JSONSerialization.data(withJSONObject: ["key": key])
        let data = try await http.data("/records/\(recordID)/photos", method: "POST", body: body)
        return try decodeRecordLike(data, label: "幕间关联照片")
    }

    func deletePhoto(recordID: String, photoID: String) async throws {
        try await http.send("/records/\(recordID)/photos/\(photoID)", method: "DELETE")
    }

    /// 按给定顺序重排记录照片，`ids` 为完整顺序列表。
    func reorderPhotos(recordID: String, ids: [String]) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["ids": ids])
        try await http.send("/records/\(recordID)/photos/reorder", method: "POST", body: body)
    }

    // MARK: - 剧种与演员

    func dramas() async throws -> [MujianDrama] {
        try await decode("/dramas", label: "幕间剧种列表")
    }

    func createDrama(name: String) async throws -> MujianDrama {
        let body = try JSONSerialization.data(withJSONObject: [
            "name": name,
            "aliases": [],
            "categoryNames": [],
            "remark": ""
        ])
        let data = try await http.data("/dramas", method: "POST", body: body)
        return try decodeRecordLike(data, label: "幕间新建剧种")
    }

    func deleteDrama(id: String) async throws {
        try await http.send("/dramas/\(id)", method: "DELETE")
    }

    func artists() async throws -> [MujianArtist] {
        try await decode("/artists", label: "幕间演员列表")
    }

    func createArtist(name: String) async throws -> MujianArtist {
        let body = try JSONSerialization.data(withJSONObject: [
            "name": name,
            "aliases": [],
            "remark": "",
            "cover": "",
            "coverFile": "",
            "coverThumb": "",
            "bio": ""
        ])
        let data = try await http.data("/artists", method: "POST", body: body)
        return try decodeRecordLike(data, label: "幕间新建演员")
    }

    func deleteArtist(id: String) async throws {
        try await http.send("/artists/\(id)", method: "DELETE")
    }

    // MARK: - 场馆

    func venues() async throws -> [MujianVenue] {
        try await decode("/venues", label: "幕间场馆列表")
    }

    func createVenue(name: String, city: String, lat: Double, lng: Double) async throws -> MujianVenue {
        let body = try JSONSerialization.data(withJSONObject: [
            "name": name,
            "city": city,
            "lat": lat,
            "lng": lng
        ])
        let data = try await http.data("/venues", method: "POST", body: body)
        return try decodeRecordLike(data, label: "幕间新建场馆")
    }

    /// 改名会同步改写引用旧场馆名的演出地址。
    func updateVenue(id: String, name: String, city: String, lat: Double, lng: Double) async throws -> MujianVenue {
        let body = try JSONSerialization.data(withJSONObject: [
            "name": name,
            "city": city,
            "lat": lat,
            "lng": lng
        ])
        let data = try await http.data("/venues/\(id)", method: "PUT", body: body)
        return try decodeRecordLike(data, label: "幕间编辑场馆")
    }

    func deleteVenue(id: String) async throws {
        try await http.send("/venues/\(id)", method: "DELETE")
    }

    // MARK: - 地图与主数据合并

    /// 地图页的轻量点位数据（仅含带坐标的演出）。
    func mapPoints() async throws -> [MujianMapPoint] {
        try await decode("/map/points", label: "幕间地图点位")
    }

    /// 合并前先取影响面预览；服务端 `dry_run` 默认 true，这里显式带上。
    func mergePreview(
        kind: MujianMergeKind,
        sourceID: String,
        targetID: String
    ) async throws -> MujianMergePreview {
        let body = try JSONSerialization.data(withJSONObject: [
            "source_id": sourceID,
            "target_id": targetID,
            "dry_run": true
        ])
        struct Response: Decodable { var preview: MujianMergePreview }
        return try await http.decoded(
            Response.self,
            "/\(kind.path)/merge",
            method: "POST",
            body: body
        ).preview
    }

    func mergeExecute(
        kind: MujianMergeKind,
        sourceID: String,
        targetID: String
    ) async throws {
        let body = try JSONSerialization.data(withJSONObject: [
            "source_id": sourceID,
            "target_id": targetID,
            "dry_run": false
        ])
        try await http.send("/\(kind.path)/merge", method: "POST", body: body)
    }

    func mergeVenuesPreview(targetID: String, sourceIDs: [String]) async throws -> MujianMergePreview {
        let body = try JSONSerialization.data(withJSONObject: [
            "target_id": targetID,
            "source_ids": sourceIDs,
            "dry_run": true
        ])
        struct Response: Decodable { var preview: MujianMergePreview }
        return try await http.decoded(
            Response.self,
            "/venues/merge",
            method: "POST",
            body: body
        ).preview
    }

    @discardableResult
    func mergeVenuesApply(targetID: String, sourceIDs: [String]) async throws -> Int {
        let body = try JSONSerialization.data(withJSONObject: [
            "target_id": targetID,
            "source_ids": sourceIDs,
            "dry_run": false
        ])
        let data = try await http.data("/venues/merge", method: "POST", body: body)
        struct Response: Decodable {
            var recordsRewritten: Int?

            enum CodingKeys: String, CodingKey {
                case recordsRewritten = "records_rewritten"
            }
        }
        do {
            let response = try JSONDecoder().decode(Response.self, from: data)
            return response.recordsRewritten ?? 0
        } catch {
            throw IntegrationAPIError.decoding("幕间场馆合并：\(error.localizedDescription)")
        }
    }

    // MARK: - 解码

    /// 批量删除演出记录，返回实际删除数量。
    func batchDeleteRecords(ids: [String]) async throws -> Int {
        let body = try JSONSerialization.data(withJSONObject: ["ids": ids])
        let data = try await http.data("/records/batch/delete", method: "POST", body: body)
        struct Response: Decodable { var deleted: Int }
        do {
            return try JSONDecoder().decode(Response.self, from: data).deleted
        } catch {
            throw IntegrationAPIError.decoding("幕间批量删除：\(error.localizedDescription)")
        }
    }

    private func decode<T: Decodable>(
        _ path: String,
        query: [URLQueryItem] = [],
        label: String
    ) async throws -> T {
        let data = try await http.data(path, query: query)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("\(label)：\(error.localizedDescription)")
        }
    }

    private func decodeRecord(_ data: Data, label: String) throws -> MujianRecord {
        do {
            return try JSONDecoder().decode(MujianRecord.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("\(label)：\(error.localizedDescription)")
        }
    }

    private func decodeRecordLike<T: Decodable>(_ data: Data, label: String) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("\(label)：\(error.localizedDescription)")
        }
    }
}

/// 录入表单的本地状态。只放服务端认得的字段。
struct MujianRecordDraft: Equatable, Sendable {
    var name: String = ""
    var date: Date = .now
    var city: String = ""
    var venue: String = ""
    var seat: String = ""
    var remark: String = ""
    var categoryNames: [String] = []
    var duration: Int = 0
    var rating: Int = 0
    var price: Double?

    init() {}

    init(record: MujianRecord) {
        name = record.name
        date = record.startsAt ?? .now
        city = record.city ?? ""
        venue = record.address ?? ""
        seat = record.seat ?? ""
        remark = record.remark ?? ""
        categoryNames = record.categoryNames ?? []
        duration = record.duration ?? 0
        rating = record.rating ?? 0
        price = record.price
    }

    var dateUnix: Int64 { Int64(date.timeIntervalSince1970) }

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
