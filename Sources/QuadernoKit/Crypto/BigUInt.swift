import Foundation

/// Minimal unsigned big-integer implementation supporting 2048-bit Diffie-Hellman
/// modular exponentiation with Montgomery reduction and zero external dependencies.
public struct BigUInt: Sendable, Equatable, Comparable, Hashable {
    /// Little-endian base-2^64 limbs with no trailing zero limbs (zero is empty array).
    public private(set) var limbs: [UInt64]

    public static let zero = BigUInt(limbs: [])
    public static let one = BigUInt(limbs: [1])

    public init(_ value: UInt64) {
        self.limbs = value == 0 ? [] : [value]
    }

    public init(limbs: [UInt64]) {
        var trimmed = limbs
        while trimmed.last == 0 {
            trimmed.removeLast()
        }
        self.limbs = trimmed
    }

    /// Parses big-endian unsigned bytes (leading zero bytes are allowed).
    public init(bigEndianBytes data: Data) {
        var bytes = Array(data)
        while bytes.first == 0 {
            bytes.removeFirst()
        }
        guard !bytes.isEmpty else {
            self.init(limbs: [])
            return
        }
        var result: [UInt64] = []
        result.reserveCapacity((bytes.count + 7) / 8)
        var index = bytes.count
        while index > 0 {
            let start = max(0, index - 8)
            var word: UInt64 = 0
            for i in start..<index {
                word = (word << 8) | UInt64(bytes[i])
            }
            result.append(word)
            index = start
        }
        self.init(limbs: result)
    }

    /// Parses a hexadecimal string (optional "0x" prefix, ignores whitespace).
    public init?(hexString: String) {
        var cleaned = hexString.filter { !$0.isWhitespace }
        if cleaned.hasPrefix("0x") || cleaned.hasPrefix("0X") {
            cleaned.removeFirst(2)
        }
        guard !cleaned.isEmpty else { return nil }
        if cleaned.count % 2 == 1 {
            cleaned = "0" + cleaned
        }
        var bytes = Data()
        bytes.reserveCapacity(cleaned.count / 2)
        var idx = cleaned.startIndex
        while idx < cleaned.endIndex {
            let next = cleaned.index(idx, offsetBy: 2)
            guard let byte = UInt8(cleaned[idx..<next], radix: 16) else { return nil }
            bytes.append(byte)
            idx = next
        }
        self.init(bigEndianBytes: bytes)
    }

    public var isZero: Bool { limbs.isEmpty }
    public var isOdd: Bool { (limbs.first ?? 0) & 1 == 1 }

    public var bitWidth: Int {
        guard let top = limbs.last else { return 0 }
        return (limbs.count - 1) * 64 + (64 - top.leadingZeroBitCount)
    }

    /// Exports big-endian bytes, left-padded with zeros to `count` bytes if specified.
    public func toBigEndianBytes(paddedTo count: Int? = nil) -> Data {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(limbs.count * 8)
        for limb in limbs.reversed() {
            for shift in stride(from: 56, through: 0, by: -8) {
                bytes.append(UInt8((limb >> shift) & 0xFF))
            }
        }
        while bytes.first == 0 {
            bytes.removeFirst()
        }
        if let target = count {
            if bytes.count < target {
                bytes = Array(repeating: 0, count: target - bytes.count) + bytes
            } else if bytes.count > target {
                bytes = Array(bytes.suffix(target))
            }
        }
        return Data(bytes)
    }

    public func bit(at index: Int) -> Bool {
        let limbIndex = index / 64
        guard limbIndex < limbs.count else { return false }
        return ((limbs[limbIndex] >> (index % 64)) & 1) == 1
    }

    public static func < (lhs: BigUInt, rhs: BigUInt) -> Bool {
        if lhs.limbs.count != rhs.limbs.count {
            return lhs.limbs.count < rhs.limbs.count
        }
        for i in stride(from: lhs.limbs.count - 1, through: 0, by: -1) {
            if lhs.limbs[i] != rhs.limbs[i] {
                return lhs.limbs[i] < rhs.limbs[i]
            }
        }
        return false
    }

    public static func + (lhs: BigUInt, rhs: BigUInt) -> BigUInt {
        let n = max(lhs.limbs.count, rhs.limbs.count)
        var result = [UInt64]()
        result.reserveCapacity(n + 1)
        var carry: UInt64 = 0
        for i in 0..<n {
            let a = i < lhs.limbs.count ? lhs.limbs[i] : 0
            let b = i < rhs.limbs.count ? rhs.limbs[i] : 0
            let (sum1, o1) = a.addingReportingOverflow(b)
            let (sum2, o2) = sum1.addingReportingOverflow(carry)
            result.append(sum2)
            carry = (o1 ? 1 : 0) + (o2 ? 1 : 0)
        }
        if carry != 0 {
            result.append(carry)
        }
        return BigUInt(limbs: result)
    }

