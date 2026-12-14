import Foundation
import Network

/// Decodes a wg-quick profile into display metadata for the import preview.
/// Errors are actionable and never quote secret values. The accepted grammar
/// follows wg-quick: `#` comment lines, `[Interface]` and `[Peer]` sections,
/// `Key = Value` pairs where the last value for a repeated key wins, and
/// address fields that accept omitted prefixes at their family maximum.
enum ProfileImport {
    struct PeerSummary: Equatable {
        let endpoint: String
        let allowedIPs: [String]
        let persistentKeepalive: UInt16?
    }

    /// What the user confirms before anything is saved. It carries no key
    /// material.
    struct Preview: Equatable {
        let name: String?
        let addresses: [String]
        let dnsServers: [String]
        let mtu: UInt16?
        let listenPort: UInt16?
        let peer: PeerSummary

        init(name: String?, decoded: Decoded) {
            self.name = name
            addresses = decoded.addresses
            dnsServers = decoded.dnsServers
            mtu = decoded.mtu
            listenPort = decoded.listenPort
            peer = PeerSummary(
                endpoint: decoded.peer.endpoint,
                allowedIPs: decoded.peer.allowedIPs,
                persistentKeepalive: decoded.peer.persistentKeepalive
            )
        }
    }

    /// The whole profile, key material included. Only the tunnel provider
    /// consumes it; the host shows the preview instead.
    struct Decoded: Equatable, Sendable {
        let privateKey: Data
        let addresses: [String]
        let dnsServers: [String]
        let mtu: UInt16?
        let listenPort: UInt16?
        let peer: DecodedPeer
    }

    struct DecodedPeer: Equatable, Sendable {
        let publicKey: Data
        let presharedKey: Data?
        let endpoint: String
        let allowedIPs: [String]
        let persistentKeepalive: UInt16?
    }

    enum Failure: Error, Equatable, Hashable {
        case empty
        case missingInterfaceSection
        case missingPeerSection
        case multiplePeerSections
        case unsupportedHook(String)
        case unsupportedField(String)
        case missingField(String)
        case invalidPrivateKey
        case invalidPresharedKey
        case invalidPublicKey
        case invalidAddress(String)
        case invalidDNS
        case invalidEndpoint
        case invalidListenPort
        case invalidMTU
        case invalidKeepalive
    }

    private static let hooks: Set<String> = ["PreUp", "PreDown", "PostUp", "PostDown"]
    private static let interfaceFields: Set<String> = ["PrivateKey", "Address", "DNS", "MTU", "ListenPort"]
    private static let peerFields: Set<String> =
        ["PublicKey", "PresharedKey", "AllowedIPs", "Endpoint", "PersistentKeepalive"]

    /// Parses the profile text and returns what the user should confirm
    /// before anything is saved.
    static func preview(name: String?, text: String) throws(Failure) -> Preview {
        try Preview(name: name, decoded: decode(text))
    }

