// 对应 Dart：flutter/lib/src/time.dart
//
// 服务端所有时间都是 `YYYY-MM-DD HH:mm:ss`，不带时区，固定东八区（Asia/Shanghai，无夏令时）。
// 不能用系统时区解析：设备不在东八区时就错了。
import Foundation

/// 解析 / 格式化失败。对应 Dart 的 FormatException。
public struct ImFormatError: Error, Equatable, Sendable, CustomStringConvertible {
    public let message: String
    public let source: String?
    public init(_ message: String, source: String? = nil) {
        self.message = message
        self.source = source
    }
    public var description: String {
        source == nil ? "ImFormatError: \(message)" : "ImFormatError: \(message) (\(source!))"
    }
}

private let utcCalendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(secondsFromGMT: 0)!
    return c
}()

/// 把东八区无时区字符串解析成绝对时刻。
/// `"2026-11-20 10:00:00"` → UTC 2026-11-20 02:00:00。格式不对抛 `ImFormatError`。
public func parseCst(_ s: String) throws -> Date {
    // 逐字符校验：必须是 4-2-2 2:2:2 的纯 ASCII 数字（\d 在 Dart 里也只匹配 ASCII）。
    let b = Array(s.utf8)
    let digitAt: [Int] = [0, 1, 2, 3, 5, 6, 8, 9, 11, 12, 14, 15, 17, 18]
    guard b.count == 19,
          digitAt.allSatisfy({ b[$0] >= 48 && b[$0] <= 57 }),
          b[4] == 45, b[7] == 45, b[10] == 32, b[13] == 58, b[16] == 58
    else {
        throw ImFormatError("时间格式应为 YYYY-MM-DD HH:mm:ss", source: s)
    }
    func g(_ from: Int, _ len: Int) -> Int {
        b[from..<(from + len)].reduce(0) { $0 * 10 + Int($1 - 48) }
    }
    var dc = DateComponents()
    dc.year = g(0, 4); dc.month = g(5, 2); dc.day = g(8, 2)
    // 小时先减 8，负数由日历借位到前一天（与 Dart DateTime.utc 一致）。
    dc.hour = g(11, 2) - 8; dc.minute = g(14, 2); dc.second = g(17, 2)
    guard let d = utcCalendar.date(from: dc) else {
        throw ImFormatError("时间格式应为 YYYY-MM-DD HH:mm:ss", source: s)
    }
    return d
}

/// 把任意时刻格式化成东八区 `YYYY-MM-DD HH:mm:ss`（秒以下截断）。
public func formatCst(_ t: Date) -> String {
    let c = utcCalendar.dateComponents(
        [.year, .month, .day, .hour, .minute, .second],
        from: Date(timeIntervalSince1970: floor(t.timeIntervalSince1970) + 8 * 3600))
    func p(_ v: Int?, _ w: Int = 2) -> String {
        let s = String(v ?? 0)
        return String(repeating: "0", count: max(0, w - s.count)) + s
    }
    return "\(p(c.year, 4))-\(p(c.month))-\(p(c.day)) \(p(c.hour)):\(p(c.minute)):\(p(c.second))"
}