    /// Requires `lhs >= rhs`.
    public static func - (lhs: BigUInt, rhs: BigUInt) -> BigUInt {
        precondition(lhs >= rhs, "BigUInt subtraction underflow")
        var result = [UInt64]()
        result.reserveCapacity(lhs.limbs.count)
        var borrow: UInt64 = 0
        for i in 0..<lhs.limbs.count {
            let a = lhs.limbs[i]
            let b = i < rhs.limbs.count ? rhs.limbs[i] : 0
            let (diff1, o1) = a.subtractingReportingOverflow(b)
            let (diff2, o2) = diff1.subtractingReportingOverflow(borrow)
            result.append(diff2)
            borrow = (o1 ? 1 : 0) + (o2 ? 1 : 0)
        }
        return BigUInt(limbs: result)
    }

    public static func * (lhs: BigUInt, rhs: BigUInt) -> BigUInt {
        guard !lhs.isZero && !rhs.isZero else { return .zero }
        var result = Array(repeating: UInt64(0), count: lhs.limbs.count + rhs.limbs.count)
        for i in 0..<lhs.limbs.count {
            var carry: UInt64 = 0
            let a = lhs.limbs[i]
            for j in 0..<rhs.limbs.count {
                let (hi, lo) = a.multipliedFullWidth(by: rhs.limbs[j])
                let (s1, c1) = result[i + j].addingReportingOverflow(lo)
                let (s2, c2) = s1.addingReportingOverflow(carry)
                result[i + j] = s2
                carry = hi &+ (c1 ? 1 : 0) &+ (c2 ? 1 : 0)
            }
            result[i + rhs.limbs.count] &+= carry
        }
        return BigUInt(limbs: result)
    }

    public func shiftedRight(by bits: Int) -> BigUInt {
        guard bits > 0 && !isZero else { return self }
        let wordShift = bits / 64
        let bitShift = bits % 64
        guard wordShift < limbs.count else { return .zero }
        if bitShift == 0 {
            return BigUInt(limbs: Array(limbs[wordShift...]))
        }
        var result = [UInt64]()
        result.reserveCapacity(limbs.count - wordShift)
        for i in wordShift..<limbs.count {
            var word = limbs[i] >> bitShift
            if i + 1 < limbs.count {
                word |= limbs[i + 1] << (64 - bitShift)
            }
            result.append(word)
        }
        return BigUInt(limbs: result)
    }

    public func shiftedLeft(by bits: Int) -> BigUInt {
        guard bits > 0 && !isZero else { return self }
        let wordShift = bits / 64
        let bitShift = bits % 64
        var result = Array(repeating: UInt64(0), count: wordShift)
        if bitShift == 0 {
            result.append(contentsOf: limbs)
            return BigUInt(limbs: result)
        }
        var carry: UInt64 = 0
        for limb in limbs {
            result.append((limb << bitShift) | carry)
            carry = limb >> (64 - bitShift)
        }
        if carry != 0 {
            result.append(carry)
        }
        return BigUInt(limbs: result)
    }

    /// Computes `self % modulus` using bit-aligned long division.
    public func modulo(_ modulus: BigUInt) -> BigUInt {
        precondition(!modulus.isZero, "Division by zero")
        if self < modulus { return self }
        var remainder = self
        let modBits = modulus.bitWidth
        while remainder >= modulus {
            let shift = remainder.bitWidth - modBits
            var shifted = modulus.shiftedLeft(by: shift)
            if shifted > remainder {
                shifted = modulus.shiftedLeft(by: shift - 1)
            }
            remainder = remainder - shifted
        }
        return remainder
    }

    /// Computes `(self ^ exponent) mod modulus`.
    /// Uses Montgomery multiplication for odd moduli (including all safe primes).
    public func modPow(_ exponent: BigUInt, modulus: BigUInt) -> BigUInt {
        precondition(!modulus.isZero, "Modulus must be non-zero")
        if modulus == .one { return .zero }
        if exponent.isZero { return .one }

        if modulus.isOdd {
            return montgomeryModPow(base: self.modulo(modulus), exponent: exponent, modulus: modulus)
        }

        var result = BigUInt.one
        var base = self.modulo(modulus)
        for i in 0..<exponent.bitWidth {
            if exponent.bit(at: i) {
                result = (result * base).modulo(modulus)
            }
            base = (base * base).modulo(modulus)
        }
        return result
    }

    // MARK: - Montgomery Reduction (CIOS)

