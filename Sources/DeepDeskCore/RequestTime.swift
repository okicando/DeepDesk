import Foundation

/// Freeze the offset at send time. Changing the device's zone, DST or the calendar
/// later must not move an archived question onto another day.
public struct RequestTime: Codable, Equatable, Sendable {
    public let date: Date
    private let offsetSeconds: Int

    init(date: Date = Date(), timeZone: TimeZone = .current) {
        self.date = date
        offsetSeconds = timeZone.secondsFromGMT(for: date)
    }

    private var localZone: TimeZone { TimeZone(secondsFromGMT: offsetSeconds) ?? .gmt }
    private var beijingZone: TimeZone { TimeZone(identifier: "Asia/Shanghai") ?? TimeZone(secondsFromGMT: 28800)! }

    private func calendar(at zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    private func stamp(in zone: TimeZone) -> String {
        let parts = calendar(at: zone).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d-%02d-%02d %02d:%02d:%02d",
                      parts.year!, parts.month!, parts.day!, parts.hour!, parts.minute!, parts.second!)
    }

    public var localTimestamp: String { stamp(in: localZone) }
    public var beijingTimestamp: String { stamp(in: beijingZone) }
    public var offset: String {
        let minutes = localZone.secondsFromGMT(for: date) / 60
        return String(format: "UTC%@%02d:%02d", minutes < 0 ? "-" : "+", abs(minutes) / 60, abs(minutes) % 60)
    }

    // Historical reminders deliberately omit location. Only the current
    // request may supply a city, and it never becomes part of this Codable value.
    var reminder: String { reminder(location: nil) }

    func reminder(location: String?) -> String {
        let city = location?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let valid = city.utf8.count <= 256 &&
            city.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
        let weekday = calendar(at: localZone).component(.weekday, from: date)
        let names = ["星期日", "星期一", "星期二", "星期三", "星期四", "星期五", "星期六"]
        return "\(localTimestamp.prefix(10)),\(names[weekday - 1]),\(valid ? city : ""),App,中文"
    }

    // Only clock questions need a changing second in the system prefix. Every
    // turn receives the local date and offset, including ordinary follow-ups.
    public static func asksForClock(_ question: String) -> Bool {
        let text = question.prefix(512).lowercased()
        let compact = text.filter { !$0.isWhitespace }
        return compact.contains(#/(?:今天|今日|现在|当前|此刻|当地|本地|北京|实时|系统|设备|标准)的?(?:日期|时间|时刻|钟点)|几点(?!建议|意见|要求|如下|需要|内容|原因|问题)|几时|几号|几月几|星期几|周几|什么日期|现在呢|报时/#)
            || text.contains(#/\b(?:what(?:'s| is)? (?:the )?(?:time|date|day)|(?:current|local|beijing) (?:time|date)|time (?:in|now)|today['’]?s date)\b/#)
    }

    func instruction(for question: String, web: WebMode) -> String {
        let clock: String
        if Self.asksForClock(question) {
            clock = "本轮发送时设备时间为 \(localTimestamp) \(offset)，同一时刻北京时间为 \(beijingTimestamp)。"
        } else {
            clock = "本轮设备日期为 \(localTimestamp.prefix(10))，时区 \(offset)。"
        }
        var text = clock + "以本轮设备时间理解“今天”等相对日期，用户指定时区时按该时区换算。问当前日期或时间时注明设备时钟来源。历史回答、日历页面和网页发布日期不能证明当前时间。缺少具体时刻时不要猜测。"
        switch web {
        case .smart:
            text += "用户明确要求联网时，请先调用搜索，核对来源与数据时效。查当前时间优先检索目标时区的实时授时服务，避免用猜测的日期检索。未检索、结果过期或与设备冲突时请说明，不能将设备读数当成联网核实结果。"
        case .readLinks:
            text += "本轮只允许读取用户提供的链接，不能主动搜索。"
        case .off:
            text += "本轮未启用联网。"
        }
        return text
    }
}
