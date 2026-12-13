import Foundation
import WireGuardKit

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

    struct Preview: Equatable {
        let name: String?
        let addresses: [String]
        let dnsServers: [String]
        let mtu: UInt16?
        let listenPort: UInt16?
        let peer: PeerSummary
    }

    enum Failure: Error, Equatable {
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
    static func preview(name: String?, text: String) throws -> Preview {
        let sections = Self.parseSections(text)
        guard let interface = sections.last(where: { $0.name == "Interface" }) else {
            throw sections.isEmpty ? Failure.empty : Failure.missingInterfaceSection
        }

        let peers = sections.filter { $0.name == "Peer" }
        guard let peer = peers.first else { throw Failure.missingPeerSection }
        guard peers.count == 1 else { throw Failure.multiplePeerSections }

        try Self.rejectUnsupported(in: interface, allowed: interfaceFields)
        try Self.rejectUnsupported(in: peer, allowed: peerFields)

        let privateKey = try Self.required("PrivateKey", in: interface)
        guard Self.isValidKey(privateKey) else { throw Failure.invalidPrivateKey }

        let addresses = try Self.list("Address", in: interface)
            .map { value -> String in
                guard let range = IPAddressRange(from: value) else { throw Failure.invalidAddress("Address") }
                return range.stringRepresentation
            }

        let dns = Self.optional("DNS", in: interface).map(Self.splitList) ?? [String]()
        let dnsServers = try dns.map { server -> String in
            guard let parsed = DNSServer(from: server) else { throw Failure.invalidDNS }
            return parsed.stringRepresentation
        }

        let mtu = try number("MTU", in: interface, otherwise: .invalidMTU)
        let listenPort = try number("ListenPort", in: interface, otherwise: .invalidListenPort)

        let publicKey = try Self.required("PublicKey", in: peer)
        guard Self.isValidKey(publicKey) else { throw Failure.invalidPublicKey }
        if let preshared = Self.optional("PresharedKey", in: peer), !Self.isValidKey(preshared) {
            throw Failure.invalidPresharedKey
        }

        let allowedIPs = try Self.list("AllowedIPs", in: peer).map { value -> String in
            guard let range = IPAddressRange(from: value) else { throw Failure.invalidAddress("AllowedIPs") }
            return range.stringRepresentation
        }

        let endpointValue = try Self.required("Endpoint", in: peer)
        guard let endpoint = Self.parsedEndpoint(endpointValue) else { throw Failure.invalidEndpoint }

        let keepalive = try Self.number("PersistentKeepalive", in: peer, otherwise: Failure.invalidKeepalive)

        return Preview(
            name: name,
            addresses: addresses,
            dnsServers: dnsServers,
            mtu: mtu,
            listenPort: listenPort,
            peer: PeerSummary(endpoint: endpoint.stringRepresentation, allowedIPs: allowedIPs,
                              persistentKeepalive: keepalive)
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
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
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

    private static func rejectUnsupported(in section: Section, allowed: Set<String>) throws {
        for key in section.values.keys.sorted() {
            if hooks.contains(key) {
                throw Failure.unsupportedHook(key)
            }
            if !allowed.contains(key) {
                throw Failure.unsupportedField(key)
            }
        }
    }

    private static func required(_ key: String, in section: Section) throws -> String {
        guard let value = section.values[key]?.trimmingCharacters(in: .whitespaces), !value.isEmpty else {
            throw Failure.missingField(key)
        }
        return value
    }

    private static func optional(_ key: String, in section: Section) -> String? {
        section.values[key]?.trimmingCharacters(in: .whitespaces)
    }

    private static func list(_ key: String, in section: Section) throws -> [String] {
        try splitList(required(key, in: section))
    }

    private static func splitList(_ value: String) -> [String] {
        value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func number(_ key: String, in section: Section, otherwise failure: Failure) throws -> UInt16? {
        guard let raw = optional(key, in: section), !raw.isEmpty else { return nil }
        guard let value = UInt16(raw) else { throw failure }
        return value
    }

    private static func isValidKey(_ value: String) -> Bool {
        guard let data = Data(base64Encoded: value) else { return false }
        return data.count == 32
    }

    /// Parses host:port and rejects an empty host part explicitly; the
    /// vendored parser alone accepts values like ":51820".
    private static func parsedEndpoint(_ value: String) -> Endpoint? {
        guard !value.isEmpty else { return nil }
        if value.hasPrefix("[") {
            guard let close = value.firstIndex(of: "]"),
                  close > value.index(after: value.startIndex) else { return nil }
        } else {
            guard let colon = value.firstIndex(of: ":"), colon > value.startIndex else { return nil }
        }
        return Endpoint(from: value)
    }
}
