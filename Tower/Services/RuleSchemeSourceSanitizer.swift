import Foundation

/// Keeps the editable rule source without persisting imported proxy secrets.
/// Tower only needs policy groups, rules and network settings after parsing;
/// node-bearing sections are deliberately supplied by subscriptions instead.
struct RuleSchemeSourceSanitizer {
    private static let maximumStoredBytes = 512 * 1_024

    /// Stands in for a subscription address in `policy-path=`. The parser only
    /// reads that key as "this group takes every node", so the placeholder
    /// keeps the meaning without keeping the airport token.
    static let redactedPolicyPath = "tower-redacted-subscription"

    static func persistableText(_ text: String) -> String? {
        let sanitized = removingNodeSections(from: text)
        guard sanitized.lengthOfBytes(using: .utf8) <= maximumStoredBytes else {
            return nil
        }
        return sanitized
    }

    /// INI sections that carry node credentials, subscription addresses,
    /// Tailscale auth keys or MITM CA private keys.
    private static func isCredentialSection(_ headerName: String) -> Bool {
        let name = headerName.trimmingCharacters(in: .whitespaces).lowercased()
        if ["proxy", "server_local", "server_remote", "remote proxy", "mitm"].contains(name) {
            return true
        }
        return matchesNamedSection(name, prefix: "wireguard")
            || matchesNamedSection(name, prefix: "tailscale")
    }

    private static func matchesNamedSection(_ name: String, prefix: String) -> Bool {
        guard name == prefix || name.hasPrefix(prefix) else { return false }
        if name == prefix { return true }
        return name.dropFirst(prefix.count).first?.isWhitespace == true
    }

    /// Parses an INI section header like `[Proxy]` or `[Proxy] # comment`,
    /// returning the inner section name. Proxy lines like `[HK] Node = ss, ...`
    /// contain `=` and are never section headers.
    private static func iniSectionName(_ trimmedLine: String) -> String? {
        guard trimmedLine.hasPrefix("["), !trimmedLine.contains("=") else { return nil }
        guard let close = trimmedLine.firstIndex(of: "]") else { return nil }
        let trailing = trimmedLine[trimmedLine.index(after: close)...].trimmingCharacters(in: .whitespaces)
        guard trailing.isEmpty || trailing.hasPrefix("#") || trailing.hasPrefix(";") || trailing.hasPrefix("//") else {
            return nil
        }
        return String(trimmedLine[trimmedLine.index(after: trimmedLine.startIndex)..<close])
    }

    private static func removingNodeSections(from text: String) -> String {
        // A UTF-8 BOM in front of `proxies:` or `[Proxy]` would otherwise hide
        // the header from every check below.
        let source = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let lines = source.components(separatedBy: .newlines)
        var output: [String] = []
        var skipsINIProxySection = false
        var inGeneralSection = false
        var skipsYAMLNodeSection = false

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            let indent = rawLine.prefix { $0 == " " || $0 == "\t" }.count

            // Surge `#!MANAGED-CONFIG https://airport/sub?token=...` carries
            // the subscription URL and token on the first line of the profile.
            if trimmed.lowercased().hasPrefix("#!managed-config") { continue }

            if let sectionName = iniSectionName(trimmed) {
                skipsINIProxySection = isCredentialSection(sectionName)
                inGeneralSection = sectionName.trimmingCharacters(in: .whitespaces).lowercased() == "general"
                if skipsINIProxySection { continue }
            }
            if skipsINIProxySection { continue }

            // Surge `[General]` `http-api = secret@127.0.0.1:6171` holds the
            // HTTP API key.
            if inGeneralSection, isGeneralSecretEntry(trimmed) { continue }

            if indent == 0, isYAMLNodeSectionHeader(trimmed) {
                skipsYAMLNodeSection = true
                continue
            }
            if skipsYAMLNodeSection {
                if indent == 0, isYAMLTopLevelMappingEntry(trimmed) {
                    skipsYAMLNodeSection = false
                } else {
                    continue
                }
            }
            output.append(redactingPolicyPath(in: rawLine))
        }

        return output.joined(separator: "\n")
    }

    private static func isGeneralSecretEntry(_ trimmedLine: String) -> Bool {
        guard let equal = trimmedLine.firstIndex(of: "=") else { return false }
        let key = trimmedLine[..<equal].trimmingCharacters(in: .whitespaces).lowercased()
        return key == "http-api"
    }

    /// `名称 = select, policy-path=https://airport/sub?token=…` keeps the group
    /// but drops the address, which is a subscription credential.
    private static func redactingPolicyPath(in line: String) -> String {
        guard line.range(of: "policy-path", options: .caseInsensitive) != nil else { return line }
        let pattern = #"(?i)(policy-path\s*=\s*)("[^"]*"|[^,]*)"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return line }
        let range = NSRange(line.startIndex..., in: line)
        return expression.stringByReplacingMatches(
            in: line,
            range: range,
            withTemplate: "$1\(NSRegularExpression.escapedTemplate(for: redactedPolicyPath))"
        )
    }

    private static func isYAMLNodeSectionHeader(_ line: String) -> Bool {
        guard let separator = line.firstIndex(of: ":") else { return false }
        let key = line[..<separator]
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            .lowercased()
        // `authentication` holds inbound user:password pairs and `secret` the
        // controller key; neither is part of a rule template.
        return ["proxies", "proxy-providers", "authentication", "secret"].contains(key)
    }

    private static func isYAMLTopLevelMappingEntry(_ line: String) -> Bool {
        guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix("-") else {
            return false
        }
        return line.contains(":")
    }
}
