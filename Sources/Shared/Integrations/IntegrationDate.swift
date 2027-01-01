import Foundation

/// 原生接入共用的小型日期工具：解析各服务的 ISO 时间与生成 YYYY-MM-DD。
enum IntegrationDate {

    /// ISO8601DateFormatter / DateFormatter 不是 Sendable；用锁包一层，
    /// 既满足严格并发检查，也避免每次解析都新建格式化器。
    private final class FormatterBox: @unchecked Sendable {
        private let lock = NSLock()
        private let fractional: ISO8601DateFormatter
        private let plain: ISO8601DateFormatter
        private let day: DateFormatter

        init() {
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            self.fractional = fractional
            let plain = ISO8601DateFormatter()
            plain.formatOptions = [.withInternetDateTime]
            self.plain = plain
            let day = DateFormatter()
            day.calendar = Calendar(identifier: .gregorian)
            day.locale = Locale(identifier: "en_US_POSIX")
            day.dateFormat = "yyyy-MM-dd"
            self.day = day
        }

        func parseISO(_ raw: String) -> Date? {
            lock.lock()
            defer { lock.unlock() }
            if let date = fractional.date(from: raw) { return date }
            return plain.date(from: raw)
        }

        func parseDay(_ raw: String) -> Date? {
            lock.lock()
            defer { lock.unlock() }
            return day.date(from: raw)
        }

        func dayString(_ date: Date) -> String {
            lock.lock()
            defer { lock.unlock() }
            return day.string(from: date)
        }
    }

    private static let formatters = FormatterBox()

    /// 解析 `2027-01-01T09:00:00+00:00`、带小数秒的 ISO 时间或纯 `yyyy-MM-dd`。
    /// Go 服务的 RFC3339Nano 可能带 9 位小数，先裁到 3 位再交给 ISO8601DateFormatter。
    static func parse(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        if let date = formatters.parseISO(raw) { return date }
        let normalized = normalizeFraction(raw)
        if normalized != raw, let date = formatters.parseISO(normalized) { return date }
        if raw.count == 10 {
            return formatters.parseDay(raw)
        }
        return nil
    }

    private static func normalizeFraction(_ raw: String) -> String {
        guard let dot = raw.firstIndex(of: ".") else { return raw }
        var index = raw.index(after: dot)
        var digits = 0
        while index < raw.endIndex, raw[index].isNumber {
            digits += 1
            index = raw.index(after: index)
        }
        guard digits > 3 else { return raw }
        return String(raw[..<raw.index(dot, offsetBy: 4)]) + String(raw[index...])
    }

    /// 本地时区的 `YYYY-MM-DD`。
    static func dayString(_ date: Date) -> String {
        formatters.dayString(date)
    }

    static func dayString(daysAgo: Int, from date: Date = .now) -> String {
        let shifted = Calendar.current.date(byAdding: .day, value: -daysAgo, to: date) ?? date
        return dayString(shifted)
    }

    /// 时间点展示：同年省略年份，跨年带年份。
    static func display(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return date.formatted(.dateTime.month().day().hour().minute())
        }
        return date.formatted(.dateTime.year().month().day().hour().minute())
    }

    /// `HH:mm`。
    static func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute())
    }

    /// 以「今天 / 昨天 / M月d日 周几」展示 `YYYY-MM-DD` 或 ISO 日期。
    static func dayHeader(_ raw: String) -> String {
        guard let date = parse(raw) else { return raw }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "今天" }
        if calendar.isDateInYesterday(date) { return "昨天" }
        return date.formatted(.dateTime.month().day().weekday(.abbreviated))
    }
}

/// 时长格式化（常驻周期、宽限期、运行间隔共用）。
enum IntegrationDuration {
    static func compact(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) 秒" }
        if seconds % 3600 == 0 { return "\(seconds / 3600) 小时" }
        if seconds < 3600 { return "\(seconds / 60) 分钟" }
        if seconds % 86400 == 0 { return "\(seconds / 86400) 天" }
        if seconds < 86400 {
            let hours = seconds / 3600
            let minutes = (seconds % 3600) / 60
            return minutes == 0 ? "\(hours) 小时" : "\(hours) 小时 \(minutes) 分"
        }
        let days = seconds / 86400
        let hours = (seconds % 86400) / 3600
        return hours == 0 ? "\(days) 天" : "\(days) 天 \(hours) 小时"
    }
}