    /// Computes `-m[0]^-1 mod 2^64` via Newton-Raphson iteration (requires odd `m0`).
    private static func montgomeryInverse(_ m0: UInt64) -> UInt64 {
        var inv: UInt64 = 1
        for _ in 0..<6 {
            inv = inv &* (2 &- m0 &* inv)
        }
        return 0 &- inv
    }

    /// Coarsely Integrated Operand Scanning (CIOS) Montgomery multiplication:
    /// computes `a * b * R^-1 mod m` where `R = 2^(64 * n)`.
    private static func montgomeryMultiply(
        _ a: [UInt64],
        _ b: [UInt64],
        modulus m: [UInt64],
        mPrime: UInt64
    ) -> [UInt64] {
        let n = m.count
        var t = Array(repeating: UInt64(0), count: n + 2)

        for i in 0..<n {
            let ai = a[i]
            var carry: UInt64 = 0
            for j in 0..<n {
                let (hi, lo) = ai.multipliedFullWidth(by: b[j])
                let (s1, c1) = t[j].addingReportingOverflow(lo)
                let (s2, c2) = s1.addingReportingOverflow(carry)
                t[j] = s2
                carry = hi &+ (c1 ? 1 : 0) &+ (c2 ? 1 : 0)
            }
            let (s3, c3) = t[n].addingReportingOverflow(carry)
            t[n] = s3
            t[n + 1] &+= c3 ? 1 : 0

            let u = t[0] &* mPrime
            let (hi0, lo0) = u.multipliedFullWidth(by: m[0])
            let (_, c0) = t[0].addingReportingOverflow(lo0)
            carry = hi0 &+ (c0 ? 1 : 0)

            for j in 1..<n {
                let (hi, lo) = u.multipliedFullWidth(by: m[j])
                let (s1, c1) = t[j].addingReportingOverflow(lo)
                let (s2, c2) = s1.addingReportingOverflow(carry)
                t[j - 1] = s2
                carry = hi &+ (c1 ? 1 : 0) &+ (c2 ? 1 : 0)
            }
            let (sn1, cn1) = t[n].addingReportingOverflow(carry)
            t[n - 1] = sn1
            t[n] = t[n + 1] &+ (cn1 ? 1 : 0)
            t[n + 1] = 0
        }

        // Conditional final subtraction if t >= m
        var needsSub = t[n] != 0
        if !needsSub {
            for i in stride(from: n - 1, through: 0, by: -1) {
                if t[i] != m[i] {
                    needsSub = t[i] > m[i]
                    break
                }
                if i == 0 {
                    needsSub = true
                }
            }
        }

        var result = Array(t[0..<n])
        if needsSub {
            var borrow: UInt64 = 0
            for i in 0..<n {
                let (d1, o1) = result[i].subtractingReportingOverflow(m[i])
                let (d2, o2) = d1.subtractingReportingOverflow(borrow)
                result[i] = d2
                borrow = (o1 ? 1 : 0) + (o2 ? 1 : 0)
            }
        }
        return result
    }

    private func montgomeryModPow(base: BigUInt, exponent: BigUInt, modulus: BigUInt) -> BigUInt {
        let m = modulus.limbs
        let n = m.count
        let mPrime = BigUInt.montgomeryInverse(m[0])

        func pad(_ x: BigUInt) -> [UInt64] {
            var arr = x.limbs
            if arr.count < n {
                arr.append(contentsOf: repeatElement(0, count: n - arr.count))
            }
            return arr
        }

        // R^2 mod m = (2^(64*n))^2 mod m = 2^(128*n) mod m
        let r2 = BigUInt.one.shiftedLeft(by: 128 * n).modulo(modulus)
        let r2Limbs = pad(r2)
        let oneLimbs = pad(.one)

        var acc = BigUInt.montgomeryMultiply(oneLimbs, r2Limbs, modulus: m, mPrime: mPrime)
        let baseMont = BigUInt.montgomeryMultiply(pad(base), r2Limbs, modulus: m, mPrime: mPrime)

        for i in stride(from: exponent.bitWidth - 1, through: 0, by: -1) {
            acc = BigUInt.montgomeryMultiply(acc, acc, modulus: m, mPrime: mPrime)
            if exponent.bit(at: i) {
                acc = BigUInt.montgomeryMultiply(acc, baseMont, modulus: m, mPrime: mPrime)
            }
        }

        // Convert back from Montgomery form: acc * 1 * R^-1 mod m
        let finalLimbs = BigUInt.montgomeryMultiply(acc, oneLimbs, modulus: m, mPrime: mPrime)
        return BigUInt(limbs: finalLimbs)
    }
}
