import Foundation

enum AmountError: Error {
    case invalid
    case excessPrecision
}

/// Exact decimal-string amount helpers.
/// Money amounts are NEVER handled as floating point in Swapper.
enum Amounts {

    static func sanitize(_ raw: String) -> String {
        var result = ""
        var sawDot = false
        for ch in raw {
            if ch.isNumber {
                result.append(ch)
            } else if ch == "." && !sawDot {
                sawDot = true
                result.append(ch)
            }
        }
        return result
    }

    static func isValid(_ raw: String) -> Bool {
        let v = raw.trimmingCharacters(in: .whitespaces)
        if v.isEmpty { return false }
        var sawDot = false
        var sawDigit = false
        var sawNonZero = false
        for ch in v {
            if ch.isNumber {
                sawDigit = true
                if ch != "0" { sawNonZero = true }
            } else if ch == "." && !sawDot {
                sawDot = true
            } else {
                return false
            }
        }
        return sawDigit && sawNonZero
    }

    /// Human decimal string -> base-unit integer string at `decimals`.
    /// Throws on excess precision instead of silently truncating.
    static func baseUnitsString(_ amount: String, decimals: Int) throws -> String {
        let v = amount.trimmingCharacters(in: .whitespaces)
        guard isNumeric(v) else { throw AmountError.invalid }
        let parts = v.split(separator: ".", omittingEmptySubsequences: false)
        let intRaw = parts.count > 0 ? String(parts[0]) : ""
        let fracRaw = parts.count > 1 ? String(parts[1]) : ""
        guard fracRaw.count <= decimals else { throw AmountError.excessPrecision }
        let intPart = intRaw.isEmpty ? "0" : intRaw
        let frac = fracRaw.padding(toLength: decimals, withPad: "0", startingAt: 0)
        var digits = intPart + frac
        while digits.count > 1 && digits.hasPrefix("0") {
            digits.removeFirst()
        }
        return digits.isEmpty ? "0" : digits
    }

    private static func isNumeric(_ v: String) -> Bool {
        if v.isEmpty { return false }
        var sawDot = false
        var sawDigit = false
        for ch in v {
            if ch.isNumber { sawDigit = true }
            else if ch == "." && !sawDot { sawDot = true }
            else { return false }
        }
        return sawDigit
    }

    /// Display formatting: thousands separators, capped fractional digits.
    static func formatted(_ raw: String?, maxFrac: Int = 6) -> String {
        guard let raw, !raw.isEmpty else { return "—" }
        let negative = raw.hasPrefix("-")
        let body = negative ? String(raw.dropFirst()) : raw
        let parts = body.split(separator: ".", omittingEmptySubsequences: false)
        let intRaw = parts.count > 0 ? String(parts[0]) : "0"
        var frac = parts.count > 1 ? String(parts[1]) : ""
        var truncated = false
        if frac.count > maxFrac {
            truncated = frac.dropFirst(maxFrac).contains(where: { $0 != "0" })
            frac = String(frac.prefix(maxFrac))
        }
        while frac.hasSuffix("0") { frac.removeLast() }
        var intPart = intRaw
        while intPart.count > 1 && intPart.hasPrefix("0") { intPart.removeFirst() }
        if intPart.isEmpty { intPart = "0" }
        // Group integer digits by thousands.
        var grouped = ""
        var counter = 0
        for ch in intPart.reversed() {
            if counter == 3 {
                grouped = "," + grouped
                counter = 0
            }
            grouped = String(ch) + grouped
            counter += 1
        }
        var out = (negative ? "-" : "") + grouped
        if !frac.isEmpty { out += "." + frac }
        if truncated { out += "…" }
        return out
    }
}
