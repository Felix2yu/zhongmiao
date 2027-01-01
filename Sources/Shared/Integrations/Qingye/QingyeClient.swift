import Foundation
import ZhongmiaoCore

struct QingyeClient: Sendable {

    private let http: IntegrationHTTP

    init(baseURL: URL) {
        self.http = IntegrationHTTP(baseURL: baseURL, basePath: "/api")
    }

    func rooms() async throws -> [QingyeRoom] {
        try await get("/rooms")
    }

    func plants() async throws -> [QingyePlant] {
        try await get("/plants")
    }

    func upcomingTasks(days: Int = 14) async throws -> [QingyeTask] {
        try await get("/tasks/upcoming", query: [URLQueryItem(name: "days", value: String(days))])
    }

    /// 任务列表。`includeDone` 为真时连同已停用的任务一起返回，
    /// 用来在原生端看完整历史，而不是只取未来 14 天。
    func tasks(includeDone: Bool = false, plantID: Int? = nil) async throws -> [QingyeTask] {
        var query = [URLQueryItem(name: "includeDone", value: includeDone ? "true" : "false")]
        if let plantID { query.append(URLQueryItem(name: "plantId", value: String(plantID))) }
        return try await get("/tasks", query: query)
    }

    /// 养护日志。带 `plantID` 时服务端返回该植物的全部记录并忽略 limit。
    func careLogs(limit: Int = 30, plantID: Int? = nil) async throws -> [QingyeCareLog] {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let plantID { query.append(URLQueryItem(name: "plantId", value: String(plantID))) }
        return try await get("/care-logs", query: query)
    }

    func completeTask(id: Int, note: String) async throws -> QingyeTask {
        let body = try JSONEncoder().encode(NoteBody(note: note))
        return try await post("/tasks/\(id)/done", body: body)
    }

    func postponeTask(id: Int, days: Int, note: String) async throws -> QingyeTask {
        let body = try JSONEncoder().encode(PostponeBody(days: days, note: note))
        return try await post("/tasks/\(id)/postpone", body: body)
    }

    func addCareLog(
        plantID: Int,
        type: String,
        title: String,
        note: String,
        at: Date
    ) async throws -> QingyeCareLog {
        let body = try JSONEncoder().encode(
            CareLogBody(
                plantId: plantID,
                type: type,
                title: title,
                note: note,
                at: QingyeDate.string(from: at)
            )
        )
        return try await post("/care-logs", body: body)
    }

    private struct CareLogBody: Encodable {
        let plantId: Int
        let type: String
        let title: String
        let note: String
        let at: String
    }

    /// 新建植物。字段名与后端 plantBody 一一对应。
    func createPlant(_ draft: QingyePlantDraft) async throws -> QingyePlant {
        try await post("/plants", body: try plantBody(draft))
    }

    /// 编辑植物。服务端是整行覆盖，photo / attributes 必须原样带回，否则会被清空。
    func updatePlant(id: Int, draft: QingyePlantDraft) async throws -> QingyePlant {
        try await put("/plants/\(id)", body: try plantBody(draft))
    }

    func deletePlant(id: Int) async throws {
        try await http.send("/plants/\(id)", method: "DELETE")
    }

    /// 上传/替换植物头像，multipart 字段为 `image`。
    func uploadPlantPhoto(id: Int, imageData: Data) async throws -> QingyePlant {
        let data = try await http.multipart(
            "/plants/\(id)/photo",
            fileField: "image",
            fileName: "photo.jpg",
            mimeType: "image/jpeg",
            fileData: imageData
        )
        return try decode(try IntegrationEnvelope.unwrapCode(data), path: "/plants/\(id)/photo")
    }

    // MARK: - 房间

    func createRoom(name: String, isOutdoor: Bool, sort: Int, icon: String) async throws -> QingyeRoom {
        try await post("/rooms", body: try roomBody(name: name, isOutdoor: isOutdoor, sort: sort, icon: icon))
    }

