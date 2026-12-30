import Foundation
import Network

/// Decodes a wg-quick profile into display metadata for the import preview.
/// Errors are actionable and never quote secret values. The accepted grammar
/// follows wg-quick: lines strip at the first `#`, `[Interface]` and
/// `[Peer]` sections, `Key = Value` pairs where the last value for a
/// repeated key wins, and address fields that accept omitted prefixes at
/// their family maximum. One divergence: wg-quick accumulates repeated
/// `Address` and `DNS` lines; this parser keeps the last value only.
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

    private static let hooks: Set<String> = ["preup", "predown", "postup", "postdown"]
    private static let interfaceFields: Set<String> = ["privatekey", "address", "dns", "mtu", "listenport"]
    private static let peerFields: Set<String> =
        ["publickey", "presharedkey", "allowedips", "endpoint", "persistentkeepalive"]

    /// Parses the profile text and returns what the user should confirm
    /// before anything is saved.
    static func preview(name: String?, text: String) throws(Failure) -> Preview {
        try Preview(name: name, decoded: decode(text))
    }

    /// Parses the whole profile under the same rules as the preview.
    static func decode(_ text: String) throws(Failure) -> Decoded {
        let sections = Self.parseSections(text)
        guard let interface = Self.mergedInterface(in: sections) else {
            throw sections.isEmpty ? Failure.empty : Failure.missingInterfaceSection
        }

        let peers = sections.filter { $0.name == "peer" }
        guard let peer = peers.first else { throw Failure.missingPeerSection }
        guard peers.count == 1 else { throw Failure.multiplePeerSections }

        try Self.rejectUnsupported(in: interface, allowed: interfaceFields)
        try Self.rejectUnsupported(in: peer, allowed: peerFields)

        let privateKeyValue = try Self.required("privatekey", in: interface)
        let privateKey = try Self.key(privateKeyValue, otherwise: Failure.invalidPrivateKey)

        let addresses = try Self.list("address", in: interface)
            .map { value throws(Failure) -> String in
                guard let parsed = Self.parseAddress(value) else { throw Failure.invalidAddress("Address") }
                return parsed
            }

        let dns = Self.optional("dns", in: interface).map(Self.splitList) ?? [String]()
        let dnsServers = try dns.map { server throws(Failure) -> String in
            guard let parsed = Self.parseIPAddress(server) else { throw Failure.invalidDNS }
            return parsed
        }

        let mtu = try number("mtu", in: interface, failure: .invalidMTU)
        let listenPort = try number("listenport", in: interface, failure: .invalidListenPort)

        let publicKeyValue = try Self.required("publickey", in: peer)
        let publicKey = try Self.key(publicKeyValue, otherwise: Failure.invalidPublicKey)
        let presharedKey = try Self.optional("presharedkey", in: peer)
            .map { value throws(Failure) -> Data in
                try Self.key(value, otherwise: Failure.invalidPresharedKey)
            }

        let allowedIPs = try Self.list("allowedips", in: peer).map { value throws(Failure) -> String in
            guard let parsed = Self.parseAddress(value) else { throw Failure.invalidAddress("AllowedIPs") }
            return parsed
        }

        let endpointValue = try Self.required("endpoint", in: peer)
        guard let endpoint = Self.parsedEndpoint(endpointValue) else { throw Failure.invalidEndpoint }

        let keepalive = try Self.number("persistentkeepalive", in: peer, failure: Failure.invalidKeepalive)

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
}

/// The parsing internals, kept out of the type body to stay readable.
private extension ProfileImport {
    // MARK: - Parsing

    private struct Section {
        /// The section name in lower case, the way wg-quick compares it.
        let name: String
        /// Canonical lower-case keys, the way wg-quick matches them.
        private(set) var values = [String: String]()
        /// The spelling each key was written with, for error messages.
        private(set) var spellings = [String: String]()

        mutating func set(_ key: String, _ value: String) {
            let canonical = key.lowercased()
            values[canonical] = value
            spellings[canonical] = key
        }

        /// Folds a repeated section into this one; the last value wins.
        mutating func merge(_ other: Section) {
            for (key, value) in other.values {
                set(other.spellings[key] ?? key, value)
            }
        }
    }

    /// wg-quick treats repeated [Interface] sections as one merged section,
    /// so every key in every section is validated together.
    private static func mergedInterface(in sections: [Section]) -> Section? {
        var merged: Section?
        for section in sections where section.name == "interface" {
            if merged == nil {
                merged = section
            } else {
                merged?.merge(section)
            }
        }
        return merged
    }

    private static func parseSections(_ text: String) -> [Section] {
        var sections: [Section] = []
        // Files from other platforms bring a byte order mark or CRLF endings,
        // which Swift reads as a single character.
        let lines = text.hasPrefix("\u{FEFF}") ? text.dropFirst() : text[...]
        for rawLine in lines.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            // wg-quick strips every line at the first hash, so a comment may
            // also trail a value; what remains empty is skipped.
            let line = rawLine.prefix(while: { $0 != "#" }).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty {
                continue
            }
            if line.hasPrefix("["), line.hasSuffix("]") {
                let name = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                sections.append(Section(name: name.lowercased()))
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
            let spelling = section.spellings[key] ?? key
            if hooks.contains(key) {
                throw Failure.unsupportedHook(spelling)
            }
            if !allowed.contains(key) {
                throw Failure.unsupportedField(spelling)
            }
        }
    }

    private static func required(_ key: String, in section: Section) throws(Failure) -> String {
        guard let value = section.values[key]?.trimmingCharacters(in: .whitespaces), !value.isEmpty else {
            throw Failure.missingField(canonicalField(key))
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

    /// The spelled-out field name the messages use.
    private static func canonicalField(_ key: String) -> String {
        let known = ["PrivateKey", "Address", "DNS", "MTU", "ListenPort", "PublicKey", "PresharedKey",
                     "AllowedIPs", "Endpoint", "PersistentKeepalive"]
        return key.isEmpty ? key
            : (known.first { $0.lowercased() == key } ?? key)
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
    /// Longer input is not an address: the bounds reject oversized junk the
    /// platform parsers may still accept.
    private static func parseIPAddress(_ value: String) -> String? {
        guard value.count <= 64 else { return nil }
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
            guard IPv6Address(hostPart) != nil else { return nil }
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
