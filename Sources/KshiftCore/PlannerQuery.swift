import Foundation

/// Locale-independent planner queries shared with Windows. Both clients run planner-parity.json.
public enum PlannerQuery {
    public static func tagKey(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping
    }

    public static func tagOptions(_ values: [String]) -> [String] {
        Set(values.map(tagKey)).sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    }

    public static func key(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping.unicodeScalars
            .map { String($0).lowercased() }.joined().precomposedStringWithCanonicalMapping
    }

    public static func searchKey(_ query: String) -> String {
        let scalars = query.unicodeScalars
        guard let start = scalars.firstIndex(where: { !$0.properties.isWhitespace }),
              let end = scalars.lastIndex(where: { !$0.properties.isWhitespace })
        else { return "" }
        return key(String(scalars[start...end]))
    }

    public static func matches(_ value: String, queryKey: String) -> Bool {
        queryKey.isEmpty || key(value).range(of: queryKey, options: .literal) != nil
    }

    public static func byTitle<T>(_ values: [T], title: (T) -> String) -> [T] {
        values.map { (value: $0, key: Array(key(title($0)).utf8)) }
            .sorted { titleLess($0.key, $1.key) }.map(\.value)
    }

    private static func titleLess(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        var i = 0, j = 0
        while i < a.count && j < b.count {
            if isDigit(a[i]) && isDigit(b[j]) {
                let left = digitRun(a, index: &i), right = digitRun(b, index: &j)
                if left.count != right.count { return left.count < right.count }
                if !left.elementsEqual(right) { return left.lexicographicallyPrecedes(right) }
            } else {
                if a[i] != b[j] { return a[i] < b[j] }
                i += 1
                j += 1
            }
        }
        return a.count - i < b.count - j
    }

    private static func isDigit(_ byte: UInt8) -> Bool { (48...57).contains(byte) }

    private static func digitRun(_ bytes: [UInt8], index: inout Int) -> ArraySlice<UInt8> {
        let start = index
        while index < bytes.count && isDigit(bytes[index]) { index += 1 }
        return bytes[start..<index].drop(while: { $0 == 48 })
    }

    public static func recentlyUpdated<T>(_ values: [T], timestamp: (T) -> String) -> [T] {
        values.map { (value: $0, key: instant(timestamp($0))) }.sorted { lhs, rhs in
            guard let a = lhs.key else { return false }
            guard let b = rhs.key else { return true }
            return a > b
        }.map(\.value)
    }

    // RFC 3339 for ordinary FFI instants: validate the full ASCII input, then use
    // Gregorian whole seconds and exact decimal fractions instead of Date/Double.
    private static func instant(_ value: String) -> (Int, String)? {
        let bytes = Array(value.utf8)
        func digits(_ start: Int, _ count: Int) -> Int? {
            let end = start + count
            guard end <= bytes.count else { return nil }
            var result = 0
            for byte in bytes[start..<end] {
                guard isDigit(byte) else { return nil }
                result = result * 10 + Int(byte - 48)
            }
            return result
        }
        guard bytes.count >= 20,
              bytes[4] == 45, bytes[7] == 45,
              bytes[10] == 84 || bytes[10] == 116,
              bytes[13] == 58, bytes[16] == 58,
              let year = digits(0, 4), let month = digits(5, 2), (1...12).contains(month),
              let day = digits(8, 2), let hour = digits(11, 2), hour < 24,
              let minute = digits(14, 2), minute < 60, let second = digits(17, 2), second < 60
        else { return nil }

        let leap = year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400))
        let starts = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334, 365]
        let monthDays = starts[month] - starts[month - 1] + (month == 2 && leap ? 1 : 0)
        guard (1...monthDays).contains(day) else { return nil }

        var cursor = 19
        var fraction = ""
        if bytes[cursor] == 46 {
            cursor += 1
            let start = cursor
            while cursor < bytes.count && isDigit(bytes[cursor]) { cursor += 1 }
            guard cursor > start, cursor < bytes.count else { return nil }
            let end = bytes[start..<cursor].lastIndex(where: { $0 != 48 }).map { $0 + 1 } ?? start
            fraction = String(decoding: bytes[start..<end], as: UTF8.self)
        }

        let offset: Int
        switch bytes[cursor] {
        case 90, 122: // Z, z
            guard cursor + 1 == bytes.count else { return nil }
            offset = 0
        case 43, 45: // +, -
            guard cursor + 6 == bytes.count, bytes[cursor + 3] == 58,
                  let hours = digits(cursor + 1, 2), hours < 24,
                  let minutes = digits(cursor + 4, 2), minutes < 60
            else { return nil }
            offset = (hours * 3_600 + minutes * 60) * (bytes[cursor] == 43 ? 1 : -1)
        default:
            return nil
        }

        let daysBeforeYear = year * 365 + (year + 3) / 4 - (year + 99) / 100 + (year + 399) / 400
        let days = daysBeforeYear + starts[month - 1] + (month > 2 && leap ? 1 : 0) + day - 1
        return (days * 86_400 + hour * 3_600 + minute * 60 + second - offset, fraction)
    }
}
