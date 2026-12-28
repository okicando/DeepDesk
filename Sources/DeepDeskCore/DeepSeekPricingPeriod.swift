import Foundation

public enum DeepSeekPricingPeriod: String, Codable, Sendable {
    case peak, offPeak

    // https://api-docs.deepseek.com/zh-cn/quick_start/pricing/
    // Always use Beijing time, including when displaying a turn sent overseas.
    private static let beijing: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return calendar
    }()

    // State Council holiday breaks, inclusive MMDD ranges. Weekends remain
    // off-peak even on makeup workdays. For years without a published entry
    // we can only estimate from the weekday and hour.
    private static let holidays: [Int: [ClosedRange<Int>]] = [
        // https://www.beijing.gov.cn/zhengce/zhengcefagui/202511/t20251104_4258873.html
        2026: [101...103, 215...223, 404...406, 501...505, 619...621, 925...927, 1001...1007],
        // https://gaj.wuhan.gov.cn/jmzx/gwyxx/202611/t20261106_2875651.html
        2027: [101...103, 205...213, 403...405, 501...505, 609...609, 915...915, 1001...1007]
    ]

    public static func at(_ date: Date) -> Self {
        let parts = beijing.dateComponents([.year, .month, .day, .weekday, .hour], from: date)
        guard let weekday = parts.weekday, (2...6).contains(weekday),
              let hour = parts.hour, (9..<12).contains(hour) || (14..<18).contains(hour),
              let year = parts.year, let month = parts.month, let day = parts.day else { return .offPeak }
        let monthDay = month * 100 + day
        if holidays[year]?.contains(where: { $0.contains(monthDay) }) == true { return .offPeak }
        return .peak
    }
}
