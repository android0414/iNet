import Darwin
import Foundation

public struct LANAddress: Equatable, Hashable, Sendable {
    public let interfaceName: String
    public let address: String

    public init(interfaceName: String, address: String) {
        self.interfaceName = interfaceName
        self.address = address
    }
}

public enum LANAddressResolver {
    /// Returns active, non-loopback IPv4 addresses suitable for phone proxy configuration.
    public static func sharedIPv4Addresses() -> [LANAddress] {
        var firstAddress: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&firstAddress) == 0, let firstAddress else {
            return []
        }
        defer { freeifaddrs(firstAddress) }

        var addresses: [LANAddress] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddress
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }

            let flags = Int32(bitPattern: current.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0 else {
                continue
            }
            guard let rawAddress = current.pointee.ifa_addr,
                  Int32(rawAddress.pointee.sa_family) == AF_INET else {
                continue
            }

            let interfaceName = String(cString: current.pointee.ifa_name)
            guard !shouldSkip(interfaceName) else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let status = getnameinfo(
                rawAddress,
                socklen_t(rawAddress.pointee.sa_len),
                &host,
                socklen_t(host.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard status == 0 else { continue }

            let text = host.withUnsafeBufferPointer { buffer in
                String(cString: buffer.baseAddress!)
            }
            guard !text.hasPrefix("127."), !text.hasPrefix("169.254.") else { continue }
            guard !addresses.contains(where: { $0.address == text }) else { continue }
            addresses.append(LANAddress(interfaceName: interfaceName, address: text))
        }

        return addresses.sorted { lhs, rhs in
            let leftRank = rank(lhs.interfaceName)
            let rightRank = rank(rhs.interfaceName)
            if leftRank != rightRank { return leftRank < rightRank }
            if lhs.interfaceName != rhs.interfaceName {
                return lhs.interfaceName < rhs.interfaceName
            }
            return lhs.address < rhs.address
        }
    }

    private static func rank(_ interfaceName: String) -> Int {
        if interfaceName == "en0" { return 0 }
        if interfaceName == "en1" { return 1 }
        if interfaceName.hasPrefix("en") { return 2 }
        return 3
    }

    private static func shouldSkip(_ interfaceName: String) -> Bool {
        let skippedPrefixes = ["lo", "utun", "awdl", "llw", "gif", "stf", "anpi", "ap", "vmenet"]
        return skippedPrefixes.contains { interfaceName.hasPrefix($0) }
    }
}
