import Foundation

/// 吾身的本地提醒只做“今天还没写”的当天补充；系统提醒事项则每日固定重复。
/// 写日记仍走网页版，原生不承担整段正文覆盖的风险。
public enum DiarumReminderPlanner {

    public static let defaultTitle = "今天还没写日记"
    public static let defaultBody = "花几分钟记下今天。"

    public static func plan(
        hasEntryToday: Bool,
        hour: Int,
        minute: Int,
        title: String = "",
        body: String = "",
        now: Date = .now,
        timeZone: TimeZone = .current,
        calendar: Calendar = .current
    ) -> [PlannedReminder] {
        guard !hasEntryToday else { return [] }
        let today = QiansiLocalDate.startOfDay(now, timeZone: timeZone, calendar: calendar)
        guard let fireDate = QiansiLocalDate.date(
            on: today,
            hour: hour,
            minute: minute,
            timeZone: timeZone,
            calendar: calendar
        ), fireDate > now else {
            return []
        }

        let day = QiansiLocalDate.dayString(today, timeZone: timeZone, calendar: calendar)
        return [
            PlannedReminder(
                id: IntegrationReminderID.make(
                    serviceID: "diarum",
                    kind: "write",
                    key: day,
                    date: fireDate,
                    timeZone: timeZone
                ),
                serviceID: "diarum",
                title: normalized(title, fallback: defaultTitle),
                body: normalized(body, fallback: defaultBody),
                fireDate: fireDate,
                userInfo: ["kind": "write", "day": day],
                target: NativeTarget(kind: "diary", identifier: day)
            )
        ]
    }

    /// 生成一条稳定的每日系统提醒。fireDate 只表示“下一次触发”，
    /// 之后由 EventKit 按每日 recurrence 自行推进，不依赖 App 是否运行。
    public static func daily(
        hour: Int,
        minute: Int,
        title: String = "",
        body: String = "",
        now: Date = .now,
        timeZone: TimeZone = .current,
        calendar: Calendar = .current
    ) -> [PlannedReminder] {
        var calendar = calendar
        calendar.timeZone = timeZone
        let today = QiansiLocalDate.startOfDay(now, timeZone: timeZone, calendar: calendar)
        guard let todayFire = QiansiLocalDate.date(
            on: today,
            hour: hour,
            minute: minute,
            timeZone: timeZone,
            calendar: calendar
        ) else { return [] }

        let fireDate: Date
        if todayFire > now {
            fireDate = todayFire
        } else if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today),
                  let tomorrowFire = QiansiLocalDate.date(
                      on: tomorrow,
                      hour: hour,
                      minute: minute,
                      timeZone: timeZone,
                      calendar: calendar
                  ) {
            fireDate = tomorrowFire
        } else {
            return []
        }

        return [
            PlannedReminder(
                id: IntegrationReminderID.make(
                    serviceID: "diarum",
                    kind: "write",
                    key: "daily",
                    date: fireDate,
                    timeZone: timeZone
                ),
                serviceID: "diarum",
                title: normalized(title, fallback: "写日记了吗？"),
                body: normalized(body, fallback: defaultBody),
                fireDate: fireDate,
                repeatsDaily: true,
                userInfo: ["kind": "write", "repeatsDaily": "1"]
            )
        ]
    }

    private static func normalized(_ value: String, fallback: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }
}