    func updateRoom(id: Int, name: String, isOutdoor: Bool, sort: Int, icon: String) async throws -> QingyeRoom {
        try await put("/rooms/\(id)", body: try roomBody(name: name, isOutdoor: isOutdoor, sort: sort, icon: icon))
    }

    func deleteRoom(id: Int) async throws {
        try await http.send("/rooms/\(id)", method: "DELETE")
    }

    private func roomBody(name: String, isOutdoor: Bool, sort: Int, icon: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "name": name,
            "sort": sort,
            "isOutdoor": isOutdoor,
            "icon": icon
        ])
    }

    // MARK: - 养护照片

    func diaries(page: Int = 1, pageSize: Int = 30, plantID: Int? = nil) async throws -> QingyeDiaryPage {
        var query = [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "pageSize", value: String(pageSize))
        ]
        if let plantID { query.append(URLQueryItem(name: "plantId", value: String(plantID))) }
        return try await get("/diaries", query: query)
    }

    /// 上传一张养护照片。后端是 multipart，一次只收一张图。
    func uploadDiary(
        plantID: Int,
        imageData: Data,
        caption: String,
        takenAt: Date
    ) async throws -> QingyeDiary {
        let data = try await http.multipart(
            "/diaries",
            fields: [
                "plantId": String(plantID),
                "caption": caption,
                "takenAt": QingyeDate.string(from: takenAt)
            ],
            fileField: "image",
            fileName: "photo.jpg",
            mimeType: "image/jpeg",
            fileData: imageData
        )
        return try decode(try IntegrationEnvelope.unwrapCode(data), path: "/diaries")
    }

    func deleteDiary(id: Int) async throws {
        try await http.send("/diaries/\(id)", method: "DELETE")
    }

    private func plantBody(_ draft: QingyePlantDraft) throws -> Data {
        struct Body: Encodable {
            let name: String
            let species: String
            let photo: String
            let roomId: Int
            let note: String
            let location: String
            let lightReq: String
            let acquiredDate: String
            let attributes: String
        }
        return try JSONEncoder().encode(
            Body(
                name: draft.name,
                species: draft.species,
                photo: draft.photo,
                roomId: draft.roomID,
                note: draft.note,
                location: draft.location,
                lightReq: draft.lightRequirement,
                acquiredDate: draft.acquiredDate,
                attributes: draft.attributes
            )
        )
    }

    /// 单株植物的完整档案。
    func plant(id: Int) async throws -> QingyePlant {
        try await get("/plants/\(id)")
    }

    /// 养护指南：植物库匹配不到时返回 nil。
    func careGuide(plantID: Int) async throws -> QingyeCareGuide? {
        let guide: QingyeCareGuide = try await get("/plants/\(plantID)/care-guide")
        return guide.found ? guide : nil
    }

    private struct NoteBody: Encodable {
        let note: String
    }
    private struct PostponeBody: Encodable {
        let days: Int
        let note: String
    }

    // MARK: - 设置

    func settings() async throws -> QingyeSettings {
        try await get("/settings")
    }

    /// 只更新工作日，偏好由服务端保持原值。
    func updateWorkdays(_ days: [Int]) async throws -> QingyeSettings {
        let body = try JSONSerialization.data(withJSONObject: ["workdays": days.sorted()])
        return try await put("/settings", body: body)
    }

    func saveNotifyURL(_ url: String) async throws -> QingyeSettings {
        let body = try JSONSerialization.data(withJSONObject: ["url": url])
        return try await put("/settings/notify", body: body)
    }

    func saveDigestHour(_ hour: Int) async throws -> QingyeSettings {
        let body = try JSONSerialization.data(withJSONObject: ["hour": hour])
        return try await put("/settings/digest-hour", body: body)
    }

    func testNotification() async throws -> String {
        let data = try await http.data("/notify/test", method: "POST", body: Data("{}".utf8))
        let payload = try IntegrationEnvelope.unwrapCode(data)
        if let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
           let message = object["message"] as? String,
           !message.isEmpty {
            return message
        }
        return "测试通知已发送"
    }

    // MARK: - 天气与养护策略

    /// 当前天气与策略状态。未配置 QWEATHER_KEY 时 `available` 为 false。
    func weatherCurrent() async throws -> QingyeWeatherResponse {
        try await get("/weather/current")
    }

    /// 天气触发的策略调整日志，按时间倒序。
    func weatherLogs(limit: Int = 20) async throws -> [QingyeWeatherLog] {
        let data = try await http.data("/weather/logs", query: [
            URLQueryItem(name: "limit", value: String(limit))
        ])
        let payload = try IntegrationEnvelope.unwrapCode(data)
        if payload == Data("null".utf8) { return [] }
        do {
            return try QingyeDate.decoder.decode([QingyeWeatherLog].self, from: payload)
        } catch {
            throw IntegrationAPIError.decoding("青野天气日志：\(error.localizedDescription)")
        }
    }

    /// 手动触发一次天气策略调整。未配置 key 或未启用策略时返回服务端错误文案。
    @discardableResult
    func weatherRefresh() async throws -> QingyeWeatherNow? {
        let data = try await http.data("/weather/refresh", method: "POST", body: Data("{}".utf8))
        let payload = try IntegrationEnvelope.unwrapCode(data)
        if payload == Data("null".utf8) { return nil }
        do {
            return try QingyeDate.decoder.decode(QingyeWeatherNow.self, from: payload)
        } catch {
            throw IntegrationAPIError.decoding("青野天气刷新：\(error.localizedDescription)")
        }
    }

    /// 上传 CSV 并预览解析结果（后端要求 multipart/form-data）。
    func importPreview(kind: String, csvText: String, filename: String = "import.csv") async throws -> QingyeImportPreview {
        let boundary = "ZhongmiaoBoundary-\(UUID().uuidString)"
        var body = Data()
        func appendLine(_ text: String) { body.append(Data("--\(boundary)\(text)\r\n".utf8)) }
        appendLine("\r\nContent-Disposition: form-data; name=\"kind\"\r\n")
        body.append(Data("\(kind)\r\n".utf8))
        appendLine("\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: text/csv\r\n")
        body.append(Data(csvText.utf8))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let data = try await http.data(
            "/import/preview",
            method: "POST",
            body: body,
            contentType: "multipart/form-data; boundary=\(boundary)",
            timeout: 60
        )
        return try decode(data, path: "/import/preview")
    }

    /// 按预览行号确认导入。accepted 为空表示全部有效行。
    func importConfirm(kind: String, csvText: String, accepted: [Int]) async throws -> QingyeImportResult {
        let req = ImportConfirmPayload(kind: kind, content: csvText, accepted: accepted)
        return try await post("/import/confirm", body: try JSONEncoder().encode(req))
    }

    /// 从在线植物库按 pid 导入一个植物。
    func importLibraryPlant(pid: String) async throws -> QingyeLibraryImportResult {
        try await post("/library/import", body: try JSONEncoder().encode(["pid": pid]))
    }

    private struct ImportConfirmPayload: Encodable {
        let kind: String
        let content: String
        let accepted: [Int]
    }

    private func get<T: Decodable>(
        _ path: String,
        query: [URLQueryItem] = []
    ) async throws -> T {
        try decode(try await http.data(path, query: query), path: path)
    }

    private func post<T: Decodable>(_ path: String, body: Data) async throws -> T {
        try decode(try await http.data(path, method: "POST", body: body), path: path)
    }

    private func put<T: Decodable>(_ path: String, body: Data) async throws -> T {
        try decode(try await http.data(path, method: "PUT", body: body), path: path)
    }

    private func decode<T: Decodable>(_ data: Data, path: String) throws -> T {
        let payload = try IntegrationEnvelope.unwrapCode(data)
        do {
            return try QingyeDate.decoder.decode(T.self, from: payload)
        } catch {
            throw IntegrationAPIError.decoding("青野 \(path)：\(error.localizedDescription)")
        }
    }
}
