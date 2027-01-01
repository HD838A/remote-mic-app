import Foundation
import Testing
@testable import RemoteMic

@Suite("Formatter cache")
struct FormatterCacheTests {
    @Test func dateFormatterIsConfiguredOnceAndReused() {
        let key = "test-date-\(UUID().uuidString)"
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let reference = DateFormatter()
        reference.locale = Locale(identifier: "en_US_POSIX")
        reference.timeZone = TimeZone(secondsFromGMT: 0)
        reference.dateFormat = "yyyy-MM-dd"
        let expected = reference.string(from: date)

        var configureCount = 0
        for _ in 0..<100 {
            let text = FormatterCache.dateString(from: date, key: key) { formatter in
                configureCount += 1
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone(secondsFromGMT: 0)
                formatter.dateFormat = "yyyy-MM-dd"
            }
            #expect(text == expected)
        }
        #expect(configureCount == 1)
    }

    @Test func distinctKeysKeepIndependentConfigurations() {
        let keyPrefix = "test-template-\(UUID().uuidString)"
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let year = FormatterCache.dateString(from: date, key: "\(keyPrefix)|yyyy") { formatter in
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyy"
        }
        let month = FormatterCache.dateString(from: date, key: "\(keyPrefix)|MM") { formatter in
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "MM"
        }
        #expect(year == "2023")
        #expect(month == "11")
    }

    @Test func numberFormatterIsConfiguredOnceAndReused() {
        let key = "test-number-\(UUID().uuidString)"
        let value = NSNumber(value: 1_234_567)
        let reference = NumberFormatter()
        reference.locale = Locale(identifier: "en_US")
        reference.numberStyle = .decimal
        let expected = reference.string(from: value)

        var configureCount = 0
        for _ in 0..<100 {
            let text = FormatterCache.numberString(from: value, key: key) { formatter in
                configureCount += 1
                formatter.locale = Locale(identifier: "en_US")
                formatter.numberStyle = .decimal
            }
            #expect(text == expected)
        }
        #expect(configureCount == 1)
    }

    @Test func iso8601FormatterIsConfiguredOnceAndReused() {
        let key = "test-iso-\(UUID().uuidString)"
        let date = Date(timeIntervalSince1970: 0)
        var configureCount = 0
        for _ in 0..<50 {
            let text = FormatterCache.iso8601String(from: date, key: key) { formatter in
                configureCount += 1
                formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                formatter.timeZone = TimeZone(secondsFromGMT: 0)
            }
            #expect(text == "1970-01-01T00:00:00.000Z")
        }
        #expect(configureCount == 1)
    }

    @Test func concurrentUseSharesOneConfiguredFormatter() {
        let key = "test-concurrent-\(UUID().uuidString)"
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let lock = NSLock()
        var configured = 0
        var results = [String]()

        DispatchQueue.concurrentPerform(iterations: 200) { _ in
            let text = FormatterCache.dateString(from: date, key: key) { formatter in
                lock.lock()
                configured += 1
                lock.unlock()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone(secondsFromGMT: 0)
                formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            }
            lock.lock()
            results.append(text)
            lock.unlock()
        }

        #expect(configured == 1)
        #expect(Set(results) == ["2023-11-14 22:13:20"])
    }
}
