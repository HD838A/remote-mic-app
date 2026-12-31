import Foundation

/// 进程内复用的 `DateFormatter` / `NumberFormatter` / `ISO8601DateFormatter` 缓存。
///
/// Formatter 的创建与 locale 配置开销不低；在 SwiftUI 视图体里每次新建会反复
/// 消耗毫秒级时间，累积成主线程卡顿。调用方用 key 区分配置（配置相同的字段
/// 都必须体现在 key 里），同一 key 的创建与使用都在锁内完成，避免共享实例被
/// 并发访问。
enum FormatterCache {
    private static let lock = NSRecursiveLock()
    private static let dateFormatters = NSCache<NSString, DateFormatter>()
    private static let numberFormatters = NSCache<NSString, NumberFormatter>()
    private static let iso8601Formatters = NSCache<NSString, ISO8601DateFormatter>()

    /// 未显式指定时区/日历的 `DateFormatter` 会继承当前系统设置；把它们并入 key，
    /// 系统时区或日历变化后不会继续复用按旧设置生成的实例。
    static func dateContextKey(_ component: String, locale: Locale) -> String {
        "\(component)|\(locale.identifier)|\(TimeZone.current.identifier)|\(Calendar.current.identifier)"
    }

    static func withDateFormatter<T>(
        key: String,
        configure: (DateFormatter) -> Void,
        _ body: (DateFormatter) -> T
    ) -> T {
        lock.lock()
        defer { lock.unlock() }
        let cacheKey = key as NSString
        let formatter: DateFormatter
        if let cached = dateFormatters.object(forKey: cacheKey) {
            formatter = cached
        } else {
            let created = DateFormatter()
            configure(created)
            dateFormatters.setObject(created, forKey: cacheKey)
            formatter = created
        }
        return body(formatter)
    }

    static func dateString(
        from date: Date,
        key: String,
        configure: (DateFormatter) -> Void
    ) -> String {
        withDateFormatter(key: key, configure: configure) { formatter in
            formatter.string(from: date)
        }
    }

    static func withNumberFormatter<T>(
        key: String,
        configure: (NumberFormatter) -> Void,
        _ body: (NumberFormatter) -> T
    ) -> T {
        lock.lock()
        defer { lock.unlock() }
        let cacheKey = key as NSString
        let formatter: NumberFormatter
        if let cached = numberFormatters.object(forKey: cacheKey) {
            formatter = cached
        } else {
            let created = NumberFormatter()
            configure(created)
            numberFormatters.setObject(created, forKey: cacheKey)
            formatter = created
        }
        return body(formatter)
    }

    static func numberString(
        from value: NSNumber,
        key: String,
        configure: (NumberFormatter) -> Void
    ) -> String? {
        withNumberFormatter(key: key, configure: configure) { formatter in
            formatter.string(from: value)
        }
    }

    static func withISO8601Formatter<T>(
        key: String,
        configure: (ISO8601DateFormatter) -> Void,
        _ body: (ISO8601DateFormatter) -> T
    ) -> T {
        lock.lock()
        defer { lock.unlock() }
        let cacheKey = key as NSString
        let formatter: ISO8601DateFormatter
        if let cached = iso8601Formatters.object(forKey: cacheKey) {
            formatter = cached
        } else {
            let created = ISO8601DateFormatter()
            configure(created)
            iso8601Formatters.setObject(created, forKey: cacheKey)
            formatter = created
        }
        return body(formatter)
    }

    static func iso8601String(
        from date: Date,
        key: String,
        configure: (ISO8601DateFormatter) -> Void
    ) -> String {
        withISO8601Formatter(key: key, configure: configure) { formatter in
            formatter.string(from: date)
        }
    }
}