    /// Parses the whole profile under the same rules as the preview.
    static func decode(_ text: String) throws(Failure) -> Decoded {
        let sections = Self.parseSections(text)
        guard let interface = sections.last(where: { $0.name == "Interface" }) else {
            throw sections.isEmpty ? Failure.empty : Failure.missingInterfaceSection
        }

        let peers = sections.filter { $0.name == "Peer" }
        guard let peer = peers.first else { throw Failure.missingPeerSection }
        guard peers.count == 1 else { throw Failure.multiplePeerSections }

        try Self.rejectUnsupported(in: interface, allowed: interfaceFields)
        try Self.rejectUnsupported(in: peer, allowed: peerFields)

        let privateKeyValue = try Self.required("PrivateKey", in: interface)
        let privateKey = try Self.key(privateKeyValue, otherwise: Failure.invalidPrivateKey)

        let addresses = try Self.list("Address", in: interface)
            .map { value throws(Failure) -> String in
                guard let parsed = Self.parseAddress(value) else { throw Failure.invalidAddress("Address") }
                return parsed
            }

        let dns = Self.optional("DNS", in: interface).map(Self.splitList) ?? [String]()
        let dnsServers = try dns.map { server throws(Failure) -> String in
            guard let parsed = Self.parseIPAddress(server) else { throw Failure.invalidDNS }
            return parsed
        }

        let mtu = try number("MTU", in: interface, failure: .invalidMTU)
        let listenPort = try number("ListenPort", in: interface, failure: .invalidListenPort)

        let publicKeyValue = try Self.required("PublicKey", in: peer)
        let publicKey = try Self.key(publicKeyValue, otherwise: Failure.invalidPublicKey)
        let presharedKey = try Self.optional("PresharedKey", in: peer)
            .map { value throws(Failure) -> Data in
                try Self.key(value, otherwise: Failure.invalidPresharedKey)
            }

        let allowedIPs = try Self.list("AllowedIPs", in: peer).map { value throws(Failure) -> String in
            guard let parsed = Self.parseAddress(value) else { throw Failure.invalidAddress("AllowedIPs") }
            return parsed
        }

        let endpointValue = try Self.required("Endpoint", in: peer)
        guard let endpoint = Self.parsedEndpoint(endpointValue) else { throw Failure.invalidEndpoint }

        let keepalive = try Self.number("PersistentKeepalive", in: peer, failure: Failure.invalidKeepalive)

        return Decoded(
            privateKey: privateKey,
            addresses: addresses,
            dnsServers: dnsServers,
            mtu: mtu,
            listenPort: listenPort,
            peer: DecodedPeer(
                publicKey: publicKey,
                presharedKey: presharedKey,
                endpoint: Self.render(endpoint),
                allowedIPs: allowedIPs,
                persistentKeepalive: keepalive
            )
        )
    }

    // MARK: - Parsing

    private struct Section {
        let name: String
        private(set) var values = [String: String]()

        mutating func set(_ key: String, _ value: String) {
            values[key] = value
        }
    }

