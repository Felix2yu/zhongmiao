import Foundation
import Testing

@testable import ZhongmiaoCore

@Suite("吾身日记提醒")
struct DiarumReminderPlannerTests {

    private let shanghai = TimeZone(identifier: "Asia/Shanghai")!

    private func date(_ value: String) -> Date {
        QiansiLocalDate.parse(value, timeZone: shanghai)!
    }

    @Test("当天未写且时刻未到时排一次本地补充提醒")
    func localReminderBeforeTime() {
        let plans = DiarumReminderPlanner.plan(
            hasEntryToday: false,
            hour: 21,
            minute: 30,
            now: date("2026-11-27T20:00:00"),
            timeZone: shanghai
        )
        #expect(plans.count == 1)
        #expect(plans[0].fireDate == date("2026-11-27T21:30:00"))
        #expect(plans[0].title == "今天还没写日记")
        #expect(plans[0].target == NativeTarget(kind: "diary", identifier: "2026-11-27"))
    }

    @Test("已写日记或已过时刻时不排本地补充提醒")
    func localReminderSkipped() {
        let written = DiarumReminderPlanner.plan(
            hasEntryToday: true,
            hour: 21,
            minute: 0,
            now: date("2026-11-27T20:00:00"),
            timeZone: shanghai
        )
        let late = DiarumReminderPlanner.plan(
            hasEntryToday: false,
            hour: 21,
            minute: 0,
            now: date("2026-11-27T21:00:00"),
            timeZone: shanghai
        )
        #expect(written.isEmpty)
        #expect(late.isEmpty)
    }

    @Test("每日系统提醒在时刻前取今天，时刻后取明天")
    func dailyNextOccurrence() {
        let before = DiarumReminderPlanner.daily(
            hour: 21,
            minute: 0,
            now: date("2026-11-27T20:00:00"),
            timeZone: shanghai
        )
        let after = DiarumReminderPlanner.daily(
            hour: 21,
            minute: 0,
            now: date("2026-11-27T21:00:00"),
            timeZone: shanghai
        )
        #expect(before.first?.fireDate == date("2026-11-27T21:00:00"))
        #expect(after.first?.fireDate == date("2026-11-28T21:00:00"))
        #expect(before.first?.repeatsDaily == true)
        #expect(after.first?.repeatsDaily == true)
        #expect(before.first?.title == "写日记了吗？")
    }

    @Test("每日系统提醒使用稳定键并支持自定义文案")
    func dailyCustomContentAndStableKey() {
        let today = DiarumReminderPlanner.daily(
            hour: 9,
            minute: 15,
            title: "  写点什么  ",
            body: "  留住今天的一件小事。  ",
            now: date("2026-11-27T08:00:00"),
            timeZone: shanghai
        )
        let tomorrow = DiarumReminderPlanner.daily(
            hour: 9,
            minute: 15,
            title: "写点什么",
            body: "留住今天的一件小事。",
            now: date("2026-11-28T08:00:00"),
            timeZone: shanghai
        )
        #expect(today.first?.title == "写点什么")
        #expect(today.first?.body == "留住今天的一件小事。")
        #expect(today.first?.userInfo["repeatsDaily"] == "1")
        #expect(
            SystemAnchor(reminder: today[0])?.identifier
                == SystemAnchor(reminder: tomorrow[0])?.identifier
        )
    }

    @Test("自定义文案留空时回退默认值")
    func blankContentUsesDefaults() {
        let plans = DiarumReminderPlanner.plan(
            hasEntryToday: false,
            hour: 21,
            minute: 0,
            title: "  \n ",
            body: "",
            now: date("2026-11-27T20:00:00"),
            timeZone: shanghai
        )
        #expect(plans.first?.title == DiarumReminderPlanner.defaultTitle)
        #expect(plans.first?.body == DiarumReminderPlanner.defaultBody)
    }
}

@Suite("青野养护提醒")
struct QingyeReminderPlannerTests {

    private let shanghai = TimeZone(identifier: "Asia/Shanghai")!

    private func date(_ value: String) -> Date {
        QiansiLocalDate.parse(value, timeZone: shanghai)!
    }

    @Test("同一天的任务合并成一条摘要")
    func groupsByDay() {
        let now = date("2026-10-27T07:00:00")
        let plans = QingyeReminderPlanner.plan(
            tasks: [
                CareReminderInput(id: 1, plantName: "龟背竹", title: "浇水", nextDue: date("2026-10-27T00:00:00"), active: true),
                CareReminderInput(id: 2, plantName: "琴叶榕", title: "施肥", nextDue: date("2026-10-27T00:00:00"), active: true)
            ],
            hour: 8,
            minute: 0,
            now: now,
            timeZone: shanghai
        )
        #expect(plans.count == 1)
        #expect(plans[0].title == "今日养护")
        #expect(plans[0].body.contains("龟背竹浇水"))
        #expect(plans[0].body.contains("琴叶榕施肥"))
    }

