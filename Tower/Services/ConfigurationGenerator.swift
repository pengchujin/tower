import Foundation

/// Which reader of Surge's profile format a `.surge` export is for. Surfboard
/// takes the same dialect (the LAN `target=surfboard` alias) but documents a
/// narrower proxy matrix, `ConfigurationGenerator.surfboardAccepts`.
enum SurgeDialect: Hashable, Sendable {
    case surge
    case surfboard
}

struct ConfigurationGenerator {
    private static let manualGroupName = "手动切换"
    private static let nestedSelectGroupName = "🚀 节点选择"
    private static let nestedAutoGroupName = "♻️ 自动选择"
    private static let nestedManualGroupName = "🎛️ 手动切换"
    private static let directGroupName = "🎯 直接连接"
    private static let regionDefinitions = [
        RegionDefinition(code: "HK", name: "🇭🇰 香港"),
        RegionDefinition(code: "JP", name: "🇯🇵 日本"),
        RegionDefinition(code: "US", name: "🇺🇸 美国"),
        RegionDefinition(code: "SG", name: "🇸🇬 新加坡"),
        RegionDefinition(code: "TW", name: "🇹🇼 台湾"),
        RegionDefinition(code: "KR", name: "🇰🇷 韩国"),
        RegionDefinition(code: "GB", name: "🇬🇧 英国"),
        RegionDefinition(code: "DE", name: "🇩🇪 德国"),
        RegionDefinition(code: "FR", name: "🇫🇷 法国")
    ]
    private static let otherRegionsName = "🌍 其他地区"
    // Rule types Surge, Shadowrocket and Loon all accept in a [Rule] section.
    // The bundled snapshot currently uses DOMAIN-SUFFIX, IP-CIDR, DOMAIN,
    // IP-CIDR6, PROCESS-NAME, DOMAIN-KEYWORD and GEOIP; the rest are listed so a
    // future snapshot does not lose valid rules.
    private static let surgeFamilyRuleTypes: Set<String> = [
        "DOMAIN", "DOMAIN-SUFFIX", "DOMAIN-KEYWORD", "DOMAIN-SET", "DOMAIN-WILDCARD",
        "IP-CIDR", "IP-CIDR6", "IP6-CIDR", "IP-ASN", "GEOIP",
        "PROCESS-NAME", "USER-AGENT", "URL-REGEX", "RULE-SET",
        "DEST-PORT", "SRC-IP", "SRC-PORT", "IN-PORT", "PROTOCOL", "SUBNET",
        "AND", "OR", "NOT"
    ]

    private let rules: RuleRepository

    init(rules: RuleRepository = RuleRepository()) {
        self.rules = rules
    }

    func generate(
        nodes: [ProxyNode],
        preset: RulePreset,
        target: ClientTarget,
        countryCodes: [UUID: String] = [:],
        excludedKinds: Set<ProxyKind> = [],
        remoteSubscriptions: [RemoteSubscriptionLink] = [],
        supportedKindsOverride: Set<ProxyKind>? = nil,
        surgeDialect: SurgeDialect = .surge
    ) -> GeneratedConfiguration {
        let supported = uniquedNames(
            nodes.filter {
                writes(
                    $0,
                    to: target,
                    excluding: excludedKinds,
                    supportedKindsOverride: supportedKindsOverride,
                    surgeDialect: surgeDialect
                )
            },
            reservedNames: reservedProxyNames(for: preset)
        )
        let remoteEntries = remoteSubscriptionEntries(
            target.supportsEmbeddedRemoteSubscriptions ? remoteSubscriptions : []
        )
        let remoteSourceIDs = Set(remoteEntries.map(\.sourceID))
        let inlineNodes = supported.filter { node in
            node.sourceID.map(remoteSourceIDs.contains) != true
        }
        let regionGroups = makeRegionGroups(nodes: supported, countryCodes: countryCodes)
        let content: String
        switch target {
        case .clash, .clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty, .clashMi, .karing, .pharos:
            content = clash(
                nodes: supported,
                inlineNodes: inlineNodes,
                remoteSubscriptions: remoteEntries,
                preset: preset,
                regionGroups: regionGroups,
                target: target
            )
        case .surge, .surgeMac:
            content = surgeLike(
                nodes: supported,
                inlineNodes: inlineNodes,
                remoteSubscriptions: remoteEntries,
                preset: preset,
                regionGroups: regionGroups,
                shadowrocket: false,
                surgeDialect: surgeDialect,
                clientFingerprints: Self.writesSurgeClientFingerprint(target: target, surgeDialect: surgeDialect)
            )
        case .shadowrocket:
            // Shadowrocket accepts Clash YAML directly. Keeping nodes in that
            // structured form preserves connection fields which have no
            // reliable equivalent in its legacy one-line configuration
            // dialect (client fingerprints, port hopping and nested transport
            // options in particular).
            content = clash(
                nodes: supported,
                inlineNodes: inlineNodes,
                remoteSubscriptions: [],
                preset: preset,
                regionGroups: regionGroups,
                target: .shadowrocket
            )
        case .loon:
            content = loon(
                nodes: supported,
                inlineNodes: inlineNodes,
                remoteSubscriptions: remoteEntries,
                preset: preset,
                regionGroups: regionGroups
            )
        case .quanx:
            content = quanX(
                nodes: supported,
                inlineNodes: inlineNodes,
                remoteSubscriptions: remoteEntries,
                preset: preset,
                regionGroups: regionGroups
            )
        case .hiddify, .singBox:
            content = singBox(nodes: supported, preset: preset, regionGroups: regionGroups, target: target)
        case .egern:
            content = egern(
                nodes: supported,
                inlineNodes: inlineNodes,
                remoteSubscriptions: remoteEntries,
                preset: preset,
                regionGroups: regionGroups
            )
        case .v2box, .anywhere:
            content = ""
        }

        return GeneratedConfiguration(
            target: target,
            content: content,
            supportedNodeCount: inlineNodes.count,
            skippedNodeCount: nodes.filter { $0.sourceID.map(remoteSourceIDs.contains) != true }.count - inlineNodes.count,
            ruleCount: rules.count(for: preset),
            fileExtensionOverride: target == .shadowrocket ? "yaml" : nil,
            remoteSourceCount: remoteEntries.count,
            skippedNodes: skippedDetails(nodes: nodes, exported: inlineNodes, remoteSourceIDs: remoteSourceIDs, target: target, excludedKinds: excludedKinds, supportedKindsOverride: supportedKindsOverride, surgeDialect: surgeDialect)
        )
    }

    // MARK: - Imported schemes

    /// Generates from an imported scheme, reproducing the groups the source
    /// file declared instead of Tower's built-in policy layout.
    func generate(
        nodes: [ProxyNode],
        scheme: RuleScheme,
        target: ClientTarget,
        schemes: RuleSchemeRepository = RuleSchemeRepository(),
        excludedKinds: Set<ProxyKind> = [],
        preferRuleSets: Bool = true,
        remoteSubscriptions: [RemoteSubscriptionLink] = [],
        sourceURLHashes: [UUID: String] = [:],
        supportedKindsOverride: Set<ProxyKind>? = nil,
        surgeDialect: SurgeDialect = .surge
    ) -> GeneratedConfiguration {
        // Adapt a copy for this export; the saved source remains Smart so switching
        // back to a native client restores its original algorithm and options.
        var scheme = scheme
        var downgradedSmart = false
        var ignoredNotifications = false
        // Surge-only rejects become the target's nearest reject instead of
        // blocking the whole export; the request is refused either way.
        var substitutedPolicies: [String: String] = [:]
        let surfboard = surgeDialect == .surfboard && RoutingRuleCapabilities.surgeTargets.contains(target)
        func substituted(_ name: String) -> String {
            guard RoutingBuiltinPolicies.names.contains(name) else { return name }
            let replacement = surfboard
                ? Self.surfboardRejectSubstitute(for: name)
                : RoutingBuiltinPolicies.substitute(for: name, target: target)
            guard let replacement else { return name }
            substitutedPolicies[name] = replacement
            return replacement
        }
        scheme.rulesets = scheme.rulesets.map {
            var ruleset = RuleSchemeRuleset(groupName: substituted($0.groupName), resource: $0.resource, options: $0.options, provider: $0.provider)
            // The planner groups rules of one library rule set by origin.
            ruleset.origin = $0.origin
            return ruleset
        }
        scheme.groups = scheme.groups.map { group in
            RuleSchemeGroup(name: group.name, kind: group.kind,
                            members: group.members.map { member in
                                guard case .reference(let name) = member else { return member }
                                return .reference(substituted(name))
                            },
                            testURLString: group.testURLString, interval: group.interval, tolerance: group.tolerance,
                            algorithm: group.algorithm, sourceType: group.sourceType,
                            sourceFormat: group.sourceFormat, parameters: group.parameters,
                            isCustomNodeFilter: group.isCustomNodeFilter)
        }
        scheme.groups = scheme.groups.map { group in
            // Surfboard documents select, url-test, fallback, load-balance
            // and subnet groups, not Surge's smart.
            let downgrade = group.kind == .smart && (![ClientTarget.surge, .surgeMac, .egern].contains(target) || surfboard)
            var parameters = group.parameters
            // Source exclusions still constrain local materialization when the
            // destination cannot emit these native options. Keep their internal
            // meaning separate from the options passed to the client.
            if parameters?["tower-source-patterns"] != nil {
                for key in ["exclude-filter", "exclude-type"] {
                    if let value = parameters?[key] { parameters?["tower-source-" + key] = value }
                }
            }
            if downgrade {
                downgradedSmart = true
                parameters?["priorities"] = nil
                parameters?["tower-priority-order"] = nil
            }
            if parameters?["no-alert"] != nil,
               !nativeOptionKeys(sourceFormat: group.sourceFormat, target: target).contains("no-alert") {
                parameters?["no-alert"] = nil
                ignoredNotifications = true
            }
            return RuleSchemeGroup(name: group.name, kind: downgrade ? .urlTest : group.kind,
                                   members: group.members, testURLString: group.testURLString,
                                   interval: group.interval, tolerance: group.tolerance,
                                   algorithm: group.algorithm, sourceType: group.sourceType,
                                   sourceFormat: group.sourceFormat, parameters: parameters)
        }
        var adaptationDiagnostics: [String] = []
        scheme.groups = scheme.groups.map { group in
            let adapted = compatiblePolicy(group, target: target)
            if adapted.kind != group.kind || adapted.members != group.members || (adapted.parameters ?? [:]) != (group.parameters ?? [:]) {
                adaptationDiagnostics.append(String(localized: "策略组“\(group.name)”已兼容转换为\(adapted.kind.displayTitle)，不支持的参数已忽略。"))
            }
            return adapted
        }
        // After adaptation, before anything reads group names: where the
        // client draws the icon, the name loses the emoji it stands for.
        // Surfboard documents no group icon field, so it keeps the emoji.
        if !surfboard { scheme = scheme.withPolicyGroupIcons(for: target) }
        let supported = uniquedNames(
            nodes.filter {
                writes(
                    $0,
                    to: target,
                    excluding: excludedKinds,
                    supportedKindsOverride: supportedKindsOverride,
                    surgeDialect: surgeDialect
                )
            },
            reservedNames: Set(scheme.groups.map(\.name) + ["DIRECT", "REJECT", "direct", "reject"])
        )
        let remoteEntries = remoteSubscriptionEntries(
            target.supportsEmbeddedRemoteSubscriptions ? remoteSubscriptions : []
        )
        let remoteSourceIDs = Set(remoteEntries.map(\.sourceID))
        let graphIssues = RuleSchemePolicyValidator.validate(
            groups: scheme.groups,
            ruleTargets: scheme.rulesets.map(\.groupName),
            nodeNames: Set(supported.flatMap { [$0.name, NodeRegionResolver.displayName(for: $0)] }),
            allowUnresolvedPatterns: !remoteEntries.isEmpty
        )
        let resolved = resolveGroups(
            scheme: scheme,
            nodes: supported,
            target: target,
            preserveUnresolvedPatterns: !remoteEntries.isEmpty,
            sourceURLHashes: sourceURLHashes,
            remoteSourceIDs: remoteSourceIDs
        )
        let explicitlyInlineNames = Set(resolved.flatMap(\.inlineNodeNames))
        let inlineNodes = supported.filter { node in
            node.sourceID.map(remoteSourceIDs.contains) != true
                || explicitlyInlineNames.contains(NodeRegionResolver.displayName(for: node))
        }
        var diagnostics: [String] = []
        diagnostics += policyCapabilityIssues(scheme.groups, target: target)
        diagnostics += graphIssues.filter { $0.code != .emptyGroup }.map { issue in
            let detail = issue.names.joined(separator: ", ")
            return String(localized: "策略组校验失败（\(issue.code.displayTitle)）：\(detail)。请修正后导出。")
        }
        let normalizedNames = scheme.groups.map { group in
            [.surge, .surgeMac, .loon, .quanx].contains(target) ? confName(group.name) : collapsingLineBreaks(group.name)
        }
        let collidedNames = Dictionary(grouping: normalizedNames, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted()
        if !collidedNames.isEmpty {
            let detail = collidedNames.joined(separator: ", ")
            let label = RuleSchemePolicyValidator.Code.duplicateGroupName.displayTitle
            diagnostics.append(String(localized: "策略组校验失败（\(label)）：\(detail)。请修正后导出。"))
        }
        // Surge fetches a DOMAIN-SET itself when it is referenced remotely;
        // every other list is read from this device's copy.
        let missingDomainSets = !([.surge, .surgeMac].contains(target) && preferRuleSets)
            && scheme.rulesets.contains { !schemes.hasDomainSetContent($0.resource) }
        let missingRuleLists = scheme.rulesets.contains { !$0.isBinaryRuleSet && !schemes.hasRuleListContent($0.resource) }
        if missingDomainSets || missingRuleLists {
            diagnostics.append(String(localized: "部分规则还没下载完成") + " · " + String(localized: "刷新规则"))
        }
        var capabilityBlocked = !diagnostics.isEmpty
        diagnostics += adaptationDiagnostics
        if downgradedSmart {
            diagnostics.append(String(localized: "当前客户端不支持 Smart，已转换为延迟优选。"))
        }
        if ignoredNotifications {
            diagnostics.append(String(localized: "已忽略当前客户端不支持的通知设置。"))
        }
        for (source, group) in zip(scheme.groups, resolved) where group.kind == .select
            && group.members == [builtinPolicyName("DIRECT", target: target)]
            && !(source.kind == .select && source.members == [.reference("DIRECT")]) {
            diagnostics.append(String(localized: "策略组“\(group.name)”没有可用节点：其他策略组不再引用它，规则直接指向它时走直连。"))
        }
        let knownPolicies = Set(scheme.groups.map(\.name)
            + supported.map { NodeRegionResolver.displayName(for: $0) }
            + Array(RoutingBuiltinPolicies.names))
        let references = scheme.groups.flatMap(\.members).compactMap { member -> String? in
            guard case .reference(let name) = member else { return nil }
            return name
        }
        let unknownPolicies = Set(scheme.rulesets.map(\.groupName) + references).subtracting(knownPolicies)
        if !unknownPolicies.isEmpty {
            let names = unknownPolicies.sorted().joined(separator: ", ")
            diagnostics.append(String(localized: "规则引用了不存在的策略组：\(names)。请修正规则后导出。"))
        }
        let rulePlan = RuleSetEmissionPlanner(repository: schemes).plan(
            for: scheme,
            target: target,
            preferRuleSets: preferRuleSets,
            allowsInlineSets: !surfboard,
            isExpressible: { mappedRule($0, policyName: "DIRECT", target: target, surgeDialect: surgeDialect) != nil }
        )
        var droppedOptionNames: Set<String> = []
        if !rulePlan.finalOptions.isEmpty,
           !RoutingRuleCapabilities.surgeTargets.contains(target) {
            // `dns-failed` and the notification options only change what Surge
            // does around FINAL; every other client falls through to FINAL anyway.
            let ignorable = RoutingRuleCapabilities.ignorableOptions.union(["dns-failed"])
            let kept = rulePlan.finalOptions.filter { !ignorable.contains(RoutingRuleCapabilities.optionKey($0)) }
            droppedOptionNames.formUnion(rulePlan.finalOptions.map(RoutingRuleCapabilities.optionKey).filter(ignorable.contains))
            if !kept.isEmpty {
                capabilityBlocked = true
                let body = (["FINAL", rulePlan.finalGroupName ?? ""] + kept).joined(separator: ",")
                diagnostics.append(String(localized: "无法转换规则：\(body) → \(target.name)。"))
            }
        }
        var unsupportedRuleCount = 0
        // A reject the client cannot express is left out rather than blocking
        // the export: those requests will not be blocked, and the notice at
        // the top of the list says so.
        var skippedRejectCount = 0
        var skippedProcessRuleCount = 0
        for resource in rulePlan.unreadableResources {
            if resource.policyName.uppercased().hasPrefix("REJECT") { skippedRejectCount += 1 }
            let file = resource.url.lastPathComponent
            diagnostics.append(String(localized: "\(target.name) 无法读取 MRS 规则集，已跳过：\(file)（\(resource.policyName)）。"))
        }
        for rule in rulePlan.inlineRules {
            if rule.line.contains("-matching") || rule.line.contains("notification-") || rule.line.contains("always-capture") {
                droppedOptionNames.formUnion(RoutingRuleCapabilities.droppedOptions(inRule: rule.line, target: target)
                    .map(RoutingRuleCapabilities.optionKey))
            }
            let supportedRule: Bool
            if target.usesSingBoxFormat { supportedRule = RoutingRuleCapabilities.singBoxCondition(rule.line) != nil }
            else if target == .egern { supportedRule = egernRule(rule.line, policy: rule.policyName) != nil }
            else { supportedRule = mappedRule(rule.line, policyName: rule.policyName, target: target, surgeDialect: surgeDialect) != nil }
            if !supportedRule {
                unsupportedRuleCount += 1
                if rule.policyName.uppercased().hasPrefix("REJECT") { skippedRejectCount += 1 }
                // Process rules come from lists written for desktop clients
                // (Surge Mac, mihomo); one line per process name made a
                // harmless skip look like a broken export.
                let type = rule.line.prefix { $0 != "," }.trimmingCharacters(in: .whitespaces).uppercased()
                if type.hasPrefix("PROCESS-") {
                    skippedProcessRuleCount += 1
                } else {
                    diagnostics.append(String(localized: "无法转换规则：\(rule.line) → \(target.name)。"))
                }
            }
        }
        if skippedProcessRuleCount > 0 {
            diagnostics.append(String(localized: "已跳过 \(skippedProcessRuleCount) 条进程规则（PROCESS-NAME 等）：\(target.name) 不支持按进程分流。"))
        }
        if skippedRejectCount > 0 {
            diagnostics.insert(String(localized: "\(skippedRejectCount) 条拦截规则无法在 \(target.name) 中表达，已跳过：这些请求不会被拦截。"), at: 0)
        }
        for policy in Set(scheme.rulesets.map(\.groupName) + references) where RoutingBuiltinPolicies.names.contains(policy)
            && !(surfboard ? Self.surfboardBuiltinPolicies.contains(policy.uppercased()) : RoutingBuiltinPolicies.supports(policy, target: target)) {
            capabilityBlocked = true
            diagnostics.append(String(localized: "当前客户端不支持内置策略：\(policy)。"))
        }
        for (policy, replacement) in substitutedPolicies.sorted(by: { $0.key < $1.key }) {
            diagnostics.append(String(localized: "已将内置策略 \(policy) 转换为 \(replacement)。"))
        }
        if !droppedOptionNames.isEmpty {
            let names = droppedOptionNames.sorted().joined(separator: ", ")
            diagnostics.append(String(localized: "已忽略当前客户端不支持的规则参数：\(names)。"))
        }
        let content: String
        switch target {
        case .clash, .clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty, .clashMi, .karing, .pharos:
            content = clashScheme(
                scheme,
                groups: resolved,
                nodes: supported,
                inlineNodes: inlineNodes,
                remoteSubscriptions: remoteEntries,
                target: target,
                rulePlan: rulePlan
            )
        case .shadowrocket:
            content = clashScheme(
                scheme,
                groups: resolved,
                nodes: supported,
                inlineNodes: inlineNodes,
                remoteSubscriptions: [],
                target: .shadowrocket,
                rulePlan: rulePlan
            )
        case .surge, .surgeMac:
            content = surgeLikeScheme(
                scheme,
                groups: resolved,
                nodes: supported,
                inlineNodes: inlineNodes,
                remoteSubscriptions: remoteEntries,
                target: target,
                rulePlan: rulePlan,
                surgeDialect: surgeDialect
            )
        case .loon:
            content = loonScheme(
                scheme,
                groups: resolved,
                nodes: supported,
                inlineNodes: inlineNodes,
                remoteSubscriptions: remoteEntries,
                rulePlan: rulePlan
            )
        case .quanx:
            content = quanXScheme(
                scheme,
                groups: resolved,
                nodes: supported,
                inlineNodes: inlineNodes,
                remoteSubscriptions: remoteEntries,
                rulePlan: rulePlan,
                catchAllURL: schemes.quanXCatchAllURL
            )
        case .hiddify, .singBox:
            content = singBoxScheme(
                scheme,
                groups: resolved,
                nodes: supported,
                rulePlan: rulePlan,
                target: target,
                dnsDomainRules: target == .singBox ? SingBoxDNSPolicy.domainRules(from: rulePlan.entries.flatMap { entry in
                    // The same names, in the same order, as the route rules:
                    // a list's domain SRS where there is one, else its lines.
                    switch entry {
                    case .remote(let resource) where resource.dnsDomainURL != nil:
                        return [SingBoxDNSPolicy.DomainSource.ruleSet(
                            tag: Self.singBoxDNSRuleSetTag(resource.identifier), policyName: resource.policyName)]
                    case .remote(let resource):
                        return resource.localLines.map {
                            .rule(RuleSetEmissionPlanner.InlineRule(policyName: resource.policyName, line: $0))
                        }
                    case .inline, .inlineSet:
                        return entry.localRules.map(SingBoxDNSPolicy.DomainSource.rule)
                    }
                }) : []
            )
        case .egern:
            content = egernScheme(
                scheme,
                groups: resolved,
                nodes: supported,
                inlineNodes: inlineNodes,
                remoteSubscriptions: remoteEntries,
                rulePlan: rulePlan
            )
        case .v2box, .anywhere:
            content = ""
        }

        return GeneratedConfiguration(
            target: target,
            content: unknownPolicies.isEmpty && !capabilityBlocked ? content : "",
            supportedNodeCount: inlineNodes.count,
            skippedNodeCount: nodes.filter { $0.sourceID.map(remoteSourceIDs.contains) != true }.count - inlineNodes.count,
            ruleCount: capabilityBlocked || !unknownPolicies.isEmpty ? 0 : max(0, ruleCount(for: scheme, schemes: schemes) - unsupportedRuleCount),
            fileExtensionOverride: target == .shadowrocket ? "yaml" : nil,
            remoteSourceCount: remoteEntries.count,
            diagnostics: diagnostics,
            hasInvalidPolicyReferences: !unknownPolicies.isEmpty || capabilityBlocked,
            skippedNodes: skippedDetails(nodes: nodes, exported: inlineNodes, remoteSourceIDs: remoteSourceIDs, target: target, excludedKinds: excludedKinds, supportedKindsOverride: supportedKindsOverride, surgeDialect: surgeDialect)
        )
    }

    /// Return nil when an algorithm has no faithful native representation.
    private func loadBalanceAlgorithm(_ value: String?, target: ClientTarget) -> String? {
        let raw = (value ?? "destination-hash").lowercased().replacingOccurrences(of: "_", with: "-")
        let kind: String
        switch raw {
        case "round-robin", "roundrobin": kind = "round-robin"
        case "hash", "dest-hash", "destination-hash", "consistent-hashing", "pcc", "persistent": kind = "hash"
        case "random": kind = "random"
        case "sticky-sessions": kind = "sticky-sessions"
        default: return nil
        }
        switch target {
        case .surge, .surgeMac: return kind == "random" ? "random" : kind == "hash" ? "persistent" : nil
        case .quanx: return kind == "round-robin" ? "round-robin" : kind == "hash" ? "dest-hash" : nil
        case .loon: return kind == "random" ? "Random" : kind == "hash" ? "PCC" : kind == "round-robin" ? "Round-Robin" : nil
        case .egern: return kind == "hash" ? "hash" : kind == "round-robin" ? "round_robin" : nil
        case .clash, .clashMi, .clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty:
            return kind == "hash" ? "consistent-hashing" : ["round-robin", "sticky-sessions"].contains(kind) ? kind : nil
        case .pharos: return kind == "hash" ? "consistent-hashing" : kind == "round-robin" ? kind : nil
        default: return nil
        }
    }

    private func stringArray(_ text: String?) -> [String]? {
        guard let text, let data = text.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String]
    }

    private func safeConditionalRules(_ text: String?) -> String? {
        guard let text, let data = text.data(using: .utf8),
              let rules = (try? JSONSerialization.jsonObject(with: data)) as? [[String: [String: String]]],
              rules.allSatisfy({ rule in
                  rule.count == 1 && rule.allSatisfy { key, value in
                      ["ssid", "bssid", "cellular"].contains(key)
                        && Set(value.keys) == Set(["match", "policy"])
                  }
              }),
              let encoded = try? JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys]) else { return nil }
        return String(data: encoded, encoding: .utf8)
    }

    private func validConditional(_ group: RuleSchemeGroup, target: ClientTarget) -> Bool {
        let parameters = group.parameters ?? [:]
        switch target {
        case .surge, .surgeMac:
            guard group.sourceFormat == "surge", let fields = stringArray(parameters["subnet-fields"]),
                  fields.contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("default=") || $0.hasPrefix("default =") }) else { return false }
            return fields.allSatisfy { $0.contains("=") && !$0.contains("\n") && !$0.contains("\r") }
        case .quanx:
            guard group.sourceFormat == "quanx", let fields = stringArray(parameters["ssid-members"]), fields.count >= 2 else { return false }
            return fields.enumerated().allSatisfy { offset, field in
                guard !field.contains("\n"), !field.contains("\r") else { return false }
                if offset < 2 { return true }
                guard let colon = field.firstIndex(of: ":") else { return false }
                // A literal comma in the SSID has no documented escape in QX;
                // reject instead of percent-encoding it into a different network.
                return !field[..<colon].contains(",")
            }
        case .egern:
            return group.sourceFormat == "egern" && parameters["default_policy"] != nil
                && safeConditionalRules(parameters["rules"]) != nil
                && Set(parameters.keys).isSubset(of: ["name", "rules", "default_policy", "type", "tower-source-bindings", "tower-source-tags", "tower-source-patterns"])
        default: return false
        }
    }

    /// Only pass through documented scalar options in the same dialect. Units
    /// and meanings are deliberately not guessed across clients.
    private func nativeOptionKeys(sourceFormat: String?, target: ClientTarget) -> Set<String> {
        switch (sourceFormat, target) {
        case ("surge", .surge), ("surge", .surgeMac): return ["timeout", "evaluate-before-use", "no-alert"]
        case ("surge", .loon): return ["max-timeout"]
        case ("quanx", .quanx): return ["alive-checking"]
        // mihomo's proxy-group docs list all six; the mihomo GUIs run that core.
        case ("clash", .clash), ("clash", .clashMi), ("clash", .clashVerge), ("clash", .clashMac),
             ("clash", .flClash), ("clash", .mihomoParty):
            return ["lazy", "timeout", "max-failed-times", "exclude-filter", "exclude-type", "disable-udp"]
        // The Clash app's own clash.md lists exclude-filter and disable-udp but
        // not max-failed-times or exclude-type.
        case ("clash", .clashApple): return ["lazy", "timeout", "exclude-filter", "disable-udp"]
        case ("clash", .pharos): return ["lazy", "timeout"]
        case ("egern", .egern): return ["timeout", "flatten", "block_quic"]
        case ("sing-box", .singBox), ("sing-box", .hiddify):
            return ["idle_timeout", "interrupt_exist_connections"]
        default: return []
        }
    }

    private func isSafeNativeOption(_ key: String, value: String) -> Bool {
        if ["no-alert", "evaluate-before-use"].contains(key) {
            return ["true", "false", "0", "1"].contains(value)
        }
        if ["evaluate-before-use", "no-alert", "alive-checking", "lazy", "disable-udp", "flatten", "block_quic", "interrupt_exist_connections"].contains(key) {
            return ["true", "false"].contains(value)
        }
        if ["timeout", "max-timeout", "max-failed-times"].contains(key) {
            return Int(value).map { $0 >= 0 } ?? false
        }
        if key == "idle_timeout" { return value.range(of: "^[0-9]+(ms|s|m|h)$", options: .regularExpression) != nil }
        if key == "exclude-filter" { return (try? NSRegularExpression(pattern: value)) != nil }
        if key == "exclude-type" { return value.range(of: "^[a-zA-Z0-9|_-]+$", options: .regularExpression) != nil }
        return false
    }

    private func nativeOptions(_ group: ResolvedSchemeGroup, target: ClientTarget) -> [(String, String)] {
        let allowed = nativeOptionKeys(sourceFormat: group.sourceFormat, target: target)
        return (group.parameters ?? [:]).filter { allowed.contains($0.key) && isSafeNativeOption($0.key, value: $0.value) }.sorted { $0.key < $1.key }
    }

    private func appendNativeOptions(_ group: ResolvedSchemeGroup, target: ClientTarget, to output: inout String) {
        let options = nativeOptions(group, target: target)
        if target == .egern, group.parameters?["flatten"] == "true", let filter = group.parameters?["filter"] {
            output += "      filter: \(yaml(filter))\n"
        }
        let icon = policyGroupIcon(group, target: target)
        guard !options.isEmpty || icon != nil else { return }
        if [.surge, .surgeMac, .loon, .quanx].contains(target) {
            if output.hasSuffix("\n") { output.removeLast() }
            output += options.map { ", \($0.0)=\(confValue($0.1))" }.joined()
            if let icon { output += ", \([.surge, .surgeMac].contains(target) ? "icon-url" : "img-url")=\(confValue(icon))" }
            output += "\n"
        } else {
            let indent = target == .egern ? "      " : "    "
            for (key, value) in options {
                let scalar = ["exclude-filter", "exclude-type"].contains(key) ? yaml(value) : value
                output += "\(indent)\(key): \(scalar)\n"
            }
            if let icon { output += "\(indent)icon: \(yaml(icon))\n" }
        }
    }

    /// The image URL or SF Symbol set by `withPolicyGroupIcons`, for a client that takes one.
    private func policyGroupIcon(_ group: ResolvedSchemeGroup, target: ClientTarget) -> String? {
        guard PolicyGroupIconSupport.writesIcons.contains(target),
              let icon = group.parameters?[PolicyGroupIconSupport.parameterKey] else { return nil }
        if PolicyGroupIconSupport.circleIcons.contains(target),
           icon.range(of: #"^[a-z0-9]+(\.[a-z0-9]+)*\.system$"#, options: .regularExpression) != nil {
            return icon
        }
        guard let url = URL(string: icon), url.scheme == "https" else { return nil }
        return url.absoluteString
    }

    private func orderedEgernPriorities(_ parameters: [String: String]?) -> [(String, String)]? {
        guard let raw = parameters?["priorities"], let data = raw.data(using: .utf8),
              let values = (try? JSONSerialization.jsonObject(with: data)) as? [String: NSNumber],
              !values.isEmpty,
              values.allSatisfy({ (try? NSRegularExpression(pattern: $0.key)) != nil && $0.value.doubleValue.isFinite && $0.value.doubleValue >= 0 }) else { return nil }
        let order: [String]
        if let declared = stringArray(parameters?["tower-priority-order"]) {
            guard declared.count == values.count, Set(declared) == Set(values.keys) else { return nil }
            order = declared
        } else {
            // With no source-order metadata, reordering is safe only when every coefficient is equal.
            guard Set(values.values.map(\.doubleValue)).count <= 1 else { return nil }
            order = values.keys.sorted()
        }
        return order.compactMap { key in values[key].map { (key, $0.stringValue) } }
    }

    private func supportsPolicyKind(_ group: RuleSchemeGroup, target: ClientTarget) -> Bool {
            switch group.kind {
            case .select, .urlTest: return true
            case .smart: return [.surge, .surgeMac, .egern].contains(target)
            case .fallback: return [.surge, .surgeMac, .quanx, .clash, .clashMi, .clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty, .pharos, .loon, .egern, .shadowrocket].contains(target)
            case .loadBalance: return loadBalanceAlgorithm(group.algorithm, target: target) != nil
            case .relay: return [.clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty, .pharos].contains(target) || (target == .loon && group.sourceType == "chain")
            case .conditional: return validConditional(group, target: target)
            case .unsupported: return false
            }
    }

    /// Export-only adaptation; never overwrite the user's original policy model.
    private func compatiblePolicy(_ group: RuleSchemeGroup, target: ClientTarget) -> RuleSchemeGroup {
        var kind = group.kind
        var members = group.members
        var parameters = group.parameters ?? [:]
        if !supportsPolicyKind(group, target: target) {
            switch kind {
            case .smart, .fallback, .loadBalance: kind = .urlTest
            case .conditional:
                kind = .select
                var defaultPolicy = parameters["default_policy"]
                if group.sourceFormat == "surge", let fields = stringArray(parameters["subnet-fields"]) {
                    defaultPolicy = fields.compactMap { field -> String? in
                        let pair = field.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                        return pair.count == 2 && pair[0] == "default" ? pair[1] : nil
                    }.first
                } else if group.sourceFormat == "quanx" {
                    defaultPolicy = stringArray(parameters["ssid-members"])?.first
                }
                if let defaultPolicy, !defaultPolicy.isEmpty { members = [.reference(defaultPolicy)] }
            case .relay, .unsupported: kind = .select
            case .select, .urlTest: break
            }
            for key in ["subnet-fields", "ssid-members", "default_policy", "rules", "priorities", "tower-priority-order"] {
                parameters[key] = nil
            }
        }
        func copy(_ options: [String: String]) -> RuleSchemeGroup {
            RuleSchemeGroup(name: group.name, kind: kind, members: members,
                testURLString: group.testURLString, interval: group.interval, tolerance: group.tolerance,
                algorithm: group.algorithm, sourceType: group.sourceType,
                sourceFormat: group.sourceFormat, parameters: options.isEmpty ? nil : options)
        }
        // Conditional data and priority maps must be validated together, not one key at a time.
        let compoundKeys: Set<String> = kind == .conditional
            ? ["subnet-fields", "ssid-members", "default_policy", "rules"]
            : kind == .smart ? ["priorities", "tower-priority-order"] : []
        let compound = parameters.filter { compoundKeys.contains($0.key) }
        if !compound.isEmpty && !policyCapabilityIssues([copy(compound)], target: target).isEmpty {
            for key in compoundKeys { parameters[key] = nil }
        }
        for (key, value) in parameters where !compoundKeys.contains(key) {
            var probe = compound
            probe[key] = value
            if !policyCapabilityIssues([copy(probe)], target: target).isEmpty {
                parameters[key] = nil
            }
        }
        return copy(parameters)
    }

    private func policyCapabilityIssues(_ groups: [RuleSchemeGroup], target: ClientTarget) -> [String] {
        groups.compactMap { group in
            let supported = supportsPolicyKind(group, target: target)
            // Source structure and fields already represented by the model are
            // not raw output. Never copy arbitrary source options into another dialect.
            let represented: Set<String> = ["name", "tag", "type", "proxies", "policies", "outbounds", "url", PolicyGroupIconSupport.parameterKey, "latency_test_url", "interval", "check-interval", "tolerance", "algorithm", "strategy", "persistent", "raw-fields", "include-other-group", "include-all-proxies", "include-all", "policy-path", "policy-regex-filter", "server-tag-regex", "filter", "use", "urls", "update-interval", "update_interval", "icon", "hidden", "resource-tag-regex", "tower-source-bindings", "tower-source-tags", "tower-source-patterns"]
            let unhandled = (group.parameters ?? [:]).filter { key, value in
                if ["resource-tag-regex", "server-tag-regex", "filter", "policy-regex-filter"].contains(key) { return (try? NSRegularExpression(pattern: value)) == nil }
                if key == "tower-source-bindings" {
                    guard let data = value.data(using: .utf8),
                          (try? JSONSerialization.jsonObject(with: data)) is [String: String] else { return true }
                    return false
                }
                if ["tower-source-patterns", "tower-source-tags"].contains(key) { return stringArray(value) == nil }
                if key == "tower-source-exclude-filter" { return !isSafeNativeOption("exclude-filter", value: value) }
                if key == "tower-source-exclude-type" { return !isSafeNativeOption("exclude-type", value: value) }
                if represented.contains(key) { return false }
                if nativeOptionKeys(sourceFormat: group.sourceFormat, target: target).contains(key),
                   isSafeNativeOption(key, value: value) { return false }
                if group.kind == .conditional, validConditional(group, target: target) { return false }
                if key == "alive-checking", value == "false" { return false }
                if key == "tower-priority-order", target == .egern, group.kind == .smart { return stringArray(value) == nil }
                if key == "priorities", target == .egern, group.kind == .smart {
                    return orderedEgernPriorities(group.parameters) == nil
                }
                return true
            }.keys.sorted()
            guard !supported || !unhandled.isEmpty else { return nil }
            let type = ([group.sourceType ?? group.kind.rawValue] + unhandled).joined(separator: ", ")
            return String(localized: "策略组“\(group.name)”的类型或参数（\(type)）无法在 \(target.rawValue) 中保持原意，请先修改策略组。")
        }
    }

    /// Generates the remote node resource expected by clients that can add a
    /// subscription without replacing their rules and policy groups.
    func generateNodeSubscription(
        nodes: [ProxyNode],
        target: ClientTarget,
        excludedKinds: Set<ProxyKind> = [],
        profileName: String = TowerBrand.localizedName,
        supportedKindsOverride: Set<ProxyKind>? = nil,
        surgeDialect: SurgeDialect = .surge
    ) -> GeneratedConfiguration {
        guard target.supportsNodesOnlyExport else {
            return GeneratedConfiguration(
                target: target,
                content: "",
                supportedNodeCount: 0,
                skippedNodeCount: nodes.count,
                ruleCount: 0,
                profileName: profileName,
                contentMode: .nodesOnly,
                fileExtensionOverride: target.usesClashFormat ? "yaml" : "txt",
                skippedNodes: skippedDetails(nodes: nodes, exported: [], target: target, excludedKinds: excludedKinds, nodesOnly: true, surgeDialect: surgeDialect)
            )
        }

        var supported = uniquedNames(
            nodes.filter { writes($0, to: target, excluding: excludedKinds, supportedKindsOverride: supportedKindsOverride, surgeDialect: surgeDialect) },
            reservedNames: target.copiesAggregatedSubscription(mode: .nodesOnly)
                ? ["DIRECT", "REJECT", "direct", "reject"] : []
        )
        // A Surge policy-path list cannot carry the separate WireGuard section
        // required by section-name. Keep these nodes in full-profile export.
        if target == .surge || target == .surgeMac {
            supported.removeAll { $0.kind == .wireguard }
        }
        // Snell has no subscription URI. WireGuard URI conventions also vary
        // between producers, so Shadowrocket receives both only in the full
        // profile form that carries their complete settings.
        if target == .shadowrocket {
            supported.removeAll { $0.kind == .snell || $0.kind == .wireguard }
        }
        // These clients accept structured node subscriptions. Keep the legacy
        // URI path for ordinary lists; ShadowTLS needs both credential layers.
        // Native SS TLS also has no URI form, so it takes Shadowrocket's YAML.
        // SSH and TrustTunnel have no URI either. Whether Shadowrocket reads
        // REALITY from a `vmess://` link is undocumented; its YAML does.
        let structuredNodes = supported.contains {
            $0.shadowTLS != nil || $0.masque?.mode == .keyConnectIP
                || (target == .shadowrocket && isNativeShadowsocksTLS($0))
                || (target == .shadowrocket && $0.kind == .vmess && $0.usesReality)
                || [.ssh, .trustTunnel].contains($0.kind)
        }
        var fileExtension = target.usesClashFormat ? "yaml" : "txt"

        let content: String
        var anywhereAJSON: String?
        var anywhereNotes: [String] = []
        switch target {
        case .shadowrocket:
            if structuredNodes {
                content = "proxies:\n" + supported.map { clashNode($0, target: target) }.joined(separator: "\n") + "\n"
                fileExtension = "yaml"
            } else {
                let generator = ProxyNodeShareLinkGenerator()
                let links = supported.map { generator.canonicalLink(for: $0) }
                    .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                content = Data(links.joined(separator: "\n").utf8).base64EncodedString()
            }
        case .clash, .clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty, .clashMi, .karing, .pharos:
            content = "proxies:\n" + (supported.isEmpty
                ? "  []\n"
                : supported.map { clashNode($0, target: target) }.joined(separator: "\n") + "\n")
        case .surge, .surgeMac:
            let clientFingerprints = Self.writesSurgeClientFingerprint(target: target, surgeDialect: surgeDialect)
            content = supported.map { surgeNode($0, shadowrocket: false, clientFingerprints: clientFingerprints) }.joined(separator: "\n")
                + (supported.isEmpty ? "" : "\n")
        case .loon:
            content = supported.map(loonNode).joined(separator: "\n") + (supported.isEmpty ? "" : "\n")
        case .quanx:
            content = supported.map(quanXNode).joined(separator: "\n") + (supported.isEmpty ? "" : "\n")
        case .hiddify:
            if structuredNodes {
                // Hiddify builds its own routing and selectors from outbounds.
                // Its §hide§ convention keeps the TLS transport out of choices.
                var payload: [String: Any] = ["outbounds": singBoxNodeOutbounds(
                    supported.filter { $0.kind != .wireguard }, reservedTags: [], hideHelpers: true
                )]
                let endpoints = supported.compactMap { singBoxWireGuardEndpoint($0) }
                if !endpoints.isEmpty { payload["endpoints"] = endpoints }
                if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
                   let json = String(data: data, encoding: .utf8) {
                    content = json
                } else {
                    content = ""
                    supported = []
                }
                fileExtension = "json"
            } else {
                let generator = ProxyNodeShareLinkGenerator()
                content = supported.map { generator.canonicalLink(for: $0) }.joined(separator: "\n")
                    + (supported.isEmpty ? "" : "\n")
            }
        case .anywhere:
            content = supported.map { AnywhereExport.link(for: $0) }.joined(separator: "\n")
                + (supported.isEmpty ? "" : "\n")
            // Nodes that skip certificate checks need AJSON's per-proxy
            // `insecure`; the loopback import serves it to Anywhere releases
            // that ask for it. Without such nodes the links say everything.
            let ajsonNodes = uniquedNames(
                nodes.filter { writes($0, to: target, excluding: excludedKinds, anywhereAllowsInsecure: true) },
                reservedNames: target.copiesAggregatedSubscription(mode: .nodesOnly)
                    ? ["DIRECT", "REJECT", "direct", "reject"] : []
            )
            let insecureCount = ajsonNodes.count(where: \.skipCertificateVerification)
            if insecureCount > 0,
               let document = AnywhereExport.ajsonDocument(nodes: ajsonNodes, name: profileName) {
                // Counts follow the one-tap import, the primary action.
                anywhereAJSON = document
                supported = ajsonNodes
                anywhereNotes = [String(localized: "\(insecureCount) 个节点跳过证书校验，只有一键导入会保留到 Anywhere；复制配置文本或存储文件时不包含这些节点。")]
            }
        case .v2box:
            let generator = ProxyNodeShareLinkGenerator()
            let links = supported.map { generator.canonicalLink(for: $0) }
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            content = Data(links.joined(separator: "\n").utf8).base64EncodedString()
        default:
            content = ""
            supported = []
        }

        return GeneratedConfiguration(
            target: target,
            content: content,
            supportedNodeCount: supported.count,
            skippedNodeCount: nodes.count - supported.count,
            ruleCount: 0,
            profileName: profileName,
            contentMode: .nodesOnly,
            fileExtensionOverride: fileExtension,
            diagnostics: anywhereNotes,
            skippedNodes: skippedDetails(nodes: nodes, exported: supported, target: target, excludedKinds: excludedKinds,
                                         supportedKindsOverride: supportedKindsOverride, nodesOnly: true),
            anywhereAJSON: anywhereAJSON
        )
    }

    private func skippedDetails(
        nodes: [ProxyNode], exported: [ProxyNode], remoteSourceIDs: Set<UUID> = [],
        target: ClientTarget, excludedKinds: Set<ProxyKind>,
        supportedKindsOverride: Set<ProxyKind>? = nil, nodesOnly: Bool = false,
        surgeDialect: SurgeDialect = .surge
    ) -> [SkippedExportNode] {
        let exportedIDs = Set(exported.map(\.id))
        return nodes.compactMap { node in
            guard !exportedIDs.contains(node.id), node.sourceID.map(remoteSourceIDs.contains) != true else { return nil }
            let reason: String
            if excludedKinds.contains(node.kind) {
                reason = String(localized: "已在协议筛选中排除。")
            } else if !(supportedKindsOverride?.contains(node.kind) ?? target.supports(node.kind)) {
                reason = String(localized: "当前客户端不支持此协议。")
            } else if [.singBox, .hiddify].contains(target), certificatePin(node) != nil {
                reason = String(localized: "当前客户端无法保留此节点的证书指纹校验。")
            } else if [.vmess, .vless].contains(node.kind), node.exportableUUID == nil {
                reason = String(localized: "节点认证信息无效或不完整。")
            } else if nodesOnly && (!target.supportsNodesOnlyExport
                || ([ClientTarget.surge, .surgeMac].contains(target) && node.kind == .wireguard)
                || (target == .shadowrocket && [.snell, .wireguard].contains(node.kind))) {
                reason = String(localized: "仅节点格式无法保留完整参数，请使用完整配置。")
            } else if target == .anywhere, let anywhere = AnywhereExport.unsupportedReason(node) {
                reason = anywhere
            } else if !canExpressTransport(of: node, on: target, supportedKindsOverride: supportedKindsOverride)
                || (surgeDialect == .surfboard && [.vmess, .trojan].contains(node.kind)
                    && node.transport?.lowercased() == "httpupgrade") {
                reason = String(localized: "当前客户端不支持此节点的传输方式。")
            } else {
                reason = String(localized: "此节点的协议参数无法在当前客户端完整保留。")
            }
            return SkippedExportNode(name: node.name, kind: node.kind, reason: reason)
        }
    }

    /// A node reaches the configuration when the client can express it and the
    /// user has not excluded that protocol. Excluded nodes stay in the input so
    /// they are reported as skipped rather than vanishing from the counts.
    private func writes(
        _ node: ProxyNode,
        to target: ClientTarget,
        excluding excludedKinds: Set<ProxyKind>,
        supportedKindsOverride: Set<ProxyKind>? = nil,
        anywhereAllowsInsecure: Bool = false,
        surgeDialect: SurgeDialect = .surge
    ) -> Bool {
        if node.kind == .masque {
            guard node.hasSupportedMASQUEFields else { return false }
            switch node.masque?.mode {
            case .keyConnectIP:
                guard [.clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty, .clashMi, .pharos, .shadowrocket].contains(target) else { return false }
            case .basicConnectIP:
                // An explicit override (tests, a future version preference)
                // can enable the 1.15 endpoint before sing-box MT ships it.
                guard target == .singBox,
                      supportedKindsOverride?.contains(.masque) ?? ClientTarget.singBoxSupportsMASQUE else { return false }
            case nil:
                guard [.surge, .surgeMac].contains(target) else { return false }
            }
        }
        if target == .egern, node.kind == .shadowsocksR, !Self.egernAcceptsShadowsocksR(node) { return false }
        let supportsKind = supportedKindsOverride?.contains(node.kind) ?? target.supports(node.kind)
        guard supportsKind, !excludedKinds.contains(node.kind) else { return false }
        // Everything Surge needs still applies; Surfboard only narrows it.
        if surgeDialect == .surfboard, [.surge, .surgeMac].contains(target),
           !Self.surfboardAccepts(node) { return false }
        if target == .anywhere, !AnywhereExport.supports(node, allowingInsecure: anywhereAllowsInsecure) { return false }
        // sing-box supports SPKI/public-key hashes, not leaf-certificate hashes.
        // Never silently discard a pin or relabel it as a public-key digest.
        if [.singBox, .hiddify].contains(target), certificatePin(node) != nil { return false }
        // An id that is neither a UUID nor short enough for Xray's name mapping
        // has no faithful form; writing it blank would look fine and never
        // connect.
        if [.vmess, .vless].contains(node.kind), node.exportableUUID == nil { return false }
        // Surge iOS 6.0 / Mac 6.12 (App Store and Sparkle, 2026-11-17/19):
        // https://nssurge.com/surge-ios-6/release-notes and
        // manual.nssurge.com/policies/vless.html. REALITY lives only on the
        // `vless` policy, so this returns before the `expressesReality` check.
        if node.kind == .vless, [.surge, .surgeMac].contains(target) {
            return Self.surgeAcceptsVLESS(node)
        }
        // Tower implements TUIC v5. Both parts of its credential are required;
        // a v4 token or half-filled v5 entry may import, but can never
        // authenticate. Skip and count it instead of poisoning the profile.
        if node.kind == .tuic {
            guard node.uuid.flatMap({ UUID(uuidString: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }) != nil,
                  !(node.password ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return false
            }
        }
        if node.kind == .wireguard {
            guard !(node.wireGuardPrivateKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !(node.wireGuardPublicKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !(node.wireGuardAllowedIPs ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !((node.wireGuardIPv4 ?? "").isEmpty && (node.wireGuardIPv6 ?? "").isEmpty) else {
                return false
            }
        }
        // REALITY needs the server's public key. A client with no field for it
        // would get plain TLS aimed at a borrowed SNI — the exact "looks right,
        // never connects" outcome, so those nodes are skipped and counted.
        if node.usesReality, !target.expressesReality { return false }
        // V2Box takes share links only, and does not document a VMess one
        // that carries REALITY.
        if target == .v2box, node.kind == .vmess, node.usesReality { return false }
        // Stash's compatibility baseline supports Reality only on VLESS TCP.
        // Do not emit ordinary TLS when the source requires Reality.
        if target == .clash, node.usesReality,
           node.kind != .vless || !["", "tcp"].contains(node.transport?.lowercased() ?? "tcp") { return false }
        // Mihomo's outbounds (Hako and Clash Mi ship it too) do not consume
        // Reality for these kinds; the YAML loads and then connects with plain
        // TLS to the borrowed SNI. Clash Mi users reported exactly 07/09/10
        // failing, and a mihomo 1.19.31 run reproduces it.
        // Pharos Pro imports the same mihomo YAML, so it gets the same guard.
        if [.clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty, .clashMi, .pharos].contains(target),
           node.usesReality, [.anytls, .socks5, .http].contains(node.kind) { return false }
        // Only Loon / Egern VMess, VLESS, Trojan and AnyTLS take Reality;
        // their SOCKS5 and HTTP(S) proxies have no Reality field.
        // Karing's sing-box core has no SOCKS TLS and HTTP Reality fails.
        if [.loon, .karing, .egern].contains(target), node.usesReality, [.socks5, .http].contains(node.kind) { return false }
        if target == .karing, node.kind == .socks5, node.tls { return false }
        // Karing users saw Trojan Reality fail twice (2026-09-06, 2026-09-28).
        if target == .karing, node.kind == .trojan, node.usesReality { return false }
        // Mihomo's and Stash's SOCKS5 have no SNI field: TLS always names the
        // server address. A node whose SNI differs (an IP or a front) failed
        // its certificate check there, so it is skipped rather than degraded.
        if node.kind == .socks5, node.tls, !node.usesReality,
           let sni = node.sni?.trimmingCharacters(in: .whitespacesAndNewlines), !sni.isEmpty,
           sni.lowercased() != node.server.lowercased(),
           [.clash, .clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty, .clashMi, .pharos].contains(target) { return false }
        // Native SS-over-TLS (no plugin, no simple-obfs) has a field only in
        // Shadowrocket (`tls: true`) and Quantumult X (`obfs=over-tls`). Every
        // other writer — Surge, Loon, Stash, mihomo, sing-box, URI lists —
        // dropped TLS and handed out plain Shadowsocks that cannot connect.
        if isNativeShadowsocksTLS(node), ![.shadowrocket, .quanx].contains(target) { return false }
        if node.kind == .ssh {
            let options = node.ssh ?? SSHOptions()
            // Surge keeps SSH keys in [Keystore], which Tower does not write.
            if [.surge, .surgeMac].contains(target), options.privateKey != nil { return false }
            // Neither Surge nor Egern takes a key passphrase.
            if [.surge, .surgeMac, .egern].contains(target), options.privateKeyPassphrase != nil { return false }
            // Stash cannot pin the host key; dropping the pin would trust any server.
            if target == .clash, !options.hostKeys.isEmpty { return false }
            // Shadowrocket 2.2.92 logs in with a password but closes key-based
            // sessions before authenticating (sshd log, 2026-09-28), with the
            // same key mihomo, Egern and Clash Mi accept.
            if target == .shadowrocket, options.privateKey != nil { return false }
        }
        // Stash 3.4.1 timed out on TrustTunnel over HTTP/2, with or without an
        // h2 ALPN, while HTTP/3 to the same server and HTTP/2 from Surge,
        // Shadowrocket and Clash Mi all connected.
        if node.kind == .trustTunnel, target == .clash, node.trustTunnel?.quic != true { return false }
        // Without its client-random auth key the server refuses the client,
        // so the node goes only where the key can be written: Surge iOS 6.0+
        // / Mac 6.12+ (`client-random-auth-key`).
        if node.kind == .trustTunnel, node.trustTunnel?.clientRandomAuthKey != nil {
            guard [.surge, .surgeMac].contains(target),
                  Self.surgeAcceptsTrustTunnelAuthKey(node) else { return false }
        }
        if !supportsShadowsocksCipher(node, on: target) { return false }
        // Xray's VLESS encryption was run against mihomo 1.19.31 only; other
        // clients either lack the field or ignore it and send plain VLESS.
        // Loon 3.5.4 splits the same value into `encryption-mode` / `-rtt` /
        // `-public-keys` / `-padding` (nsloon.app/docs/Node); `loonVLESSEncryption`
        // returns nil for anything it cannot split faithfully.
        // Egern 2.22.0 takes the same Xray client string as `encryption`
        // (Egern's Sub-Store producer, PR #690, validates the same shape).
        // Shadowrocket reads that string from Clash YAML since 2.2.81
        // (t.me/ShadowrocketNews/1399, TLS combination fixed in 2.2.83, /1477)
        // and from a link's `encryption=` since 2.2.94 (/1680), which is what
        // the nodes-only export writes.
        if node.kind == .vless, let encryption = node.vlessEncryption, target == .loon {
            if Self.loonVLESSEncryption(encryption) == nil { return false }
        } else if node.kind == .vless, let encryption = node.vlessEncryption,
                  target == .egern || target == .shadowrocket {
            if !Self.surgeAcceptsVLESSEncryption(encryption) { return false }
        } else if node.kind == .vless, node.vlessEncryption != nil,
           ![.clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty, .clashMi].contains(target) { return false }
        // Loon's mieru node is TCP transport only (nsloon.app/docs/Node).
        let mieruTransport = node.mieru?.transport ?? "TCP"
        if node.kind == .mieru, target == .loon, mieruTransport != "TCP" { return false }
        // Quantumult X sample.conf: mieru over TCP, with its own fixed
        // printable-ASCII padding and no traffic-pattern key, so a node
        // that sets one would not behave as configured. QuanX reads
        // `username=`/`password=` unquoted in CSV, so delimiters cannot be
        // expressed faithfully.
        if node.kind == .mieru, target == .quanx {
            let username = node.username ?? ""
            let password = node.password ?? ""
            if mieruTransport != "TCP" || node.mieru?.trafficPattern != nil
                || username.rangeOfCharacter(from: Self.loonBareFieldDelimiters) != nil
                || password.rangeOfCharacter(from: Self.loonBareFieldDelimiters) != nil {
                return false
            }
        }
        // Loon 3.5.4 (1017) documents Snell `version=4` / `5` only, with
        // `obfs-name` none or http (nsloon.app/docs/Node). Without an explicit
        // version the node may be v1–v3, which Loon would read differently.
        if node.kind == .snell, target == .loon {
            guard [4, 5].contains(node.version ?? 0) else { return false }
            if let obfs = node.obfs?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !obfs.isEmpty, !["none", "http"].contains(obfs) { return false }
            if let host = node.obfsParam, host.rangeOfCharacter(from: Self.loonBareFieldDelimiters) != nil { return false }
        }
        // manual.nssurge.com/policies/snell.html: obfs is `http` or `tls` up
        // to v3, `http` only on v4 and v5, and not supported on v6, whose
        // shaping comes from the PSK. Any other pairing cannot connect.
        if node.kind == .snell, [.surge, .surgeMac].contains(target),
           let version = node.version,
           let obfs = node.obfs?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !obfs.isEmpty, obfs != "none",
           version >= 6 || (version >= 4 && obfs != "http") { return false }
        // Stash before iOS 3.6 rejects Snell v4/v5 at configuration load time.
        // Until a client-version preference exists, use the compatible v1-v3
        // baseline. Never rewrite the version: it must match the server.
        // Omitted YAML version defaults to v1 in Stash.
        if node.kind == .snell, target == .clash, !(1...3).contains(node.version ?? 1) { return false }
        // Mihomo has its own version support, independent of Stash. v6 needs
        // mihomo 1.19.34: older cores refuse `version: 6`, and one bad proxy
        // fails the whole file, so v6 opens one client at a time. The Clash
        // App ships 1.19.34 from 1.0.18 (App Store notes, 2026-11-16);
        // FlClash from 0.9.4 (GitHub release notes, 2026-11-19); Clash Party
        // 2.0.5 (2026-11-20) bundles mihomo's latest stable, 1.19.34, per its
        // scripts/prepare.mjs. Clash Verge Rev 2.6.0 (release notes,
        // 2026-12-15) and Clash Mi 1.0.35 (App Store 2026-12-28; version
        // string in its release package) both ship 1.19.35.
        if node.kind == .snell, [.clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty, .clashMi].contains(target) {
            let newest = target == .clashMac ? 5 : 6
            guard (1...newest).contains(node.version ?? 4) else { return false }
            if node.version == 6 {
                // clash.md/zh/guide/config/outbound/snell: v6 has no HTTP/TLS
                // obfs (its `mode` replaces it) and takes a 12–255 byte PSK.
                if let obfs = node.obfs, !obfs.isEmpty, obfs.lowercased() != "none" { return false }
                guard (12...255).contains(node.password?.utf8.count ?? 0) else { return false }
            }
        }
        // Egern has no native ordinary SS-over-TLS transport. Never strip it.
        if target == .egern, node.kind == .shadowsocks, node.tls { return false }
        // Egern 2.22.0 added Snell v6 (App Store notes, 2026-12-11; field
        // names from Egern's own Sub-Store producer, PR #690). Like Surge, v6
        // takes no HTTP/TLS obfs. Tower only imports v6 in default `mode`
        // (`SubscriptionParser.snellModeIsDefault`), so no `mode` is written.
        if target == .egern, node.kind == .snell {
            guard (1...6).contains(node.version ?? 4) else { return false }
            if node.version == 6, let obfs = node.obfs?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !obfs.isEmpty, obfs != "none" { return false }
        }
        // Egern 2.22.0 (App Store notes, 2026-12-11): "v4/v5 nodes with TLS
        // obfs are now refused". Same rule as Surge's manual: v4/v5 servers
        // only speak HTTP obfs, so the node could never connect anyway.
        if target == .egern, node.kind == .snell, (4...5).contains(node.version ?? 4),
           node.obfs?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "tls" { return false }
        // sing-box 1.14 represents non-QUIC Snell v5 with version 4.
        // Other versions require capabilities Tower does not model yet.
        if node.kind == .snell, target == .singBox {
            guard [4, 5].contains(node.version ?? 4) else { return false }
            if let obfs = node.obfs, !obfs.isEmpty, !["none", "http"].contains(obfs.lowercased()) { return false }
        }
        // The official SOCKS outbound cannot express TLS. Dropping TLS would
        // change the protocol; exclude the node and keep it in skipped counts.
        if [.singBox, .hiddify].contains(target), node.kind == .socks5, node.tls || node.usesReality { return false }
        // Surge, Loon and Shadowrocket carry Hysteria 2's obfuscator in the key
        // name — `salamander-password` and a bare `obfsParam` — so none has any
        // way to say "some other obfuscator". (Surge also documents its own
        // `gecko-password`, but nothing Tower parses produces that name.)
        // Writing one anyway would hand the password to Salamander and produce
        // the "looks right, never connects" outcome, so the node is skipped and
        // counted instead.
        if node.kind == .hysteria2, [.surge, .surgeMac, .shadowrocket].contains(target),
           let obfs = hysteria2Obfs(node), obfs.type != "salamander" { return false }
        // Loon 3.5.4 adds Gecko as `gecko-password` (nsloon.app/docs/Node).
        if node.kind == .hysteria2, target == .loon, let obfs = hysteria2Obfs(node),
           !["salamander", "gecko"].contains(obfs.type) { return false }
        // Quantumult X 1.9.0 names both obfuscators it has the same way:
        // `salamander-password` or `gecko-password` (t.me/QuanXNews/447,
        // /452). Anything else has no key, and Sub-Store's QuanX producer
        // refuses obfs passwords under 4 bytes.
        if node.kind == .hysteria2, target == .quanx, let obfs = hysteria2Obfs(node),
           !["salamander", "gecko"].contains(obfs.type) || obfs.password.utf8.count < 4 { return false }
        // Everyone else takes the type as a value. mihomo and sing-box know
        // these two and answer any other with `unknown obfs type`, which
        // refuses the entire profile; mihomo Alpha's `webrtc` (#3704) is not
        // in a stable core yet. Clients with their own link or JSON format
        // (V2Box, Anywhere) are not part of this.
        if node.kind == .hysteria2, ![.v2box, .anywhere].contains(target), let obfs = hysteria2Obfs(node),
           !["salamander", "gecko"].contains(obfs.type) { return false }
        // Loon's Salamander password is a bare field; a delimiter inside it
        // would split the line into different settings.
        if node.kind == .hysteria2, target == .loon, let obfs = hysteria2Obfs(node),
           obfs.password.rangeOfCharacter(from: Self.loonBareFieldDelimiters) != nil { return false }
        if node.shadowTLS != nil || node.plugin == "shadow-tls" {
            guard [.shadowsocks, .snell].contains(node.kind), node.plugin == "shadow-tls",
                  let options = node.shadowTLS, options.isValid,
                  node.obfs == nil || node.kind == .snell && ["", "none"].contains(node.obfs!.lowercased()),
                  node.transport == nil, !node.tls,
                  certificatePin(node) == nil else { return false }
            // Snell + ShadowTLS is documented only by Surge
            // (manual.nssurge.com/policies/tls.html); everywhere else the
            // wrapped node is skipped rather than exported as plain Snell.
            if node.kind == .snell, ![.surge, .surgeMac].contains(target) { return false }
            switch target {
            case .clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty, .clashMi:
                // Mihomo's ShadowTLS client does not offer skip-cert-verify.
                guard !options.skipCertificateVerification else { return false }
            case .clash:
                guard options.version >= 2, node.fingerprint == nil else { return false }
            case .surge, .surgeMac:
                guard options.version >= 2, !options.skipCertificateVerification,
                      node.fingerprint == nil else { return false }
                if node.cipher == "2022-blake3-chacha20-poly1305" { return false }
            case .shadowrocket:
                // Official release notes confirm v3; Sub-Store retains the SS
                // plugin object in YAML. Do not infer support for extra TLS
                // options or the separate URI import path from that evidence.
                guard options.version == 3, !options.skipCertificateVerification,
                      node.fingerprint == nil else { return false }
            case .loon:
                // Loon uses v2/v3 and a bare ShadowTLS password (unlike its
                // quoted positional SS password). Do not change the credential
                // with percent escaping or let delimiters create extra fields.
                let delimiters = Self.loonBareFieldDelimiters
                guard options.version >= 2, !options.skipCertificateVerification,
                      node.fingerprint == nil,
                      options.password.rangeOfCharacter(from: delimiters) == nil,
                      options.host.rangeOfCharacter(from: delimiters) == nil else { return false }
            case .egern:
                // Egern's shadow_tls object has no version selector. Its
                // documented fields and Sub-Store adapter describe v3 only.
                guard options.version == 3, !options.skipCertificateVerification,
                      node.fingerprint == nil else { return false }
            case .singBox, .hiddify:
                // A ShadowTLS detour only carries TCP. Explicit UDP support
                // requires a separately modelled native UDP path or UoT.
                guard node.udpRelayEnabled != true else { return false }
            default:
                return false
            }
        }
        if node.plugin == "v2ray-plugin" {
            // Quantumult X requires a confirmed non-multiplexed server.
            if target == .quanx, node.pluginMux != false { return false }
            // Only the WebSocket mode is modelled. These clients either expose
            // SIP003 directly or have a documented equivalent; the others must
            // skip instead of silently exporting plain Shadowsocks.
            guard node.transport?.lowercased() == "ws",
                  [.clash, .clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty, .clashMi, .karing, .shadowrocket, .quanx, .hiddify, .singBox].contains(target) else { return false }
        }
        if !canExpressTransport(of: node, on: target, supportedKindsOverride: supportedKindsOverride) { return false }
        return true
    }

    /// Shadowsocks ciphers each text-format client documents. A cipher outside
    /// its list either fails the whole profile or never handshakes — most
    /// often `2022-blake3-chacha20-poly1305`, which Surge, Loon, Quantumult X
    /// and Stash do not implement. Sources: the Surge manual and Loon and Egern
    /// proxy documentation; Quantumult X and Stash via Sub-Store's producers.
    /// Other targets' cores (mihomo, sing-box, Xray, Shadowrocket) take all.
    private static let shadowsocksCiphers: [ClientTarget: Set<String>] = {
        let legacy: Set<String> = ["rc4", "rc4-md5", "aes-128-cfb", "aes-192-cfb", "aes-256-cfb",
                                   "aes-128-ctr", "aes-192-ctr", "aes-256-ctr", "salsa20", "chacha20", "chacha20-ietf"]
        let extraLegacy: Set<String> = ["bf-cfb", "camellia-128-cfb", "camellia-192-cfb", "camellia-256-cfb",
                                        "cast5-cfb", "des-cfb", "idea-cfb", "rc2-cfb", "seed-cfb"]
        let aead: Set<String> = ["aes-128-gcm", "aes-192-gcm", "aes-256-gcm", "chacha20-ietf-poly1305", "xchacha20-ietf-poly1305"]
        let aes2022: Set<String> = ["2022-blake3-aes-128-gcm", "2022-blake3-aes-256-gcm"]
        let surge = legacy.union(aead).union(aes2022).union(["none"])
        return [
            .surge: surge,
            .surgeMac: surge,
            .loon: legacy.union(extraLegacy).union(aead).union(aes2022),
            .quanx: legacy.union(aead).union(aes2022)
                .union(["none", "rc4-md5-6", "bf-cfb", "cast5-cfb", "des-cfb", "rc2-cfb"]),
            .egern: legacy.union(extraLegacy).union(aes2022)
                .union(["2022-blake3-chacha20-poly1305", "aes-128-gcm", "aes-256-gcm",
                        "chacha20-ietf-poly1305", "chacha20-poly1305", "none", "table"]),
            .clash: aead.union(aes2022).union(["rc4-md5", "chacha20-ietf", "xchacha20",
                "aes-128-cfb", "aes-192-cfb", "aes-256-cfb", "aes-128-ctr", "aes-192-ctr", "aes-256-ctr"])
        ]
    }()

    private func supportsShadowsocksCipher(_ node: ProxyNode, on target: ClientTarget) -> Bool {
        guard node.kind == .shadowsocks, let allowed = Self.shadowsocksCiphers[target] else { return true }
        let cipher = (node.cipher ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // A missing cipher is written as aes-256-gcm, which every list has.
        return cipher.isEmpty || allowed.contains(cipher)
    }

    /// Characters that would end or split an unquoted Loon value.
    private static let loonBareFieldDelimiters = CharacterSet.whitespacesAndNewlines
        .union(.controlCharacters)
        .union(CharacterSet(charactersIn: ",\"'\\#;"))

    /// Shadowsocks wrapped in ordinary TLS by the proxy itself, as opposed to
    /// a SIP003 plugin or simple-obfs carrying its own TLS.
    private func isNativeShadowsocksTLS(_ node: ProxyNode) -> Bool {
        node.kind == .shadowsocks && node.tls && (node.plugin ?? "").isEmpty && simpleObfsMode(node) == nil
    }

    /// Whether Surge's `vless` policy can carry this node unchanged, per
    /// manual.nssurge.com/policies/vless.html: RAW with none, TLS or REALITY;
    /// WebSocket with none or TLS; gRPC with TLS or REALITY; XHTTP with none,
    /// TLS or REALITY. VLESS Encryption can be added to any of them. Vision
    /// needs RAW with TLS or REALITY, or VLESS Encryption on RAW, WebSocket
    /// or XHTTP; never gRPC. HTTPUpgrade (`ws=true, ws-http-upgrade=true`)
    /// takes none or TLS, like WebSocket. mKCP is unsupported, and a profile
    /// line Surge cannot parse breaks the whole profile, so anything else is
    /// skipped and counted. All of it shipped in Surge iOS 6.0 / Mac 6.12.
    static func surgeAcceptsVLESS(_ node: ProxyNode) -> Bool {
        guard node.kind == .vless else { return false }
        let encrypted = node.vlessEncryption != nil
        if let encryption = node.vlessEncryption, !surgeAcceptsVLESSEncryption(encryption) { return false }
        let transport = node.transport?.lowercased() ?? "tcp"
        let isRaw = ["", "tcp", "raw"].contains(transport)
        let secured = node.tls || node.usesReality
        if node.usesReality {
            guard isRaw || ["grpc", "xhttp"].contains(transport) else { return false }
            let shortID = node.realityShortID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard shortID.count <= 16, shortID.allSatisfy(\.isHexDigit) else { return false }
        }
        if let flow = node.flow?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !flow.isEmpty {
            guard ["xtls-rprx-vision", "xtls-rprx-vision-udp443"].contains(flow) else { return false }
            let visionCarrier = (isRaw && secured) || (encrypted && (isRaw || ["ws", "httpupgrade", "xhttp"].contains(transport)))
            guard visionCarrier else { return false }
        }
        if transport == "xhttp" {
            let mode = node.transportMode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            return ["", "auto", "packet-up", "stream-up", "stream-one"].contains(mode)
        }
        if isRaw || ["ws", "httpupgrade"].contains(transport) { return true }
        return transport == "grpc" && secured
    }

    /// Protocols the Surfboard manual lists under `[Proxy]`
    /// (getsurfboard.com/docs/profile-format/proxy, checked 2026-11-22 against
    /// mobile-2.36.0, the first release with VLESS). No SSH, TrustTunnel or
    /// MASQUE, which Surge has.
    static let surfboardKinds: Set<ProxyKind> = [
        .shadowsocks, .vmess, .vless, .trojan, .hysteria2, .tuic, .wireguard, .anytls, .snell, .socks5, .http
    ]

    /// `encrypt method` in Surfboard's Shadowsocks page, plus `none`: the page
    /// omits it, but Surfboard 2.36.0 connected to an Xray `method: none`
    /// server on device (2026-11-22).
    private static let surfboardShadowsocksCiphers: Set<String> = [
        "none",
        "2022-blake3-aes-128-gcm", "2022-blake3-aes-256-gcm", "aes-128-gcm", "aes-192-gcm", "aes-256-gcm",
        "chacha20-ietf-poly1305", "xchacha20-ietf-poly1305", "rc4", "rc4-md5", "aes-128-cfb", "aes-192-cfb",
        "aes-256-cfb", "aes-128-ctr", "aes-192-ctr", "aes-256-ctr", "bf-cfb", "camellia-128-cfb",
        "camellia-192-cfb", "camellia-256-cfb", "salsa20", "chacha20", "chacha20-ietf"
    ]

    /// Surfboard reads Tower's Surge profile (the LAN `target=surfboard`
    /// alias), but its manual documents less than Surge does. A node already
    /// accepted for Surge also has to fit these, or it is skipped and counted
    /// rather than handed over in a form Surfboard never documented:
    /// - VMess and Trojan: WebSocket only. `ws-http-upgrade` appears only on
    ///   the VLESS page, and on device (2.36.0, 2026-11-22) a VMess node with
    ///   it spoke WebSocket to an Xray HTTPUpgrade server and failed, while
    ///   VLESS HTTPUpgrade connected. VLESS takes everything Surge's does.
    /// - Shadowsocks: no ShadowTLS. Unknown proxy types (SSH, TrustTunnel)
    ///   make Surfboard reject the whole profile on import.
    /// - Snell: versions 1–6 (getsurfboard/manual snell.md, v5 / v6 added
    ///   2026-12-10). No ShadowTLS. The Surge rules already drop v6 with obfs
    ///   and v4 / v5 with TLS obfs; v6 additionally needs a 12–255 byte PSK.
    ///   Tower only imports v6 in default `mode`, so no `mode` is written.
    /// - WireGuard: `dns-server` and `mtu` are mandatory, and Surge's
    ///   `client-id` (reserved bytes) has no field.
    static func surfboardAccepts(_ node: ProxyNode) -> Bool {
        guard surfboardKinds.contains(node.kind) else { return false }
        switch node.kind {
        case .vmess, .trojan:
            return node.transport?.lowercased() != "httpupgrade"
        case .shadowsocks:
            guard node.shadowTLS == nil, node.plugin != "shadow-tls" else { return false }
            let cipher = (node.cipher ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return cipher.isEmpty || surfboardShadowsocksCiphers.contains(cipher)
        case .snell:
            guard node.shadowTLS == nil, node.plugin != "shadow-tls" else { return false }
            let version = node.version ?? 1
            guard (1...6).contains(version) else { return false }
            return version < 6 || (12...255).contains(node.password?.utf8.count ?? 0)
        case .wireguard:
            let reserved = (node.wireGuardReserved ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "[] \t\r\n\"'"))
            return reserved.isEmpty
                && !(node.wireGuardDNS ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && node.wireGuardMTU != nil
        default:
            return true
        }
    }

    /// Built-in policies Surfboard documents (profile-format/proxy/built-in-proxy):
    /// DIRECT, REJECT, and REJECT-TINYGIF, which it handles as REJECT.
    static let surfboardBuiltinPolicies: Set<String> = ["DIRECT", "REJECT", "REJECT-TINYGIF"]

    /// Surge's other rejects still refuse the request on Surfboard as plain
    /// REJECT; anything else Surge-only (CELLULAR, HYBRID…) has no stand-in.
    static func surfboardRejectSubstitute(for policy: String) -> String? {
        ["REJECT-DROP", "REJECT-NO-DROP"].contains(policy.uppercased()) ? "REJECT" : nil
    }

    /// Surge's `encryption` value is the client string `xray vlessenc`
    /// prints: `mlkem768x25519plus.<native|xorpub|random>.<1rtt|0rtt>`, an
    /// optional padding segment, then one or more URL-safe Base64 keys.
    /// Anything else (a future method, a stray comma) would break the line.
    static func surgeAcceptsVLESSEncryption(_ value: String) -> Bool {
        let parts = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 4, parts[0].lowercased() == "mlkem768x25519plus",
              ["native", "xorpub", "random"].contains(parts[1].lowercased()),
              ["1rtt", "0rtt"].contains(parts[2].lowercased()) else { return false }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_=")
        return parts.dropFirst(3).allSatisfy { part in
            !part.isEmpty && part.unicodeScalars.allSatisfy(allowed.contains)
        }
    }

    /// Xray's client value `mlkem768x25519plus.<mode>.<rtt>[.<padding>…].<key>…`
    /// split into Loon 3.5.4's `encryption-*` parameters (nsloon.app/docs/Node).
    /// Padding blocks are `n-n-n`; everything after them is a public key.
    /// Nil when the value does not have that shape, so the node is skipped.
    static func loonVLESSEncryption(_ value: String)
        -> (mode: String, rtt: String, publicKeys: [String], padding: [String])? {
        guard surgeAcceptsVLESSEncryption(value) else { return nil }
        let parts = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ".").map(String.init)
        let rest = parts.dropFirst(3)
        let isPadding: (String) -> Bool = { $0.range(of: #"^\d+-\d+-\d+$"#, options: .regularExpression) != nil }
        let padding = Array(rest.prefix(while: isPadding))
        let keys = Array(rest.dropFirst(padding.count))
        guard !keys.isEmpty, !keys.contains(where: isPadding) else { return nil }
        return (parts[1].lowercased(), parts[2].lowercased(), keys, padding)
    }

    /// Surge's `client-random-auth-key` (iOS 6.0.0+ / Mac 6.12.0+): hex,
    /// derived together with the SNI, so the node must send one —
    /// `sni=off` or a bare IP without `sni` is rejected by Surge.
    static func surgeAcceptsTrustTunnelAuthKey(_ node: ProxyNode) -> Bool {
        guard node.kind == .trustTunnel, let key = node.trustTunnel?.clientRandomAuthKey else { return false }
        return TrustTunnelOptions.isValidClientRandomAuthKey(key) && node.sendsTrustTunnelSNI
    }

    private func canExpressTransport(
        of node: ProxyNode, on target: ClientTarget, supportedKindsOverride: Set<ProxyKind>? = nil
    ) -> Bool {
        guard [.vmess, .vless, .trojan].contains(node.kind) else { return true }
        let transport = node.transport?.lowercased() ?? "tcp"
        if transport == "tcp" || transport.isEmpty { return true }
        switch target {
        case .clash:
            if node.kind == .trojan { return ["ws", "grpc"].contains(transport) }
            return ["ws", "http", "h2", "grpc"].contains(transport)
        case .clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty, .clashMi:
            if transport == "xhttp" { return node.kind == .vless }
            return ["ws", "http", "h2", "grpc", "httpupgrade"].contains(transport)
        case .pharos:
            // Pharos Pro runs XHTTP through its own `type: xray` plugin
            // (1.8.6 build 41), not a mihomo `network: xhttp` VLESS, so XHTTP
            // is skipped rather than written in a shape it never announced.
            return ["ws", "http", "h2", "grpc", "httpupgrade"].contains(transport)
        case .karing:
            // Karing converts Clash YAML into its own sing-box core. On device
            // (1.2.25) HTTP/2 and HTTPUpgrade nodes failed while the same file
            // connected in mihomo; ws, HTTP/1.1, gRPC and XHTTP all worked.
            if transport == "xhttp" { return node.kind == .vless }
            return ["ws", "http", "grpc"].contains(transport)
        case .surge, .surgeMac:
            // Which security each VLESS transport allows is
            // `surgeAcceptsVLESS`. HTTPUpgrade is `ws=true,
            // ws-http-upgrade=true` for VMess, Trojan and VLESS (iOS 6.0 /
            // Mac 6.12, manual.nssurge.com/policies/vmess.html).
            if transport == "httpupgrade" { return true }
            if node.kind == .vless { return ["ws", "grpc", "xhttp"].contains(transport) }
            return transport == "ws" && [.vmess, .trojan].contains(node.kind)
        case .shadowrocket:
            return ["ws", "http", "h2", "grpc", "httpupgrade", "xhttp"].contains(transport)
                && (transport != "xhttp" || node.kind == .vless)
        case .loon:
            // gRPC for VMess / VLESS / Trojan and XHTTP for VLESS: Loon 3.5.4
            // (App Store 2026-12-10), nsloon.app/docs/Node. Vision rides on
            // either only together with VLESS Encryption.
            let hasFlow = !(node.flow?.isEmpty ?? true)
            if transport == "grpc" { return !hasFlow || node.vlessEncryption != nil }
            if transport == "xhttp" {
                guard node.kind == .vless, !hasFlow || node.vlessEncryption != nil else { return false }
                let mode = node.transportMode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
                return ["", "auto", "packet-up", "stream-up", "stream-one"].contains(mode)
            }
            // Loon reads a Trojan `transport=http` as WebSocket, so only ws is real.
            if node.kind == .trojan { return transport == "ws" }
            return ["ws", "http"].contains(transport)
        case .quanx:
            // sample.conf documents `obfs=http` for both VMess and VLESS.
            return transport == "ws" || ([.vmess, .vless].contains(node.kind) && transport == "http" && !node.tls)
        case .hiddify, .singBox:
            // sing-box's one `http` transport is HTTP/2 over TLS and HTTP/1.1
            // without it, so the other two pairings cannot be written.
            if transport == "http" { return !node.tls }
            if transport == "h2" { return node.tls }
            return ["ws", "grpc", "httpupgrade"].contains(transport)
        case .egern:
            // Egern 2.22.0 (App Store 2026-12-11) added HTTPUpgrade for VMess,
            // VLESS and Trojan and XHTTP for VMess and VLESS. The official
            // docs do not list their fields yet; Tower follows Egern's own
            // Sub-Store producer (sub-store-org/Sub-Store PR #690, 2.44.44).
            // Xray has no REALITY over HTTPUpgrade.
            if transport == "httpupgrade" { return !node.usesReality }
            // Vision rides only on RAW, or on any transport under VLESS
            // Encryption; elsewhere the flow would be written to a transport
            // that never carries it.
            let hasFlow = !(node.flow?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            if hasFlow, node.vlessEncryption == nil { return false }
            // Egern's Trojan has only `websocket` besides HTTPUpgrade; any
            // other transport was written as plain Trojan over TCP.
            if node.kind == .trojan { return transport == "ws" && !node.usesReality }
            if transport == "xhttp" { return Self.egernXHTTP(node) != nil }
            // Egern takes Reality on its `tls` (TCP) and `grpc` transports
            // (egernapp.com/docs/configuration/proxies). HTTP/2 is always
            // ordinary TLS and HTTP/1 never TLS, so other pairings would be
            // written without the security they need.
            if node.usesReality { return transport == "grpc" }
            switch transport {
            case "ws": return true
            case "http": return !node.tls
            case "h2", "grpc": return node.tls
            default: return false
            }
        case .anywhere:
            return node.kind == .vless && ["ws", "grpc", "httpupgrade", "xhttp"].contains(transport)
        case .v2box:
            // V2Box runs Xray, which removed its HTTP/2 transport; those
            // nodes timed out on device.
            return ["ws", "http", "grpc", "httpupgrade", "xhttp"].contains(transport)
                && (transport != "xhttp" || node.kind == .vless)
        }
    }

    struct RemoteSubscriptionEntry: Hashable {
        let sourceID: UUID
        let identifier: String
        let displayName: String
        let urlString: String
        let userAgent: String?
    }

    private func remoteSubscriptionEntries(
        _ subscriptions: [RemoteSubscriptionLink]
    ) -> [RemoteSubscriptionEntry] {
        subscriptions.enumerated().map { index, subscription in
            RemoteSubscriptionEntry(
                sourceID: subscription.sourceID,
                identifier: "tower-subscription-\(index + 1)",
                displayName: "塔台订阅 \(index + 1) · \(confName(subscription.name))",
                urlString: collapsingLineBreaks(subscription.urlString),
                userAgent: subscription.userAgent.map(collapsingLineBreaks)
            )
        }
    }

    private func remoteNodeNameSet(
        nodes: [ProxyNode],
        subscriptions: [RemoteSubscriptionEntry]
    ) -> Set<String> {
        let sourceIDs = Set(subscriptions.map(\.sourceID))
        return Set(nodes.compactMap { node in
            guard node.sourceID.map(sourceIDs.contains) == true else { return nil }
            return NodeRegionResolver.displayName(for: node)
        })
    }

    private func remoteFilter(for patterns: [String]) -> String? {
        let valid = patterns.compactMap { pattern -> String? in
            let trimmed = collapsingLineBreaks(pattern)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  (try? NSRegularExpression(pattern: trimmed)) != nil else { return nil }
            return trimmed
        }
        guard !valid.isEmpty else { return nil }
        if valid.contains(".*") { return nil }
        return valid.map { "(?:\($0))" }.joined(separator: "|")
    }

    private func exactNameFilter(_ names: [String]) -> String? {
        let names = names.removingDuplicates()
        guard !names.isEmpty else { return nil }
        let alternatives = names.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        return "^(?:\(alternatives))$"
    }

    private func remoteGroupSelection(
        for group: ResolvedSchemeGroup,
        remoteNodeNames: Set<String>
    ) -> (includesRemoteNodes: Bool, filter: String?) {
        if group.allowedRemoteSourceIDs?.isEmpty == true { return (false, nil) }
        if !group.nodePatterns.isEmpty {
            return (true, remoteFilter(for: group.nodePatterns))
        }
        let explicitRemoteNames = group.members.filter { remoteNodeNames.contains($0) && !group.inlineNodeNames.contains($0) }
        return (!explicitRemoteNames.isEmpty, exactNameFilter(explicitRemoteNames))
    }

    struct ResolvedSchemeGroup {
        let name: String
        let kind: RuleSchemeGroup.Kind
        /// Group references and node names, in the order the source declared.
        let members: [String]
        /// Only the node names, needed for the Quantumult X tag regex.
        let nodeNames: [String]
        /// Preserve an all-node source regex instead of expanding it into one
        /// very long Quantumult X tag regex.
        let matchesAllNodes: Bool
        /// Original subscription-node regexes. Remote providers can apply
        /// these after a background refresh, including to nodes Tower has not
        /// downloaded yet.
        let nodePatterns: [String]
        let testURL: String
        let interval: Int
        let tolerance: Int
        var algorithm: String? = nil
        var parameters: [String: String]? = nil
        var sourceFormat: String? = nil
        var allowedRemoteSourceIDs: Set<UUID>? = nil
        var inlineNodeNames: Set<String> = []
    }

    private func boundSourceIDs(_ group: RuleSchemeGroup, sourceURLHashes: [UUID: String]) -> Set<UUID>? {
        let parameters = group.parameters ?? [:]
        let restrictsSources = parameters["use"] != nil || parameters["tower-source-tags"] != nil
            || parameters["resource-tag-regex"] != nil
        guard restrictsSources else { return nil }
        guard let raw = parameters["tower-source-bindings"], let data = raw.data(using: .utf8),
              let bindings = (try? JSONSerialization.jsonObject(with: data)) as? [String: String] else { return [] }
        var tags = Set(bindings.keys)
        if let use = stringArray(group.parameters?["use"]) { tags.formIntersection(use) }
        if let selected = stringArray(group.parameters?["tower-source-tags"]) { tags.formIntersection(selected) }
        if let regex = group.parameters?["resource-tag-regex"] {
            guard let expression = try? NSRegularExpression(pattern: regex) else { return [] }
            tags = Set(tags.filter { expression.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil })
        }
        let hashes = Set(tags.compactMap { bindings[$0] })
        return Set(sourceURLHashes.compactMap { hashes.contains($0.value) ? $0.key : nil })
    }

    /// Shared by export and the asynchronous node-matching preview.
    func sourceEligibleNodes(for group: RuleSchemeGroup, nodes: [ProxyNode], sourceURLHashes: [UUID: String]) -> [ProxyNode] {
        let sourceIDs = boundSourceIDs(group, sourceURLHashes: sourceURLHashes)
        return nodes.filter { node in
            (sourceIDs == nil || node.sourceID.map { sourceIDs!.contains($0) } == true)
                && sourceNodeAllowed(node, parameters: group.parameters ?? [:],
                    caseInsensitive: group.sourceFormat == nil || group.sourceFormat == "subconverter")
        }
    }

    private func sourceNodeAllowed(_ node: ProxyNode, parameters: [String: String], caseInsensitive: Bool) -> Bool {
        if let exclude = parameters["tower-source-exclude-filter"] ?? parameters["exclude-filter"],
           let expression = try? NSRegularExpression(pattern: exclude, options: caseInsensitive ? [.caseInsensitive] : []),
           expression.firstMatch(in: node.name, range: NSRange(node.name.startIndex..., in: node.name)) != nil { return false }
        if let excluded = parameters["tower-source-exclude-type"] ?? parameters["exclude-type"] {
            let kind = node.kind == .shadowsocks ? "ss" : node.kind.rawValue.lowercased()
            if excluded.lowercased().split(separator: "|").map(String.init).contains(kind) { return false }
        }
        return true
    }

    private func groupSubscriptions(_ group: ResolvedSchemeGroup, from subscriptions: [RemoteSubscriptionEntry]) -> [RemoteSubscriptionEntry] {
        guard let allowed = group.allowedRemoteSourceIDs else { return subscriptions }
        return subscriptions.filter { allowed.contains($0.sourceID) }
    }

    private func resolveGroups(
        scheme: RuleScheme,
        nodes: [ProxyNode],
        target: ClientTarget,
        preserveUnresolvedPatterns: Bool = false,
        sourceURLHashes: [UUID: String] = [:],
        remoteSourceIDs: Set<UUID> = []
    ) -> [ResolvedSchemeGroup] {
        let groupNames = Set(scheme.groups.map(\.name))
        let displayNames = nodes.map { NodeRegionResolver.displayName(for: $0) }

        // Groups that had no usable member and were given DIRECT here. A group
        // that lists DIRECT itself is a real choice, whatever else it lost.
        var injectedFallbacks = Set<String>()
        var resolved: [ResolvedSchemeGroup] = scheme.groups.map { group in
            var members: [String] = []
            var nodeNames: [String] = []
            var matchesAllNodes = false
            var nodePatterns: [String] = []
            var inlineNodeNames: Set<String> = []
            let sourceIDs = boundSourceIDs(group, sourceURLHashes: sourceURLHashes)
            let sourcePatterns = Set(stringArray(group.parameters?["tower-source-patterns"]) ?? [])
            let dynamicSourceNodes = sourceEligibleNodes(for: group, nodes: nodes, sourceURLHashes: sourceURLHashes)

            for member in group.members {
                switch member {
                case .reference(let name):
                    guard group.kind != .smart || target == .egern else { continue }
                    // DIRECT and REJECT are spelled differently per client; any
                    // other reference points at a sibling group.
                    if groupNames.contains(name) {
                        members.append(name)
                    } else {
                        members.append(builtinPolicyName(name, target: target))
                        if displayNames.contains(name) {
                            nodeNames.append(name)
                            if sourceIDs != nil { inlineNodeNames.insert(name) }
                        }
                    }
                case .nodePattern(let pattern):
                    guard (try? NSRegularExpression(pattern: pattern)) != nil else { continue }
                    let isSourcePattern = sourcePatterns.contains(pattern)
                    if sourceIDs == nil || isSourcePattern { nodePatterns.append(pattern) }
                    if pattern.trimmingCharacters(in: .whitespacesAndNewlines) == ".*" { matchesAllNodes = true }
                    let pool = isSourcePattern ? dynamicSourceNodes : nodes
                    let matches = matchingNodeNames(pattern, nodes: pool,
                        displayNames: pool.map { NodeRegionResolver.displayName(for: $0) },
                        caseInsensitive: group.sourceFormat == nil || group.sourceFormat == "subconverter")
                    members.append(contentsOf: matches)
                    nodeNames.append(contentsOf: matches)
                    if sourceIDs != nil && !isSourcePattern { inlineNodeNames.formUnion(matches) }
                }
            }

            let hasRemotePool = !nodePatterns.isEmpty && preserveUnresolvedPatterns
                && (sourceIDs == nil || !sourceIDs!.intersection(remoteSourceIDs).isEmpty)
            let empty = members.isEmpty && !hasRemotePool
            if empty {
                members = [builtinPolicyName("DIRECT", target: target)]
                injectedFallbacks.insert(group.name)
            }
            return ResolvedSchemeGroup(
                name: group.name,
                kind: empty ? .select : group.kind,
                members: members.removingDuplicates(),
                nodeNames: nodeNames.removingDuplicates(),
                matchesAllNodes: matchesAllNodes,
                nodePatterns: nodePatterns.removingDuplicates(),
                testURL: group.testURLString ?? "http://www.gstatic.com/generate_204",
                interval: group.interval ?? 300,
                tolerance: group.tolerance ?? 50,
                algorithm: group.algorithm,
                parameters: group.parameters,
                sourceFormat: group.sourceFormat,
                allowedRemoteSourceIDs: sourceIDs,
                inlineNodeNames: inlineNodeNames
            )
        }

        // A group with no usable node falls back to DIRECT so the client
        // accepts it, but a parent that lists it first would then default to
        // DIRECT: ACL4SSR's 🎥 奈飞视频 starts with 🎥 奈飞节点, so a
        // subscription without Netflix-tagged nodes sent Netflix direct.
        // Parents drop such groups instead; a parent left with nothing falls
        // back the same way, and a rule that names the group still works.
        let direct = builtinPolicyName("DIRECT", target: target)
        var fallbacks = injectedFallbacks
        var changed = !fallbacks.isEmpty
        while changed {
            changed = false
            for index in resolved.indices where !fallbacks.contains(resolved[index].name) {
                let group = resolved[index]
                guard group.members.contains(where: fallbacks.contains) else { continue }
                var members = group.members.filter { !fallbacks.contains($0) }
                let emptied = members.isEmpty
                if emptied {
                    members = [direct]
                    fallbacks.insert(group.name)
                }
                resolved[index] = ResolvedSchemeGroup(
                    name: group.name, kind: emptied ? .select : group.kind, members: members,
                    nodeNames: group.nodeNames, matchesAllNodes: group.matchesAllNodes, nodePatterns: group.nodePatterns,
                    testURL: group.testURL, interval: group.interval, tolerance: group.tolerance,
                    algorithm: group.algorithm, parameters: group.parameters, sourceFormat: group.sourceFormat,
                    allowedRemoteSourceIDs: group.allowedRemoteSourceIDs, inlineNodeNames: group.inlineNodeNames
                )
                changed = true
            }
        }
        return resolved
    }

    /// Matches the source regex against both the original remark and the name
    /// Tower will actually write, since Tower may prepend a flag or add a
    /// de-duplication suffix.
    private func matchingNodeNames(
        _ pattern: String,
        nodes: [ProxyNode],
        displayNames: [String],
        caseInsensitive: Bool = true
    ) -> [String] {
        if pattern == ".*" { return displayNames }
        guard let expression = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []) else {
            return []
        }

        return zip(nodes, displayNames).compactMap { node, displayName in
            let candidates = [displayName, node.name]
            let matched = candidates.contains { candidate in
                let range = NSRange(candidate.startIndex..., in: candidate)
                return expression.firstMatch(in: candidate, options: [], range: range) != nil
            }
            return matched ? displayName : nil
        }
    }

    private func builtinPolicyName(_ name: String, target: ClientTarget) -> String {
        switch name.uppercased() {
        case "DIRECT": target == .quanx ? "direct" : "DIRECT"
        case "REJECT": target == .quanx ? "reject" : "REJECT"
        default: name
        }
    }

    private func ruleCount(for scheme: RuleScheme, schemes: RuleSchemeRepository) -> Int {
        scheme.rulesets.reduce(0) { $0 + schemes.lines(for: $1.resource).count }
    }

    /// Emits every local rule in declaration order. `FINAL` is held separately
    /// by the planner because each format spells it differently and it must
    /// remain last even when the ordinary rules are remote resources.
    private func localSchemeRules(
        _ plan: RuleSetEmissionPlanner.Plan,
        target: ClientTarget,
        indent: String = ""
    ) -> String {
        var output = ""
        for entry in plan.entries {
            for rule in entry.localRules {
                if let mapped = mappedRule(rule.line, policyName: rule.policyName, target: target) {
                    output += "\(indent)\(mapped)\n"
                }
            }
        }

        guard let finalGroup = plan.finalGroupName else { return output }
        switch target {
        case .clash, .clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty, .clashMi, .karing, .pharos: output += "\(indent)MATCH,\(finalGroup)\n"
        case .quanx: output += "\(indent)final, \(finalGroup)\n"
        default: output += "\(indent)FINAL,\(finalGroup)\n"
        }
        return output
    }

    /// Quantumult X has no `no-resolve` rule option. Its documented way to
    /// avoid resolving a hostname only to test later IP rules is one catch-all
    /// host rule immediately before `final`. Hostname requests take the same
    /// policy as `final`; pure-IP requests do not match `host-keyword` and
    /// continue to the final rule.
    private func quanXLocalSchemeRules(
        _ plan: RuleSetEmissionPlanner.Plan,
        dnsProtectionMode: RuleSchemeDNSProtectionMode
    ) -> String {
        var output = ""
        for entry in plan.entries {
            for rule in entry.localRules {
                if let mapped = mappedRule(rule.line, policyName: rule.policyName, target: .quanx) {
                    output += mapped + "\n"
                }
            }
        }

        guard let finalGroup = plan.finalGroupName else { return output }
        let policy = confName(finalGroup)
        // filter_local is matched in full before filter_remote, so this
        // catch-all would take every hostname before a remote list is read.
        if quanXNeedsCatchAll(plan, dnsProtectionMode: dnsProtectionMode), plan.remoteResources.isEmpty {
            output += "host-keyword, ., \(policy)\n"
        }
        output += "final, \(policy)\n"
        return output
    }

    /// Remote lists count too: the rules they stand for asked for no-resolve
    /// just as much as when they were written into the profile.
    private func quanXNeedsCatchAll(_ plan: RuleSetEmissionPlanner.Plan, dnsProtectionMode: RuleSchemeDNSProtectionMode) -> Bool {
        dnsProtectionMode != .followScheme
            || plan.inlineRules.contains { quanXSourceRuleRequestsNoResolve($0.line) }
            || plan.remoteResources.contains { $0.localLines.contains(where: quanXSourceRuleRequestsNoResolve) }
    }

    private func quanXSourceRuleRequestsNoResolve(_ rule: String) -> Bool {
        let fields = rule.split(separator: ",", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let type = fields.first?.uppercased(),
              ["IP-CIDR", "IP-CIDR6", "IP6-CIDR", "IP-ASN", "GEOIP"].contains(type) else {
            return false
        }
        return fields.dropFirst(2).contains { $0.lowercased() == "no-resolve" }
    }

    private func schemeHeader(
        _ scheme: RuleScheme,
        target: ClientTarget,
        embedsRemoteSubscriptions: Bool = false
    ) -> String {
        let origin = scheme.sourceURLString ?? (scheme.isBundled ? "随 App 打包的快照" : "导出")
        let credentialNotice = embedsRemoteSubscriptions
            ? "Subscription URLs are embedded for client-side updates."
            : "Subscription credentials never leave this device."
        return """
        # Generated locally by 塔台 for \(target.name)
        # Rules: \(scheme.name) (\(origin))
        # \(credentialNotice)

        """
    }

    private func schemeIPv6(_ scheme: RuleScheme) -> Bool {
        scheme.networkSettings?.ipv6Enabled ?? true
    }

    private func schemePlainDNS(_ scheme: RuleScheme) -> [String] {
        plainDNS(scheme.networkSettings)
    }

    private func plainDNS(_ settings: RuleSchemeNetworkSettings?) -> [String] {
        let values = (settings?.dnsServers ?? []).compactMap(
            RuleSchemeNetworkSettings.normalizedPlainDNSServer
        )
        return values.isEmpty ? ["223.5.5.5", "119.29.29.29"] : values
    }

    private func schemeEncryptedDNS(_ scheme: RuleScheme) -> [String] {
        encryptedDNS(scheme.networkSettings)
    }

    private func encryptedDNS(_ settings: RuleSchemeNetworkSettings?) -> [String] {
        let values = settings?.encryptedDNSServers ?? []
        return values.isEmpty
            ? ["https://223.5.5.5/dns-query", "https://doh.pub/dns-query"]
            : values
    }

    private func schemeTestURL(_ scheme: RuleScheme) -> String {
        scheme.networkSettings?.proxyTestURLString
            ?? "http://www.gstatic.com/generate_204"
    }

    private func schemeDNSProtectionMode(_ scheme: RuleScheme) -> RuleSchemeDNSProtectionMode {
        scheme.networkSettings?.dnsProtectionMode ?? .standard
    }

    /// Surge writes DNS over HTTP/3 as `h3://`; mihomo marks an HTTPS
    /// resolver with `#h3=true` and rejects the scheme outright ("unsupport
    /// scheme: h3"). Stash and Shadowrocket document neither, so they get the
    /// same resolver over ordinary HTTPS.
    private func clashDNSServer(_ value: String, target: ClientTarget) -> String {
        guard var components = URLComponents(string: value), components.scheme?.lowercased() == "h3" else { return value }
        components.scheme = "https"
        if components.percentEncodedPath.isEmpty { components.percentEncodedPath = "/dns-query" }
        let https = components.string ?? value
        // Pharos Pro has not documented mihomo's `#h3=true` suffix either.
        return RoutingRuleCapabilities.mihomoTargets.contains(target) && ![.karing, .pharos].contains(target) ? https + "#h3=true" : https
    }

    /// Clients that take mihomo's `#<proxy>&ecs=` nameserver suffix. Karing
    /// embeds mihomo but documents neither it nor the TUN block. The "Clash"
    /// app has its own documentation (clash.md) on a mihomo 1.19.33-derived
    /// core with `ecs-override`; its DNS page says Apple platforms run the
    /// profile as written and only replace system/dhcp sources. Pharos Pro
    /// publishes no DNS documentation, so like Karing it is left out.
    static let clashStrictDNSTargets: Set<ClientTarget> = [.clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty, .clashMi]
    /// Clients whose core is mihomo and so read its `dns.ipv6`.
    static let clashDNSIPv6Targets = clashStrictDNSTargets.union([.pharos])
    private static let clashTUNTargets = clashStrictDNSTargets

    /// With fake-ip a proxied domain is never resolved on the device: the
    /// name goes to the node as is. What still needs an answer is direct
    /// traffic and the terminal `GEOIP,CN`, which since 2026-09-29 resolves
    /// on mihomo cores so unlisted Chinese sites can go direct.
    ///
    /// Those lookups go through the proxy with a Chinese client subnet, so
    /// an unlisted foreign name never reaches a domestic resolver and an
    /// unlisted Chinese one still gets a Chinese answer, which the direct
    /// connection then reuses. In standard mode `direct-nameserver` answers
    /// names a list already sends DIRECT, so those keep exact CDN edges even
    /// where the site ignores ECS (measured with mihomo 1.19.31). Strict mode
    /// leaves it out: nothing goes to domestic resolvers but node hostnames. The old `fallback` + `fallback-filter` pair, which asked
    /// 1.1.1.1 and Google directly for every lookup, is gone.
    private func clashNetworkBlock(_ settings: RuleSchemeNetworkSettings?, target: ClientTarget, dnsGroup: String?) -> String {
        let plain = plainDNS(settings)
        let nameservers = encryptedDNS(settings).map { clashDNSServer($0, target: target) }
        let protectionMode = settings?.dnsProtectionMode ?? .standard
        let proxiedGroup = clashResolvesThroughProxy(settings, target: target, dnsGroup: dnsGroup) ? dnsGroup : nil
        let ipv6 = settings?.ipv6Enabled ?? true
        var output = "ipv6: \(ipv6)\n\n"
        output += "dns:\n"
        output += "  enable: true\n"
        // mihomo's `dns.ipv6` defaults to false on its own (config.go,
        // DefaultRawConfig) and then answers every AAAA query empty, so the
        // top-level switch alone never brought IPv6 back. Stash shows the key
        // only as an example and keeps its tunnel IPv4-only by default;
        // Karing runs sing-box. Neither is changed.
        if Self.clashDNSIPv6Targets.contains(target) { output += "  ipv6: \(ipv6)\n" }
        if protectionMode != .followScheme {
            output += "  enhanced-mode: fake-ip\n"
            output += "  fake-ip-range: 198.18.0.1/16\n"
            output += "  fake-ip-filter:\n"
            for value in ["*.lan", "+.local", "+.msftconnecttest.com", "+.msftncsi.com"] {
                output += "    - \(yaml(value))\n"
            }
        }
        output += "  default-nameserver:\n"
        for value in plain { output += "    - \(value)\n" }
        if protectionMode != .followScheme {
            output += "  proxy-server-nameserver:\n"
            for value in nameservers { output += "    - \(value)\n" }
        }
        output += "  nameserver:\n"
        if let proxiedGroup {
            for value in clashProxiedResolvers(settings, group: proxiedGroup, target: target) {
                output += "    - \(yaml(value))\n"
            }
            if protectionMode == .standard {
                output += "  direct-nameserver:\n"
                for value in nameservers { output += "    - \(value)\n" }
            }
        } else {
            for value in nameservers { output += "    - \(value)\n" }
        }
        if protectionMode == .strict, Self.clashTUNTargets.contains(target) {
            output += "\ntun:\n"
            output += "  enable: true\n"
            output += "  stack: mixed\n"
            output += "  auto-route: true\n"
            output += "  auto-detect-interface: true\n"
            output += "  dns-hijack:\n"
            output += "    - any:53\n"
            output += "    - tcp://any:53\n"
            output += "  strict-route: true\n"
        }
        return output
    }

    private func clashResolvesThroughProxy(_ settings: RuleSchemeNetworkSettings?, target: ClientTarget, dnsGroup: String?) -> Bool {
        Self.clashStrictDNSTargets.contains(target) && dnsGroup != nil
            && (settings?.dnsProtectionMode ?? .standard) != .followScheme
    }

    /// Whether the terminal `GEOIP,CN` may drop the `no-resolve` Tower adds.
    /// Only where that lookup cannot reach a domestic resolver it would not
    /// otherwise reach: resolved through the proxy, or in follow-scheme mode
    /// where every name is already resolved by the scheme's own DNS. Other
    /// Clash-format clients keep it (docs/RULE_EXPORT_AUDIT.md, D01).
    private func clashResolvesTerminalGeoIP(_ settings: RuleSchemeNetworkSettings?, target: ClientTarget, dnsGroup: String?) -> Bool {
        guard Self.clashStrictDNSTargets.contains(target) else { return false }
        return (settings?.dnsProtectionMode ?? .standard) == .followScheme
            || clashResolvesThroughProxy(settings, target: target, dnsGroup: dnsGroup)
    }

    /// A group made only of nodes, so the DNS path never lands on DIRECT.
    /// Names containing the suffix separators could not be written safely.
    private func clashDNSProxyGroup(_ groups: [ResolvedSchemeGroup]) -> String? {
        groups.first { group in
            !group.nodeNames.isEmpty && Set(group.members) == Set(group.nodeNames)
                && clashDNSSafeGroupName(group.name)
        }?.name
    }

    /// An exported identifier, stable across app languages like the sing-box
    /// mode names. Contains neither `#` nor `&`.
    static let dnsProxyGroupName = "DNS 自动选择"

    static func uniqueGroupName(_ base: String, avoiding used: Set<String>) -> String {
        var name = base
        var suffix = 2
        while used.contains(name) { name = "\(base) \(suffix)"; suffix += 1 }
        return name
    }

    private func clashDNSSafeGroupName(_ name: String) -> Bool {
        !name.contains("#") && !name.contains("&")
    }

    private func clashProxiedResolvers(_ settings: RuleSchemeNetworkSettings?, group: String, target: ClientTarget) -> [String] {
        let remote = (settings ?? .towerDefault).effectiveRemoteDNSServers
        // A resolver that ignores ECS would answer with CDN edges near the
        // node, and mihomo takes whichever answer arrives first.
        let subnetAware = remote.filter(RuleSchemeNetworkSettings.supportsClientSubnet)
        let chosen = subnetAware.isEmpty ? RuleSchemeNetworkSettings.towerDefault.remoteDNSServers.filter(RuleSchemeNetworkSettings.supportsClientSubnet) : subnetAware
        return chosen.map { value in
            var server = clashDNSServer(value, target: target)
            let separator = server.contains("#") ? "&" : "#"
            server += separator + group + "&ecs=\(SingBoxDNSPolicy.chinaClientSubnet)&ecs-override=true"
            return server
        }
    }

    /// Drops the `no-resolve` Tower added to a `GEOIP` rule that is the last
    /// rule before MATCH, when `clashResolvesTerminalGeoIP` allows it. A
    /// source that wrote `no-resolve` itself keeps it.
    private func releasingTerminalGeoIP(_ lines: [String], sourceWroteNoResolve: Bool) -> [String] {
        guard !sourceWroteNoResolve, let last = lines.last,
              last.uppercased().hasPrefix("GEOIP,"), last.lowercased().hasSuffix(",no-resolve") else { return lines }
        return lines.dropLast() + [String(last.dropLast(",no-resolve".count))]
    }

    private func clashScheme(
        _ scheme: RuleScheme,
        groups: [ResolvedSchemeGroup],
        nodes: [ProxyNode],
        inlineNodes: [ProxyNode],
        remoteSubscriptions: [RemoteSubscriptionEntry],
        target: ClientTarget,
        rulePlan: RuleSetEmissionPlanner.Plan
    ) -> String {
        let remoteNodeNames = remoteNodeNameSet(nodes: nodes, subscriptions: remoteSubscriptions)
        let providerNames = remoteSubscriptions.map(\.identifier)
        var output = schemeHeader(
            scheme,
            target: target,
            embedsRemoteSubscriptions: !remoteSubscriptions.isEmpty
        )
        output += """
        mixed-port: 7890
        allow-lan: false
        mode: rule
        log-level: warning
        """
        // No group made only of nodes (every one also offers DIRECT, or its
        // name cannot follow `#`): add a hidden automatic group for DNS rather
        // than quietly resolving through the domestic servers in strict mode.
        let inlineDisplayNames = inlineNodes.map { NodeRegionResolver.displayName(for: $0) }
        let reusableDNSGroup = clashDNSProxyGroup(groups)
        let dedicatedDNSGroup = reusableDNSGroup == nil
            && Self.clashStrictDNSTargets.contains(target)
            && (scheme.networkSettings?.dnsProtectionMode ?? .standard) != .followScheme
            && (!inlineDisplayNames.isEmpty || !providerNames.isEmpty)
            ? Self.uniqueGroupName(Self.dnsProxyGroupName, avoiding: Set(groups.map(\.name)).union(inlineDisplayNames))
            : nil
        let dnsGroup = reusableDNSGroup ?? dedicatedDNSGroup
        output += "\n" + clashNetworkBlock(scheme.networkSettings, target: target, dnsGroup: dnsGroup) + "\nproxies:\n"
        output += "\n"
        output += inlineNodes.isEmpty ? "  []\n" : inlineNodes.map { clashNode($0, target: target) }.joined(separator: "\n") + "\n"
        output += clashProxyProviders(remoteSubscriptions, target: target)
        output += "\nproxy-groups:\n"
        for group in groups {
            let providerNames = groupSubscriptions(group, from: remoteSubscriptions).map(\.identifier)
            let inlineMembers = group.members.filter { !remoteNodeNames.contains($0) || group.inlineNodeNames.contains($0) }
            let remoteSelection = remoteGroupSelection(
                for: group,
                remoteNodeNames: remoteNodeNames
            )
            switch group.kind {
            case .select:
                output += clashSelectGroup(
                    name: group.name,
                    nodeNames: inlineMembers,
                    providerNames: remoteSelection.includesRemoteNodes ? providerNames : [],
                    providerFilter: remoteSelection.filter
                )
            case .urlTest, .fallback, .loadBalance, .relay:
                var block = "  - name: \(yaml(group.name))\n"
                let type = group.kind == .urlTest ? "url-test" : group.kind == .fallback ? "fallback" : group.kind == .relay ? "relay" : "load-balance"
                block += "    type: \(type)\n"
                if group.kind == .loadBalance {
                    block += "    strategy: \(loadBalanceAlgorithm(group.algorithm, target: target) ?? "consistent-hashing")\n"
                }
                if group.kind != .relay {
                    block += "    url: \(yaml(group.testURL))\n"
                    block += "    interval: \(group.interval)\n"
                    if group.kind == .urlTest { block += "    tolerance: \(group.tolerance)\n" }
                }
                block += clashGroupMembers(
                    nodeNames: inlineMembers,
                    providerNames: remoteSelection.includesRemoteNodes ? providerNames : [],
                    providerFilter: remoteSelection.filter
                )
                output += block
            case .smart, .conditional, .unsupported: break // Capability preflight blocks these.
            }
            appendNativeOptions(group, target: target, to: &output)
        }
        if let dedicatedDNSGroup {
            output += clashURLTestGroup(name: dedicatedDNSGroup, nodeNames: inlineDisplayNames,
                                        providerNames: providerNames, hidden: true)
        }
        let remoteResources = rulePlan.remoteResources
        if !remoteResources.isEmpty || !rulePlan.inlineSets.isEmpty {
            output += "\nrule-providers:\n"
            for resource in remoteResources {
                let provider: (behavior: String, format: String, fileExtension: String)
                switch resource.format {
                case .clashDomainMRS:
                    provider = ("domain", "mrs", "mrs")
                case .clashIPCIDRMRS:
                    provider = ("ipcidr", "mrs", "mrs")
                case .clashProviderYAML:
                    provider = ("classical", "yaml", "yaml")
                default:
                    provider = ("classical", "text", "list")
                }
                output += "  \(resource.identifier):\n"
                output += "    type: http\n"
                output += "    behavior: \(resource.provider?.behavior?.replacingOccurrences(of: "-text", with: "") ?? provider.behavior)\n"
                output += "    format: \(resource.provider?.format ?? provider.format)\n"
                output += "    url: \(yaml(resource.url.absoluteString))\n"
                output += "    path: ./ruleset/\(resource.identifier).\(provider.fileExtension)\n"
                let referenceInterval = resource.options.first { $0.hasPrefix("update-interval=") }.flatMap { Int($0.dropFirst("update-interval=".count)) }
                output += "    interval: \(resource.provider?.interval ?? referenceInterval ?? 86400)\n"
                // No `proxy:`: mihomo routes the download through these same
                // rules (measured 2026-10-18: raw.githubusercontent.com matched
                // DOMAIN-KEYWORD,github and went out via 节点选择). Pinning a
                // group would bypass the user's selection and auto-select.
            }
            for set in rulePlan.inlineSets {
                output += "  \(set.identifier):\n"
                output += "    type: inline\n"
                switch set.behavior {
                case .domain:
                    output += "    behavior: domain\n    payload:\n"
                    for rule in set.rules {
                        let parts = rule.line.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                        // `+.` is mihomo's and Stash's suffix: the domain and every subdomain.
                        let value = parts[0].uppercased() == "DOMAIN-SUFFIX" ? "+." + parts[1] : parts[1]
                        output += "      - \(yaml(value))\n"
                    }
                case .ipcidr:
                    output += "    behavior: ipcidr\n    payload:\n"
                    for rule in set.rules {
                        output += "      - \(yaml(rule.line.split(separator: ",")[1].trimmingCharacters(in: .whitespaces)))\n"
                    }
                case .classical:
                    output += "    behavior: classical\n    payload:\n"
                    for rule in set.rules {
                        let parts = rule.line.split(separator: ",").prefix(2).map { $0.trimmingCharacters(in: .whitespaces) }
                        output += "      - \(yaml(parts[0].uppercased() + "," + parts[1]))\n"
                    }
                }
            }
        }
        output += "\nrules:\n"
        var ruleLines: [String] = []
        var lastSourceWroteNoResolve = false
        for entry in rulePlan.entries {
            switch entry {
            case .remote(let resource):
                let options = resource.options.filter { !$0.hasPrefix("update-interval=") }
                let noResolve = options.isEmpty ? (resource.format == .clashIPCIDRMRS ? ",no-resolve" : "") : "," + options.joined(separator: ",")
                ruleLines.append("RULE-SET,\(resource.identifier),\(resource.policyName)\(noResolve)")
                lastSourceWroteNoResolve = true
            case .inlineSet(let set):
                ruleLines.append("RULE-SET,\(set.identifier),\(set.policyName)" + (set.noResolve ? ",no-resolve" : ""))
                lastSourceWroteNoResolve = true
            case .inline(let rule):
                // The document dialect is Clash YAML for all three callers,
                // but rule support still belongs to the selected client.
                if let mapped = mappedRule(rule.line, policyName: rule.policyName, target: target) {
                    ruleLines.append(mapped)
                    lastSourceWroteNoResolve = rule.line.split(separator: ",")
                        .contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == "no-resolve" }
                }
            }
        }
        if clashResolvesTerminalGeoIP(scheme.networkSettings, target: target, dnsGroup: dnsGroup) {
            ruleLines = releasingTerminalGeoIP(ruleLines, sourceWroteNoResolve: lastSourceWroteNoResolve)
        }
        for line in ruleLines { output += "  - \(yamlRule(line))\n" }
        if let final = rulePlan.finalGroupName { output += "  - \(yamlRule("MATCH,\(final)"))\n" }
        return output
    }

    private func surgeLikeScheme(
        _ scheme: RuleScheme,
        groups: [ResolvedSchemeGroup],
        nodes: [ProxyNode],
        inlineNodes: [ProxyNode],
        remoteSubscriptions: [RemoteSubscriptionEntry],
        target: ClientTarget,
        rulePlan: RuleSetEmissionPlanner.Plan,
        surgeDialect: SurgeDialect = .surge
    ) -> String {
        let remoteNodeNames = remoteNodeNameSet(nodes: nodes, subscriptions: remoteSubscriptions)
        let sourceGroupNames = remoteSubscriptions.map(\.displayName)
        var output = schemeHeader(
            scheme,
            target: target,
            embedsRemoteSubscriptions: !remoteSubscriptions.isEmpty
        )
        output += "[General]\n"
        output += "loglevel = notify\n"
        output += "ipv6 = \(schemeIPv6(scheme))\n"
        output += "dns-server = \(schemePlainDNS(scheme).joined(separator: ", "))\n"
        output += "encrypted-dns-server = \(schemeEncryptedDNS(scheme).joined(separator: ", "))\n"
        if schemeDNSProtectionMode(scheme) == .strict, [.surge, .surgeMac].contains(target), surgeDialect != .surfboard {
            output += "hijack-dns = *:53\n"
            output += "encrypted-dns-follow-outbound-mode = true\n"
        }
        // manual.nssurge.com/profile/general.html: skip-proxy is a host
        // list, tun-excluded-routes IPv4/IPv6 CIDRs only (both iOS and Mac).
        let skipProxy = scheme.networkSettings?.skipProxyHosts ?? []
        output += "skip-proxy = \((skipProxy.isEmpty ? ["127.0.0.1", "localhost", "*.local"] : skipProxy).joined(separator: ", "))\n"
        // getsurfboard/manual documents skip-proxy but not tun-excluded-routes.
        if surgeDialect != .surfboard,
           let routes = scheme.networkSettings?.tunExcludedRoutes, !routes.isEmpty {
            output += "tun-excluded-routes = \(routes.joined(separator: ", "))\n"
        }
        output += "test-timeout = 5\n\n[Proxy]\n"
        output += "\n"
        for node in inlineNodes {
            output += surgeNode(
                node, shadowrocket: target == .shadowrocket,
                clientFingerprints: Self.writesSurgeClientFingerprint(target: target, surgeDialect: surgeDialect)
            ) + "\n"
        }
        output += surgeWireGuardSections(inlineNodes)
        output += "\n[Proxy Group]\n"
        output += surgeRemoteSourceGroups(remoteSubscriptions)
        for group in groups {
            let sourceGroupNames = groupSubscriptions(group, from: remoteSubscriptions).map(\.displayName)
            let inlineMembers = group.members.filter { !remoteNodeNames.contains($0) || group.inlineNodeNames.contains($0) }
            let remoteSelection = remoteGroupSelection(
                for: group,
                remoteNodeNames: remoteNodeNames
            )
            let includedSources = remoteSelection.includesRemoteNodes ? sourceGroupNames : []
            switch group.kind {
            case .select:
                output += surgeSelect(
                    name: group.name,
                    values: inlineMembers,
                    sourceGroupNames: includedSources,
                    remoteFilter: remoteSelection.filter
                )
            case .urlTest, .smart:
                output += surgeURLTest(
                    name: group.name,
                    names: inlineMembers,
                    sourceGroupNames: includedSources,
                    remoteFilter: remoteSelection.filter,
                    testURL: group.testURL,
                    interval: group.interval,
                    tolerance: group.tolerance,
                    smart: group.kind == .smart && [.surge, .surgeMac].contains(target) && surgeDialect != .surfboard
                )
            case .fallback, .loadBalance:
                var values = inlineMembers.map(confName)
                values += surgeRemoteGroupParameters(sourceGroupNames: includedSources, remoteFilter: remoteSelection.filter)
                values += ["url=\(confValue(group.testURL))", "interval=\(group.interval)"]
                if group.kind == .loadBalance, loadBalanceAlgorithm(group.algorithm, target: .surge) == "persistent" {
                    values.append("persistent=true")
                }
                output += "\(confName(group.name)) = \(group.kind == .fallback ? "fallback" : "load-balance"), \(values.joined(separator: ", "))\n"
            case .conditional:
                if let fields = stringArray(group.parameters?["subnet-fields"]) {
                    output += "\(confName(group.name)) = subnet, " + fields.map { field in
                        guard let equal = field.firstIndex(of: "=") else { return "" }
                        return "\(surgeQuoted(String(field[..<equal]).trimmingCharacters(in: .whitespaces)))=\(confName(String(field[field.index(after: equal)...]).trimmingCharacters(in: .whitespaces)))"
                    }.joined(separator: ", ") + "\n"
                }
            case .relay, .unsupported: break
            }
            appendNativeOptions(group, target: target, to: &output)
        }
        output += "\n[Rule]\n"
        for entry in rulePlan.entries {
            switch entry {
            case .remote(let resource):
                var options = resource.options
                if !options.contains(where: { $0.hasPrefix("update-interval=") }) { options.append("update-interval=\(resource.provider?.interval ?? 86400)") }
                output += (["RULE-SET", resource.url.absoluteString, confName(resource.policyName)] + options).joined(separator: ",") + "\n"
            case .inlineSet(let set):
                output += "RULE-SET,\(set.identifier),\(confName(set.policyName))" + (set.noResolve ? ",no-resolve" : "") + "\n"
            case .inline(let rule):
                if let mapped = mappedRule(rule.line, policyName: rule.policyName, target: target, surgeDialect: surgeDialect) {
                    output += mapped + "\n"
                }
            }
        }
        if let final = rulePlan.finalGroupName { output += (["FINAL", confName(final)] + rulePlan.finalOptions).joined(separator: ",") + "\n" }
        for set in rulePlan.inlineSets {
            output += "\n[Ruleset \(set.identifier)]\n"
            for rule in set.rules {
                let parts = rule.line.split(separator: ",").prefix(2).map { $0.trimmingCharacters(in: .whitespaces) }
                output += parts[0].uppercased() + "," + parts[1] + "\n"
            }
        }
        return output
    }

    private func loonScheme(
        _ scheme: RuleScheme,
        groups: [ResolvedSchemeGroup],
        nodes: [ProxyNode],
        inlineNodes: [ProxyNode],
        remoteSubscriptions: [RemoteSubscriptionEntry],
        rulePlan: RuleSetEmissionPlanner.Plan
    ) -> String {
        let remoteNodeNames = remoteNodeNameSet(nodes: nodes, subscriptions: remoteSubscriptions)
        let remoteAliases = remoteSubscriptions.map(\.displayName)
        var filtersByGroupName: [String: String] = [:]
        var remoteFilters: [(name: String, pattern: String)] = []
        var filterSources: [String: Set<UUID>] = [:]
        for (index, group) in groups.enumerated() {
            let selection = remoteGroupSelection(for: group, remoteNodeNames: remoteNodeNames)
            // A filter line is written only for the subscriptions it draws
            // from; without one, naming the filter in the group would point
            // at a policy the profile never defines.
            let sources = groupSubscriptions(group, from: remoteSubscriptions)
            guard selection.includesRemoteNodes, let filter = selection.filter, !sources.isEmpty else { continue }
            let name = "塔台筛选 \(index + 1) · \(group.name)"
            filtersByGroupName[group.name] = name
            remoteFilters.append((name, filter))
            filterSources[name] = Set(sources.map(\.sourceID))
        }
        var output = schemeHeader(
            scheme,
            target: .loon,
            embedsRemoteSubscriptions: !remoteSubscriptions.isEmpty
        )
        output += "[General]\n"
        output += "ipv6 = \(schemeIPv6(scheme))\n"
        output += "dns-server = \(schemePlainDNS(scheme).joined(separator: ", "))\n"
        let loonEncrypted = schemeEncryptedDNS(scheme)
        let loonDoH = loonEncrypted.filter { $0.lowercased().hasPrefix("https://") }
        let loonDoQ = loonEncrypted.filter { $0.lowercased().hasPrefix("quic://") }
        let loonDoH3 = loonEncrypted.filter { $0.lowercased().hasPrefix("h3://") }
        if !loonDoH.isEmpty { output += "doh-server = \(loonDoH.joined(separator: ", "))\n" }
        if !loonDoQ.isEmpty { output += "doq-server = \(loonDoQ.joined(separator: ", "))\n" }
        if !loonDoH3.isEmpty { output += "doh3-server = \(loonDoH3.joined(separator: ", "))\n" }
        // LoonManual docs/cn/general.md documents skip-proxy and bypass-tun.
        if let hosts = scheme.networkSettings?.skipProxyHosts, !hosts.isEmpty {
            output += "skip-proxy = \(hosts.joined(separator: ", "))\n"
        }
        if let routes = scheme.networkSettings?.tunExcludedRoutes, !routes.isEmpty {
            output += "bypass-tun = \(routes.joined(separator: ", "))\n"
        }
        output += "\n[Proxy]\n"
        output += "\n"
        for node in inlineNodes { output += loonNode(node) + "\n" }
        output += loonRemoteProxySections(
            subscriptions: remoteSubscriptions,
            filters: remoteFilters,
            filterSourceIDs: filterSources
        )
        output += "\n[Proxy Group]\n"
        for group in groups {
            let remoteAliases = groupSubscriptions(group, from: remoteSubscriptions).map(\.displayName)
            var members = group.members.filter { !remoteNodeNames.contains($0) || group.inlineNodeNames.contains($0) }
            let remoteSelection = remoteGroupSelection(
                for: group,
                remoteNodeNames: remoteNodeNames
            )
            if remoteSelection.includesRemoteNodes {
                if let filterName = filtersByGroupName[group.name] {
                    members.append(filterName)
                } else {
                    members.append(contentsOf: remoteAliases)
                }
            }
            let memberList = members.map(confName).joined(separator: ",")
            switch group.kind {
            case .select:
                output += "\(confName(group.name)) = select,\(memberList)\n"
            case .urlTest, .fallback:
                output += "\(confName(group.name)) = \(group.kind == .fallback ? "fallback" : "url-test"),\(memberList)"
                output += ",url=\(confValue(group.testURL)),interval=\(group.interval)"
                if group.kind == .urlTest { output += ",tolerance=\(group.tolerance)" }
                output += "\n"
            case .loadBalance:
                output += "\(confName(group.name)) = load-balance,\(memberList),algorithm=\(loadBalanceAlgorithm(group.algorithm, target: .loon) ?? "Random")\n"
            case .smart, .conditional, .relay, .unsupported: break
            }
            appendNativeOptions(group, target: .loon, to: &output)
        }
        let chains = groups.filter { $0.kind == .relay }
        if !chains.isEmpty {
            output += "\n[Proxy Chain]\n"
            for chain in chains {
                output += "\(confName(chain.name)) = \(chain.members.map(confName).joined(separator: ","))\n"
            }
        }
        output += "\n[Rule]\n"
        output += localSchemeRules(rulePlan, target: .loon)
        let remoteResources = rulePlan.remoteResources
        if !remoteResources.isEmpty {
            output += "\n[Remote Rule]\n"
            for resource in remoteResources {
                output += "\(resource.url.absoluteString),policy=\(confName(resource.policyName))"
                output += ",tag=\(resource.identifier),enabled=true\n"
            }
        }
        return output
    }

    private func quanXScheme(
        _ scheme: RuleScheme,
        groups: [ResolvedSchemeGroup],
        nodes: [ProxyNode],
        inlineNodes: [ProxyNode],
        remoteSubscriptions: [RemoteSubscriptionEntry],
        rulePlan: RuleSetEmissionPlanner.Plan,
        catchAllURL: URL? = nil
    ) -> String {
        let remoteNodeNames = remoteNodeNameSet(nodes: nodes, subscriptions: remoteSubscriptions)
        let remoteAliases = remoteSubscriptions.map(\.displayName)
        var output = schemeHeader(
            scheme,
            target: .quanx,
            embedsRemoteSubscriptions: !remoteSubscriptions.isEmpty
        )
        output += "[general]\n"
        output += "server_check_url = \(schemeTestURL(scheme))\n"
        output += "server_check_timeout = 5000\n\n"
        output += "[dns]\nno-system\n"
        if !schemeIPv6(scheme) { output += "no-ipv6\n" }
        for value in schemePlainDNS(scheme) { output += "server = \(value)\n" }
        let quanXEncrypted = schemeEncryptedDNS(scheme)
        let quanXDoH = quanXEncrypted.filter { $0.lowercased().hasPrefix("https://") }
        let quanXDoQ = quanXEncrypted.filter { $0.lowercased().hasPrefix("quic://") }
        if !quanXDoH.isEmpty { output += "doh-server = \(quanXDoH.joined(separator: ", "))\n" }
        if !quanXDoQ.isEmpty { output += "doq-server = \(quanXDoQ.joined(separator: ", "))\n" }
        // Section order follows subconverter's QuanX template, which is what
        // every working converter emits: `[policy]` comes before the server and
        // filter sections, not after them. Tower used to put the whole node
        // list between `[dns]` and `[policy]`, and Quantumult X imported the
        // rules while dropping every policy group.
        output += "\n\n[policy]\n"
        for group in groups {
            let remoteAliases = groupSubscriptions(group, from: remoteSubscriptions).map(\.displayName)
            if group.kind == .conditional {
                if let fields = stringArray(group.parameters?["ssid-members"]) {
                    let mapped = fields.enumerated().map { offset, field -> String in
                        if offset < 2 { return confName(builtinPolicyName(field, target: .quanx)) }
                        guard let separator = field.firstIndex(of: ":") else { return field }
                        let ssid = String(field[..<separator])
                        let policy = String(field[field.index(after: separator)...])
                        return "\(ssid):\(confName(builtinPolicyName(policy, target: .quanx)))"
                    }
                    output += "ssid=\(confName(group.name)), \(mapped.joined(separator: ", "))\n"
                }
                continue
            }
            let type: String
            switch group.kind {
            case .select: type = "static"
            case .urlTest: type = "url-latency-benchmark"
            case .fallback: type = "available"
            case .loadBalance: type = loadBalanceAlgorithm(group.algorithm, target: .quanx) ?? "dest-hash"
            case .smart, .conditional, .relay, .unsupported: continue
            }
            var members = group.members.filter { !remoteNodeNames.contains($0) || group.inlineNodeNames.contains($0) }.map(confName)
            let selection = remoteGroupSelection(for: group, remoteNodeNames: remoteNodeNames)
            if !remoteSubscriptions.isEmpty, selection.includesRemoteNodes {
                members += quanXRemotePolicyParameters(aliases: remoteAliases, filter: selection.filter)
            }
            // Local candidates have already been filtered by Tower. List their
            // tags explicitly: regex-only latency groups may be omitted by QX.
            // Explicit ordering matters for available and is safe for every QX type.
            output += "\(type)=\(confName(group.name)), \(members.joined(separator: ", "))"
            if group.kind == .urlTest {
                output += ", check-interval=\(group.interval), alive-checking=\(group.parameters?["alive-checking"] ?? "false"), tolerance=\(group.tolerance)"
            }
            if let icon = policyGroupIcon(group, target: .quanx) { output += ", img-url=\(confValue(icon))" }
            output += "\n"
        }
        // Every module is emitted exactly once and in this order. Quantumult X
        // rejects the whole file for either mistake: a missing module is
        // `配置文件缺少模块 [server_remote]`, and a repeated one is
        // `配置文件语法错误, duplicated section, [server_remote]`.
        var remoteRules = rulePlan.remoteResources.map {
            "\($0.url.absoluteString), tag=\($0.identifier), force-policy=\(confName($0.policyName)), enabled=true"
        }
        // The DNS protection catch-all has to come after every host rule. With
        // the lists remote, a local one would win over all of them, so it is
        // the last remote list instead (see quanXLocalSchemeRules).
        if !remoteRules.isEmpty, let catchAllURL, let final = rulePlan.finalGroupName,
           quanXNeedsCatchAll(rulePlan, dnsProtectionMode: schemeDNSProtectionMode(scheme)) {
            remoteRules.append("\(catchAllURL.absoluteString), tag=tower-catch-all, force-policy=\(confName(final)), enabled=true")
        }
        output += "\n[server_remote]\n"
        output += quanXRemoteSubscriptionLines(remoteSubscriptions)
        output += "\n[filter_remote]\n"
        if !remoteRules.isEmpty { output += remoteRules.joined(separator: "\n") + "\n" }
        output += "\n[rewrite_remote]\n"
        output += "\n[server_local]\n"
        for node in inlineNodes { output += quanXNode(node) + "\n" }
        output += "\n[filter_local]\n"
        output += quanXLocalSchemeRules(
            rulePlan,
            dnsProtectionMode: schemeDNSProtectionMode(scheme)
        )
        for section in ["rewrite_local", "task_local", "http_backend", "mitm"] {
            output += "\n[\(section)]\n"
        }
        return output
    }

    // MARK: - Built-in presets

    private func clash(
        nodes: [ProxyNode],
        inlineNodes: [ProxyNode],
        remoteSubscriptions: [RemoteSubscriptionEntry],
        preset: RulePreset,
        regionGroups: [RegionStrategyGroup],
        target: ClientTarget
    ) -> String {
        let inlineNodeNames = inlineNodes.map { NodeRegionResolver.displayName(for: $0) }
        let remoteNodeNames = remoteNodeNameSet(nodes: nodes, subscriptions: remoteSubscriptions)
        let providerNames = remoteSubscriptions.map(\.identifier)
        let regionGroupNames = regionGroups.map(\.name)
        var output = header(
            target: target,
            embedsRemoteSubscriptions: !remoteSubscriptions.isEmpty
        )
        output += """
        mixed-port: 7890
        allow-lan: false
        mode: rule
        log-level: warning

        """
        // The automatic group lists only nodes, so DNS through it never
        // lands on DIRECT.
        let hasNodes = !inlineNodeNames.isEmpty || !providerNames.isEmpty
        let dnsGroup = hasNodes && clashDNSSafeGroupName(RulePolicy.auto.configurationName)
            ? RulePolicy.auto.configurationName : nil
        output += clashNetworkBlock(nil, target: target, dnsGroup: dnsGroup) + "\nproxies:\n"
        output += inlineNodes.isEmpty ? "  []\n" : inlineNodes.map { clashNode($0, target: target) }.joined(separator: "\n") + "\n"
        output += clashProxyProviders(remoteSubscriptions, target: target)
        output += "\nproxy-groups:\n"
        output += clashSelectGroup(
            name: RulePolicy.select.configurationName,
            nodeNames: nestedPrimaryChoices(regionGroupNames: regionGroupNames)
        )
        output += clashSelectGroup(
            name: Self.manualGroupName,
            nodeNames: inlineNodeNames.isEmpty && providerNames.isEmpty ? ["DIRECT"] : inlineNodeNames,
            providerNames: providerNames
        )
        output += clashURLTestGroup(
            name: RulePolicy.auto.configurationName,
            nodeNames: inlineNodeNames,
            providerNames: providerNames
        )
        output += clashSelectGroup(
            name: Self.nestedSelectGroupName,
            nodeNames: nestedPrimaryChoices(regionGroupNames: regionGroupNames),
            hidden: true
        )
        output += clashSelectGroup(
            name: Self.nestedManualGroupName,
            nodeNames: inlineNodeNames.isEmpty && providerNames.isEmpty ? [Self.directGroupName] : inlineNodeNames,
            providerNames: providerNames,
            hidden: true
        )
        output += clashURLTestGroup(
            name: Self.nestedAutoGroupName,
            nodeNames: inlineNodeNames,
            providerNames: providerNames,
            hidden: true
        )
        output += clashSelectGroup(
            name: Self.directGroupName,
            nodeNames: ["DIRECT"],
            hidden: true
        )
        for policy in configurablePolicies(preset) {
            output += clashSelectGroup(
                name: policy.configurationName,
                nodeNames: policyChoices(
                    policy,
                    regionGroupNames: regionGroupNames,
                    reject: "REJECT"
                )
            )
        }
        for group in regionGroups {
            let inlineNames = group.nodeNames.filter { !remoteNodeNames.contains($0) }
            let remoteNames = group.nodeNames.filter(remoteNodeNames.contains)
            output += clashSelectGroup(
                name: group.name,
                nodeNames: [group.automaticName] + inlineNames,
                providerNames: remoteNames.isEmpty ? [] : providerNames,
                providerFilter: exactNameFilter(remoteNames)
            )
            output += clashURLTestGroup(
                name: group.automaticName,
                nodeNames: inlineNames,
                providerNames: remoteNames.isEmpty ? [] : providerNames,
                providerFilter: exactNameFilter(remoteNames),
                hidden: true
            )
        }
        output += "\nrules:\n"
        var ruleLines: [String] = []
        var lastSourceWroteNoResolve = false
        for assignment in preset.assignments {
            for rule in rules.lines(for: assignment) {
                if let mapped = mappedRule(rule, policy: assignment.policy, target: target) {
                    ruleLines.append(mapped)
                    lastSourceWroteNoResolve = rule.split(separator: ",")
                        .contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == "no-resolve" }
                }
            }
        }
        if preset.includeGeoIPCN {
            ruleLines.append("GEOIP,CN,DIRECT,no-resolve")
            lastSourceWroteNoResolve = false
        }
        // The last rule before MATCH: see clashResolvesTerminalGeoIP.
        if clashResolvesTerminalGeoIP(nil, target: target, dnsGroup: dnsGroup) {
            ruleLines = releasingTerminalGeoIP(ruleLines, sourceWroteNoResolve: lastSourceWroteNoResolve)
        }
        for line in ruleLines { output += "  - \(yamlRule(line))\n" }
        output += "  - \(yamlRule("MATCH,\(clashPolicyName(preset.finalPolicy))"))\n"
        return output
    }

    private func clashNode(_ source: ProxyNode, target: ClientTarget) -> String {
        // Stash, unlike mihomo, does not fall back to the WebSocket Host for
        // SNI; an IP-fronted node timed out there. Writing it is harmless for
        // the clients that would have inferred it anyway.
        let node = source.withTransportHostAsSNI
        var values: [String] = [
            "  - name: \(yaml(NodeRegionResolver.displayName(for: node)))",
            "    type: \(node.kind.rawValue)",
            "    server: \(yaml(node.server))",
            "    port: \(node.port)"
        ]
        switch node.kind {
        case .shadowsocks:
            values += ["    cipher: \(yaml(node.cipher ?? "aes-256-gcm"))", "    password: \(yaml(node.password ?? ""))", "    udp: \(node.udpRelayEnabled ?? true)"]
            if let shadowTLS = node.shadowTLS {
                values.append("    plugin: shadow-tls")
                if let fingerprint = Self.clashClientFingerprint(node.fingerprint) { values.append("    client-fingerprint: \(yaml(fingerprint))") }
                values.append("    plugin-opts:")
                values.append("      host: \(yaml(shadowTLS.host))")
                values.append("      password: \(yaml(shadowTLS.password))")
                values.append("      version: \(shadowTLS.version)")
                if shadowTLS.skipCertificateVerification { values.append("      skip-cert-verify: true") }
            } else if node.plugin == "v2ray-plugin" {
                values.append("    plugin: v2ray-plugin")
                values.append("    plugin-opts:")
                values.append("      mode: websocket")
                if let mux = node.pluginMux { values.append("      mux: \(mux ? "true" : "false")") }
                if node.tls { values.append("      tls: true") }
                // Documented beside `tls` in mihomo's and Stash's v2ray-plugin
                // options; without it a self-signed server fails verification.
                if node.tls, node.skipCertificateVerification { values.append("      skip-cert-verify: true") }
                if let host = node.hostHeader, !host.isEmpty { values.append("      host: \(yaml(host))") }
                if let path = node.exportablePath { values.append("      path: \(yaml(path))") }
            } else if let mode = simpleObfsMode(node) {
                values.append("    plugin: obfs")
                values.append("    plugin-opts:")
                values.append("      mode: \(yaml(mode))")
                if let host = node.obfsParam, !host.isEmpty {
                    values.append("      host: \(yaml(host))")
                }
            }
            // Preserve native SS-over-TLS fields for Shadowrocket and Karing.
            // This is distinct from simple-obfs TLS and SIP003 plugins.
            if [.shadowrocket, .karing].contains(target), node.tls, (node.plugin ?? "").isEmpty,
               simpleObfsMode(node) == nil {
                appendClashTransport(node, target: target, to: &values)
                appendClashALPN(node, to: &values)
            }
        case .shadowsocksR:
            values += [
                "    cipher: \(yaml(node.cipher ?? "aes-256-cfb"))",
                "    password: \(yaml(node.password ?? ""))",
                "    protocol: \(yaml(node.protocolName ?? "origin"))",
                "    obfs: \(yaml(node.obfs ?? "plain"))"
            ]
            if let value = node.protocolParam, !value.isEmpty { values.append("    protocol-param: \(yaml(value))") }
            if let value = node.obfsParam, !value.isEmpty { values.append("    obfs-param: \(yaml(value))") }
            // mihomo leaves `udp` off unless asked; Loon and QuanX already
            // relay UDP for the same SSR node.
            values.append("    udp: \(node.udpRelayEnabled ?? true)")
        case .vmess:
            values += [
                "    uuid: \(yaml(node.exportableUUID ?? ""))",
                "    alterId: \(node.alterID ?? 0)",
                "    cipher: \(yaml(node.cipher ?? "auto"))",
                "    udp: true"
            ]
            appendClashTransport(node, target: target, to: &values)
        case .vless:
            values += ["    uuid: \(yaml(node.exportableUUID ?? ""))", "    udp: true"]
            appendClashTransport(node, target: target, to: &values)
        case .trojan:
            values += ["    password: \(yaml(node.password ?? ""))", "    udp: true"]
            appendClashTransport(node, target: target, to: &values)
        case .hysteria2:
            // Stash documents `auth`; mihomo and the rest read `password`.
            values += [
                "    \(target == .clash ? "auth" : "password"): \(yaml(node.password ?? ""))",
                "    skip-cert-verify: \(node.skipCertificateVerification)",
                "    udp: true"
            ]
            if let sni = node.sni, !sni.isEmpty { values.append("    sni: \(yaml(sni))") }
            let ports = Self.portHoppingRanges(node.portHopping)
            if !ports.isEmpty { values.append("    ports: \(yaml(ports.joined(separator: ",")))") }
            appendClashALPN(node, to: &values)
            appendClashCertificateFingerprint(node, target: target, to: &values)
            if let obfs = hysteria2Obfs(node) {
                values.append("    obfs: \(yaml(obfs.type))")
                values.append("    obfs-password: \(yaml(obfs.password))")
            }
        case .hysteria:
            // Hysteria 1's congestion control is rate-based, so `up`/`down`
            // are load-bearing rather than hints. Mihomo's own defaults are
            // what an airport that omitted them expects.
            values += [
                "    auth-str: \(yaml(node.password ?? ""))",
                // Stash names the bandwidths `up-speed` / `down-speed`.
                "    \(target == .clash ? "up-speed" : "up"): \(node.upMbps ?? 50)",
                "    \(target == .clash ? "down-speed" : "down"): \(node.downMbps ?? 100)",
                "    skip-cert-verify: \(node.skipCertificateVerification)"
            ]
            if let sni = node.sni, !sni.isEmpty { values.append("    sni: \(yaml(sni))") }
            appendClashCertificateFingerprint(node, target: target, to: &values)
            if let obfs = node.obfs, !obfs.isEmpty, obfs.lowercased() != "none" {
                values.append("    obfs: \(yaml(obfs))")
            }
            if let name = node.protocolName, !name.isEmpty { values.append("    protocol: \(yaml(name))") }
            appendClashALPN(node, to: &values)
        case .tuic:
            values += [
                "    uuid: \(yaml(node.exportableUUID ?? ""))",
                "    password: \(yaml(node.password ?? ""))",
                "    skip-cert-verify: \(node.skipCertificateVerification)",
                "    udp: true"
            ]
            if let sni = node.sni, !sni.isEmpty { values.append("    sni: \(yaml(sni))") }
            if let value = node.congestionControl, !value.isEmpty {
                values.append("    congestion-controller: \(yaml(value))")
            }
            if let value = node.udpRelayMode, !value.isEmpty {
                values.append("    udp-relay-mode: \(yaml(value))")
            }
            // Stash reads TUIC as v4 unless told otherwise; Tower writes v5.
            if target == .clash { values.append("    version: 5") }
            let ports = Self.portHoppingRanges(node.portHopping)
            if !ports.isEmpty { values.append("    ports: \(yaml(ports.joined(separator: ",")))") }
            appendClashALPN(node, to: &values)
            appendClashCertificateFingerprint(node, target: target, to: &values)
            appendClashClientFingerprint(node, to: &values)
        case .wireguard:
            values += [
                "    private-key: \(yaml(node.wireGuardPrivateKey ?? ""))",
                "    public-key: \(yaml(node.wireGuardPublicKey ?? ""))"
            ]
            if let value = wireGuardAddress(node.wireGuardIPv4) { values.append("    ip: \(yaml(value))") }
            if let value = wireGuardAddress(node.wireGuardIPv6) { values.append("    ipv6: \(yaml(value))") }
            values.append("    allowed-ips: \(yamlList(csv(node.wireGuardAllowedIPs)))")
            if let value = node.wireGuardPreSharedKey, !value.isEmpty {
                values.append("    pre-shared-key: \(yaml(value))")
            }
            if let bytes = wireGuardReservedBytes(node), !bytes.isEmpty {
                values.append("    reserved: [\(bytes.map(String.init).joined(separator: ", "))]")
            }
            if let value = node.wireGuardPersistentKeepalive {
                values.append("    persistent-keepalive: \(value)")
            }
            if let value = node.wireGuardMTU { values.append("    mtu: \(value)") }
            if !csv(node.wireGuardDNS).isEmpty {
                values.append("    dns: \(yamlList(csv(node.wireGuardDNS)))")
            }
            values.append("    udp: true")
        case .anytls:
            values += [
                "    password: \(yaml(node.password ?? ""))",
                "    skip-cert-verify: \(node.skipCertificateVerification)",
                "    udp: true"
            ]
            if let sni = node.sni, !sni.isEmpty { values.append("    sni: \(yaml(sni))") }
            if let value = node.idleSessionCheckInterval { values.append("    idle-session-check-interval: \(value)") }
            if let value = node.idleSessionTimeout { values.append("    idle-session-timeout: \(value)") }
            if let value = node.minIdleSession { values.append("    min-idle-session: \(value)") }
            appendClashALPN(node, to: &values)
            appendClashCertificateFingerprint(node, target: target, to: &values)
            if [.shadowrocket, .karing].contains(target) {
                values.append("    tls: true")
                appendClashReality(node, target: target, to: &values)
            }
            appendClashClientFingerprint(node, to: &values)
        case .snell:
            values.append("    psk: \(yaml(node.password ?? ""))")
            if let version = node.version { values.append("    version: \(version)") }
            // Snell only carries UDP from version 3 onwards.
            if (node.version ?? 4) >= 3 { values.append("    udp: true") }
            if let mode = node.obfs, !mode.isEmpty, mode.lowercased() != "none" {
                values.append("    obfs-opts:")
                values.append("      mode: \(yaml(mode))")
                if let host = node.obfsParam, !host.isEmpty {
                    values.append("      host: \(yaml(host))")
                }
            }
        case .socks5, .http:
            if let username = node.username, !username.isEmpty { values.append("    username: \(yaml(username))") }
            if let password = node.password, !password.isEmpty { values.append("    password: \(yaml(password))") }
            // SOCKS5 carries UDP (UDP ASSOCIATE), but mihomo and Stash leave
            // it off unless asked; Surge and Loon already write it on.
            if node.kind == .socks5 { values.append("    udp: \(node.udpRelayEnabled ?? true)") }
            values.append("    tls: \(node.tls)")
            if node.tls {
                if let sni = node.sni, !sni.isEmpty { values.append("    sni: \(yaml(sni))") }
                values.append("    skip-cert-verify: \(node.skipCertificateVerification)")
                appendClashALPN(node, to: &values)
                appendClashCertificateFingerprint(node, target: target, to: &values)
                if [.shadowrocket, .karing].contains(target) { appendClashReality(node, target: target, to: &values) }
                appendClashClientFingerprint(node, to: &values)
            }
        case .masque:
            if let options = node.masque, options.mode == .keyConnectIP {
                values += ["    private-key: \(yaml(options.privateKey ?? ""))",
                           "    public-key: \(yaml(options.publicKey ?? ""))",
                           "    udp: \(node.udpRelayEnabled ?? false)"]
                if let ip = options.ipv4 { values.append("    ip: \(yaml(ip))") }
                if let ip = options.ipv6 { values.append("    ipv6: \(yaml(ip))") }
                if let mtu = options.mtu { values.append("    mtu: \(mtu)") }
                let network = options.network ?? "quic"
                values.append("    network: \(target == .clash ? (network == "quic" ? "h3" : network) : (network == "h3" ? "quic" : network))")
                if let sni = node.sni { values.append("    sni: \(yaml(sni))") }
                // CONNECT-IP needs a destination IP. Resolve through this node,
                // independent of user-defined policy names and global DNS reachability.
                // Stash shares this writer but remains gated off in writes/supports.
                let defaultRemoteDNS = [.clash, .clashApple, .clashVerge, .clashMac,
                                        .flClash, .mihomoParty, .clashMi, .pharos].contains(target)
                let remoteDNS = options.remoteDNSResolve ?? (defaultRemoteDNS ? true : nil)
                if let remoteDNS { values.append("    remote-dns-resolve: \(remoteDNS)") }
                let dns = options.dns ?? (remoteDNS == true ? ["1.1.1.1", "8.8.8.8"] : nil)
                if let dns { values.append("    dns: [\(dns.map(yaml).joined(separator: ", "))]") }
            }
        case .ssh:
            let options = node.ssh ?? SSHOptions()
            // Stash spells the login `user`; mihomo and Shadowrocket `username`.
            values.append("    \(target == .clash ? "user" : "username"): \(yaml(node.username ?? ""))")
            if let password = node.password, !password.isEmpty { values.append("    password: \(yaml(password))") }
            if let key = options.privateKey, !key.isEmpty { values.append("    private-key: \(yamlMultiline(key))") }
            if let passphrase = options.privateKeyPassphrase, !passphrase.isEmpty {
                values.append("    private-key-passphrase: \(yaml(passphrase))")
            }
            if !options.hostKeys.isEmpty { values.append("    host-key: \(yamlList(options.hostKeys))") }
            if !options.hostKeyAlgorithms.isEmpty {
                values.append("    host-key-algorithms: \(yamlList(options.hostKeyAlgorithms))")
            }
        case .trustTunnel:
            values.append("    username: \(yaml(node.username ?? ""))")
            values.append("    password: \(yaml(node.password ?? ""))")
            if let sni = node.sni, !sni.isEmpty { values.append("    sni: \(yaml(sni))") }
            values.append("    skip-cert-verify: \(node.skipCertificateVerification)")
            appendClashALPN(node, to: &values)
            appendClashCertificateFingerprint(node, target: target, to: &values)
            if node.trustTunnel?.quic == true { values.append("    quic: true") }
            if target != .clash {
                if node.udpRelayEnabled == true { values.append("    udp: true") }
                appendClashClientFingerprint(node, to: &values)
            }
        case .mieru:
            // wiki.metacubex.one/en/config/proxies/mieru and stash.wiki (Stash
            // iOS 3.6+ / macOS 4.3+) spell these alike. `port` and
            // `port-range` cannot both be written.
            let options = node.mieru ?? MieruOptions()
            if let range = options.portRange {
                values.removeAll { $0.hasPrefix("    port: ") }
                values.append("    port-range: \(yaml(range))")
            }
            values.append("    transport: \(options.transport)")
            values.append("    username: \(yaml(node.username ?? ""))")
            values.append("    password: \(yaml(node.password ?? ""))")
            values.append("    udp: \(node.udpRelayEnabled ?? true)")
            if let value = options.multiplexing { values.append("    multiplexing: \(value)") }
            if let value = options.handshakeMode { values.append("    handshake-mode: \(value)") }
            if let value = options.trafficPattern { values.append("    traffic-pattern: \(yaml(value))") }
        case .unknown:
            break
        }
        return values.joined(separator: "\n")
    }

    /// A multi-line value (an SSH private key) as one double-quoted scalar.
    /// `yaml(_:)` folds line breaks away, which would break the key.
    private func yamlMultiline(_ value: String) -> String {
        let normalized = value.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .replacingOccurrences(of: "\u{2029}", with: "\n")
        return "\"\(Self.yamlEscaped(normalized, keepingNewlines: true))\""
    }

    /// REALITY needs the server's public key and short id; without them the
    /// node is plain TLS to a borrowed SNI and cannot connect.
    private func appendClashReality(_ node: ProxyNode, target: ClientTarget, to values: inout [String]) {
        guard node.usesReality else { return }
        values.append("    reality-opts:")
        values.append("      public-key: \(yaml(node.realityPublicKey ?? ""))")
        if let shortID = node.realityShortID, !shortID.isEmpty {
            values.append("      short-id: \(yaml(shortID))")
        }
        // Mihomo strips the X25519MLKEM768 key share unless told the server
        // supports it (component/tls/reality.go, since v1.19.9); a newer Xray
        // server then rejects the handshake (issue #57). Karing runs its own
        // core and documents no such field, so only mihomo clients get it.
        // A VLESS node with Xray's `mlkem768x25519plus` encryption runs on an
        // Xray new enough to require the key share, but share links have no
        // field for it, so such nodes get it without the toggle (issue #59).
        if node.realitySupportsX25519MLKEM768 == true || node.usesVLESSMLKEMEncryption,
           RoutingRuleCapabilities.mihomoTargets.contains(target), target != .karing {
            values.append("      support-x25519mlkem768: true")
        }
        // Without a fingerprint it knows, mihomo refuses every REALITY
        // connection ("REALITY is based on uTLS, please set a
        // client-fingerprint"), so an unusable name falls back to chrome.
        values.append("    client-fingerprint: \(yaml(Self.clashClientFingerprint(node.fingerprint) ?? "chrome"))")
    }

    /// Writes `alpn` as the YAML list Mihomo expects.
    ///
    /// A URI carries it as one comma-joined string; written back as a scalar
    /// the client reads `h3,h2` as a single protocol name and the handshake
    /// never matches.
    private func appendClashALPN(_ node: ProxyNode, to values: inout [String]) {
        let entries = ALPNList.values(node.alpn)
        guard !entries.isEmpty else { return }
        values.append("    alpn: [\(entries.map(yaml).joined(separator: ", "))]")
    }

    /// Shadowrocket's Clash reader consumes the same uTLS field as Mihomo.
    /// REALITY writes it together with `reality-opts`; ordinary TLS protocols
    /// still need it at the proxy root or their ClientHello differs from the
    /// provider's server expectation.
    private func appendClashClientFingerprint(_ node: ProxyNode, to values: inout [String]) {
        guard !node.usesReality,
              let fingerprint = Self.clashClientFingerprint(node.fingerprint) else { return }
        values.append("    client-fingerprint: \(yaml(fingerprint))")
    }

    /// mihomo's `client-fingerprint` names (component/tls/utls.go, v1.19.36).
    private static let clashClientFingerprints: Set<String> = [
        "chrome", "firefox", "safari", "ios", "android", "edge", "360", "qq", "random", "randomized",
        "chrome120", "firefox120", "safari16",
        "chrome_psk", "chrome_psk_shuffle", "chrome_padding_psk_shuffle", "chrome_pq", "chrome_pq_psk"
    ]

    /// Maps a node's `fp` to a name mihomo accepts, or nil when it has none.
    ///
    /// Xray lowercases `fp` and also takes versioned uTLS names such as
    /// `HelloChrome_133` (transport/internet/tls/tls.go), so links carry both.
    /// mihomo looks the name up verbatim and ignores anything else. Versioned
    /// names become the same browser's current fingerprint.
    static func clashClientFingerprint(_ raw: String?) -> String? {
        guard let name = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
        if clashClientFingerprints.contains(name) { return name }
        if name == "randomizednoalpn" || name.hasPrefix("hellorandomized") { return "randomized" }
        guard name.hasPrefix("hello") else { return nil }
        let family = String(name.dropFirst("hello".count).prefix { $0 != "_" })
        return ["chrome", "firefox", "safari", "ios", "android", "edge", "360", "qq"].contains(family) ? family : nil
    }

    private func appendClashCertificateFingerprint(_ node: ProxyNode, target: ClientTarget, to values: inout [String]) {
        guard let fingerprint = node.certificateFingerprint,
              !fingerprint.isEmpty else { return }
        // Stash has its own certificate-pin key despite sharing Clash YAML.
        let key = target == .clash ? "server-cert-fingerprint" : "fingerprint"
        values.append("    \(key): \(yaml(fingerprint))")
    }

    private func appendClashTransport(_ node: ProxyNode, target: ClientTarget, to values: inout [String]) {
        let isTLS = node.tls || node.usesReality
        values.append("    tls: \(isTLS)")
        values.append("    skip-cert-verify: \(node.skipCertificateVerification)")
        if let sni = node.sni, !sni.isEmpty {
            // Trojan's key is `sni` in mihomo, Stash and Shadowrocket alike;
            // `servername` belongs to VMess/VLESS. Mihomo ignored it and sent
            // the server address as SNI, so an IP or CDN front failed TLS.
            let key = node.kind == .trojan ? "sni" : "servername"
            values.append("    \(key): \(yaml(sni))")
        }
        // VMess and VLESS take the same `alpn` list over TLS (mihomo's
        // VmessOption / VlessOption); XHTTP over h3 and CDN fronts that pin
        // http/1.1 depend on it. Shadowsocks writes its own below.
        if node.kind == .trojan || ([.vmess, .vless].contains(node.kind) && isTLS) {
            appendClashALPN(node, to: &values)
        }
        appendClashCertificateFingerprint(node, target: target, to: &values)
        appendClashReality(node, target: target, to: &values)
        if node.kind == .vless, let flow = node.flow, !flow.isEmpty {
            values.append("    flow: \(yaml(flow))")
        }
        if node.kind == .vless, let encryption = node.vlessEncryption {
            values.append("    encryption: \(yaml(encryption))")
        }
        appendClashClientFingerprint(node, to: &values)
        if let transport = node.transport, !transport.isEmpty, transport != "tcp" {
            values.append("    network: \(yaml(transport == "httpupgrade" ? "ws" : transport))")
            switch transport {
            case "ws", "httpupgrade":
                // Stash takes early data as ws-opts fields, not from the path.
                let separateEarlyData = target == .clash && transport == "ws" ? node.webSocketEarlyData : nil
                values.append("    ws-opts:")
                values.append("      path: \(yaml((separateEarlyData != nil ? node.exportablePathWithoutEarlyData : node.exportablePath) ?? "/"))")
                if let separateEarlyData {
                    values.append("      max-early-data: \(separateEarlyData)")
                    values.append("      early-data-header-name: Sec-WebSocket-Protocol")
                }
                if let host = node.exportableTransportHost {
                    values.append("      headers:")
                    values.append("        Host: \(yaml(host))")
                }
                if transport == "httpupgrade" { values.append("      v2ray-http-upgrade: true") }
            case "grpc":
                values.append("    grpc-opts:")
                if let service = node.path, !service.isEmpty {
                    let normalized = service.hasPrefix("/") ? String(service.dropFirst()) : service
                    values.append("      grpc-service-name: \(yaml(normalized))")
                }
            case "http":
                values.append("    http-opts:")
                values.append("      path: [\(yaml(node.exportablePath ?? "/"))]")
                if let host = node.hostHeader, !host.isEmpty {
                    values.append("      headers:")
                    values.append("        Host: [\(yaml(host))]")
                }
            case "h2":
                values.append("    h2-opts:")
                values.append("      path: \(yaml(node.exportablePath ?? "/"))")
                if let host = node.hostHeader, !host.isEmpty {
                    values.append("      host: [\(yaml(host))]")
                }
            case "xhttp":
                values.append("    xhttp-opts:")
                values.append("      path: \(yaml(node.exportablePath ?? "/"))")
                if let host = node.hostHeader, !host.isEmpty { values.append("      host: \(yaml(host))") }
                if let mode = node.transportMode, !mode.isEmpty { values.append("      mode: \(yaml(mode))") }
            default:
                break
            }
        }
    }

    private func clashSelectGroup(
        name: String,
        nodeNames: [String],
        providerNames: [String] = [],
        providerFilter: String? = nil,
        hidden: Bool = false
    ) -> String {
        var output = "  - name: \(yaml(name))\n    type: select\n"
        output += clashGroupMembers(
            nodeNames: nodeNames,
            providerNames: providerNames,
            providerFilter: providerFilter
        )
        if hidden { output += "    hidden: true\n" }
        return output
    }

    private func clashURLTestGroup(
        name: String,
        nodeNames: [String],
        providerNames: [String] = [],
        providerFilter: String? = nil,
        hidden: Bool = false
    ) -> String {
        guard !nodeNames.isEmpty || !providerNames.isEmpty else {
            return clashSelectGroup(name: name, nodeNames: ["DIRECT"])
        }
        var output = "  - name: \(yaml(name))\n"
        output += "    type: url-test\n"
        output += "    url: http://www.gstatic.com/generate_204\n"
        output += "    interval: 300\n"
        output += "    tolerance: 50\n"
        output += clashGroupMembers(
            nodeNames: nodeNames,
            providerNames: providerNames,
            providerFilter: providerFilter
        )
        if hidden { output += "    hidden: true\n" }
        return output
    }

    private func clashGroupMembers(
        nodeNames: [String],
        providerNames: [String],
        providerFilter: String?
    ) -> String {
        var output = ""
        let names = nodeNames.removingDuplicates()
        if !names.isEmpty {
            output += "    proxies:\n"
            for name in names { output += "      - \(yaml(name))\n" }
        }
        if !providerNames.isEmpty {
            output += "    use:\n"
            for name in providerNames.removingDuplicates() {
                output += "      - \(yaml(name))\n"
            }
            if let providerFilter, !providerFilter.isEmpty {
                output += "    filter: \(yaml(providerFilter))\n"
            }
        }
        if names.isEmpty && providerNames.isEmpty {
            output += "    proxies:\n      - DIRECT\n"
        }
        return output
    }

    private func clashProxyProviders(
        _ subscriptions: [RemoteSubscriptionEntry],
        target: ClientTarget
    ) -> String {
        guard !subscriptions.isEmpty else { return "" }
        var output = "\nproxy-providers:\n"
        for subscription in subscriptions {
            output += "  \(subscription.identifier):\n"
            output += "    type: http\n"
            output += "    url: \(yaml(subscription.urlString))\n"
            output += "    path: ./providers/\(subscription.identifier).yaml\n"
            output += "    interval: 86400\n"
            if let userAgent = subscription.userAgent, !userAgent.isEmpty {
                if target == .clash {
                    output += "    headers:\n"
                    output += "      User-Agent: \(yaml(userAgent))\n"
                } else {
                    output += "    header:\n"
                    output += "      User-Agent:\n"
                    output += "        - \(yaml(userAgent))\n"
                }
            }
            output += "    health-check:\n"
            output += "      enable: true\n"
            output += "      url: http://www.gstatic.com/generate_204\n"
            output += "      interval: 600\n"
        }
        return output
    }

    private func surgeLike(
        nodes: [ProxyNode],
        inlineNodes: [ProxyNode],
        remoteSubscriptions: [RemoteSubscriptionEntry],
        preset: RulePreset,
        regionGroups: [RegionStrategyGroup],
        shadowrocket: Bool,
        surgeDialect: SurgeDialect = .surge,
        clientFingerprints: Bool = false
    ) -> String {
        let target: ClientTarget = shadowrocket ? .shadowrocket : .surge
        let names = inlineNodes.map { NodeRegionResolver.displayName(for: $0) }
        let remoteNodeNames = remoteNodeNameSet(nodes: nodes, subscriptions: remoteSubscriptions)
        let sourceGroupNames = remoteSubscriptions.map(\.displayName)
        let regionGroupNames = regionGroups.map(\.name)
        var output = header(
            target: target,
            embedsRemoteSubscriptions: !remoteSubscriptions.isEmpty
        )
        output += """
        [General]
        loglevel = notify
        ipv6 = true
        # `system` first meant the carrier's resolver got every query. Removed.
        # No encrypted-DNS key is written here: Shadowrocket's manual documents
        # none, and this project does not guess a client's field names.
        dns-server = 223.5.5.5, 119.29.29.29
        skip-proxy = 127.0.0.1, localhost, *.local
        test-timeout = 5

        [Proxy]
        """
        output += "\n"
        for node in inlineNodes {
            output += surgeNode(node, shadowrocket: shadowrocket, clientFingerprints: clientFingerprints) + "\n"
        }
        output += surgeWireGuardSections(inlineNodes)
        output += "\n[Proxy Group]\n"
        output += surgeRemoteSourceGroups(remoteSubscriptions)
        output += surgeSelect(
            name: RulePolicy.select.configurationName,
            values: nestedPrimaryChoices(regionGroupNames: regionGroupNames)
        )
        output += surgeSelect(
            name: Self.manualGroupName,
            values: names.isEmpty && sourceGroupNames.isEmpty ? ["DIRECT"] : names,
            sourceGroupNames: sourceGroupNames
        )
        output += surgeURLTest(
            name: RulePolicy.auto.configurationName,
            names: names,
            sourceGroupNames: sourceGroupNames
        )
        output += surgeSelect(
            name: Self.nestedSelectGroupName,
            values: nestedPrimaryChoices(regionGroupNames: regionGroupNames),
            hidden: true
        )
        output += surgeSelect(
            name: Self.nestedManualGroupName,
            values: names.isEmpty && sourceGroupNames.isEmpty ? [Self.directGroupName] : names,
            sourceGroupNames: sourceGroupNames,
            hidden: true
        )
        output += surgeURLTest(
            name: Self.nestedAutoGroupName,
            names: names,
            sourceGroupNames: sourceGroupNames,
            hidden: true
        )
        output += surgeSelect(
            name: Self.directGroupName,
            values: ["DIRECT"],
            hidden: true
        )
        for policy in configurablePolicies(preset) {
            output += surgeSelect(
                name: policy.configurationName,
                values: policyChoices(
                    policy,
                    regionGroupNames: regionGroupNames,
                    reject: "REJECT"
                )
            )
        }
        for group in regionGroups {
            let inlineNames = group.nodeNames.filter { !remoteNodeNames.contains($0) }
            let remoteNames = group.nodeNames.filter(remoteNodeNames.contains)
            output += surgeSelect(
                name: group.name,
                values: [group.automaticName] + inlineNames,
                sourceGroupNames: remoteNames.isEmpty ? [] : sourceGroupNames,
                remoteFilter: exactNameFilter(remoteNames)
            )
            output += surgeURLTest(
                name: group.automaticName,
                names: inlineNames,
                sourceGroupNames: remoteNames.isEmpty ? [] : sourceGroupNames,
                remoteFilter: exactNameFilter(remoteNames),
                hidden: true
            )
        }
        output += "\n[Rule]\n"
        for assignment in preset.assignments {
            for rule in rules.lines(for: assignment) {
                if let mapped = mappedRule(rule, policyName: surgePolicyName(assignment.policy), target: target, surgeDialect: surgeDialect) {
                    output += mapped + "\n"
                }
            }
        }
        if preset.includeGeoIPCN { output += "GEOIP,CN,DIRECT,no-resolve\n" }
        output += "FINAL,\(surgePolicyName(preset.finalPolicy))\n"
        return output
    }

    private func surgeNode(_ source: ProxyNode, shadowrocket: Bool, clientFingerprints: Bool = false) -> String {
        let node = source.withTransportHostAsSNI
        let name = confName(NodeRegionResolver.displayName(for: node))
        var components: [String] = []
        switch node.kind {
        case .shadowsocks:
            components = ["ss", node.server, "\(node.port)", "encrypt-method=\(node.cipher ?? "aes-256-gcm")", "password=\(confValue(node.password ?? ""))", "udp-relay=\(node.udpRelayEnabled ?? true)"]
            if let shadowTLS = node.shadowTLS {
                components.append("shadow-tls-password=\(confValue(shadowTLS.password.replacingOccurrences(of: "%", with: "%25")))")
                components.append("shadow-tls-sni=\(confValue(shadowTLS.host))")
                components.append("shadow-tls-version=\(shadowTLS.version)")
            }
            if shadowrocket, node.plugin == "v2ray-plugin" {
                components.append("obfs=\(node.tls ? "wss" : "ws")")
                appendValue(node.hostHeader, key: "obfs-host", to: &components)
                appendValue(node.exportablePath, key: "obfs-uri", to: &components)
            } else if let mode = simpleObfsMode(node) {
                components.append("obfs=\(mode)")
                appendValue(node.obfsParam, key: "obfs-host", to: &components)
            }
        case .shadowsocksR:
            components = ["ssr", node.server, "\(node.port)", "encrypt-method=\(node.cipher ?? "aes-256-cfb")", "password=\(confValue(node.password ?? ""))", "protocol=\(node.protocolName ?? "origin")", "obfs=\(node.obfs ?? "plain")"]
            appendValue(node.protocolParam, key: "protocol-param", to: &components)
            appendValue(node.obfsParam, key: "obfs-param", to: &components)
        case .vmess:
            components = [
                "vmess",
                node.server,
                "\(node.port)",
                "username=\(node.exportableUUID ?? "")",
                "vmess-aead=\((node.alterID ?? 0) == 0)"
            ]
            if let cipher = node.cipher,
               ["aes-128-gcm", "chacha20-ietf-poly1305"].contains(cipher.lowercased()) {
                components.append("encrypt-method=\(cipher)")
            }
            appendSurgeTransport(node, includeTLSFlag: true, shadowrocket: shadowrocket, to: &components)
        case .vless:
            components = ["vless", node.server, "\(node.port)", "username=\(node.exportableUUID ?? "")"]
            guard shadowrocket else {
                appendSurgeVLESS(node, to: &components)
                break
            }
            appendSurgeTransport(node, includeTLSFlag: true, shadowrocket: shadowrocket, to: &components)
            // Shadowrocket's vocabulary is its own: `pbk`/`sid`/`fingerprint`
            // rather than Surge's reality-public-key/reality-short-id, and the
            // flow is an enum (`xtls=2` for vision) rather than the flow string.
            if node.usesReality {
                appendValue(node.realityPublicKey, key: "pbk", to: &components)
                appendValue(node.realityShortID, key: "sid", to: &components)
                appendValue(node.fingerprint, key: "fingerprint", to: &components)
                if let xtls = shadowrocketXTLSMode(node) { components.append("xtls=\(xtls)") }
            }
        case .trojan:
            components = ["trojan", node.server, "\(node.port)", "password=\(confValue(node.password ?? ""))"]
            appendSurgeTransport(node, includeTLSFlag: false, shadowrocket: shadowrocket, to: &components)
        case .hysteria2:
            // `password=` is deliberate for both clients, even though
            // Shadowrocket's manual writes Hysteria 2 as `auth=`. The manual
            // listing one spelling does not mean the app rejects the other:
            // Shadowrocket was checked on device with a Tower-generated
            // profile, and it fills the password field and connects from
            // `password=`. See docs/HANDOFF.md — do not "fix" this to `auth=`
            // from the manual alone.
            components = ["hysteria2", node.server, "\(node.port)", "password=\(confValue(node.password ?? ""))"]
            // The Salamander layer is not optional decoration: a server that
            // runs it drops every packet that arrives unobfuscated, so a node
            // written without this key imports cleanly and never connects.
            // The obfuscator is named by the key rather than carried as a
            // value — `salamander-password` in Surge's manual, a bare
            // `obfsParam` in Shadowrocket's.
            if let obfs = hysteria2Obfs(node) {
                let key = shadowrocket ? "obfsParam" : "salamander-password"
                components.append("\(key)=\(confValue(obfs.password))")
            }
            // Hopping servers still answer on the base port, so dropping this
            // connected — without the hopping that keeps QUIC reachable.
            let hopping = portHoppingEntries(node)
            if !shadowrocket, !hopping.isEmpty {
                components.append("port-hopping=\"\(hopping.joined(separator: ";"))\"")
            }
            appendSurgeTLS(node, includeTLSFlag: false, to: &components)
        case .hysteria:
            // Shadowrocket only; Surge has no Hysteria 1 server type and
            // writes(_:to:excluding:) drops these before generation.
            components = ["hysteria", node.server, "\(node.port)", "auth=\(confValue(node.password ?? ""))"]
            if let obfs = node.obfs, !obfs.isEmpty, obfs.lowercased() != "none" {
                components.append("obfsParam=\(confValue(obfs))")
            }
            appendValue(node.protocolName, key: "protocol", to: &components)
            components.append("upmbps=\(node.upMbps ?? 50)")
            components.append("downmbps=\(node.downMbps ?? 100)")
            appendSurgeTLS(node, includeTLSFlag: false, to: &components)
            components.append("udp=1")
        case .tuic:
            if shadowrocket {
                // Shadowrocket's own vocabulary: the UUID is `user`, the SNI is
                // `peer`, and UDP is the numeric `udp=1` rather than Surge's
                // `udp-relay=true`.
                components = ["tuic", node.server, "\(node.port)", "password=\(confValue(node.password ?? ""))"]
                appendValue(node.exportableUUID, key: "user", to: &components)
                appendSurgeTLS(node, includeTLSFlag: false, to: &components)
                components.append("udp=1")
            } else {
                // Surge distinguishes the two TUIC versions by server type and
                // only ever gets v5 from a `tuic://uuid:password@` URI.
                components = ["tuic-v5", node.server, "\(node.port)"]
                appendValue(node.exportableUUID, key: "uuid", to: &components)
                components.append("password=\(confValue(node.password ?? ""))")
                appendSurgeTLS(node, includeTLSFlag: false, to: &components)
                components.append("udp-relay=true")
            }
        case .wireguard:
            components = ["wireguard", "section-name=\(wireGuardSectionName(node))"]
        case .anytls:
            components = ["anytls", node.server, "\(node.port)", "password=\(confValue(node.password ?? ""))"]
            appendSurgeTLS(node, includeTLSFlag: false, to: &components)
            components.append("udp-relay=true")
        case .snell:
            components = ["snell", node.server, "\(node.port)", "psk=\(confValue(node.password ?? ""))"]
            if let version = node.version { components.append("version=\(version)") }
            if let mode = node.obfs, !mode.isEmpty, mode.lowercased() != "none" {
                components.append("obfs=\(mode)")
                appendValue(node.obfsParam, key: "obfs-host", to: &components)
            }
            if let shadowTLS = node.shadowTLS {
                components.append("shadow-tls-password=\(confValue(shadowTLS.password.replacingOccurrences(of: "%", with: "%25")))")
                components.append("shadow-tls-sni=\(confValue(shadowTLS.host))")
                components.append("shadow-tls-version=\(shadowTLS.version)")
                if node.udpRelayEnabled == true, (node.version ?? 4) >= 3 { components.append("udp-relay=true") }
            } else if (node.version ?? 4) >= 3 { components.append("udp-relay=true") }
        case .socks5:
            components = [node.tls ? "socks5-tls" : "socks5", node.server, "\(node.port)"]
            components += surgeCredentialPair(node)
            components.append("udp-relay=true")
            if node.tls { appendSurgeTLS(node, includeTLSFlag: false, to: &components) }
        case .http:
            components = [node.tls ? "https" : "http", node.server, "\(node.port)"]
            components += surgeCredentialPair(node)
            if node.tls { appendSurgeTLS(node, includeTLSFlag: false, to: &components) }
        case .masque:
            components = ["masque", confValue(node.server), "\(node.port)"]
            appendValue(node.username, key: "username", to: &components)
            appendValue(node.password, key: "password", to: &components)
            appendSurgeTLS(node, includeTLSFlag: false, to: &components)
        case .ssh:
            // Password logins only: a key must live in [Keystore], which this
            // profile does not write (writes(_:to:) skips key-based nodes).
            components = ["ssh", node.server, "\(node.port)", "username=\(confValue(node.username ?? ""))"]
            appendValue(node.password, key: "password", to: &components)
            let hostKeys = node.ssh?.hostKeys ?? []
            if !hostKeys.isEmpty {
                components.append("server-fingerprint=\"\(hostKeys.joined(separator: ", "))\"")
            }
        case .trustTunnel:
            components = ["trust-tunnel", node.server, "\(node.port)",
                          "username=\(confValue(node.username ?? ""))", "password=\(confValue(node.password ?? ""))"]
            if node.trustTunnel?.quic == true { components.append("h3=true") }
            appendValue(node.trustTunnel?.clientRandomAuthKey, key: "client-random-auth-key", to: &components)
            appendSurgeTLS(node, includeTLSFlag: false, to: &components)
        // No mieru policy in Surge; `supports` filters it out first.
        case .mieru, .unknown:
            components = ["direct"]
        }
        if !shadowrocket, clientFingerprints, Self.surgeAppliesClientFingerprint(node) {
            appendValue(Self.surgeClientFingerprint(node.fingerprint), key: "client-fingerprint", to: &components)
        }
        if !shadowrocket {
            appendValue(certificatePin(node), key: "server-cert-fingerprint-sha256", to: &components)
        }
        if shadowrocket, node.kind == .vless { components.append("udp-relay=true") }
        return "\(name) = \(components.joined(separator: ", "))"
    }

    /// SSH and TrustTunnel have no share-link scheme; a mihomo `proxies:`
    /// snippet is what their subscriptions carry and what Tower re-imports.
    func clashShareSnippet(_ node: ProxyNode) -> String {
        "proxies:\n" + clashNode(node, target: .clashVerge) + "\n"
    }

    /// Snell has no URI form; its Surge proxy line is the portable share
    /// format, written through the same name and value escaping as exports.
    func snellShareLine(_ node: ProxyNode) -> String {
        surgeNode(node, shadowrocket: false)
    }

    func masqueShareLine(_ node: ProxyNode) -> String {
        switch node.masque?.mode {
        case .keyConnectIP: return "proxies:\n" + clashNode(node, target: .clashVerge) + "\n"
        case .basicConnectIP:
            guard let endpoint = singBoxMASQUEEndpoint(node),
                  let data = try? JSONSerialization.data(withJSONObject: ["endpoints": [endpoint]], options: [.prettyPrinted, .sortedKeys]),
                  let text = String(data: data, encoding: .utf8) else { return "" }
            return text
        case nil: return surgeNode(node, shadowrocket: false)
        }
    }

    private func singBoxMASQUEEndpoint(_ node: ProxyNode) -> [String: Any]? {
        guard node.kind == .masque, let options = node.masque, options.mode == .basicConnectIP else { return nil }
        var endpoint: [String: Any] = [
            "type": "masque-client", "tag": NodeRegionResolver.displayName(for: node),
            "server": node.server, "server_port": node.port,
            "version": options.httpVersion ?? 3, "system": false
        ]
        endpoint["username"] = node.username
        endpoint["password"] = node.password
        endpoint["path"] = node.path
        endpoint["mtu"] = options.mtu
        endpoint["headers"] = options.headers
        endpoint["disable_version_fallback"] = options.disableVersionFallback
        if node.tls {
            var tls: [String: Any] = ["enabled": true, "insecure": node.skipCertificateVerification]
            tls["server_name"] = node.sni
            tls["certificate"] = options.certificate
            if let alpn = node.alpn { tls["alpn"] = alpn.split(separator: ",").map(String.init) }
            endpoint["tls"] = tls
        }
        return endpoint
    }

    // Surge and Shadowrocket read username and password as positional fields.
    // Emitting only one of them would move the password into the username slot,
    // so a half-filled credential pair is written as an explicit empty username.
    private func surgeCredentialPair(_ node: ProxyNode) -> [String] {
        let username = node.username ?? ""
        let password = node.password ?? ""
        guard !username.isEmpty || !password.isEmpty else { return [] }
        return [confValue(username), confValue(password)]
    }

    /// A WireGuard interface address without its prefix length. Surge's
    /// `self-ip`, Loon's `interface-ip`, Egern's `local_ipv4` and the Clash
    /// `ip` field all document a bare address (mihomo adds /32 or /128
    /// itself); share links often carry `10.0.0.2/32`. sing-box takes the
    /// prefix and keeps its own path.
    private func wireGuardAddress(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return String(trimmed.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)[0])
    }

    private func wireGuardSectionName(_ node: ProxyNode) -> String {
        "tower-\(node.id.uuidString.lowercased())"
    }

    private func surgeWireGuardSections(_ nodes: [ProxyNode]) -> String {
        var output = ""
        for node in nodes where node.kind == .wireguard {
            // Every value is subscription text: a line break in one would
            // end the setting and start another one in the section.
            let line = collapsingLineBreaks
            output += "\n[WireGuard \(wireGuardSectionName(node))]\n"
            output += "private-key = \(line(node.wireGuardPrivateKey ?? ""))\n"
            if let value = wireGuardAddress(node.wireGuardIPv4) { output += "self-ip = \(line(value))\n" }
            if let value = wireGuardAddress(node.wireGuardIPv6) { output += "self-ip-v6 = \(line(value))\n" }
            if let value = node.wireGuardDNS, !value.isEmpty { output += "dns-server = \(line(value))\n" }
            if let value = node.wireGuardMTU { output += "mtu = \(value)\n" }
            var peer = [
                "public-key = \(line(node.wireGuardPublicKey ?? ""))",
                "allowed-ips = \(surgeQuoted(node.wireGuardAllowedIPs ?? "0.0.0.0/0, ::/0"))",
                "endpoint = \(line(node.endpoint))"
            ]
            if let value = node.wireGuardPreSharedKey, !value.isEmpty { peer.append("preshared-key = \(line(value))") }
            if let value = node.wireGuardPersistentKeepalive { peer.append("keepalive = \(value)") }
            if let bytes = wireGuardReservedBytes(node), bytes.count == 3 {
                peer.append("client-id = \(bytes.map(String.init).joined(separator: "/"))")
            }
            output += "peer = (\(peer.joined(separator: ", ")))\n"
        }
        return output
    }

    private func csv(_ value: String?) -> [String] {
        (value ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "[] \t\r\n\"'"))
            .split(separator: ",", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n\"'")) }
            .filter { !$0.isEmpty }
    }

    private func wireGuardReservedBytes(_ node: ProxyNode) -> [Int]? {
        let bytes = csv(node.wireGuardReserved).compactMap(Int.init)
        guard bytes.allSatisfy({ (0 ... 255).contains($0) }) else { return nil }
        return bytes
    }

    private func yamlList(_ values: [String]) -> String {
        "[\(values.map(yaml).joined(separator: ", "))]"
    }

    /// Shadowrocket numbers the XTLS flow instead of naming it: 2 is vision,
    /// 1 the older direct mode.
    private func shadowrocketXTLSMode(_ node: ProxyNode) -> Int? {
        guard let flow = node.flow?.lowercased(), !flow.isEmpty else { return nil }
        if flow.contains("vision") { return 2 }
        if flow.contains("direct") { return 1 }
        return nil
    }

    private func appendSurgeTransport(
        _ node: ProxyNode,
        includeTLSFlag: Bool,
        shadowrocket: Bool,
        to values: inout [String]
    ) {
        appendSurgeTLS(node, includeTLSFlag: includeTLSFlag, to: &values)
        // Surge writes HTTPUpgrade as WebSocket plus `ws-http-upgrade=true`
        // (manual.nssurge.com/policies/vmess.html, iOS 6.0.0+ / Mac 6.12.0+);
        // `canExpressTransport` lets it through only for builds that read it.
        // Shadowrocket keeps its own `obfs=httpupgrade` below.
        let httpUpgrade = !shadowrocket && node.transport == "httpupgrade"
        if node.transport == "ws" || httpUpgrade {
            values.append("ws=true")
            if httpUpgrade { values.append("ws-http-upgrade=true") }
            appendValue(node.exportablePathWithoutEarlyData ?? "/", key: "ws-path", to: &values)
            if let host = node.exportableTransportHost {
                values.append("ws-headers=Host:\(confValue(host))")
            }
        } else if shadowrocket, let transport = node.transport, transport != "tcp" {
            values.append("obfs=\(transport)")
            if transport == "grpc" {
                appendValue(node.path?.hasPrefix("/") == true ? String(node.path!.dropFirst()) : node.path,
                            key: "serviceName", to: &values)
            } else {
                appendValue(node.exportablePath, key: "path", to: &values)
            }
            appendValue(node.hostHeader, key: "host", to: &values)
            if transport == "xhttp" { appendValue(node.transportMode, key: "mode", to: &values) }
        }
    }

    /// Surge 6's `vless` policy (manual.nssurge.com/policies/vless.html).
    /// Only nodes `surgeAcceptsVLESS` passed reach here. REALITY implies TLS,
    /// and Surge ignores skip-cert-verify under it, so neither is written;
    /// `fp` becomes `client-fingerprint` for Surge iOS 6.1+ / Mac 6.13+ (see
    /// `surgeClientFingerprint`), written by `surgeNode`. UDP is
    /// always XUDP and needs no switch. XHTTP picks its HTTP version from the
    /// TLS settings and `alpn`, exactly as Xray does, so `alpn` is passed on
    /// unchanged.
    private func appendSurgeVLESS(_ node: ProxyNode, to values: inout [String]) {
        if let flow = node.flow?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !flow.isEmpty {
            values.append("flow=\(flow)")
        }
        if let encryption = node.vlessEncryption?.trimmingCharacters(in: .whitespacesAndNewlines) {
            values.append("encryption=\(encryption)")
        }
        if node.usesReality {
            appendValue(node.sni, key: "sni", to: &values)
            appendValue(node.realityPublicKey, key: "reality-public-key", to: &values)
            appendValue(node.realityShortID?.trimmingCharacters(in: .whitespacesAndNewlines),
                        key: "reality-short-id", to: &values)
            appendQuotedALPN(node, to: &values)
        } else {
            appendSurgeTLS(node, includeTLSFlag: true, to: &values)
        }
        switch node.transport?.lowercased() {
        case "ws", "httpupgrade":
            values.append("ws=true")
            if node.transport?.lowercased() == "httpupgrade" { values.append("ws-http-upgrade=true") }
            appendValue(node.exportablePathWithoutEarlyData ?? "/", key: "ws-path", to: &values)
            if let host = node.exportableTransportHost {
                values.append("ws-headers=Host:\(confValue(host))")
            }
        case "grpc":
            values.append("grpc=true")
            // Kept verbatim: like Xray, Surge reads a leading `/` as a custom
            // path and a bare name as `/<name>/Tun`.
            appendValue(node.path, key: "grpc-service-name", to: &values)
            appendValue(node.hostHeader, key: "grpc-authority", to: &values)
        case "xhttp":
            values.append("xhttp=true")
            appendValue(node.exportablePath, key: "xhttp-path", to: &values)
            appendValue(node.hostHeader, key: "xhttp-host", to: &values)
            let mode = node.transportMode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let mode, mode != "auto" { appendValue(mode, key: "xhttp-mode", to: &values) }
        default:
            break
        }
    }

    /// Leaf-certificate SHA-256, distinct from both uTLS and public-key pins.
    /// Intrinsically TLS protocols also cover snapshots with an old false flag.
    /// Trust Tunnel is TLS or QUIC and takes Surge's common TLS parameters
    /// (manual.nssurge.com/policies/tls.html), the pin among them.
    private func certificatePin(_ node: ProxyNode) -> String? {
        guard !node.usesReality,
              [.trojan, .hysteria, .hysteria2, .tuic, .masque, .anytls, .trustTunnel].contains(node.kind)
                || (node.tls && [.vmess, .vless, .http, .socks5, .shadowsocks].contains(node.kind)),
              let raw = node.certificateFingerprint else { return nil }
        let pin = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
        return pin.isEmpty ? nil : pin
    }

    private func appendSurgeTLS(
        _ node: ProxyNode,
        includeTLSFlag: Bool,
        to values: inout [String]
    ) {
        if includeTLSFlag, node.tls { values.append("tls=true") }
        appendValue(node.sni, key: "sni", to: &values)
        if node.skipCertificateVerification { values.append("skip-cert-verify=true") }
        guard Self.surgeQUICKinds.contains(node.kind) else {
            appendQuotedALPN(node, to: &values)
            return
        }
        // Hysteria 2 and TUIC run over QUIC, where only HTTP/3-family names
        // can be negotiated. Subscriptions commonly carry the TCP browser
        // list `h3,h2,http/1.1`; written verbatim, Surge got a quoted
        // multi-value `alpn` and the node stopped working until users edited
        // it by hand (feedback on 1.0.34 (84)). Drop the TCP-only entries and
        // leave out a lone `h3`, which is Surge's default for both
        // (policies/tls.html: "When unset, TUIC and Hysteria 2 use h3").
        let protocols = Self.quicALPN(node.alpn)
        guard protocols != ["h3"] else { return }
        appendQuotedALPN(protocols, to: &values)
    }

    private static let surgeQUICKinds: Set<ProxyKind> = [.hysteria2, .tuic]

    /// `client-fingerprint` is documented for Surge iOS 6.1.0+ / Mac 6.13.0+
    /// (manual.nssurge.com/policies/tls.html). Surge Mac 6.13.0 shipped on
    /// Sparkle on 2026-12-14 and Surge iOS 6.1.0 on the App Store on
    /// 2026-12-15 (release notes: "client-fingerprint: TLS proxies can present
    /// the ClientHello of Safari or Chrome"), so both Surge targets write it.
    /// Surfboard's manual has no such key.
    static func writesSurgeClientFingerprint(target: ClientTarget, surgeDialect: SurgeDialect) -> Bool {
        [.surge, .surgeMac].contains(target) && surgeDialect != .surfboard
    }

    /// The manual applies `client-fingerprint` to TLS-over-TCP proxies only:
    /// HTTPS, SOCKS5-TLS, Trust Tunnel, Trojan, AnyTLS, and VMess / VLESS with
    /// TLS or REALITY. QUIC protocols and the Shadow TLS handshake ignore it.
    static func surgeAppliesClientFingerprint(_ node: ProxyNode) -> Bool {
        switch node.kind {
        case .trojan, .anytls: return true
        case .http, .socks5, .vmess: return node.tls
        case .vless: return node.tls || node.usesReality
        case .trustTunnel: return node.trustTunnel?.quic != true
        default: return false
        }
    }

    /// Maps a share link's uTLS `fp` onto Surge's values. Surge reproduces a
    /// real client's ClientHello rather than forging one, so only the two
    /// families it ships are mapped: Chromium-based browsers to
    /// `chromium-155`, Safari / iOS to `apple-26`. Anything else (`firefox`,
    /// `android`, `random`, `randomized`, …) has no Surge equivalent and is
    /// left to Surge's default `auto` rather than guessed.
    static func surgeClientFingerprint(_ fingerprint: String?) -> String? {
        guard let value = fingerprint?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
        switch value {
        case "chrome", "chromium", "edge", "360", "qq": return "chromium-155"
        case "safari", "ios", "apple": return "apple-26"
        default: return nil
        }
    }

    /// The ALPN entries that can be negotiated over QUIC.
    static func quicALPN(_ alpn: String?) -> [String] {
        ALPNList.values(alpn).filter { !["h2", "http/1.1", "http/1.0"].contains($0.lowercased()) }
    }

    private func surgeSelect(
        name: String,
        values: [String],
        sourceGroupNames: [String] = [],
        remoteFilter: String? = nil,
        hidden: Bool = false
    ) -> String {
        var parameters = values.removingDuplicates().map(confName)
        parameters += surgeRemoteGroupParameters(
            sourceGroupNames: sourceGroupNames,
            remoteFilter: remoteFilter
        )
        if hidden { parameters.append("hidden=true") }
        if parameters.isEmpty { parameters.append("DIRECT") }
        return "\(confName(name)) = select, \(parameters.joined(separator: ", "))\n"
    }

    private func surgeURLTest(
        name: String,
        names: [String],
        sourceGroupNames: [String] = [],
        remoteFilter: String? = nil,
        testURL: String = "http://www.gstatic.com/generate_204",
        interval: Int = 300,
        tolerance: Int = 50,
        hidden: Bool = false,
        smart: Bool = false
    ) -> String {
        guard !names.isEmpty || !sourceGroupNames.isEmpty else {
            return surgeSelect(name: name, values: ["DIRECT"], hidden: hidden)
        }
        var parameters = names.map(confName)
        parameters += surgeRemoteGroupParameters(
            sourceGroupNames: sourceGroupNames,
            remoteFilter: remoteFilter
        )
        if !smart {
            parameters += [
                "url=\(confValue(testURL))",
                "interval=\(interval)",
                "tolerance=\(tolerance)"
            ]
        }
        if hidden { parameters.append("hidden=true") }
        return "\(confName(name)) = \(smart ? "smart" : "url-test"), \(parameters.joined(separator: ", "))\n"
    }

    private func surgeRemoteSourceGroups(
        _ subscriptions: [RemoteSubscriptionEntry]
    ) -> String {
        subscriptions.map { subscription in
            "\(confName(subscription.displayName)) = select, policy-path=\(confValue(subscription.urlString)), update-interval=86400, hidden=true\n"
        }.joined()
    }

    private func surgeRemoteGroupParameters(
        sourceGroupNames: [String],
        remoteFilter: String?
    ) -> [String] {
        guard !sourceGroupNames.isEmpty else { return [] }
        let groups = sourceGroupNames.map(confName).joined(separator: ",")
        var parameters = ["include-other-group=\(surgeQuoted(groups))"]
        if let remoteFilter, !remoteFilter.isEmpty {
            parameters.append("policy-regex-filter=\(surgeQuoted(remoteFilter))")
        }
        return parameters
    }

    private func loon(
        nodes: [ProxyNode],
        inlineNodes: [ProxyNode],
        remoteSubscriptions: [RemoteSubscriptionEntry],
        preset: RulePreset,
        regionGroups: [RegionStrategyGroup]
    ) -> String {
        let names = inlineNodes.map { NodeRegionResolver.displayName(for: $0) }
        let remoteNodeNames = remoteNodeNameSet(nodes: nodes, subscriptions: remoteSubscriptions)
        let remoteAliases = remoteSubscriptions.map(\.displayName)
        let regionGroupNames = regionGroups.map(\.name)
        var filterNamesByRegion: [String: String] = [:]
        let regionFilters: [(name: String, pattern: String)] = regionGroups.enumerated().compactMap {
            index, group in
            let remoteNames = group.nodeNames.filter(remoteNodeNames.contains)
            guard let filter = exactNameFilter(remoteNames) else { return nil }
            let filterName = "塔台地区筛选 \(index + 1) · \(group.name)"
            filterNamesByRegion[group.name] = filterName
            return (filterName, filter)
        }
        var output = header(
            target: .loon,
            embedsRemoteSubscriptions: !remoteSubscriptions.isEmpty
        )
        output += """
        [General]
        ipv6 = true
        dns-server = 223.5.5.5, 119.29.29.29

        [Proxy]
        """
        output += "\n"
        for node in inlineNodes { output += loonNode(node) + "\n" }
        output += loonRemoteProxySections(
            subscriptions: remoteSubscriptions,
            filters: regionFilters
        )
        output += "\n[Proxy Group]\n"
        let selectNames = nestedPrimaryChoices(regionGroupNames: regionGroupNames)
            .map(confName)
            .joined(separator: ",")
        output += "\(confName(RulePolicy.select.configurationName)) = select,\(selectNames)\n"
        let manualNames = (names.isEmpty && remoteAliases.isEmpty ? ["DIRECT"] : names + remoteAliases)
            .map(confName).joined(separator: ",")
        output += "\(confName(Self.manualGroupName)) = select,\(manualNames)\n"
        if names.isEmpty && remoteAliases.isEmpty {
            output += "\(confName(RulePolicy.auto.configurationName)) = select,DIRECT\n"
        } else {
            output += "\(confName(RulePolicy.auto.configurationName)) = url-test,\((names + remoteAliases).map(confName).joined(separator: ",")),url=http://www.gstatic.com/generate_204,interval=300,tolerance=50\n"
        }
        let nestedSelectNames = nestedPrimaryChoices(regionGroupNames: regionGroupNames)
            .map(confName)
            .joined(separator: ",")
        output += "\(confName(Self.nestedSelectGroupName)) = select,\(nestedSelectNames),hidden=true\n"
        let nestedManualNames = (names.isEmpty && remoteAliases.isEmpty ? [Self.directGroupName] : names + remoteAliases)
            .map(confName)
            .joined(separator: ",")
        output += "\(confName(Self.nestedManualGroupName)) = select,\(nestedManualNames),hidden=true\n"
        if names.isEmpty && remoteAliases.isEmpty {
            output += "\(confName(Self.nestedAutoGroupName)) = select,\(confName(Self.directGroupName)),hidden=true\n"
        } else {
            output += "\(confName(Self.nestedAutoGroupName)) = url-test,\((names + remoteAliases).map(confName).joined(separator: ",")),url=http://www.gstatic.com/generate_204,interval=300,tolerance=50,hidden=true\n"
        }
        output += "\(confName(Self.directGroupName)) = select,DIRECT,hidden=true\n"
        for policy in configurablePolicies(preset) {
            let choices = policyChoices(
                policy,
                regionGroupNames: regionGroupNames,
                reject: "REJECT"
            )
                .map(confName)
                .joined(separator: ",")
            output += "\(confName(policy.configurationName)) = select,\(choices)\n"
        }
        for group in regionGroups {
            let inlineNames = group.nodeNames.filter { !remoteNodeNames.contains($0) }
            let remoteMembers = filterNamesByRegion[group.name].map { [$0] } ?? []
            output += "\(confName(group.name)) = select,\(([group.automaticName] + inlineNames + remoteMembers).map(confName).joined(separator: ","))\n"
            output += "\(confName(group.automaticName)) = url-test,\((inlineNames + remoteMembers).map(confName).joined(separator: ",")),url=http://www.gstatic.com/generate_204,interval=300,tolerance=50,hidden=true\n"
        }
        output += "\n[Rule]\n"
        for assignment in preset.assignments {
            for rule in rules.lines(for: assignment) {
                if let mapped = mappedRule(rule, policy: assignment.policy, target: .loon) { output += mapped + "\n" }
            }
        }
        // Without `no-resolve` this rule forces a local lookup of every domain
        // no earlier rule matched, purely to test its country — and those are
        // exactly the domains no rule list bothered to cover. With it the rule
        // simply does not match a domain, the request falls through to the
        // final policy, and the node resolves it instead.
        if preset.includeGeoIPCN { output += "GEOIP,CN,DIRECT,no-resolve\n" }
        output += "FINAL,\(surgePolicyName(preset.finalPolicy))\n"
        return output
    }

    private func loonRemoteProxySections(
        subscriptions: [RemoteSubscriptionEntry],
        filters: [(name: String, pattern: String)],
        filterSourceIDs: [String: Set<UUID>] = [:]
    ) -> String {
        guard !subscriptions.isEmpty else { return "" }
        var output = "\n[Remote Proxy]\n"
        for subscription in subscriptions {
            output += "\(confName(subscription.displayName)) = \(subscription.urlString)\n"
        }
        output += "\n[Remote Filter]\n"
        for filter in filters {
            let allowed = filterSourceIDs[filter.name]
            let aliases = subscriptions.filter { allowed == nil || allowed!.contains($0.sourceID) }
                .map { confName($0.displayName) }.joined(separator: ",")
            if !aliases.isEmpty {
                output += "\(confName(filter.name)) = NameRegex,\(aliases),FilterKey = \(loonQuoted(filter.pattern))\n"
            }
        }
        return output
    }

    private func loonNode(_ source: ProxyNode) -> String {
        let node = source.withTransportHostAsSNI
        let name = confName(NodeRegionResolver.displayName(for: node))
        var values: [String]
        switch node.kind {
        case .shadowsocks:
            values = ["Shadowsocks", node.server, "\(node.port)", node.cipher ?? "aes-256-gcm", loonQuoted(node.password ?? "")]
            if let shadowTLS = node.shadowTLS {
                values.append("shadow-tls-password=\(confValue(shadowTLS.password))")
                values.append("shadow-tls-sni=\(confValue(shadowTLS.host))")
                values.append("shadow-tls-version=\(shadowTLS.version)")
            }
            if let mode = simpleObfsMode(node) {
                // Loon names the simple-obfs mode obfs-name; plain "obfs" is
                // the ShadowsocksR field and means something else there.
                values.append("obfs-name=\(mode)")
                appendValue(node.obfsParam, key: "obfs-host", to: &values)
            }
            values.append("udp=\(node.udpRelayEnabled ?? true)")
        case .shadowsocksR:
            values = ["ShadowsocksR", node.server, "\(node.port)", node.cipher ?? "aes-256-cfb", loonQuoted(node.password ?? ""), "protocol=\(node.protocolName ?? "origin")", "obfs=\(node.obfs ?? "plain")"]
            appendValue(node.protocolParam, key: "protocol-param", to: &values)
            appendValue(node.obfsParam, key: "obfs-param", to: &values)
            values.append("udp=true")
        case .vmess:
            values = [
                "vmess",
                node.server,
                "\(node.port)",
                node.cipher ?? "auto",
                loonQuoted(node.exportableUUID ?? ""),
                "transport=\(node.transport ?? "tcp")",
                "alterId=\(node.alterID ?? 0)"
            ]
            appendLoonTransportAndTLS(node, to: &values)
        case .vless:
            values = [
                "VLESS",
                node.server,
                "\(node.port)",
                loonQuoted(node.exportableUUID ?? ""),
                "transport=\(node.transport ?? "tcp")"
            ]
            appendLoonTransportAndTLS(node, to: &values)
        case .trojan:
            values = ["trojan", node.server, "\(node.port)", loonQuoted(node.password ?? "")]
            appendValue(node.transport, key: "transport", to: &values)
            if node.isGRPCTransport {
                appendLoonGRPC(node, to: &values)
                // No `over-tls=false`: Trojan is always TLS in Tower (Loon's
                // default), and older stored nodes carry `tls: false` while
                // being TLS. Plaintext Trojan links are rejected on import.
                // gRPC is always HTTP/2: Loon honours only a lone `h2`.
                if ALPNList.values(node.alpn) == ["h2"] { values.append("alpn=h2") }
            } else {
                appendValue(node.exportablePathWithoutEarlyData, key: "path", to: &values)
                appendValue(node.exportableTransportHost, key: "host", to: &values)
                appendQuotedALPN(node, to: &values)
            }
            if node.skipCertificateVerification { values.append("skip-cert-verify=true") }
            appendValue(node.sni, key: "sni", to: &values)
            values.append("udp=true")
        case .hysteria2:
            values = ["Hysteria2", node.server, "\(node.port)", loonQuoted(node.password ?? "")]
            // Without this a Salamander server drops every packet: the node
            // imported cleanly and never connected.
            // Bare, like Loon's documented example and its ShadowTLS password:
            // quoted, the quotes became part of the key and every packet was
            // dropped (confirmed on Loon 3.5.1).
            // Gecko (Loon 3.5.4) is written the same bare way; `writes` has
            // already refused delimiters and any other obfuscator.
            if let obfs = hysteria2Obfs(node) {
                let key = obfs.type == "gecko" ? "gecko-password" : "salamander-password"
                values.append("\(key)=\(obfs.password)")
            }
            let hopping = portHoppingEntries(node)
            if !hopping.isEmpty {
                // Loon's documented range separator is a colon.
                values.append("server-ports=\(loonQuoted(hopping.map { $0.replacingOccurrences(of: "-", with: ":") }.joined(separator: ",")))")
            }
            if node.skipCertificateVerification { values.append("skip-cert-verify=true") }
            appendValue(node.sni, key: "sni", to: &values)
            values += ["udp=true", "fast-open=true"]
        case .wireguard:
            // nsloon.app/docs/Node writes both addresses bare. An IPv6-only
            // interface leaves `interface-ip` out rather than writing it empty.
            values = ["wireguard"]
            if let value = wireGuardAddress(node.wireGuardIPv4) { values.append("interface-ip=\(confValue(value))") }
            values.append("private-key=\(loonQuoted(node.wireGuardPrivateKey ?? ""))")
            if let value = wireGuardAddress(node.wireGuardIPv6) { values.append("interface-ipv6=\(confValue(value))") }
            if let value = node.wireGuardMTU { values.append("mtu=\(value)") }
            if let value = node.wireGuardDNS, !value.isEmpty { values.append("dns=\(value)") }
            if let value = node.wireGuardPersistentKeepalive { values.append("keepalive=\(value)") }
            var peer = [
                "public-key=\(loonQuoted(node.wireGuardPublicKey ?? ""))",
                "allowed-ips=\(loonQuoted(node.wireGuardAllowedIPs ?? "0.0.0.0/0,::/0"))",
                "endpoint=\(node.endpoint)"
            ]
            if let value = node.wireGuardReserved, !value.isEmpty { peer.append("reserved=[\(value)]") }
            if let value = node.wireGuardPreSharedKey, !value.isEmpty {
                peer.append("preshared-key=\(loonQuoted(value))")
            }
            values.append("peers=[{\(peer.joined(separator: ","))}]")
            values.append("udp=true")
        case .snell:
            // nsloon.app/docs/Node (3.5.4 build 1017): positional quoted PSK,
            // `version=4|5`, `obfs-name=http` + `obfs-host`. `writes` keeps
            // out other versions, TLS obfs and ShadowTLS.
            values = ["Snell", node.server, "\(node.port)", loonQuoted(node.password ?? ""), "version=\(node.version ?? 4)"]
            if let mode = node.obfs?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), mode == "http" {
                values.append("obfs-name=http")
                appendValue(node.obfsParam, key: "obfs-host", to: &values)
            }
            values.append("udp=\(node.udpRelayEnabled ?? true)")
        case .anytls:
            values = ["anytls", node.server, "\(node.port)", loonQuoted(node.password ?? "")]
            if node.skipCertificateVerification { values.append("skip-cert-verify=true") }
            appendValue(node.sni, key: "sni", to: &values)
            values.append("udp=true")
        case .socks5:
            values = ["Socks5", node.server, "\(node.port)"]
            values += loonCredentialPair(node)
            if node.tls {
                values.append("over-tls=true")
                appendValue(node.sni, key: "sni", to: &values)
                appendQuotedALPN(node, to: &values)
                if node.skipCertificateVerification { values.append("skip-cert-verify=true") }
            }
            values.append("udp=true")
        case .http:
            values = [node.tls ? "https" : "http", node.server, "\(node.port)"]
            values += loonCredentialPair(node)
            if node.tls {
                if node.skipCertificateVerification { values.append("skip-cert-verify=true") }
                appendValue(node.sni, key: "sni", to: &values)
                appendQuotedALPN(node, to: &values)
            }
        // Loon implements neither, and writes(_:to:excluding:) filters them
        // out before generation, so this branch is defensive only.
        case .mieru:
            // nsloon.app/docs/Node: `mieru,服务器,端口,"用户名","密码"`, TCP
            // transport only (`writes` skips UDP), one port: the server
            // listens on the whole range, so its first port is enough.
            // Multiplexing and the handshake mode are client preferences
            // Loon does not document, so Loon's defaults apply.
            values = ["mieru", node.server, "\(node.port)", loonQuoted(node.username ?? ""), loonQuoted(node.password ?? "")]
            values.append("udp=\(node.udpRelayEnabled ?? true)")
            appendValue(node.mieru?.trafficPattern, key: "traffic-pattern", to: &values)
        case .hysteria, .tuic, .masque, .ssh, .trustTunnel, .unknown:
            values = ["Direct"]
        }
        // Confirmed in Loon on device: these TLS protocols also accept
        // Reality's public key and short id, not only VLESS.
        if [.anytls, .trojan].contains(node.kind), node.usesReality {
            values.append("public-key=\(loonQuoted(node.realityPublicKey ?? ""))")
            appendValue(node.realityShortID, key: "short-id", to: &values)
            appendValue(loonTLSProfile(node), key: "tls-profile", to: &values)
        }
        appendValue(certificatePin(node), key: "tls-cert-sha256", to: &values)
        return "\(name) = \(values.joined(separator: ","))"
    }

    // Loon also reads username and password positionally, so both fields are
    // emitted together or not at all. Empty trailing fields produce a line that
    // Loon rejects when a proxy needs no authentication.
    private func loonCredentialPair(_ node: ProxyNode) -> [String] {
        let username = node.username ?? ""
        let password = node.password ?? ""
        guard !username.isEmpty || !password.isEmpty else { return [] }
        // Loon 3.5.0 treats quotes around a simple username as part of the
        // credential. Keep quoting for names that require field escaping.
        let simple = !username.isEmpty && username.range(of: "^[A-Za-z0-9_.@-]+$", options: .regularExpression) != nil
        return [simple ? username : loonQuoted(username), loonQuoted(password)]
    }

    /// Loon's Reality fingerprint (`tls-profile`, nsloon.app/docs/Node). The
    /// documented values are `global`, `default`, `safari-ios18`,
    /// `safari-ios-26`, `chrome` and `chrome147`; other browser names have no
    /// Loon profile and are left to Loon's default (as Sub-Store 2.42.2 does).
    private func loonTLSProfile(_ node: ProxyNode) -> String? {
        switch node.fingerprint?.lowercased() {
        case "chrome": "chrome"
        case "safari", "ios": "safari-ios18"
        default: nil
        }
    }

    /// Loon 3.5.4 gRPC (nsloon.app/docs/Node/#grpc). The service name is kept
    /// verbatim: like Xray, Loon reads a leading `/` as a custom method path
    /// and a bare name as `/<name>/Tun`. `host` is the HTTP/2 `:authority`;
    /// left out, Loon falls back to `sni`, then the server. `grpc-mode` stays
    /// at Loon's default `gun`, as Tower does not store a multi mode.
    private func appendLoonGRPC(_ node: ProxyNode, to values: inout [String]) {
        if let service = node.path, !service.isEmpty {
            values.append("grpc-service-name=\(loonQuoted(service))")
        }
        appendValue(node.hostHeader, key: "host", to: &values)
    }

    private func appendLoonTransportAndTLS(_ node: ProxyNode, to values: inout [String]) {
        if node.usesReality {
            values.append("public-key=\"\(confValue(node.realityPublicKey ?? ""))\"")
            appendValue(node.realityShortID, key: "short-id", to: &values)
            appendValue(loonTLSProfile(node), key: "tls-profile", to: &values)
        }
        if let flow = node.flow, !flow.isEmpty { values.append("flow=\(confValue(flow))") }
        if node.kind == .vless, let encryption = node.vlessEncryption.flatMap(Self.loonVLESSEncryption) {
            values.append("encryption-mode=\(encryption.mode)")
            values.append("encryption-rtt=\(encryption.rtt)")
            values.append("encryption-public-keys=\(encryption.publicKeys.joined(separator: "."))")
            // Left out, Loon uses its own default padding, not the server's.
            if !encryption.padding.isEmpty {
                values.append("encryption-padding=\(encryption.padding.joined(separator: "."))")
            }
        }
        if node.isGRPCTransport {
            appendLoonGRPC(node, to: &values)
            // gRPC is always HTTP/2: Loon honours only a lone `h2`.
            if ALPNList.values(node.alpn) == ["h2"] { values.append("alpn=h2") }
        } else {
            appendValue(node.exportablePathWithoutEarlyData, key: "path", to: &values)
            appendValue(node.exportableTransportHost, key: "host", to: &values)
            if node.transport?.lowercased() == "xhttp",
               let mode = node.transportMode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !mode.isEmpty, mode != "auto" {
                values.append("xhttp-mode=\(mode)")
            }
            if node.tls || node.usesReality {
                appendQuotedALPN(node, to: &values)
            }
        }
        // Loon's Reality examples (nsloon.app/docs/Node) are TLS with `sni`,
        // as the Trojan / AnyTLS branch already writes. A node whose stored
        // TLS flag is false still needs `over-tls=true` for Reality.
        values.append("over-tls=\(node.tls || node.usesReality)")
        // nsloon.app/docs/Node (3.5.4) writes `sni` for every TLS node; the
        // older `tls-name` is no longer documented.
        appendValue(node.sni, key: "sni", to: &values)
        if node.skipCertificateVerification { values.append("skip-cert-verify=true") }
        // Loon leaves UDP off unless asked, so VMess and VLESS nodes silently
        // sent no UDP through the proxy while SS and Trojan did.
        values.append("udp=\(node.udpRelayEnabled ?? true)")
    }

    private func quanX(
        nodes: [ProxyNode],
        inlineNodes: [ProxyNode],
        remoteSubscriptions: [RemoteSubscriptionEntry],
        preset: RulePreset,
        regionGroups: [RegionStrategyGroup]
    ) -> String {
        let names = inlineNodes.map { NodeRegionResolver.displayName(for: $0) }
        let remoteNodeNames = remoteNodeNameSet(nodes: nodes, subscriptions: remoteSubscriptions)
        let remoteAliases = remoteSubscriptions.map(\.displayName)
        let allRemoteParameters = quanXRemotePolicyParameters(aliases: remoteAliases, filter: nil)
        let regionGroupNames = regionGroups.map(\.name)
        var output = header(
            target: .quanx,
            embedsRemoteSubscriptions: !remoteSubscriptions.isEmpty
        )
        output += """
        [general]
        server_check_url = http://www.gstatic.com/generate_204
        server_check_timeout = 5000

        [dns]
        no-system
        server = 223.5.5.5
        server = 1.1.1.1
        """
        // Section order follows subconverter's QuanX template, which is what
        // every working converter emits: `[policy]` comes before the server and
        // filter sections, not after them. Tower used to put the whole node
        // list between `[dns]` and `[policy]`, and Quantumult X imported the
        // rules while dropping every policy group.
        output += "\n\n[policy]\n"
        let selectValues = nestedPrimaryChoices(regionGroupNames: regionGroupNames)
            .map(confName)
            .joined(separator: ", ")
        output += "static=\(RulePolicy.select.configurationName), \(selectValues)\n"
        let manualValues = (names.isEmpty && allRemoteParameters.isEmpty ? ["direct"] : names.map(confName) + allRemoteParameters)
            .joined(separator: ", ")
        output += "static=\(Self.manualGroupName), \(manualValues)\n"
        if names.isEmpty && allRemoteParameters.isEmpty {
            output += "static=\(RulePolicy.auto.configurationName), direct\n"
        } else {
            output += "url-latency-benchmark=\(RulePolicy.auto.configurationName), \((names.map(confName) + allRemoteParameters).joined(separator: ", ")), check-interval=300, alive-checking=false, tolerance=50\n"
        }
        let nestedSelectValues = nestedPrimaryChoices(regionGroupNames: regionGroupNames)
            .map(confName)
            .joined(separator: ", ")
        output += "static=\(Self.nestedSelectGroupName), \(nestedSelectValues)\n"
        let nestedManualValues = (names.isEmpty && allRemoteParameters.isEmpty
            ? [confName(Self.directGroupName)]
            : names.map(confName) + allRemoteParameters)
            .joined(separator: ", ")
        output += "static=\(Self.nestedManualGroupName), \(nestedManualValues)\n"
        if names.isEmpty && allRemoteParameters.isEmpty {
            output += "static=\(Self.nestedAutoGroupName), \(Self.directGroupName)\n"
        } else {
            output += "url-latency-benchmark=\(Self.nestedAutoGroupName), \((names.map(confName) + allRemoteParameters).joined(separator: ", ")), check-interval=300, alive-checking=false, tolerance=50\n"
        }
        output += "static=\(Self.directGroupName), direct\n"
        for policy in configurablePolicies(preset) {
            let choices = policyChoices(
                policy,
                regionGroupNames: regionGroupNames,
                reject: "reject"
            )
                .map(confName)
                .joined(separator: ", ")
            output += "static=\(policy.configurationName), \(choices)\n"
        }
        for group in regionGroups {
            if remoteSubscriptions.isEmpty {
                output += "static=\(group.name), \(([group.automaticName] + group.nodeNames).map(confName).joined(separator: ", "))\n"
                output += "url-latency-benchmark=\(group.automaticName), \(group.nodeNames.map(confName).joined(separator: ", ")), check-interval=300, alive-checking=false, tolerance=50\n"
                continue
            }
            let inlineNames = group.nodeNames.filter { !remoteNodeNames.contains($0) }.map(confName)
            let remoteNames = group.nodeNames.filter(remoteNodeNames.contains)
            let remoteParameters = remoteNames.isEmpty
                ? []
                : quanXRemotePolicyParameters(
                    aliases: remoteAliases,
                    filter: exactNameFilter(remoteNames)
                )
            output += "static=\(group.name), \(([confName(group.automaticName)] + inlineNames + remoteParameters).joined(separator: ", "))\n"
            output += "url-latency-benchmark=\(group.automaticName), \((inlineNames + remoteParameters).joined(separator: ", ")), check-interval=300, alive-checking=false, tolerance=50\n"
        }
        output += "\n[server_remote]\n"
        output += quanXRemoteSubscriptionLines(remoteSubscriptions)
        output += "\n[filter_remote]\n\n[rewrite_remote]\n"
        output += "\n[server_local]\n"
        for node in inlineNodes { output += quanXNode(node) + "\n" }
        output += "\n[filter_local]\n"
        for assignment in preset.assignments {
            for rule in rules.lines(for: assignment) {
                if let mapped = mappedRule(rule, policy: assignment.policy, target: .quanx) { output += mapped + "\n" }
            }
        }
        if preset.includeGeoIPCN { output += "geoip, cn, direct\n" }
        let finalPolicy = quanXPolicyName(preset.finalPolicy)
        output += "host-keyword, ., \(finalPolicy)\n"
        output += "final, \(finalPolicy)\n"
        for section in ["rewrite_local", "task_local", "http_backend", "mitm"] {
            output += "\n[\(section)]\n"
        }
        return output
    }

    private func quanXRemoteSubscriptionLines(
        _ subscriptions: [RemoteSubscriptionEntry]
    ) -> String {
        subscriptions.map { subscription in
            "\(confValue(subscription.urlString)), tag=\(confName(subscription.displayName)), update-interval=86400, enabled=true\n"
        }.joined()
    }

    private func quanXRemotePolicyParameters(
        aliases: [String],
        filter: String?
    ) -> [String] {
        guard !aliases.isEmpty else { return [] }
        // The resource tags are written through confName, so the regex has
        // to name them that way too.
        let aliasRegex = exactNameFilter(aliases.map(confName)) ?? ".*"
        var values = ["resource-tag-regex=\(Self.quanXRegexValue(aliasRegex))"]
        if let filter, !filter.isEmpty { values.append("server-tag-regex=\(Self.quanXRegexValue(filter))") }
        return values
    }

    /// A Quantumult X policy line is split at every comma, and a regex has
    /// no escape for it there. A literal comma (a node name in an exact
    /// filter, `[,，]` in a class) is spelled `\x2C`, which matches the same
    /// character. A quantifier's comma (`{1,3}`) is left as is: no other
    /// spelling exists.
    static func quanXRegexValue(_ pattern: String) -> String {
        let normalized = collapsingLineBreaks(pattern)
        var result = ""
        var escaped = false, inClass = false
        var index = normalized.startIndex
        var quantifierEnd: String.Index?
        while index < normalized.endIndex {
            let character = normalized[index]
            if let end = quantifierEnd {
                result.append(character)
                if index == end { quantifierEnd = nil }
                index = normalized.index(after: index)
                continue
            }
            if escaped {
                result += character == "," ? "x2C" : String(character)
                escaped = false
                index = normalized.index(after: index)
                continue
            }
            switch character {
            case "\\":
                escaped = true
                result.append(character)
            case "[" where !inClass:
                inClass = true
                result.append(character)
            case "]" where inClass:
                inClass = false
                result.append(character)
            case "{" where !inClass:
                if let match = normalized[index...].range(of: #"^\{\d+(?:,\d*)?\}"#, options: .regularExpression) {
                    quantifierEnd = normalized.index(before: match.upperBound)
                }
                result.append(character)
            case ",":
                result += "\\x2C"
            default:
                result.append(character)
            }
            index = normalized.index(after: index)
        }
        return result
    }

    private func quanXNode(_ source: ProxyNode) -> String {
        let node = source.withTransportHostAsSNI
        var values = [node.endpoint]
        let prefix: String
        switch node.kind {
        case .shadowsocks:
            prefix = "shadowsocks"
            values += ["method=\(node.cipher ?? "aes-256-gcm")", "password=\(confValue(node.password ?? ""))", "udp-relay=\(node.udpRelayEnabled ?? true)"]
            // simple-obfs comes before native TLS: an `obfs=tls` node may
            // also carry a true TLS flag, and `over-tls` is a different
            // protocol (Shadowsocks inside real TLS) that never handshakes
            // with a simple-obfs server.
            if node.plugin == "v2ray-plugin" {
                values.append("obfs=\(node.tls ? "wss" : "ws")")
                appendValue(node.hostHeader, key: "obfs-host", to: &values)
                appendValue(node.exportablePath, key: "obfs-uri", to: &values)
            } else if let mode = simpleObfsMode(node) {
                values.append("obfs=\(mode)")
                appendValue(node.obfsParam, key: "obfs-host", to: &values)
            } else if node.tls {
                values.append("obfs=over-tls")
                appendValue(node.sni, key: "obfs-host", to: &values)
            }
        case .shadowsocksR:
            prefix = "shadowsocks"
            values += ["method=\(node.cipher ?? "aes-256-cfb")", "password=\(confValue(node.password ?? ""))", "ssr-protocol=\(node.protocolName ?? "origin")", "obfs=\(node.obfs ?? "plain")"]
            appendValue(node.protocolParam, key: "ssr-protocol-param", to: &values)
            appendValue(node.obfsParam, key: "obfs-host", to: &values)
        case .vmess:
            prefix = "vmess"
            values += ["method=\(quanXVMessMethod(node))", "password=\(confValue(node.exportableUUID ?? ""))"]
            appendQuanXTransport(node, to: &values)
        case .vless:
            prefix = "vless"
            values += ["method=none", "password=\(confValue(node.exportableUUID ?? ""))"]
            appendQuanXTransport(node, to: &values)
        case .trojan:
            prefix = "trojan"
            values.append("password=\(confValue(node.password ?? ""))")
            if node.transport?.lowercased() == "ws" {
                // Trojan's TLS layer is mandatory even for snapshots parsed by
                // older Tower versions, where an omitted Clash `tls` key left
                // this stored flag false.
                var secureNode = node
                secureNode.tls = true
                appendQuanXTransport(secureNode, to: &values)
            } else {
                // Quantumult X gives Trojan its own native TLS vocabulary.
                // `obfs=over-tls` / `obfs-host` belong to VMess and VLESS.
                values.append("over-tls=true")
                appendValue(node.sni, key: "tls-host", to: &values)
            }
        case .anytls:
            prefix = "anytls"
            values += ["password=\(confValue(node.password ?? ""))", "over-tls=true"]
            appendValue(node.sni, key: "tls-host", to: &values)
            values.append("udp-relay=true")
        case .hysteria2:
            // Quantumult X 1.9.0. sample.conf has no Hysteria yet; the keys
            // are the TestFlight notes' examples (t.me/QuanXNews/447, /452),
            // which Sub-Store's QuanX producer also follows. There is no
            // `obfs=` key: the key name picks the obfuscator, and
            // `writes(_:to:excluding:)` has already skipped any other obfuscator.
            prefix = "hysteria2"
            values.append("password=\(confValue(node.password ?? ""))")
            if let obfs = hysteria2Obfs(node) {
                values.append("\(obfs.type)-password=\(confValue(obfs.password))")
            }
            // The notes show one `low-high` range, and the line is already
            // comma-separated, so a list cannot be spelled. Hopping servers
            // also answer on the base port, so a list is left out — the node
            // still connects, as Shadowrocket's does — rather than guessed.
            let hopping = portHoppingEntries(node)
            if hopping.count == 1, hopping[0].range(of: #"^\d+-\d+$"#, options: .regularExpression) != nil {
                values.append("port-hopping=\(hopping[0])")
            }
            appendValue(node.sni, key: "tls-host", to: &values)
            values.append("udp-relay=\(node.udpRelayEnabled ?? true)")
        case .socks5:
            prefix = "socks5"
            appendValue(node.username, key: "username", to: &values)
            appendValue(node.password, key: "password", to: &values)
        case .http:
            prefix = "http"
            appendValue(node.username, key: "username", to: &values)
            appendValue(node.password, key: "password", to: &values)
        case .mieru:
            // sample.conf: plain TCP mieru. Its UDP relay rides mieru's own
            // UDP-over-TCP, so both keys go together. Multiplexing and the
            // handshake mode are client-side preferences with no key here.
            prefix = "mieru"
            values += ["username=\(confValue(node.username ?? ""))", "password=\(confValue(node.password ?? ""))"]
            let udp = node.udpRelayEnabled ?? true
            values.append("udp-relay=\(udp)")
            if udp { values.append("udp-over-tcp=true") }

        // Quantumult X implements none of these, and writes(_:to:excluding:)
        // filters them out before generation, so this is defensive only.
        case .hysteria, .tuic, .wireguard, .snell, .masque, .ssh, .trustTunnel, .unknown:
            prefix = "http"
        }
        if [.socks5, .http].contains(node.kind), node.tls || node.usesReality {
            values.append("over-tls=true")
            appendValue(node.sni, key: "tls-host", to: &values)
        }
        // Hysteria 2 is always TLS (QUIC), whatever the stored flag says, and
        // Reality is TLS even when an import left the flag false. simple-obfs
        // `tls` only imitates a handshake: no TLS options belong to it.
        let realTLS = node.kind == .shadowsocks
            ? simpleObfsMode(node) == nil && node.tls
            : node.tls || node.usesReality || [.trojan, .anytls, .hysteria2].contains(node.kind)
        if realTLS {
            appendQuanXTLS(node, to: &values)
        }
        // Quantumult X relays UDP only when a server line asks for it; these
        // proxies relayed no UDP at all while Shadowsocks and AnyTLS did.
        if [.vmess, .vless, .trojan, .socks5, .shadowsocksR].contains(node.kind) {
            values.append("udp-relay=\(node.udpRelayEnabled ?? true)")
        }
        values.append("tag=\(confName(NodeRegionResolver.displayName(for: node)))")
        return "\(prefix)=\(values.joined(separator: ", "))"
    }

    private func appendQuanXTransport(_ node: ProxyNode, to values: inout [String]) {
        // Reality rides on TLS: a node imported with security=reality and no
        // separate TLS flag lost `over-tls`, and with it every Reality field.
        var node = node
        if node.usesReality { node.tls = true }
        if node.transport == "ws" {
            values.append("obfs=\(node.tls ? "wss" : "ws")")
            let transportHost = node.kind == .vless
                ? node.exportableTransportHost
                : (node.hostHeader ?? node.sni)
            appendValue(transportHost, key: "obfs-host", to: &values)
            appendValue(node.exportablePathWithoutEarlyData ?? "/", key: "obfs-uri", to: &values)
        } else if [.vmess, .vless].contains(node.kind), node.transport?.lowercased() == "http" {
            values.append("obfs=http")
            appendValue(node.kind == .vless ? node.exportableTransportHost : node.hostHeader, key: "obfs-host", to: &values)
            appendValue(node.exportablePath ?? "/", key: "obfs-uri", to: &values)
        } else if node.tls {
            values.append("obfs=over-tls")
            appendValue(node.sni, key: "obfs-host", to: &values)
        }
    }

    private func appendQuanXTLS(_ node: ProxyNode, to values: inout [String]) {
        if node.usesReality {
            appendValue(node.realityPublicKey, key: "reality-base64-pubkey", to: &values)
            appendValue(node.realityShortID, key: "reality-hex-shortid", to: &values)
        } else {
            let protocols = ALPNList.values(node.alpn)
            if !protocols.isEmpty, protocols.allSatisfy({ !$0.utf8.isEmpty && $0.utf8.count <= 255 }) {
                let bytes = protocols.flatMap { [UInt8($0.utf8.count)] + Array($0.utf8) }
                values.append("tls-alpn=\(bytes.map { String(format: "%02x", $0) }.joined())")
            }
            // sample.conf (v1.9.0 build 973): `tls-verification` is the master
            // switch of the whole certificate check and is off when omitted;
            // a false or missing value also ignores `tls-cert-sha256`. So it
            // is always written. A pinned node keeps it on even when the
            // source also asked to skip verification: the hash alone accepts
            // a self-signed certificate, and sample.conf says not to turn the
            // switch off for that.
            let pin = certificatePin(node)
            appendValue(pin, key: "tls-cert-sha256", to: &values)
            values.append("tls-verification=\(pin != nil || !node.skipCertificateVerification)")
        }
        if node.kind == .vless, let flow = node.flow, !flow.isEmpty {
            let mapped = flow == "xtls-rprx-vision-udp443" ? "xtls-rprx-vision" : flow
            values.append("vless-flow=\(confValue(mapped))")
        }
    }

    // Quantumult X names the VMess cipher with the same method key it uses for
    // Shadowsocks. "auto" is not one of its accepted values, so it is mapped to
    // the AEAD cipher that its VMess implementation negotiates by default.
    /// Hysteria 2's obfs layer, only when both halves of it survived.
    ///
    /// The type and the password are one thing, not two optional ones:
    /// `obfs: salamander` on its own makes Mihomo refuse the entire profile —
    /// "proxy 301: hysteria2 obfs: salamander requires obfs-password" — and
    /// takes every other node in the file down with it. sing-box is the same.
    /// Without the password the node could not have connected either way, so
    /// the obfs layer is dropped rather than half-written.
    /// Hysteria 2 port-hopping entries, from mihomo's `443,5000-6000` form
    /// (share links' `mport` uses the same shape). Each client spells the
    /// list differently, but every entry is a port or a `low-high` range.
    func portHoppingEntries(_ node: ProxyNode) -> [String] {
        guard node.kind == .hysteria2 else { return [] }
        return Self.portHoppingRanges(node.portHopping)
    }

    /// Port hopping as `low-high` or single-port entries. Some producers
    /// write ranges with a colon (`20000:30000`); the writers below expect
    /// a dash, and sing-box turned the colon form into
    /// `20000:30000:20000:30000`.
    ///
    /// An entry that is not a port or a range within 65535 is dropped: one
    /// `20000-70000` makes mihomo 1.19.36 (#3567; older cores wrapped the
    /// number) and sing-box refuse the entire profile. The node keeps its
    /// valid entries, or just the base port.
    static func portHoppingRanges(_ value: String?) -> [String] {
        (value ?? "")
            .split(whereSeparator: { $0 == "," || $0 == ";" })
            .compactMap { entry in
                let bounds = entry.replacingOccurrences(of: ":", with: "-")
                    .split(separator: "-", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                guard (1...2).contains(bounds.count), bounds.allSatisfy({ bound in
                    bound.utf8.allSatisfy { (48...57).contains($0) }
                        && Int(bound).map { (0...65535).contains($0) } == true
                }) else { return nil }
                return bounds.joined(separator: "-")
            }
    }

    func hysteria2Obfs(_ node: ProxyNode) -> (type: String, password: String)? {
        guard node.kind == .hysteria2,
              // Cores compare the name case-sensitively: `Salamander` is an
              // unknown type to them and fails the whole profile.
              let type = node.obfs?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !type.isEmpty,
              type != "none",
              let password = node.obfsParam?.trimmingCharacters(in: .whitespacesAndNewlines),
              !password.isEmpty else { return nil }
        return (type, password)
    }

    /// The simple-obfs mode of a Shadowsocks node, or nil when it carries no
    /// plugin. `obfs`/`obfsParam` hold the ShadowsocksR obfuscation for SSR
    /// nodes, so this is scoped to plain Shadowsocks, where the same fields
    /// carry the SIP003 plugin's mode and host.
    func simpleObfsMode(_ node: ProxyNode) -> String? {
        guard node.kind == .shadowsocks,
              let mode = node.obfs?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              ["http", "tls"].contains(mode) else { return nil }
        return mode
    }

    private func quanXVMessMethod(_ node: ProxyNode) -> String {
        let accepted = ["aes-128-gcm", "chacha20-poly1305", "chacha20-ietf-poly1305", "none"]
        guard let cipher = node.cipher?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              accepted.contains(cipher) else {
            return "chacha20-ietf-poly1305"
        }
        return cipher
    }

    private func mappedRule(_ rule: String, policy: RulePolicy, target: ClientTarget) -> String? {
        let policyName: String
        switch target {
        case .clash, .clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty, .clashMi, .karing, .pharos: policyName = clashPolicyName(policy)
        case .quanx: policyName = quanXPolicyName(policy)
        default: policyName = surgePolicyName(policy)
        }
        return mappedRule(rule, policyName: policyName, target: target)
    }

    /// Shared by the built-in presets and by imported schemes, whose policy
    /// names come from the imported file rather than from `RulePolicy`.
    private func mappedRule(_ rule: String, policyName: String, target: ClientTarget,
                            surgeDialect: SurgeDialect = .surge) -> String? {
        let policyName = [.surge, .surgeMac, .loon, .quanx].contains(target) ? confName(policyName) : policyName
        if RoutingRuleCapabilities.compiledTargets.contains(target) {
            return RoutingRuleCapabilities.render(rule, policy: policyName, target: target,
                                                  surfboard: surgeDialect == .surfboard)
        }
        // Quantumult X is the only client left on this path. It has no
        // logical rules, and no source-address rule: dropping mihomo's `src`
        // would turn "from this device" into "to this address".
        if let condition = RoutingRuleSyntax.condition(rule),
           condition.children != nil || condition.options.contains(where: { $0.lowercased() == "src" }) {
            return nil
        }
        var parts = rule.split(separator: ",", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard parts.count >= 2 else { return nil }

        let ruleType = parts[0].uppercased()
        let hasTrailingNoResolve = parts.last?.lowercased() == "no-resolve"
        // Clash/Mihomo does not implement Surge's URL-REGEX dialect. These
        // expressions may inspect the URL path, so converting them to a domain
        // rule would silently change their meaning; omit them for Clash only.
        if target.usesClashFormat, target != .clash, ruleType == "URL-REGEX" {
            return nil
        }

        if target == .quanx {
            let mappedType: String
            switch ruleType {
            case "DOMAIN", "HOST": mappedType = "host"
            case "DOMAIN-SUFFIX", "HOST-SUFFIX": mappedType = "host-suffix"
            case "DOMAIN-KEYWORD", "HOST-KEYWORD": mappedType = "host-keyword"
            case "DOMAIN-WILDCARD", "HOST-WILDCARD": mappedType = "host-wildcard"
            case "IP-CIDR": mappedType = "ip-cidr"
            case "IP-CIDR6", "IP6-CIDR": mappedType = "ip6-cidr"
            case "GEOIP": mappedType = "geoip"
            case "IP-ASN": mappedType = "ip-asn"
            case "USER-AGENT": mappedType = "user-agent"
            default: return nil
            }
            // A QuanX filter resource may already carry its own policy as the
            // third field. The RuleScheme assignment (or filter_remote's
            // force-policy) owns the policy in Tower, so normalize to the
            // matcher and value before adding that policy. This also removes
            // the unsupported Surge-style `no-resolve` field.
            parts = [mappedType, parts[1], confName(policyName)]
        } else if ruleType == "GEOSITE" {
            // Mihomo and Stash both implement GEOSITE directly. The imported
            // subconverter dialect can therefore be preserved for the two
            // Clash targets, while clients without a documented equivalent
            // must continue dropping it instead of rejecting the profile.
            guard target.usesClashFormat else { return nil }
        } else if !Self.surgeFamilyRuleTypes.contains(ruleType) {
            // A future rule snapshot may introduce a type these clients cannot
            // parse. Dropping it keeps the rest of the configuration loadable
            // instead of shipping a line that fails at import time.
            return nil
        }

        if target == .quanx {
            // QuanX's DNS short-circuit is emitted once before `final`, not as
            // a per-rule option. `parts` is already complete here.
            return parts.joined(separator: ", ")
        }

        if hasTrailingNoResolve {
            parts.insert(policyName, at: parts.count - 1)
        } else {
            parts.append(policyName)
            let surgeIPRule = [.surge, .surgeMac].contains(target)
                && ["IP-CIDR", "IP-CIDR6", "IP6-CIDR", "IP-ASN"].contains(ruleType)
            if ruleType == "GEOIP" || surgeIPRule {
                // A GEOIP rule above later domain rules otherwise makes the
                // client resolve the domain locally just to decide whether it
                // matches — and the domains that reach it are the ones no rule
                // list covered. Every built-in preset already writes the flag
                // for all seven clients; an imported scheme must not route
                // differently on Stash than it does on Surge. Surge also
                // needs this for inline IP/ASN rules: imported service lists
                // can place their IP ranges before another list's domains.
                // Keep policy order while avoiding that premature DNS lookup.
                parts.append("no-resolve")
            }
        }
        return parts.joined(separator: ",")
    }

    private func configurablePolicies(_ preset: RulePreset) -> [RulePolicy] {
        preset.policies.filter { ![.direct, .reject, .select, .auto].contains($0) }
    }

    private func makeRegionGroups(
        nodes: [ProxyNode],
        countryCodes: [UUID: String]
    ) -> [RegionStrategyGroup] {
        let preferredCodes = Set(Self.regionDefinitions.map(\.code))
        var nodesByCode: [String: [String]] = [:]
        var otherNodeNames: [String] = []

        for node in nodes {
            // Same order the UI shows: the airport's own name first, the IP
            // database only for names that say nothing about where they are.
            let rawCode = NodeRegionResolver.countryCode(for: node) ?? countryCodes[node.id]
            let normalizedCode = rawCode?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            let countryCode = normalizedCode == "UK" ? "GB" : normalizedCode
            let nodeName = NodeRegionResolver.displayName(for: node)

            if let countryCode, preferredCodes.contains(countryCode) {
                nodesByCode[countryCode, default: []].append(nodeName)
            } else {
                otherNodeNames.append(nodeName)
            }
        }

        var groups = Self.regionDefinitions.compactMap { definition -> RegionStrategyGroup? in
            guard let names = nodesByCode[definition.code], !names.isEmpty else { return nil }
            return RegionStrategyGroup(
                name: definition.name,
                nodeNames: names.removingDuplicates()
            )
        }
        if !otherNodeNames.isEmpty {
            groups.append(
                RegionStrategyGroup(
                    name: Self.otherRegionsName,
                    nodeNames: otherNodeNames.removingDuplicates()
                )
            )
        }
        return groups
    }

    private func nestedPrimaryChoices(regionGroupNames: [String]) -> [String] {
        [Self.nestedAutoGroupName, Self.nestedManualGroupName]
            + regionGroupNames
            + [Self.directGroupName]
    }

    private func policyChoices(
        _ policy: RulePolicy,
        regionGroupNames: [String],
        reject: String
    ) -> [String] {
        let select = Self.nestedSelectGroupName
        let auto = Self.nestedAutoGroupName
        let manual = Self.nestedManualGroupName
        let translatedDirect = Self.directGroupName
        return switch policy {
        case .foreignAds:
            [reject, translatedDirect, select]
        case .domestic, .apple, .microsoft:
            [translatedDirect, select, manual] + regionGroupNames + [auto]
        default:
            [select, auto, manual] + regionGroupNames + [translatedDirect]
        }
    }

    private func clashPolicyName(_ policy: RulePolicy) -> String {
        policy.configurationName
    }

    private func surgePolicyName(_ policy: RulePolicy) -> String {
        policy.configurationName
    }

    private func quanXPolicyName(_ policy: RulePolicy) -> String {
        switch policy {
        case .direct: "direct"
        case .reject: "reject"
        default: policy.configurationName
        }
    }

    private func header(
        target: ClientTarget,
        embedsRemoteSubscriptions: Bool = false
    ) -> String {
        let credentialNotice = embedsRemoteSubscriptions
            ? "Subscription URLs are embedded for client-side updates."
            : "Subscription credentials never leave this device."
        return """
        # Generated locally by 塔台 for \(target.name)
        # Rules are selected and stored locally on this device.
        # \(credentialNotice)

        """
    }

    private func reservedProxyNames(for preset: RulePreset) -> Set<String> {
        Set(
            preset.policies.map(\.configurationName)
                + Self.regionDefinitions.map(\.name)
                + Self.regionDefinitions.map { "\($0.name) · 延迟优选" }
                + [
                    Self.manualGroupName,
                    Self.nestedSelectGroupName,
                    Self.nestedAutoGroupName,
                    Self.nestedManualGroupName,
                    Self.directGroupName,
                    Self.otherRegionsName,
                    "\(Self.otherRegionsName) · 延迟优选",
                    "DIRECT",
                    "REJECT",
                    "direct",
                    "reject"
                ]
        )
    }

    private func uniquedNames(
        _ nodes: [ProxyNode],
        reservedNames: Set<String>
    ) -> [ProxyNode] {
        var counts: [String: Int] = [:]
        return nodes.map { node in
            var copy = node
            // The capability checks compare transports case-insensitively;
            // the writers match exact names ("ws", "grpc"…). A stored "WS"
            // passed the first and was then written without its ws-opts.
            copy.transport = node.transport?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let displayName = NodeRegionResolver.displayName(for: node)
            var base = displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? node.endpoint : displayName
            if reservedNames.contains(base) {
                base += " · 节点"
            }
            let count = (counts[base] ?? 0) + 1
            counts[base] = count
            copy.name = count == 1 ? base : "\(base) · \(count)"
            return copy
        }
    }

    private func appendValue(
        _ value: String?,
        key: String,
        separator: String = "=",
        to values: inout [String]
    ) {
        guard let value, !value.isEmpty else { return }
        values.append("\(key)\(separator)\(confValue(value))")
    }

    /// A raw newline inside a double-quoted YAML scalar ends the value, so it is
    /// folded away before the quote and backslash escapes are applied.
    private func yaml(_ value: String) -> String {
        "\"\(Self.yamlEscaped(collapsingLineBreaks(value)))\""
    }

    /// Backslash and quote, then every character YAML does not allow raw in
    /// a double-quoted scalar: C0 controls, DEL and C1 controls as `\xNN`
    /// (YAML's printable set excludes them; go-yaml, so mihomo, refuses the
    /// file). Line breaks are folded by the caller. Tab is legal but escaped.
    static func yamlEscaped(_ value: String, keepingNewlines: Bool = false) -> String {
        var result = ""
        result.unicodeScalars.reserveCapacity(value.unicodeScalars.count)
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\\": result += "\\\\"
            case "\"": result += "\\\""
            case "\t": result += "\\t"
            case "\n" where keepingNewlines: result += "\\n"
            case _ where scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value):
                result += String(format: "\\x%02X", scalar.value)
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// A rule line as a YAML sequence item. Ordinary rules stay plain, so the
    /// file reads as before; one a plain scalar would cut or turn into a
    /// mapping (`Node #1` starts a comment, `A: B` makes a key) is quoted.
    /// mihomo 1.19.31 failed `- MATCH,A: B` with "cannot unmarshal !!map".
    private func yamlRule(_ line: String) -> String {
        let indicators = Set("-?:,[]{}#&*!|>'\"%@`")
        let needsQuotes = line.isEmpty
            || line.first.map { indicators.contains($0) || $0.isWhitespace } == true
            || line.last?.isWhitespace == true || line.hasSuffix(":")
            || line.contains(": ") || line.contains(" #") || line.contains(":\t") || line.contains("\t#")
            || line.unicodeScalars.contains {
                $0.value < 0x20 || (0x7F...0x9F).contains($0.value) || [0x2028, 0x2029, 0xFEFF].contains($0.value)
            }
        return needsQuotes ? yaml(line) : line
    }

    // Node names come from subscription remarks, which are untrusted text. A
    // newline would end the proxy line early and "#" or ";" would turn the rest
    // of it into a comment in the Surge, Loon and Quantumult X formats.
    /// sing-box `plugin_opts` is a SIP003 option string: a `;` inside a
    /// value (a WebSocket path like `/foo;bar`) must be backslash-escaped.
    private func sip003Value(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ";", with: "\\;")
    }

    private func confName(_ value: String) -> String {
        collapsingLineBreaks(value)
            .replacingOccurrences(of: "=", with: "-")
            .replacingOccurrences(of: ",", with: "，")
            .replacingOccurrences(of: "#", with: "＃")
            .replacingOccurrences(of: ";", with: "；")
            // `//` is Surge's third comment marker: a whole comment line at
            // the start, an inline comment after a space
            // (manual.nssurge.com/profile/format.md). "HK // Backup" cut the
            // proxy line and every policy group member list at " //".
            .replacingOccurrences(of: "//", with: "／／")
            // Square brackets open a section in every INI-style config. A node
            // called "[BETA-1] 🇭🇰 HongKong" started one mid-file and orphaned
            // every proxy after it — Shadowrocket showed the five nodes above
            // the line and silently dropped the other twenty-three.
            .replacingOccurrences(of: "[", with: "［")
            .replacingOccurrences(of: "]", with: "］")
            .trimmingCharacters(in: .whitespaces)
    }

    private func confValue(_ value: String) -> String {
        collapsingLineBreaks(value)
            .replacingOccurrences(of: ",", with: "%2C")
    }

    private func surgeQuoted(_ value: String) -> String {
        let escaped = collapsingLineBreaks(value)
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    /// Loon's positional credential fields are quoted in its documented node
    /// syntax. Escaping here also prevents commas inside credentials from
    /// becoming extra fields.
    /// Surge (policies/tls.html) and Loon (docs/Node) take several ALPN
    /// protocols as one comma-separated value in double quotes,
    /// `alpn="h2,http/1.1"`. `confValue` turned the comma into `%2C`,
    /// which both read as part of a single protocol name.
    private func appendQuotedALPN(_ node: ProxyNode, to values: inout [String]) {
        appendQuotedALPN(ALPNList.values(node.alpn), to: &values)
    }

    private func appendQuotedALPN(_ protocols: [String], to values: inout [String]) {
        guard !protocols.isEmpty else { return }
        values.append("alpn=" + (protocols.count == 1 ? confValue(protocols[0]) : loonQuoted(protocols.joined(separator: ","))))
    }

    private func loonQuoted(_ value: String) -> String { Self.loonQuoted(value) }

    static func loonQuoted(_ value: String) -> String {
        let escaped = collapsingLineBreaks(value)
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    private func collapsingLineBreaks(_ value: String) -> String {
        Self.collapsingLineBreaks(value)
    }

    /// YAML 1.1 readers also break lines at NEL, U+2028 and U+2029.
    static func collapsingLineBreaks(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\u{2028}", with: " ")
            .replacingOccurrences(of: "\u{2029}", with: " ")
            .replacingOccurrences(of: "\u{85}", with: " ")
    }
}

private struct RegionDefinition {
    let code: String
    let name: String
}

struct RegionStrategyGroup {
    let name: String
    let nodeNames: [String]

    var automaticName: String { "\(name) · 延迟优选" }
}

private extension Array where Element: Hashable {
    func removingDuplicates() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}

// MARK: - sing-box

/// sing-box speaks JSON, and Hiddify is a Flutter shell over hiddify-core,
/// which is sing-box — so one document serves both.
///
/// The tree is built as Foundation objects and handed to `JSONSerialization`
/// rather than assembled as text. Node names are airport-controlled and the
/// serialiser escapes them for us, which is the same reason `confName` and
/// `yaml()` exist for the other formats.
extension ConfigurationGenerator {
    struct SingBoxGroup {
        let tag: String
        let isAutomatic: Bool
        let members: [String]
    }

    func singBox(
        nodes: [ProxyNode],
        preset: RulePreset,
        regionGroups: [RegionStrategyGroup],
        target: ClientTarget
    ) -> String {
        let nodeTags = nodes.map { NodeRegionResolver.displayName(for: $0) }
        let regionGroupNames = regionGroups.map(\.name)

        var groups: [SingBoxGroup] = [
            .init(
                tag: RulePolicy.select.configurationName,
                isAutomatic: false,
                members: nestedPrimaryChoices(regionGroupNames: regionGroupNames)
            ),
            .init(tag: RulePolicy.auto.configurationName, isAutomatic: true, members: nodeTags),
            .init(
                tag: Self.manualGroupName,
                isAutomatic: false,
                members: nodeTags.isEmpty ? [Self.singBoxDirectTag] : nodeTags
            ),
            // The four aliases every policy group points at. Clash declares
            // them as hidden groups; sing-box has no hidden flag but still
            // needs them to exist, or it refuses to start on the dangling
            // reference that policyChoices hands out.
            .init(
                tag: Self.nestedSelectGroupName,
                isAutomatic: false,
                members: nestedPrimaryChoices(regionGroupNames: regionGroupNames)
            ),
            .init(tag: Self.nestedAutoGroupName, isAutomatic: true, members: nodeTags),
            .init(
                tag: Self.nestedManualGroupName,
                isAutomatic: false,
                members: nodeTags.isEmpty ? [Self.singBoxDirectTag] : nodeTags
            ),
            .init(tag: Self.directGroupName, isAutomatic: false, members: [Self.singBoxDirectTag])
        ]
        for policy in configurablePolicies(preset) where !Self.singBoxRejectingPolicies.contains(policy) {
            groups.append(.init(
                tag: policy.configurationName,
                isAutomatic: false,
                members: policyChoices(
                    policy,
                    regionGroupNames: regionGroupNames,
                    reject: Self.singBoxRejectTag
                )
            ))
        }
        for group in regionGroups {
            groups.append(.init(
                tag: group.name,
                isAutomatic: false,
                members: [group.automaticName] + group.nodeNames
            ))
            groups.append(.init(tag: group.automaticName, isAutomatic: true, members: group.nodeNames))
        }

        var outbounds: [[String: Any]] = groups.map { group in
            var outbound: [String: Any] = [
                "tag": group.tag,
                "type": group.isAutomatic ? "urltest" : "selector",
                // A group with nothing in it still has to resolve somewhere, or
                // sing-box refuses to start on a dangling reference.
                "outbounds": group.members.isEmpty ? [Self.singBoxDirectTag] : group.members
            ]
            if group.isAutomatic {
                outbound["url"] = "https://www.gstatic.com/generate_204"
                outbound["interval"] = "300s"
                outbound["tolerance"] = 50
            }
            return outbound
        }
        // Hiddify lists every outbound as a choice; without §hide§ the
        // ShadowTLS helper appeared there and failed its latency test.
        outbounds += singBoxNodeOutbounds(
            nodes.filter { $0.kind != .wireguard },
            reservedTags: Set(outbounds.compactMap { $0["tag"] as? String }),
            hideHelpers: target == .hiddify
        )
        outbounds.append(["tag": Self.singBoxDirectTag, "type": "direct"])

        var configuration: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "dns": singBoxDNS(
                remoteDetour: nodes.isEmpty ? nil : RulePolicy.select.configurationName
            ),
            "inbounds": [[
                "type": "tun",
                "tag": "tun-in",
                "address": ["172.19.0.1/30", "fdfe:dcba:9876::1/126"],
                "auto_route": true,
                "strict_route": true,
                "stack": "mixed"
            ]],
            "outbounds": outbounds,
            "route": [
                "rules": singBoxRoutePrelude() + singBoxRules(preset: preset),
                "final": preset.finalPolicy.configurationName,
                "default_domain_resolver": "local",
                "auto_detect_interface": true
            ],
            "experimental": [
                "cache_file": ["enabled": true, "store_fakeip": false]
            ]
        ]

        // Hiddify's legacy `wireguard` outbound is gone from its v5 core
        // (renamed `wireguard_legacy`, plain `wireguard` now fails to start);
        // every hiddify-core release since 4.0 reads endpoints instead.
        let endpoints = nodes.compactMap {
            singBoxWireGuardEndpoint($0) ?? (target == .singBox ? singBoxMASQUEEndpoint($0) : nil)
        }
        if !endpoints.isEmpty { configuration["endpoints"] = endpoints }

        if target == .singBox {
            SingBoxDNSPolicy.apply(to: &configuration, nodeTags: nodeTags,
                preferredProxy: RulePolicy.select.configurationName,
                domainRules: singBoxRules(preset: preset), protection: .standard, ipv6Enabled: false,
                chinaResolverHint: true)
            attachLocalRuleSets(to: &configuration)
        }

        guard let data = try? JSONSerialization.data(
            withJSONObject: configuration,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ), let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text + "\n"
    }

    static let singBoxDirectTag = "DIRECT"
    static let singBoxRejectTag = "REJECT"

    /// Current sing-box DNS schema (1.12+). Keeping it in one place prevents
    /// imported rule schemes from falling back to the removed legacy
    /// `address: https://...` server representation.
    ///
    /// The local resolver only bootstraps proxy server hostnames through
    /// `route.default_domain_resolver`. User DNS goes to the remote resolver
    /// through a real proxy outbound, otherwise a successful but polluted
    /// carrier answer can still send every connection to the wrong address.
    /// Adds the inline country and ASN rule sets that route or DNS rules
    /// refer to, once each, next to any remote rule sets.
    private func attachLocalRuleSets(to configuration: inout [String: Any]) {
        guard var route = configuration["route"] as? [String: Any] else { return }
        let definitions = RoutingRuleCapabilities.localRuleSetDefinitions(
            referencedIn: [route["rules"] ?? [], (configuration["dns"] as? [String: Any])?["rules"] ?? []]
        )
        guard !definitions.isEmpty else { return }
        route["rule_set"] = (route["rule_set"] as? [[String: Any]] ?? []) + definitions
        configuration["route"] = route
    }

    private func singBoxDNS(remoteDetour: String?) -> [String: Any] {
        var remote: [String: Any] = [
            "type": "https",
            "tag": "remote",
            "server": "1.1.1.1",
            "server_port": 443,
            "path": "/dns-query",
            "tls": ["enabled": true, "server_name": "cloudflare-dns.com"]
        ]
        if let remoteDetour, !remoteDetour.isEmpty {
            remote["detour"] = remoteDetour
        }

        return [
            "servers": [
                remote,
                [
                    "type": "https",
                    "tag": "local",
                    "server": "223.5.5.5",
                    "server_port": 443,
                    "path": "/dns-query",
                    "tls": ["enabled": true, "server_name": "dns.alidns.com"]
                ]
            ],
            // A direct-only document has no proxy path for remote DoH. Keep
            // that edge case usable instead of creating a dangling detour.
            "final": remoteDetour == nil ? "local" : "remote",
            "strategy": "prefer_ipv4",
            // Preserve DNS answer metadata so later TUN connections addressed
            // only by IP can still match the original domain rules.
            "reverse_mapping": true
        ]
    }

    /// Preserve imported DNS without making proxy hostname resolution depend
    /// on the proxy itself. Literal bootstrap addresses resolve the encrypted
    /// resolver host; the direct encrypted resolver then bootstraps the proxy.
    private func singBoxDNS(for scheme: RuleScheme, remoteDetour: String?) -> [String: Any] {
        guard scheme.networkSettings?.carriesDNSSettings == true else { return singBoxDNS(remoteDetour: remoteDetour) }
        var servers: [[String: Any]] = schemePlainDNS(scheme).enumerated().map { index, address in
            ["type": "udp", "tag": index == 0 ? "bootstrap" : "bootstrap-\(index + 1)", "server": address]
        }
        var localServers = schemeEncryptedDNS(scheme).compactMap { value in
            singBoxResolver(value, domainResolver: "bootstrap")
        }
        // Defend legacy snapshots containing invalid resolver URLs as well as
        // freshly validated settings. The bootstrap is still a literal address.
        if localServers.isEmpty {
            localServers = [["type": "https", "server": "223.5.5.5", "path": "/dns-query"]]
        }
        for index in localServers.indices { localServers[index]["tag"] = index == 0 ? "local" : "local-\(index + 1)" }
        servers += localServers
        if let remoteDetour {
            // Remote resolvers are the user's own list, not copies of the
            // domestic ones: a domestic resolver reached through the proxy
            // still answers blocked names with forged addresses.
            let remote = (scheme.networkSettings ?? .towerDefault).effectiveRemoteDNSServers
            var remoteServers = remote.compactMap { singBoxResolver($0, domainResolver: "local") }
            if remoteServers.isEmpty {
                remoteServers = RuleSchemeNetworkSettings.towerDefault.remoteDNSServers.compactMap {
                    singBoxResolver($0, domainResolver: "local")
                }
            }
            for index in remoteServers.indices {
                remoteServers[index]["tag"] = index == 0 ? "remote" : "remote-\(index + 1)"
                remoteServers[index]["detour"] = remoteDetour
            }
            servers += remoteServers
        }
        return [
            "servers": servers,
            "final": remoteDetour == nil ? "local" : "remote",
            "strategy": schemeIPv6(scheme) ? "prefer_ipv4" : "ipv4_only",
            "reverse_mapping": true
        ]
    }

    /// The user's first remote resolver that honours ECS, so the Chinese
    /// lookup goes where they asked. Without one, Google's DoH is used for
    /// this lookup only; the configured remote list still answers the rest.
    private func singBoxClientSubnetResolver(_ scheme: RuleScheme) -> [String: Any]? {
        let remote = (scheme.networkSettings ?? .towerDefault).effectiveRemoteDNSServers
        return remote.first(where: RuleSchemeNetworkSettings.supportsClientSubnet)
            .flatMap { singBoxResolver($0, domainResolver: "local") }
    }

    /// One encrypted resolver URL as a sing-box DNS server, without a tag.
    private func singBoxResolver(_ value: String, domainResolver: String) -> [String: Any]? {
        guard let url = URLComponents(string: value),
              let type = url.scheme?.lowercased(), ["https", "h3", "tls", "quic"].contains(type),
              let rawHost = url.host, !rawHost.isEmpty else { return nil }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        var server: [String: Any] = [
            "type": type,
            "server": host,
            "server_port": url.port ?? (["https", "h3"].contains(type) ? 443 : 853),
            "tls": ["enabled": true, "server_name": Self.singBoxResolverServerNames[host] ?? host]
        ]
        if RuleSchemeNetworkSettings.normalizedPlainDNSServer(host) == nil {
            server["domain_resolver"] = domainResolver
        }
        if ["https", "h3"].contains(type) {
            let path = url.percentEncodedPath.isEmpty ? "/dns-query" : url.percentEncodedPath
            server["path"] = path + (url.percentEncodedQuery.map { "?" + $0 } ?? "")
        }
        return server
    }

    /// Resolvers reached by address whose certificate is better matched by
    /// name. Tower wrote Google's DoH this way before the lists were split.
    private static let singBoxResolverServerNames = ["8.8.8.8": "dns.google", "8.8.4.4": "dns.google"]

    /// Non-final route actions must run before destination rules. Sniffing
    /// recovers HTTP Host/TLS SNI from TUN connections so domain rules can
    /// match; DNS traffic is then handed to the configured DNS module.
    private func singBoxRoutePrelude() -> [[String: Any]] {
        [
            ["action": "sniff"],
            [
                "type": "logical",
                "mode": "or",
                "rules": [
                    ["protocol": "dns"],
                    ["port": 53]
                ],
                "action": "hijack-dns"
            ]
        ]
    }

    /// Policies whose whole point is to drop traffic.
    ///
    /// The other clients express these as a group the user can flip between
    /// REJECT and DIRECT. sing-box cannot: from 1.11 rejection is a route
    /// action and there is no outbound for a selector to point at. So the
    /// rules carry `action: reject` directly and no group is emitted — which
    /// is what the group defaulted to anyway.
    static let singBoxRejectingPolicies: Set<RulePolicy> = [.reject, .foreignAds]

    /// Route rules, grouped by destination.
    ///
    /// sing-box takes arrays per rule, so every domain heading for the same
    /// policy collapses into one entry instead of one line each — an ACL4SSR
    /// snapshot is twenty thousand rules and the per-line form is unreadable
    /// and slow to parse.
    private func singBoxRules(preset: RulePreset) -> [[String: Any]] {
        var ordered: [String] = []
        var byPolicy: [String: [String: [String]]] = [:]

        for assignment in preset.assignments {
            let policyName = Self.singBoxRejectingPolicies.contains(assignment.policy)
                ? Self.singBoxRejectTag
                : assignment.policy.configurationName
            for rule in rules.lines(for: assignment) {
                let parts = rule.split(separator: ",", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                guard parts.count >= 2, let field = Self.singBoxRuleFields[parts[0].uppercased()] else {
                    continue
                }
                let value = parts[1]
                guard !value.isEmpty else { continue }
                if byPolicy[policyName] == nil {
                    byPolicy[policyName] = [:]
                    ordered.append(policyName)
                }
                byPolicy[policyName]?[field, default: []].append(value)
            }
        }

        var result: [[String: Any]] = []
        for policyName in ordered {
            guard let fields = byPolicy[policyName], !fields.isEmpty else { continue }
            var rule: [String: Any] = [:]
            for (field, values) in fields.sorted(by: { $0.key < $1.key }) {
                rule[field] = values.removingDuplicates()
            }
            // 1.11 deprecated the block outbound; rejection is a rule action now.
            if policyName == Self.singBoxRejectTag {
                rule["action"] = "reject"
            } else {
                rule["outbound"] = policyName
            }
            result.append(rule)
        }
        // The other clients write GEOIP,CN here, not the private ranges.
        if preset.includeGeoIPCN {
            let cidrs = IPCountryDatabase.cidrs(forCountry: "CN")
            if !cidrs.isEmpty { result.append(["ip_cidr": cidrs, "outbound": Self.singBoxDirectTag]) }
        }
        return result
    }

    /// `process_name` is deliberately absent. The App Store Apple client can
    /// only search processes in the standalone macOS and jailbroken iOS
    /// variants; emitting it makes every iPhone connection log Not implemented
    /// and, when grouped with destinations, prevents the whole rule matching.
    private static let singBoxRuleFields: [String: String] = [
        "DOMAIN": "domain",
        "DOMAIN-SUFFIX": "domain_suffix",
        "DOMAIN-KEYWORD": "domain_keyword",
        "IP-CIDR": "ip_cidr",
        "IP-CIDR6": "ip_cidr",
        "IP6-CIDR": "ip_cidr"
    ]
}

extension ConfigurationGenerator {
    /// WireGuard is an endpoint in current sing-box, but its tag remains a
    /// valid selector/route member. Hiddify retains its separate dialect.
    private func singBoxWireGuardEndpoint(_ node: ProxyNode) -> [String: Any]? {
        guard node.kind == .wireguard else { return nil }
        func prefix(_ value: String?, bits: Int) -> String? {
            guard let value, !value.isEmpty else { return nil }
            return value.contains("/") ? value : "\(value)/\(bits)"
        }
        var peer: [String: Any] = [
            "address": node.server,
            "port": node.port,
            "public_key": node.wireGuardPublicKey ?? "",
            "allowed_ips": csv(node.wireGuardAllowedIPs)
        ]
        if let value = node.wireGuardPreSharedKey, !value.isEmpty { peer["pre_shared_key"] = value }
        if let value = wireGuardReservedBytes(node), !value.isEmpty { peer["reserved"] = value }
        if let value = node.wireGuardPersistentKeepalive { peer["persistent_keepalive_interval"] = value }
        var endpoint: [String: Any] = [
            "type": "wireguard",
            "tag": NodeRegionResolver.displayName(for: node),
            "address": [prefix(node.wireGuardIPv4, bits: 32), prefix(node.wireGuardIPv6, bits: 128)].compactMap { $0 },
            "private_key": node.wireGuardPrivateKey ?? "",
            "peers": [peer]
        ]
        if let value = node.wireGuardMTU { endpoint["mtu"] = value }
        return endpoint
    }

    private func singBoxNodeOutbounds(_ nodes: [ProxyNode], reservedTags: Set<String>, hideHelpers: Bool = false) -> [[String: Any]] {
        var occupied = reservedTags.union(nodes.map { NodeRegionResolver.displayName(for: $0) })
        occupied.formUnion([Self.singBoxDirectTag, Self.singBoxRejectTag])
        var result = [[String: Any]]()
        for node in nodes {
            guard var outbound = singBoxOutbound(node) else { continue }
            if let shadowTLS = node.shadowTLS {
                var tag = (hideHelpers ? "§hide§" : "") + "tower-shadowtls-\(result.count)"
                while occupied.contains(tag) { tag += "-" }
                occupied.insert(tag)
                outbound["detour"] = tag
                outbound["network"] = "tcp"
                var tls: [String: Any] = ["enabled": true, "server_name": shadowTLS.host,
                                          "insecure": shadowTLS.skipCertificateVerification]
                if let fingerprint = Self.normalizedSingBoxUTLSFingerprint(node.fingerprint) {
                    tls["utls"] = ["enabled": true, "fingerprint": fingerprint]
                }
                result.append(["type": "shadowtls", "tag": tag, "server": node.server,
                               "server_port": node.port, "version": shadowTLS.version,
                               "password": shadowTLS.password, "tls": tls])
            }
            result.append(outbound)
        }
        return result
    }

    /// A protocol outbound; current WireGuard endpoints are emitted separately.
    func singBoxOutbound(_ node: ProxyNode) -> [String: Any]? {
        var outbound: [String: Any] = [
            "tag": NodeRegionResolver.displayName(for: node),
            "server": node.server,
            "server_port": node.port
        ]

        switch node.kind {
        case .shadowsocks:
            outbound["type"] = "shadowsocks"
            if node.udpRelayEnabled == false { outbound["network"] = "tcp" }
            outbound["method"] = node.cipher ?? "aes-256-gcm"
            outbound["password"] = node.password ?? ""
            if node.plugin == "v2ray-plugin" {
                outbound["plugin"] = "v2ray-plugin"
                var options = ["mode=websocket"]
                if let mux = node.pluginMux { options.append("mux=\(mux ? "1" : "0")") }
                if node.tls { options.append("tls") }
                if let host = node.hostHeader, !host.isEmpty { options.append("host=\(sip003Value(host))") }
                if let path = node.exportablePath { options.append("path=\(sip003Value(path))") }
                outbound["plugin_opts"] = options.joined(separator: ";")
            } else if let mode = simpleObfsMode(node) {
                outbound["plugin"] = "obfs-local"
                var options = ["obfs=\(mode)"]
                if let host = node.obfsParam, !host.isEmpty { options.append("obfs-host=\(sip003Value(host))") }
                outbound["plugin_opts"] = options.joined(separator: ";")
            }
        case .shadowsocksR:
            outbound["type"] = "shadowsocksr"
            outbound["method"] = node.cipher ?? "aes-256-cfb"
            outbound["password"] = node.password ?? ""
            outbound["protocol"] = node.protocolName ?? "origin"
            if let param = node.protocolParam { outbound["protocol_param"] = param }
            outbound["obfs"] = node.obfs ?? "plain"
            if let param = node.obfsParam { outbound["obfs_param"] = param }
        case .vmess:
            outbound["type"] = "vmess"
            outbound["uuid"] = node.exportableUUID ?? ""
            outbound["security"] = singBoxVMessSecurity(node)
            outbound["alter_id"] = 0
        case .vless:
            outbound["type"] = "vless"
            outbound["uuid"] = node.exportableUUID ?? ""
            if let flow = node.flow, !flow.isEmpty { outbound["flow"] = flow }
        case .trojan:
            outbound["type"] = "trojan"
            outbound["password"] = node.password ?? ""
        case .hysteria2:
            outbound["type"] = "hysteria2"
            outbound["password"] = node.password ?? ""
            if let obfs = hysteria2Obfs(node) {
                outbound["obfs"] = ["type": obfs.type, "password": obfs.password]
            }
            let hopping = portHoppingEntries(node)
            if !hopping.isEmpty {
                outbound["server_ports"] = hopping.map { entry in
                    entry.contains("-") ? entry.replacingOccurrences(of: "-", with: ":") : "\(entry):\(entry)"
                }
            }
        case .hysteria:
            outbound["type"] = "hysteria"
            outbound["auth_str"] = node.password ?? ""
            outbound["up_mbps"] = node.upMbps ?? 50
            outbound["down_mbps"] = node.downMbps ?? 100
            if let obfs = node.obfs, !obfs.isEmpty, obfs.lowercased() != "none" {
                outbound["obfs"] = obfs
            }
        case .tuic:
            outbound["type"] = "tuic"
            outbound["uuid"] = node.exportableUUID ?? ""
            outbound["password"] = node.password ?? ""
            if let value = node.congestionControl, !value.isEmpty {
                outbound["congestion_control"] = value
            }
            if let value = node.udpRelayMode, !value.isEmpty { outbound["udp_relay_mode"] = value }
        case .wireguard:
            // WireGuard is emitted in `endpoints` for both sing-box MT and Hiddify.
            return nil
        case .anytls:
            outbound["type"] = "anytls"
            outbound["password"] = node.password ?? ""
            if let value = node.idleSessionCheckInterval {
                outbound["idle_session_check_interval"] = "\(value)s"
            }
            if let value = node.idleSessionTimeout { outbound["idle_session_timeout"] = "\(value)s" }
            if let value = node.minIdleSession { outbound["min_idle_session"] = value }
        case .snell:
            outbound["type"] = "snell"
            outbound["psk"] = node.password ?? ""
            // The v5 wire protocol is v4-compatible except for QUIC, which
            // sing-box does not implement. Its schema therefore requires 4.
            outbound["version"] = 4
            if node.obfs?.lowercased() == "http" {
                outbound["obfs_mode"] = "http"
                if let host = node.obfsParam, !host.isEmpty { outbound["obfs_host"] = host }
            }
        case .socks5:
            outbound["type"] = "socks"
            outbound["version"] = "5"
            if let user = node.username, !user.isEmpty { outbound["username"] = user }
            if let password = node.password, !password.isEmpty { outbound["password"] = password }
        case .http:
            outbound["type"] = "http"
            if let user = node.username, !user.isEmpty { outbound["username"] = user }
            if let password = node.password, !password.isEmpty { outbound["password"] = password }
        case .ssh:
            let options = node.ssh ?? SSHOptions()
            outbound["type"] = "ssh"
            outbound["user"] = node.username ?? ""
            if let password = node.password, !password.isEmpty { outbound["password"] = password }
            if let key = options.privateKey, !key.isEmpty { outbound["private_key"] = key }
            if let passphrase = options.privateKeyPassphrase, !passphrase.isEmpty {
                outbound["private_key_passphrase"] = passphrase
            }
            if !options.hostKeys.isEmpty { outbound["host_key"] = options.hostKeys }
            if !options.hostKeyAlgorithms.isEmpty { outbound["host_key_algorithms"] = options.hostKeyAlgorithms }
        // Official sing-box has no TrustTunnel outbound (only Hiddify's fork).
        case .masque, .trustTunnel, .mieru, .unknown:
            return nil
        }

        if let tls = singBoxTLS(node) { outbound["tls"] = tls }
        if let transport = singBoxTransport(node) { outbound["transport"] = transport }
        return outbound
    }

    /// Trojan, Hysteria 2 and AnyTLS are TLS by definition, so they carry the
    /// block whether or not the node bothered to say `tls=1`.
    private func singBoxTLS(_ node: ProxyNode) -> [String: Any]? {
        // SIP003 plugin TLS belongs to the plugin itself. Emitting a second
        // outbound TLS block would turn a valid Shadowsocks + v2ray-plugin
        // node into a different (and invalid) protocol stack.
        guard ![ProxyKind.shadowsocks, .snell, .wireguard].contains(node.kind) else { return nil }
        let alwaysSecure: Set<ProxyKind> = [.trojan, .hysteria, .hysteria2, .tuic, .anytls]
        guard node.tls || node.usesReality || alwaysSecure.contains(node.kind) else { return nil }

        var tls: [String: Any] = [
            "enabled": true,
            "server_name": node.sni ?? node.hostHeader ?? node.server,
            "insecure": node.skipCertificateVerification
        ]
        let alpn = ALPNList.values(node.alpn)
        if !alpn.isEmpty {
            tls["alpn"] = alpn
        }
        if node.usesReality {
            var reality: [String: Any] = ["enabled": true, "public_key": node.realityPublicKey ?? ""]
            if let shortID = node.realityShortID, !shortID.isEmpty { reality["short_id"] = shortID }
            tls["reality"] = reality
            // REALITY needs a valid sing-box uTLS fingerprint; an unknown or
            // differently-cased name (e.g. `Chrome`, `chrome_133`) makes
            // sing-box reject the entire profile at load time.
            let fingerprint = Self.normalizedSingBoxUTLSFingerprint(node.fingerprint) ?? "chrome"
            tls["utls"] = ["enabled": true, "fingerprint": fingerprint]
        } else if let fingerprint = Self.normalizedSingBoxUTLSFingerprint(node.fingerprint) {
            // The client fingerprint was dropped for every non-Reality node,
            // so sing-box sent Go's own TLS ClientHello instead.
            tls["utls"] = ["enabled": true, "fingerprint": fingerprint]
        }
        return tls
    }

    /// sing-box's uTLS names (configuration/shared/tls, `utls.fingerprint`).
    private static let singBoxUTLSFingerprints: Set<String> = [
        "chrome", "firefox", "edge", "safari", "360", "qq", "ios", "android", "random", "randomized"
    ]

    private static func normalizedSingBoxUTLSFingerprint(_ raw: String?) -> String? {
        guard let candidate = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              singBoxUTLSFingerprints.contains(candidate) else { return nil }
        return candidate
    }

    private func singBoxTransport(_ node: ProxyNode) -> [String: Any]? {
        // Only these outbound schemas accept V2Ray transport. Shadowsocks
        // carries WebSocket/TLS through plugin_opts, never a second transport.
        guard [.vmess, .vless, .trojan].contains(node.kind) else { return nil }
        guard let transport = node.transport, !transport.isEmpty, transport != "tcp" else { return nil }
        switch transport {
        case "ws":
            var websocket: [String: Any] = ["type": "ws"]
            if let path = node.exportablePathWithoutEarlyData { websocket["path"] = path }
            if let earlyData = node.webSocketEarlyData {
                websocket["max_early_data"] = earlyData
                websocket["early_data_header_name"] = "Sec-WebSocket-Protocol"
            }
            if let host = node.exportableTransportHost { websocket["headers"] = ["Host": host] }
            return websocket
        case "grpc":
            var grpc: [String: Any] = ["type": "grpc"]
            if let service = node.path, !service.isEmpty {
                grpc["service_name"] = service.hasPrefix("/") ? String(service.dropFirst()) : service
            }
            return grpc
        case "h2", "http":
            var http: [String: Any] = ["type": "http"]
            if let path = node.exportablePath { http["path"] = path }
            if let host = node.hostHeader, !host.isEmpty { http["host"] = [host] }
            return http
        case "httpupgrade":
            var upgrade: [String: Any] = ["type": "httpupgrade"]
            if let path = node.exportablePath { upgrade["path"] = path }
            if let host = node.exportableTransportHost { upgrade["host"] = host }
            return upgrade
        default:
            return nil
        }
    }

    /// sing-box rejects `auto`; it wants a concrete cipher.
    private func singBoxVMessSecurity(_ node: ProxyNode) -> String {
        let accepted: Set<String> = [
            "auto", "none", "zero", "aes-128-gcm", "chacha20-poly1305", "aes-128-ctr"
        ]
        let cipher = node.cipher?.lowercased() ?? ""
        guard accepted.contains(cipher), cipher != "auto" else { return "auto" }
        return cipher
    }
}

extension ConfigurationGenerator {
    /// The imported-scheme path, reproducing the groups the source file
    /// declared instead of Tower's own policy layout — same contract as the
    /// other clients, expressed as sing-box selectors and urltests.
    func singBoxScheme(
        _ scheme: RuleScheme,
        groups: [ResolvedSchemeGroup],
        nodes: [ProxyNode],
        rulePlan: RuleSetEmissionPlanner.Plan,
        target: ClientTarget,
        dnsDomainRules: [[String: Any]] = []
    ) -> String {
        let finalGroup = rulePlan.finalGroupName ?? groups.first?.name ?? Self.singBoxDirectTag
        var outbounds: [[String: Any]] = groups.map { group in
            var outbound: [String: Any] = [
                "tag": group.name,
                "type": group.kind != .select ? "urltest" : "selector",
                "outbounds": group.members.isEmpty ? [Self.singBoxDirectTag] : group.members
            ]
            if group.kind != .select {
                outbound["url"] = group.testURL
                outbound["interval"] = "\(group.interval)s"
                outbound["tolerance"] = group.tolerance
            }
            for (key, value) in nativeOptions(group, target: target) {
                if ["true", "false"].contains(value) { outbound[key] = value == "true" }
                else { outbound[key] = value }
            }
            return outbound
        }
        // Hiddify lists every outbound as a choice; without §hide§ the
        // ShadowTLS helper appeared there and failed its latency test.
        outbounds += singBoxNodeOutbounds(
            nodes.filter { $0.kind != .wireguard },
            reservedTags: Set(outbounds.compactMap { $0["tag"] as? String }),
            hideHelpers: target == .hiddify
        )

        // A route-level `action: reject` is sufficient for direct blocking
        // rules, but selectors cannot reference an action. Imported schemes
        // commonly expose choices such as [REJECT, DIRECT], so provide the
        // concrete dependency only when the imported graph actually needs it.
        let needsRejectOutbound = groups.contains { group in
            group.members.contains { $0.uppercased() == Self.singBoxRejectTag }
        } || finalGroup.uppercased() == Self.singBoxRejectTag
        let alreadyDefinesReject = outbounds.contains {
            ($0["tag"] as? String)?.uppercased() == Self.singBoxRejectTag
        }
        if needsRejectOutbound && !alreadyDefinesReject {
            outbounds.append(["tag": Self.singBoxRejectTag, "type": "block"])
        }
        outbounds.append(["tag": Self.singBoxDirectTag, "type": "direct"])

        var rules: [[String: Any]] = []
        var pendingGroup: String?
        var pendingFields: [String: [String]] = [:]

        func rule(policyName: String, fields: [String: [String]]) -> [String: Any] {
            var rule: [String: Any] = [:]
            for (field, values) in fields.sorted(by: { $0.key < $1.key }) {
                rule[field] = values.removingDuplicates()
            }
            if policyName.uppercased() == "REJECT" {
                rule["action"] = "reject"
            } else {
                rule["outbound"] = policyName
            }
            return rule
        }

        func flushPending() {
            guard let group = pendingGroup, !pendingFields.isEmpty else { return }
            rules.append(rule(policyName: group, fields: pendingFields))
            pendingGroup = nil
            pendingFields = [:]
        }

        for entry in rulePlan.entries.flatMap(\.expandingInlineSet) {
            switch entry {
            case .inlineSet: break
            case .remote(let resource):
                flushPending()
                var remoteRule: [String: Any] = ["rule_set": [resource.identifier]]
                if resource.policyName.uppercased() == "REJECT" {
                    remoteRule["action"] = "reject"
                } else {
                    remoteRule["outbound"] = resource.policyName
                }
                rules.append(remoteRule)
            case .inline(let inline):
                let parts = inline.line.split(separator: ",", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                guard parts.count >= 2 else { continue }
                let optionParts = parts.dropFirst(2).filter { !$0.isEmpty }
                let hasSrc = optionParts.contains { RoutingRuleCapabilities.optionKey($0) == "src" }
                let optionsValidForFastPath = optionParts.allSatisfy {
                    let key = RoutingRuleCapabilities.optionKey($0)
                    return key == "no-resolve" || RoutingRuleCapabilities.ignorableOptions.contains(key)
                }
                let unquotedValue = RoutingRuleSyntax.unquote(parts[1])
                guard let field = Self.singBoxRuleFields[parts[0].uppercased()], !unquotedValue.isEmpty,
                      !hasSrc, optionsValidForFastPath else {
                    flushPending()
                    if var rule = RoutingRuleCapabilities.singBoxCondition(inline.line, localRuleSets: target == .singBox) {
                        if inline.policyName.uppercased() == "REJECT" { rule["action"] = "reject" }
                        else { rule["outbound"] = inline.policyName }
                        rules.append(rule)
                    }
                    continue
                }
                if pendingGroup != inline.policyName {
                    flushPending()
                    pendingGroup = inline.policyName
                }
                pendingFields[field, default: []].append(unquotedValue)
            }
        }
        flushPending()

        rules = singBoxRoutePrelude() + rules

        let remoteDetour = singBoxRemoteDNSDetour(
            finalGroup: finalGroup,
            groups: groups,
            nodes: nodes
        )
        let remoteRuleSets: [[String: Any]] = rulePlan.remoteResources.map { resource in
            let format = resource.format == .singBoxBinarySRS ? "binary" : "source"
            var ruleSet: [String: Any] = [
                "type": "remote",
                "tag": resource.identifier,
                "format": format,
                "url": resource.url.absoluteString,
                "update_interval": "1d"
            ]
            // Hiddify's sing-box 1.13 predates `http_client` (below); without a
            // detour the download goes DIRECT, which often fails in China.
            if target == .hiddify, let remoteDetour { ruleSet["download_detour"] = remoteDetour }
            return ruleSet
        } + (dnsDomainRules.isEmpty ? [] : rulePlan.remoteResources.compactMap { resource -> [String: Any]? in
            // Referenced only by the DNS rules built from the same plan.
            guard let url = resource.dnsDomainURL else { return nil }
            return ["type": "remote", "tag": Self.singBoxDNSRuleSetTag(resource.identifier),
                    "format": "binary", "url": url.absoluteString, "update_interval": "1d"]
        })
        var route: [String: Any] = [
            "rules": rules,
            "final": finalGroup,
            "default_domain_resolver": "local",
            "auto_detect_interface": true
        ]
        if !remoteRuleSets.isEmpty { route["rule_set"] = remoteRuleSets }

        var configuration: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "dns": singBoxDNS(for: scheme, remoteDetour: remoteDetour),
            "inbounds": [[
                "type": "tun",
                "tag": "tun-in",
                "address": schemeIPv6(scheme)
                    ? ["172.19.0.1/30", "fdfe:dcba:9876::1/126"] : ["172.19.0.1/30"],
                "auto_route": true,
                "strict_route": true,
                "stack": "mixed"
            ]],
            "outbounds": outbounds,
            "route": route,
            "experimental": ["cache_file": ["enabled": true, "store_fakeip": false]]
        ]

        // sing-box 1.14 deprecated the implicit downloader used by remote
        // rule sets. The standalone sing-box MT target is versioned with that
        // core, so give it an explicit Go HTTP client. Hiddify intentionally
        // keeps its older dialect until its embedded core is tested separately.
        if target == .singBox, !remoteRuleSets.isEmpty {
            let httpClientTag = "tower-rule-set"
            var httpClient: [String: Any] = [
                "tag": httpClientTag,
                "engine": "go",
                // Resolve before the detour: a SOCKS/HTTP peer may have no
                // working DNS during cold startup. Do not delegate rule host
                // resolution to that peer or the tunnel's system resolver.
                "domain_resolver": "local"
            ]
            if let remoteDetour { httpClient["detour"] = remoteDetour }
            configuration["http_clients"] = [httpClient]
            route["default_http_client"] = httpClientTag
            configuration["route"] = route
        }

        // Hiddify's legacy `wireguard` outbound is gone from its v5 core
        // (renamed `wireguard_legacy`, plain `wireguard` now fails to start);
        // every hiddify-core release since 4.0 reads endpoints instead.
        let endpoints = nodes.compactMap {
            singBoxWireGuardEndpoint($0) ?? (target == .singBox ? singBoxMASQUEEndpoint($0) : nil)
        }
        if !endpoints.isEmpty { configuration["endpoints"] = endpoints }

        if target == .singBox {
            SingBoxDNSPolicy.apply(to: &configuration,
                nodeTags: nodes.map { NodeRegionResolver.displayName(for: $0) },
                preferredProxy: remoteDetour, domainRules: dnsDomainRules,
                protection: schemeDNSProtectionMode(scheme),
                ipv6Enabled: scheme.networkSettings?.ipv6Enabled ?? false,
                chinaResolverHint: true,
                chinaResolver: singBoxClientSubnetResolver(scheme))
            attachLocalRuleSets(to: &configuration)
        }

        guard let data = try? JSONSerialization.data(
            withJSONObject: configuration,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ), let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text + "\n"
    }

    /// Imported schemes name their selectors themselves. Prefer the final
    /// selector because it represents the source scheme's default route, then
    /// fall back to a node-containing group or the first concrete node.
    static func singBoxDNSRuleSetTag(_ identifier: String) -> String { identifier + "-dns" }

    private func singBoxRemoteDNSDetour(
        finalGroup: String,
        groups: [ResolvedSchemeGroup],
        nodes: [ProxyNode]
    ) -> String? {
        let reserved = [Self.singBoxDirectTag, Self.singBoxRejectTag]
        if !reserved.contains(where: { $0.caseInsensitiveCompare(finalGroup) == .orderedSame }),
           let matched = groups.first(where: { $0.name == finalGroup }),
           nodes.isEmpty || !matched.nodeNames.isEmpty {
            return finalGroup
        }
        if let group = groups.first(where: { !$0.nodeNames.isEmpty }) {
            return group.name
        }
        return nodes.first.map { NodeRegionResolver.displayName(for: $0) }
    }
}

// MARK: - Egern

/// Egern's YAML nests by type: every proxy, policy group and rule is a
/// single-key mapping whose key names the kind, unlike Clash's flat `type:`.
///
///     proxies:
///       - shadowsocks:
///           name: HK 01
///     policy_groups:
///       - select:
///           name: 节点选择
///           policies: [...]
///     rules:
///       - domain_suffix:
///           match: google.com
///           policy: 节点选择
extension ConfigurationGenerator {
    static let egernDirect = "DIRECT"
    static let egernReject = "REJECT"

    func egern(
        nodes: [ProxyNode],
        inlineNodes: [ProxyNode],
        remoteSubscriptions: [RemoteSubscriptionEntry],
        preset: RulePreset,
        regionGroups: [RegionStrategyGroup]
    ) -> String {
        let nodeNames = inlineNodes.map { NodeRegionResolver.displayName(for: $0) }
        let remoteNodeNames = remoteNodeNameSet(nodes: nodes, subscriptions: remoteSubscriptions)
        let remoteURLs = remoteSubscriptions.map(\.urlString)
        let regionGroupNames = regionGroups.map(\.name)

        var output = header(
            target: .egern,
            embedsRemoteSubscriptions: !remoteSubscriptions.isEmpty
        )
        output += egernNetworkSection(ipv6: true, plainDNS: plainDNS(nil), encryptedDNS: encryptedDNS(nil))
        output += "\nproxies:\n"
        output += inlineNodes.isEmpty ? "  []\n" : inlineNodes.compactMap(egernProxy).joined()

        output += "\npolicy_groups:\n"
        output += egernSelect(
            name: RulePolicy.select.configurationName,
            policies: nestedPrimaryChoices(regionGroupNames: regionGroupNames)
        )
        output += egernAutoTest(
            name: RulePolicy.auto.configurationName,
            policies: nodeNames,
            urls: remoteURLs
        )
        output += egernSelect(
            name: Self.manualGroupName,
            policies: nodeNames.isEmpty && remoteURLs.isEmpty ? [Self.egernDirect] : nodeNames,
            urls: remoteURLs
        )
        // The four aliases every policy group points at, declared here the way
        // the other formats declare them.
        output += egernSelect(
            name: Self.nestedSelectGroupName,
            policies: nestedPrimaryChoices(regionGroupNames: regionGroupNames)
        )
        output += egernAutoTest(name: Self.nestedAutoGroupName, policies: nodeNames, urls: remoteURLs)
        output += egernSelect(
            name: Self.nestedManualGroupName,
            policies: nodeNames.isEmpty && remoteURLs.isEmpty ? [Self.egernDirect] : nodeNames,
            urls: remoteURLs
        )
        output += egernSelect(name: Self.directGroupName, policies: [Self.egernDirect])

        for policy in configurablePolicies(preset) {
            output += egernSelect(
                name: policy.configurationName,
                policies: policyChoices(
                    policy,
                    regionGroupNames: regionGroupNames,
                    reject: Self.egernReject
                )
            )
        }
        for group in regionGroups {
            let inlineNames = group.nodeNames.filter { !remoteNodeNames.contains($0) }
            let remoteNames = group.nodeNames.filter(remoteNodeNames.contains)
            let urls = remoteNames.isEmpty ? [] : remoteURLs
            let filter = exactNameFilter(remoteNames)
            output += egernSelect(
                name: group.name,
                policies: [group.automaticName] + inlineNames,
                urls: urls,
                filter: filter
            )
            output += egernAutoTest(
                name: group.automaticName,
                policies: inlineNames,
                urls: urls,
                filter: filter
            )
        }

        output += "\nrules:\n"
        for assignment in preset.assignments {
            let policyName = assignment.policy == .reject
                ? Self.egernReject
                : assignment.policy.configurationName
            for rule in rules.lines(for: assignment) {
                if let line = egernRule(rule, policy: policyName) { output += line }
            }
        }
        if preset.includeGeoIPCN {
            output += "  - geoip:\n      match: CN\n      no_resolve: true\n      policy: \(Self.egernDirect)\n"
        }
        output += "  - default:\n      policy: \(yaml(preset.finalPolicy.configurationName))\n"
        return output
    }

    func egernScheme(
        _ scheme: RuleScheme,
        groups: [ResolvedSchemeGroup],
        nodes: [ProxyNode],
        inlineNodes: [ProxyNode],
        remoteSubscriptions: [RemoteSubscriptionEntry],
        rulePlan: RuleSetEmissionPlanner.Plan
    ) -> String {
        let remoteNodeNames = remoteNodeNameSet(nodes: nodes, subscriptions: remoteSubscriptions)
        let remoteURLs = remoteSubscriptions.map(\.urlString)
        var output = schemeHeader(
            scheme,
            target: .egern,
            embedsRemoteSubscriptions: !remoteSubscriptions.isEmpty
        )
        output += egernNetworkSection(
            ipv6: schemeIPv6(scheme),
            plainDNS: schemePlainDNS(scheme),
            encryptedDNS: schemeEncryptedDNS(scheme)
        )
        output += "\nproxies:\n"
        output += inlineNodes.isEmpty ? "  []\n" : inlineNodes.compactMap(egernProxy).joined()

        output += "\npolicy_groups:\n"
        for group in groups {
            let remoteURLs = groupSubscriptions(group, from: remoteSubscriptions).map(\.urlString)
            let inlineMembers = group.members.filter { !remoteNodeNames.contains($0) || group.inlineNodeNames.contains($0) }
            let remoteSelection = remoteGroupSelection(
                for: group,
                remoteNodeNames: remoteNodeNames
            )
            let urls = remoteSelection.includesRemoteNodes ? remoteURLs : []
            switch group.kind {
            case .select:
                output += egernSelect(
                    name: group.name,
                    policies: inlineMembers,
                    urls: urls,
                    filter: remoteSelection.filter
                )
            case .urlTest, .smart, .fallback, .loadBalance:
                let type = group.kind == .urlTest ? "auto_test" : group.kind == .smart ? "smart" : group.kind == .fallback ? "fallback" : "load_balance"
                output += "  - \(type):\n      name: \(yaml(group.name))\n"
                output += egernGroupMembers(policies: inlineMembers, urls: urls, filter: remoteSelection.filter)
                if group.kind == .loadBalance {
                    output += "      algorithm: \(loadBalanceAlgorithm(group.algorithm, target: .egern) ?? "hash")\n"
                }
                if group.kind == .urlTest || group.kind == .fallback {
                    output += "      interval: \(group.interval)\n      latency_test_url: \(yaml(group.testURL))\n"
                }
                if group.kind == .urlTest { output += "      tolerance: \(group.tolerance)\n" }
                if group.kind == .smart, let priorities = orderedEgernPriorities(group.parameters) {
                    output += "      priorities:\n"
                    for (pattern, coefficient) in priorities {
                        output += "        \(yaml(pattern)): \(coefficient)\n"
                    }
                }
            case .conditional:
                if let rules = safeConditionalRules(group.parameters?["rules"]),
                   let fallback = group.parameters?["default_policy"] {
                    output += "  - conditional:\n      name: \(yaml(group.name))\n"
                    output += "      rules: \(rules)\n      default_policy: \(yaml(fallback))\n"
                }
            case .relay, .unsupported: break
            }
            appendNativeOptions(group, target: .egern, to: &output)
        }

        output += "\nrules:\n"
        let finalGroup = rulePlan.finalGroupName ?? groups.first?.name ?? Self.egernDirect
        for entry in rulePlan.entries.flatMap(\.expandingInlineSet) {
            switch entry {
            case .inlineSet: break
            case .remote(let resource):
                output += "  - rule_set:\n"
                output += "      match: \(yaml(resource.url.absoluteString))\n"
                output += "      policy: \(yaml(resource.policyName))\n"
                output += "      update_interval: 86400\n"
            case .inline(let rule):
                if let mapped = egernRule(rule.line, policy: rule.policyName) { output += mapped }
            }
        }
        output += "  - default:\n      policy: \(yaml(finalGroup))\n"
        return output
    }

    private func egernNetworkSection(ipv6: Bool, plainDNS: [String], encryptedDNS: [String]) -> String {
        var lines = ["", "ipv6: \(ipv6 ? "true" : "false")", "", "dns:"]
        if !plainDNS.isEmpty {
            lines.append("  bootstrap:")
            for server in plainDNS { lines.append("    - \(yaml(server))") }
        }
        if !encryptedDNS.isEmpty {
            lines.append("  upstreams:")
            lines.append("    default:")
            for server in encryptedDNS { lines.append("      - \(yaml(server))") }
            lines.append("  forward:")
            lines.append("    - domain_wildcard:")
            lines.append("        match: \"*\"")
            lines.append("        value: default")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private func egernSelect(
        name: String,
        policies: [String],
        urls: [String] = [],
        filter: String? = nil
    ) -> String {
        var block = "  - select:\n      name: \(yaml(name))\n"
        block += egernGroupMembers(policies: policies, urls: urls, filter: filter)
        return block
    }

    private func egernAutoTest(
        name: String,
        policies: [String],
        urls: [String] = [],
        filter: String? = nil,
        interval: Int = 600,
        tolerance: Int = 100
    ) -> String {
        var block = "  - auto_test:\n      name: \(yaml(name))\n"
        block += egernGroupMembers(policies: policies, urls: urls, filter: filter)
        return block + "      interval: \(interval)\n      tolerance: \(tolerance)\n      timeout: 5\n"
    }

    private func egernGroupMembers(
        policies: [String],
        urls: [String],
        filter: String?
    ) -> String {
        var output = ""
        let policies = policies.isEmpty && urls.isEmpty ? [Self.egernDirect] : policies
        if !policies.isEmpty {
            output += "      policies:\n"
            for policy in policies { output += "        - \(yaml(policy))\n" }
        }
        if !urls.isEmpty {
            output += "      urls:\n"
            for url in urls.removingDuplicates() { output += "        - \(yaml(url))\n" }
            output += "      update_interval: 86400\n"
            if let filter, !filter.isEmpty { output += "      filter: \(yaml(filter))\n" }
        }
        return output
    }

    /// One rule per entry: Egern's `match` takes a single value, so a rule list
    /// is one mapping each rather than an array per policy. Logical rules nest
    /// the same mappings under `match` (egernapp.com/docs/configuration/rules).
    private func egernRule(_ rule: String, policy: String) -> String? {
        guard let condition = RoutingRuleSyntax.condition(rule),
              let rendered = egernCondition(condition, indent: 6, topLevel: true) else { return nil }
        return "  - \(rendered.key):\n" + rendered.lines + "      policy: \(yaml(policy))\n"
    }

    /// The rule key and the lines under it, indented by `indent`.
    private func egernCondition(
        _ condition: RoutingRuleSyntax.Condition,
        indent: Int,
        topLevel: Bool = false
    ) -> (key: String, lines: String)? {
        let pad = String(repeating: " ", count: indent)
        // Egern has no source-address rules; dropping `src` would invert the rule.
        guard !condition.options.contains(where: { $0.lowercased() == "src" }) else { return nil }
        if let children = condition.children {
            let key = condition.type.lowercased()
            if key == "not" {
                // `not` takes one mapping, not a list.
                guard children.count == 1,
                      let child = egernCondition(children[0], indent: indent + 4) else { return nil }
                return (key, "\(pad)match:\n\(pad)  \(child.key):\n\(child.lines)")
            }
            var lines = "\(pad)match:\n"
            for child in children {
                guard let rendered = egernCondition(child, indent: indent + 6) else { return nil }
                lines += "\(pad)  - \(rendered.key):\n\(rendered.lines)"
            }
            return (key, lines)
        }

        var value = RoutingRuleSyntax.unquote(condition.value)
        let key: String
        switch condition.type {
        case "DOMAIN": key = "domain"
        case "DOMAIN-SUFFIX": key = "domain_suffix"
        case "DOMAIN-KEYWORD": key = "domain_keyword"
        case "DOMAIN-REGEX": key = "domain_regex"
        case "DOMAIN-WILDCARD": key = "domain_wildcard"
        // ip_cidr is IPv4 only; Egern spells IPv6 ranges ip_cidr6.
        case "IP-CIDR", "IP-CIDR6", "IP6-CIDR": key = value.contains(":") ? "ip_cidr6" : "ip_cidr"
        case "GEOIP": key = "geoip"
        case "IP-ASN": key = "asn"
        case "URL-REGEX": key = "url_regex"
        case "USER-AGENT": key = "user_agent"
        case "DEST-PORT", "DST-PORT":
            guard let ranges = RoutingRuleCapabilities.portRanges(value) else { return nil }
            key = "dest_port"
            value = ranges.joined(separator: ",")
        case "PROTOCOL", "NETWORK":
            guard ["tcp", "udp", "http", "https", "quic", "stun"].contains(value.lowercased()) else { return nil }
            key = "protocol"
            value = value.lowercased()
        default: return nil
        }
        var lines = "\(pad)match: \(yaml(value))\n"
        // Every IP rule skips resolution, matching the other clients
        // (CLAUDE.md #25: IP rules get `no-resolve` automatically). Egern
        // documents the flag for top-level IP rules only.
        if topLevel, ["geoip", "ip_cidr", "ip_cidr6", "asn"].contains(key) {
            lines += "\(pad)no_resolve: true\n"
        }
        return (key, lines)
    }

    /// One `- <type>:` entry with the snake_case keys Egern uses.
    /// Sub-Store's Egern producer (EGERN_SSR_*): Egern's SSR implements
    /// only stream ciphers and these protocol / obfs plugins. An empty
    /// protocol or obfs means `origin` / `plain`.
    static func egernSSRMethod(_ cipher: String?) -> String? {
        guard let cipher = cipher?.trimmingCharacters(in: .whitespaces).lowercased(), !cipher.isEmpty else { return nil }
        let method = cipher == "plain" ? "none" : cipher
        let methods: Set<String> = ["none", "dummy", "rc4-md5", "aes-128-cfb", "aes-192-cfb", "aes-256-cfb",
                                    "aes-128-ctr", "aes-192-ctr", "aes-256-ctr", "chacha20", "chacha20-ietf", "xchacha20"]
        return methods.contains(method) ? method : nil
    }

    static func egernAcceptsShadowsocksR(_ node: ProxyNode) -> Bool {
        let protocols: Set<String> = ["origin", "auth_sha1_v4", "auth_aes128_md5", "auth_aes128_sha1", "auth_chain_a", "auth_chain_b"]
        let obfs: Set<String> = ["plain", "http_simple", "http_post", "random_head", "tls1.2_ticket_auth", "tls1.2_ticket_fastauth"]
        func allowed(_ value: String?, _ set: Set<String>) -> Bool {
            guard let value = value?.trimmingCharacters(in: .whitespaces).lowercased(), !value.isEmpty else { return true }
            return set.contains(value)
        }
        return egernSSRMethod(node.cipher) != nil
            && allowed(node.protocolName, protocols)
            && allowed(node.obfs, obfs)
    }

    func egernProxy(_ source: ProxyNode) -> String? {
        let node = source.withTransportHostAsSNI
        var body: [String] = ["      name: \(yaml(NodeRegionResolver.displayName(for: node)))"]
        func endpoint() {
            body.append("      server: \(yaml(node.server))")
            body.append("      port: \(node.port)")
        }

        let type: String
        switch node.kind {
        case .shadowsocks:
            type = "shadowsocks"
            // Egern spells this one without the `-ietf` infix.
            let cipher = node.cipher ?? "aes-256-gcm"
            body.append("      method: \(yaml(cipher == "chacha20-ietf-poly1305" ? "chacha20-poly1305" : cipher))")
            body.append("      password: \(yaml(node.password ?? ""))")
            endpoint()
            if let shadowTLS = node.shadowTLS {
                body.append("      shadow_tls:")
                body.append("        password: \(yaml(shadowTLS.password))")
                body.append("        sni: \(yaml(shadowTLS.host))")
            }
            if let mode = simpleObfsMode(node) {
                body.append("      obfs: \(yaml(mode))")
                if let host = node.obfsParam, !host.isEmpty {
                    body.append("      obfs_host: \(yaml(host))")
                }
            }
        case .shadowsocksR:
            // Egern 2.21.0 added SSR; its docs list no fields yet, so this
            // follows Sub-Store's Egern producer (keys and value whitelists,
            // see `egernAcceptsShadowsocksR`).
            type = "shadowsocksr"
            endpoint()
            body.append("      method: \(yaml(Self.egernSSRMethod(node.cipher) ?? "none"))")
            body.append("      password: \(yaml(node.password ?? ""))")
            body.append("      protocol: \(yaml(node.protocolName?.lowercased() ?? "origin"))")
            if let value = node.protocolParam, !value.isEmpty { body.append("      protocol_param: \(yaml(value))") }
            body.append("      obfs: \(yaml(node.obfs?.lowercased() ?? "plain"))")
            if let value = node.obfsParam, !value.isEmpty { body.append("      obfs_param: \(yaml(value))") }
        case .trojan, .anytls:
            type = node.kind == .trojan ? "trojan" : "anytls"
            endpoint()
            body.append("      password: \(yaml(node.password ?? ""))")
            if let sni = node.sni, !sni.isEmpty { body.append("      sni: \(yaml(sni))") }
        case .hysteria2:
            // Egern names this one `auth`, not `password`, and treats it as
            // required: "missing field `auth`" rejects the whole profile.
            type = "hysteria2"
            endpoint()
            body.append("      auth: \(yaml(node.password ?? ""))")
            if let sni = node.sni, !sni.isEmpty { body.append("      sni: \(yaml(sni))") }
            let hopping = portHoppingEntries(node)
            if !hopping.isEmpty { body.append("      port_hopping: \(yaml(hopping.joined(separator: ",")))") }
        case .tuic:
            type = "tuic"
            endpoint()
            body.append("      uuid: \(yaml(node.exportableUUID ?? ""))")
            body.append("      password: \(yaml(node.password ?? ""))")
            if let sni = node.sni, !sni.isEmpty { body.append("      sni: \(yaml(sni))") }
            // Egern wants a list here even for the single value a URI carries.
            let alpn = ALPNList.values(node.alpn)
            body.append("      alpn: [\((alpn.isEmpty ? ["h3"] : alpn).map(yaml).joined(separator: ", "))]")
        case .wireguard:
            type = "wireguard"
            endpoint()
            body.append("      private_key: \(yaml(node.wireGuardPrivateKey ?? ""))")
            body.append("      peer_public_key: \(yaml(node.wireGuardPublicKey ?? ""))")
            if let value = wireGuardAddress(node.wireGuardIPv4) { body.append("      local_ipv4: \(yaml(value))") }
            if let value = wireGuardAddress(node.wireGuardIPv6) { body.append("      local_ipv6: \(yaml(value))") }
            if let value = node.wireGuardPreSharedKey, !value.isEmpty {
                body.append("      preshared_key: \(yaml(value))")
            }
            if let bytes = wireGuardReservedBytes(node), !bytes.isEmpty {
                body.append("      reserved: [\(bytes.map(String.init).joined(separator: ", "))]")
            }
            if !csv(node.wireGuardDNS).isEmpty { body.append("      dns_servers: \(yamlList(csv(node.wireGuardDNS)))") }
            if let value = node.wireGuardMTU { body.append("      mtu: \(value)") }
            if let value = node.wireGuardPersistentKeepalive { body.append("      keepalive: \(value)") }
        case .vmess:
            type = "vmess"
            endpoint()
            body.append("      user_id: \(yaml(node.exportableUUID ?? ""))")
            body.append("      security: \(yaml(egernVMessSecurity(node)))")
            body.append("      legacy: false")
        case .vless:
            type = "vless"
            endpoint()
            body.append("      user_id: \(yaml(node.exportableUUID ?? ""))")
            if let flow = node.flow, !flow.isEmpty { body.append("      flow: \(yaml(flow))") }
            if let encryption = node.vlessEncryption?.trimmingCharacters(in: .whitespacesAndNewlines) {
                body.append("      encryption: \(yaml(encryption))")
            }
        case .snell:
            type = "snell"
            endpoint()
            body.append("      psk: \(yaml(node.password ?? ""))")
            body.append("      version: \(node.version ?? 4)")
            if let mode = node.obfs?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               ["http", "tls"].contains(mode) {
                body.append("      obfs: \(yaml(mode))")
                if let host = node.obfsParam, !host.isEmpty {
                    body.append("      obfs_host: \(yaml(host))")
                }
            }
        case .socks5, .http:
            let secure = node.tls
            type = node.kind == .socks5 ? (secure ? "socks5_tls" : "socks5") : (secure ? "https" : "http")
            endpoint()
            if let user = node.username, !user.isEmpty { body.append("      username: \(yaml(user))") }
            if let password = node.password, !password.isEmpty {
                body.append("      password: \(yaml(password))")
            }
        case .ssh:
            type = "ssh"
            endpoint()
            body.append("      username: \(yaml(node.username ?? ""))")
            if let password = node.password, !password.isEmpty { body.append("      password: \(yaml(password))") }
            if let key = node.ssh?.privateKey, !key.isEmpty { body.append("      private_key: \(yamlMultiline(key))") }
            let hostKeys = node.ssh?.hostKeys ?? []
            if !hostKeys.isEmpty { body.append("      host_keys: \(yamlList(hostKeys))") }
        case .hysteria, .masque, .trustTunnel, .mieru, .unknown:
            // supports(_:) filters these out; this keeps the switch total.
            return nil
        }

        // Egern documents `udp_relay` on these proxy types only (not WireGuard,
        // HTTP(S), Hysteria 2, TUIC which uses `udp_relay_mode`, SSH, or Snell v1/v2).
        let egernSupportsUDPRelay: Bool = switch node.kind {
        case .shadowsocks, .shadowsocksR, .vmess, .vless, .trojan, .socks5, .anytls: true
        case .snell: (node.version ?? 4) >= 3
        default: false
        }
        if egernSupportsUDPRelay {
            body.append("      udp_relay: \([.shadowsocks, .shadowsocksR].contains(node.kind) ? node.udpRelayEnabled ?? true : true)")
        }
        if node.usesReality, ![.vmess, .vless].contains(node.kind) {
            body.append("      reality:")
            body.append("        public_key: \(yaml(node.realityPublicKey ?? ""))")
            if let shortID = node.realityShortID, !shortID.isEmpty {
                body.append("        short_id: \(yaml(shortID))")
            }
        }
        // Only TLS-speaking proxy types take root `skip_tls_verify` and
        // `fingerprint_sha256` (VMess/VLESS carry them under `transport`).
        let egernRootTLS: Bool = switch node.kind {
        case .trojan, .hysteria2, .tuic, .anytls: true
        case .http, .socks5: node.tls
        default: false
        }
        if egernRootTLS {
            body.append("      skip_tls_verify: \(node.skipCertificateVerification ? "true" : "false")")
            if let fingerprint = node.certificateFingerprint, !fingerprint.isEmpty {
                body.append("      fingerprint_sha256: \(yaml(fingerprint))")
            }
        }
        if [.http, .socks5].contains(node.kind), node.tls, let sni = node.sni {
            body.append("      sni: \(yaml(sni))")
        }
        if node.kind == .hysteria2 {
            if let obfs = hysteria2Obfs(node) {
                body.append("      obfs: \(yaml(obfs.type))")
                body.append("      obfs_password: \(yaml(obfs.password))")
            }
            if let bandwidth = node.upMbps { body.append("      bandwidth: \(bandwidth)") }
        }
        if node.kind == .tuic, let mode = node.udpRelayMode {
            body.append("      udp_relay_mode: \(yaml(mode))")
        }
        if let transport = egernTransport(node) { body.append(contentsOf: transport) }
        return "  - \(type):\n" + body.joined(separator: "\n") + "\n"
    }

    /// Websocket nests under `transport`, keyed `ws` or `wss` by whether the
    /// node negotiates TLS.
    private func egernTransport(_ node: ProxyNode) -> [String]? {
        if node.kind == .trojan, node.transport == "ws" {
            var lines = ["      websocket:", "        path: \(yaml(node.exportablePathWithoutEarlyData ?? "/"))"]
            if let host = node.exportableTransportHost { lines.append("        host: \(yaml(host))") }
            return lines
        }
        let transport = node.transport?.lowercased() ?? "tcp"
        // Egern 2.22.0 HTTPUpgrade, per Egern's own Sub-Store producer
        // (PR #690): Trojan takes a root `http_upgrade` (TLS stays on the
        // root fields); VMess / VLESS nest `http_upgrade` or, with TLS,
        // `http_upgrade_tls` under `transport`. `fast_open` is never written:
        // data sent before the 101 is lost when TLS ends at a reverse proxy.
        if transport == "httpupgrade" {
            func upgrade(_ indent: String) -> [String] {
                var lines = ["\(indent)path: \(yaml(node.exportablePathWithoutEarlyData ?? "/"))"]
                if let host = node.exportableTransportHost {
                    lines.append("\(indent)headers:")
                    lines.append("\(indent)  Host: \(yaml(host))")
                }
                return lines
            }
            if node.kind == .trojan { return ["      http_upgrade:"] + upgrade("        ") }
            guard [.vmess, .vless].contains(node.kind) else { return nil }
            var lines = ["      transport:", "        \(node.tls ? "http_upgrade_tls" : "http_upgrade"):"] + upgrade("          ")
            if node.tls {
                if let sni = node.sni, !sni.isEmpty { lines.append("          sni: \(yaml(sni))") }
                lines.append("          skip_tls_verify: \(node.skipCertificateVerification ? "true" : "false")")
                if let fingerprint = node.certificateFingerprint { lines.append("          fingerprint_sha256: \(yaml(fingerprint))") }
            }
            return lines
        }
        guard [.vmess, .vless].contains(node.kind) else { return nil }
        if transport == "xhttp" { return egernXHTTPTransport(node) }
        if transport == "tcp" && !node.tls && !node.usesReality { return nil }
        var lines = ["      transport:"]
        switch transport {
        case "tcp":
            lines.append("        tls:")
            if let sni = node.sni { lines.append("          sni: \(yaml(sni))") }
            if node.usesReality {
                lines.append("          reality:")
                lines.append("            public_key: \(yaml(node.realityPublicKey ?? ""))")
                if let shortID = node.realityShortID { lines.append("            short_id: \(yaml(shortID))") }
            }
        case "ws":
            lines.append("        \(node.tls ? "wss" : "ws"):")
            if let path = node.exportablePathWithoutEarlyData { lines.append("          path: \(yaml(path))") }
            if let host = node.exportableTransportHost {
                lines.append("          headers:")
                lines.append("            Host: \(yaml(host))")
            }
            if node.tls, let sni = node.sni, !sni.isEmpty { lines.append("          sni: \(yaml(sni))") }
        case "http":
            lines.append("        http1:")
            lines.append("          path: \(yaml(node.exportablePath ?? "/"))")
            if let host = node.hostHeader, !host.isEmpty {
                lines.append("          headers:")
                lines.append("            Host: \(yaml(host))")
            }
        case "h2":
            lines.append("        http2:")
            lines.append("          path: \(yaml(node.exportablePath ?? "/"))")
            if let host = node.hostHeader, !host.isEmpty {
                lines.append("          headers:")
                lines.append("            Host: \(yaml(host))")
            }
            if let sni = node.sni, !sni.isEmpty { lines.append("          sni: \(yaml(sni))") }
        case "grpc":
            lines.append("        grpc:")
            if let service = node.path, !service.isEmpty {
                lines.append("          service_name: \(yaml(service.hasPrefix("/") ? String(service.dropFirst()) : service))")
            }
            if let sni = node.sni, !sni.isEmpty { lines.append("          sni: \(yaml(sni))") }
            if node.usesReality {
                lines.append("          reality:")
                lines.append("            public_key: \(yaml(node.realityPublicKey ?? ""))")
                if let shortID = node.realityShortID { lines.append("            short_id: \(yaml(shortID))") }
            }
        default:
            return nil
        }
        if node.tls || node.usesReality {
            lines.append("          skip_tls_verify: \(node.skipCertificateVerification ? "true" : "false")")
            if let fingerprint = node.certificateFingerprint { lines.append("          fingerprint_sha256: \(yaml(fingerprint))") }
        }
        return lines
    }

    /// Whether Egern 2.22.0's `transport.xhttp` can carry this node, and the
    /// `alpn` to write (nil: Egern's default — HTTP/2 under TLS or REALITY,
    /// HTTP/1.1 in plain text). Follows Egern's own Sub-Store producer
    /// (PR #690), which mirrors Xray's decideHTTPVersion: a single
    /// `http/1.1` or `h2`, or `h3` over ordinary TLS, picks the version.
    /// Egern runs only `packet-up` over HTTP/1.1, so `stream-up` /
    /// `stream-one` without a chosen version go h2c (an Xray server accepts
    /// both in plain text) and are skipped when HTTP/1.1 was asked for.
    static func egernXHTTP(_ node: ProxyNode) -> (alpn: String?, mode: String?)? {
        guard [.vmess, .vless].contains(node.kind) else { return nil }
        let mode = node.transportMode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let modeValue = (mode?.isEmpty ?? true) ? nil : mode
        if let modeValue, !["auto", "packet-up", "stream-up", "stream-one"].contains(modeValue) { return nil }
        if node.usesReality, (node.realityPublicKey ?? "").trimmingCharacters(in: .whitespaces).isEmpty { return nil }
        let secured = node.tls || node.usesReality
        let list = ALPNList.values(node.alpn).map { $0.lowercased() }
        var alpn: String?
        if list.count == 1 {
            switch list[0] {
            case "h3": alpn = node.tls && !node.usesReality ? "h3" : nil
            case "h2", "http/1.1": alpn = list[0]
            default: alpn = nil
            }
        }
        let version = node.usesReality ? "h2"
            : secured ? (["http/1.1", "h3"].contains(alpn ?? "") ? alpn! : "h2")
            : (alpn == "h2" ? "h2" : "http/1.1")
        if ["stream-up", "stream-one"].contains(modeValue ?? ""), version == "http/1.1" {
            if alpn == "http/1.1" { return nil }
            alpn = "h2"
        }
        return (alpn, modeValue)
    }

    /// Egern 2.22.0 XHTTP. `tls` is always written: Egern's XHTTP defaults
    /// to TLS, so plain text must say `tls: false`. The certificate
    /// fingerprint applies to ordinary TLS only.
    private func egernXHTTPTransport(_ node: ProxyNode) -> [String]? {
        guard let plan = Self.egernXHTTP(node) else { return nil }
        let secured = node.tls || node.usesReality
        var lines = ["      transport:", "        xhttp:"]
        if let path = node.exportablePath, !path.isEmpty { lines.append("          path: \(yaml(path))") }
        if let host = node.hostHeader, !host.isEmpty { lines.append("          host: \(yaml(host))") }
        if let mode = plan.mode { lines.append("          mode: \(yaml(mode))") }
        lines.append("          tls: \(secured ? "true" : "false")")
        if secured, let sni = node.sni, !sni.isEmpty { lines.append("          sni: \(yaml(sni))") }
        if node.usesReality {
            lines.append("          reality:")
            lines.append("            public_key: \(yaml(node.realityPublicKey ?? ""))")
            if let shortID = node.realityShortID, !shortID.isEmpty { lines.append("            short_id: \(yaml(shortID))") }
        }
        if let alpn = plan.alpn { lines.append("          alpn: \(yaml(alpn))") }
        if secured {
            lines.append("          skip_tls_verify: \(node.skipCertificateVerification ? "true" : "false")")
            if !node.usesReality, let fingerprint = node.certificateFingerprint {
                lines.append("          fingerprint_sha256: \(yaml(fingerprint))")
            }
        }
        return lines
    }

    private func egernVMessSecurity(_ node: ProxyNode) -> String {
        let cipher = node.cipher?.lowercased() ?? "auto"
        if cipher == "chacha20-ietf-poly1305" { return "chacha20-poly1305" }
        let accepted: Set<String> = ["auto", "none", "aes-128-gcm", "chacha20-poly1305"]
        return accepted.contains(cipher) ? cipher : "auto"
    }
}

fileprivate extension ProxyNode {
    var isGRPCTransport: Bool { transport?.lowercased() == "grpc" }
}
