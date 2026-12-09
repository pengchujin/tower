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

    /// INI sections that carry node credentials or subscription addresses:
    /// Surge / Loon `[Proxy]`, Surge `[WireGuard <name>]` (private and
    /// pre-shared keys), Quantumult X `[server_local]` / `[server_remote]` and
    /// Loon `[Remote Proxy]`.
    private static func isCredentialSection(_ header: String) -> Bool {
        let name = header.dropFirst().dropLast()
            .trimmingCharacters(in: .whitespaces)
            .lowercased()
        return ["proxy", "server_local", "server_remote", "remote proxy"].contains(name)
            || name == "wireguard" || name.hasPrefix("wireguard ")
    }

    private static func removingNodeSections(from text: String) -> String {
        // A UTF-8 BOM in front of `proxies:` or `[Proxy]` would otherwise hide
        // the header from every check below.
        let source = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let lines = source.components(separatedBy: .newlines)
        var output: [String] = []
        var skipsINIProxySection = false
        var skipsYAMLNodeSection = false

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            let indent = rawLine.prefix { $0 == " " || $0 == "\t" }.count

            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                skipsINIProxySection = isCredentialSection(trimmed)
                if skipsINIProxySection { continue }
            }
            if skipsINIProxySection { continue }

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