    @Test("过期任务归到今天，已过提醒时刻则不再排")
    func overdueClampedToToday() {
        let now = date("2026-10-27T07:00:00")
        let plans = QingyeReminderPlanner.plan(
            tasks: [
                CareReminderInput(id: 1, plantName: "龟背竹", title: "浇水", nextDue: date("2026-10-25T00:00:00"), active: true)
            ],
            hour: 8,
            minute: 0,
            now: now,
            timeZone: shanghai
        )
        #expect(plans.count == 1)

        let late = QingyeReminderPlanner.plan(
            tasks: [
                CareReminderInput(id: 1, plantName: "龟背竹", title: "浇水", nextDue: date("2026-10-25T00:00:00"), active: true)
            ],
            hour: 6,
            minute: 0,
            now: now,
            timeZone: shanghai
        )
        #expect(late.isEmpty)
    }

    @Test("停用任务不排提醒")
    func inactiveSkipped() {
        let now = date("2026-10-27T07:00:00")
        let plans = QingyeReminderPlanner.plan(
            tasks: [
                CareReminderInput(id: 1, plantName: "龟背竹", title: "浇水", nextDue: date("2026-10-28T00:00:00"), active: false)
            ],
            hour: 8,
            minute: 0,
            now: now,
            timeZone: shanghai
        )
        #expect(plans.isEmpty)
    }
}

@Suite("牵丝提醒")
struct QiansiReminderPlannerTests {

    private let shanghai = TimeZone(identifier: "Asia/Shanghai")!

    private func date(_ value: String) -> Date {
        QiansiLocalDate.parse(value, timeZone: shanghai)!
    }

    @Test("生日按 remind_days 逐档排，今天一条")
    func anniversaryOffsets() {
        let now = date("2026-10-27T08:00:00")
        let plans = QiansiReminderPlanner.plan(
            anniversaries: [
                AnniversaryReminderInput(
                    id: "a1",
                    title: "妈妈生日",
                    personName: "妈妈",
                    nextDate: date("2026-11-03"),
                    daysUntil: 7,
                    remindDays: [7, 3, 1, 0]
                )
            ],
            events: [],
            customReminders: [],
            hour: 9,
            minute: 0,
            eventLeadDays: 1,
            now: now,
            timeZone: shanghai
        )
        #expect(plans.count == 4)
        #expect(plans.first?.title == "妈妈 · 妈妈生日")
        #expect(plans.last?.body == "就是今天")
        #expect(plans.first?.fireDate == date("2026-10-27T09:00:00"))
    }

    @Test("已经过去的档位不再排")
    func pastOffsetsSkipped() {
        let now = date("2026-11-01T08:00:00")
        let plans = QiansiReminderPlanner.plan(
            anniversaries: [
                AnniversaryReminderInput(
                    id: "a1",
                    title: "生日",
                    nextDate: date("2026-11-03"),
                    daysUntil: 2,
                    remindDays: [7, 3, 1, 0]
                )
            ],
            events: [],
            customReminders: [],
            hour: 9,
            minute: 0,
            eventLeadDays: 1,
            now: now,
            timeZone: shanghai
        )
        #expect(plans.count == 2)
    }

    @Test("约会按提前天数排，自定义提醒按 due_at")
    func eventsAndCustom() {
        let now = date("2026-10-27T08:00:00")
        let plans = QiansiReminderPlanner.plan(
            anniversaries: [],
            events: [
                EventReminderInput(
                    id: "e1",
                    title: "喝茶",
                    date: date("2026-10-29"),
                    people: ["老王"]
                )
            ],
            customReminders: [
                CustomReminderInput(
                    id: "r1",
                    title: "打电话",
                    dueAt: date("2026-10-28T15:00:00"),
                    personName: "妈妈"
                )
            ],
            hour: 9,
            minute: 0,
            eventLeadDays: 1,
            now: now,
            timeZone: shanghai
        )
        #expect(plans.count == 2)
        #expect(plans.contains { $0.title == "约会 · 喝茶" && $0.fireDate == date("2026-10-28T09:00:00") })
        #expect(plans.contains { $0.title == "打电话" && $0.fireDate == date("2026-10-28T15:00:00") })
    }

    @Test("date-only 的自定义提醒用全局时刻")
    func midnightUsesGlobalClock() {
        let now = date("2026-10-27T08:00:00")
        let plans = QiansiReminderPlanner.plan(
            anniversaries: [],
            events: [],
            customReminders: [
                CustomReminderInput(
                    id: "r1",
                    title: "打电话",
                    dueAt: date("2026-10-28"),
                    personName: "妈妈"
                )
            ],
            hour: 9,
            minute: 30,
            eventLeadDays: 1,
            now: now,
            timeZone: shanghai
        )
        #expect(plans.first?.fireDate == date("2026-10-28T09:30:00"))
    }
}
