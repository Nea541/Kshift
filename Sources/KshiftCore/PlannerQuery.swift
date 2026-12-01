import Foundation

/// Locale-independent planner queries shared with Windows. Both clients run planner-parity.json.
public enum PlannerQuery {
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

    // Parse whole seconds with Foundation, then compare fractions separately. A Date/Double
    // cannot represent all nanosecond differences, and ISO8601DateFormatter can truncate them.
    private static func instant(_ value: String) -> (Date, UInt32)? {
        var whole = value
        var nanos: UInt32 = 0
        if let dot = whole.firstIndex(of: ".") {
            let start = whole.index(after: dot)
            let digits = whole[start...].prefix { $0.isASCII && $0.isNumber }
            guard !digits.isEmpty else { return nil }
            for digit in digits.prefix(9) { nanos = nanos * 10 + UInt32(digit.wholeNumberValue!) }
            for _ in min(digits.count, 9)..<9 { nanos *= 10 }
            whole.removeSubrange(dot..<digits.endIndex)
        }
        guard let seconds = try? Date.ISO8601FormatStyle().parse(whole) else { return nil }
        return (seconds, nanos)
    }
}