    private static func parseSections(_ text: String) -> [Section] {
        var sections: [Section] = []
        // Files from other platforms bring a byte order mark or CRLF endings,
        // which Swift reads as a single character.
        let lines = text.hasPrefix("\u{FEFF}") ? text.dropFirst() : text[...]
        for rawLine in lines.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") {
                continue
            }
            if line.hasPrefix("["), line.hasSuffix("]") {
                sections.append(Section(name: String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)))
                continue
            }
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, var section = sections.popLast() else { continue }
            section.set(parts[0].trimmingCharacters(in: .whitespaces), parts[1].trimmingCharacters(in: .whitespaces))
            sections.append(section)
        }
        return sections
    }

    private static func rejectUnsupported(in section: Section, allowed: Set<String>) throws(Failure) {
        for key in section.values.keys.sorted() {
            if hooks.contains(key) {
                throw Failure.unsupportedHook(key)
            }
            if !allowed.contains(key) {
                throw Failure.unsupportedField(key)
            }
        }
    }

    private static func required(_ key: String, in section: Section) throws(Failure) -> String {
        guard let value = section.values[key]?.trimmingCharacters(in: .whitespaces), !value.isEmpty else {
            throw Failure.missingField(key)
        }
        return value
    }

    private static func optional(_ key: String, in section: Section) -> String? {
        section.values[key]?.trimmingCharacters(in: .whitespaces)
    }

    private static func list(_ key: String, in section: Section) throws(Failure) -> [String] {
        try splitList(required(key, in: section))
    }

    private static func splitList(_ value: String) -> [String] {
        value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func number(_ key: String, in section: Section, failure: Failure) throws(Failure) -> UInt16? {
        guard let raw = optional(key, in: section), !raw.isEmpty else { return nil }
        guard let value = UInt16(raw) else { throw failure }
        return value
    }

    /// Decodes a 32-byte base64 key.
    private static func key(_ value: String, otherwise failure: Failure) throws(Failure) -> Data {
        guard let data = Data(base64Encoded: value), data.count == 32 else { throw failure }
        return data
    }

    /// Canonicalizes "host[/prefix]"; an omitted prefix takes the family
    /// maximum, matching wg-quick.
    private static func parseAddress(_ value: String) -> String? {
        let parts = value.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard let host = Self.parseIPAddress(String(parts[0])) else { return nil }
        if parts.count == 1 {
            return "\(host)/\(host.contains(":") ? 128 : 32)"
        }
        guard let prefix = UInt8(parts[1]) else { return nil }
        let maximum: UInt8 = parts[0].contains(":") ? 128 : 32
        return "\(host)/\(min(prefix, maximum))"
    }

    /// Accepts an IPv4 or IPv6 literal and returns its canonical form.
    private static func parseIPAddress(_ value: String) -> String? {
        if let ipv4 = IPv4Address(value) {
            return "\(ipv4)"
        }
        if let ipv6 = IPv6Address(value) {
            return "\(ipv6)"
        }
        return nil
    }

    private struct EndpointParts {
        let host: String
        let port: UInt16
    }

    /// Parses host:port and rejects an empty host part explicitly; port 0 is
    /// not a usable WireGuard endpoint.
    private static func parsedEndpoint(_ value: String) -> EndpointParts? {
        guard !value.isEmpty else { return nil }
        let hostPart: String
        let portPart: String
        if value.hasPrefix("[") {
            guard let close = value.firstIndex(of: "]"),
                  close > value.index(after: value.startIndex) else { return nil }
            let afterClose = value.index(after: close)
            guard afterClose < value.endIndex, value[afterClose] == ":" else { return nil }
            let hostStart = value.index(after: value.startIndex)
            hostPart = String(value[hostStart ..< close])
            portPart = String(value[value.index(after: afterClose)...])
        } else {
            guard let colon = value.firstIndex(of: ":"), colon > value.startIndex else { return nil }
            hostPart = String(value[..<colon])
            portPart = String(value[value.index(after: colon)...])
        }
        guard let port = UInt16(portPart), port != 0 else { return nil }
        if IPv4Address(hostPart) == nil, IPv6Address(hostPart) == nil {
            // A DNS name: keep the character set conservative like the
            // upstream parser does for host strings.
            let letters = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
            let allowed = CharacterSet(charactersIn: letters + "-._")
            guard !hostPart.isEmpty, hostPart.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        }
        return EndpointParts(host: hostPart, port: port)
    }

    private static func render(_ endpoint: EndpointParts) -> String {
        let isLiteral = IPv4Address(endpoint.host) != nil || IPv6Address(endpoint.host) != nil
        if isLiteral, endpoint.host.contains(":") {
            return "[\(endpoint.host)]:\(endpoint.port)"
        }
        return "\(endpoint.host):\(endpoint.port)"
    }
}

extension ProfileImport.Failure {
    /// What the user can do about it. Messages name fields, never values.
    var message: String {
        switch self {
        case .empty:
            "The file is empty."
        case .missingInterfaceSection:
            "The file has no [Interface] section."
        case .missingPeerSection:
            "The file has no [Peer] section."
        case .multiplePeerSections:
            "Bridger connects to one server. Use a file with a single [Peer] section."
        case let .unsupportedHook(field):
            "Scripts are not supported. Remove \(field) from the file."
        case let .unsupportedField(field):
            "\(field) is not supported. Remove it from the file."
        case let .missingField(field):
            "\(field) is missing from the file."
        case .invalidPrivateKey:
            "The private key is not valid. Export the profile again."
        case .invalidPresharedKey:
            "The preshared key is not valid. Export the profile again."
        case .invalidPublicKey:
            "The peer public key is not valid. Export the profile again."
        case let .invalidAddress(field):
            "\(field) is not a valid address or range."
        case .invalidDNS:
            "DNS is not a valid server address."
        case .invalidEndpoint:
            "Endpoint is not a valid host and port."
        case .invalidListenPort:
            "ListenPort is not a valid port."
        case .invalidMTU:
            "MTU is not a valid number."
        case .invalidKeepalive:
            "PersistentKeepalive is not a valid number."
        }
    }
}
