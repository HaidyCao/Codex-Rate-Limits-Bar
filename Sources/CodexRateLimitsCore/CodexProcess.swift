import Foundation

enum CodexProcess {
    private static var packageVariants: [(package: String, triple: String)] {
        #if arch(x86_64)
        return [
            ("@openai/codex-darwin-x64", "x86_64-apple-darwin"),
            ("@openai/codex-darwin-arm64", "aarch64-apple-darwin"),
        ]
        #else
        return [
            ("@openai/codex-darwin-arm64", "aarch64-apple-darwin"),
            ("@openai/codex-darwin-x64", "x86_64-apple-darwin"),
        ]
        #endif
    }

    static func nativeCodexCandidates(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        globalPackageRoots: [URL] = [
            URL(fileURLWithPath: "/opt/homebrew/lib/node_modules/@openai/codex"),
            URL(fileURLWithPath: "/usr/local/lib/node_modules/@openai/codex"),
        ]
    ) -> [String] {
        var roots = orderedNvmNodeVersions(home: home).map {
            $0.appendingPathComponent("lib")
                .appendingPathComponent("node_modules")
                .appendingPathComponent("@openai")
                .appendingPathComponent("codex")
        }
        roots.append(contentsOf: globalPackageRoots)

        return roots.flatMap { root in
            packageVariants.map { variant in
                root.appendingPathComponent("node_modules")
                    .appendingPathComponent(variant.package)
                    .appendingPathComponent("vendor")
                    .appendingPathComponent(variant.triple)
                    .appendingPathComponent("bin")
                    .appendingPathComponent("codex")
                    .path
            }
        }
    }

    static func orderedNvmNodeVersions(home: URL) -> [URL] {
        let nvmRoot = home.appendingPathComponent(".nvm")
        let nvmVersions = nvmRoot
            .appendingPathComponent("versions")
            .appendingPathComponent("node")
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: nvmVersions,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var sorted = entries.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != false
        }.map(CodexPaths.canonical).sorted { lhs, rhs in
            compareNodeVersionNames(lhs.lastPathComponent, rhs.lastPathComponent)
        }

        if let defaultTarget = resolveNvmAlias("default", nvmRoot: nvmRoot),
           let index = matchingVersionIndex(for: defaultTarget, in: sorted) {
            let preferred = sorted.remove(at: index)
            sorted.insert(preferred, at: 0)
        }
        return sorted
    }

    private static func resolveNvmAlias(_ name: String, nvmRoot: URL, depth: Int = 0) -> String? {
        guard depth < 8 else { return nil }
        let parts = name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        var aliasURL = nvmRoot.appendingPathComponent("alias")
        for part in parts { aliasURL.appendPathComponent(part) }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: aliasURL.path, isDirectory: &isDirectory),
              !isDirectory.boolValue,
              let raw = try? String(contentsOf: aliasURL, encoding: .utf8)
        else {
            return nil
        }
        let target = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return nil }
        if target == "node" || target == "stable" { return nil }
        return resolveNvmAlias(target, nvmRoot: nvmRoot, depth: depth + 1) ?? target
    }

    private static func matchingVersionIndex(for spec: String, in versions: [URL]) -> Int? {
        let normalizedSpec = stripLeadingV(spec)
        guard !normalizedSpec.isEmpty else { return nil }
        if let exact = versions.firstIndex(where: { stripLeadingV($0.lastPathComponent) == normalizedSpec }) {
            return exact
        }
        return versions.firstIndex {
            let candidate = stripLeadingV($0.lastPathComponent)
            return candidate.hasPrefix(normalizedSpec + ".")
        }
    }

    private static func compareNodeVersionNames(_ lhs: String, _ rhs: String) -> Bool {
        let left = parseNodeVersion(lhs)
        let right = parseNodeVersion(rhs)
        switch (left, right) {
        case let (a?, b?):
            let count = max(a.components.count, b.components.count)
            for index in 0..<count {
                let av = index < a.components.count ? a.components[index] : 0
                let bv = index < b.components.count ? b.components[index] : 0
                if av != bv { return av > bv }
            }
            if a.isStable != b.isStable { return a.isStable }
            return lhs > rhs
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        case (nil, nil):
            return lhs > rhs
        }
    }

    private static func parseNodeVersion(_ name: String) -> (components: [Int], isStable: Bool)? {
        let stripped = stripLeadingV(name)
        guard !stripped.isEmpty else { return nil }
        let split = stripped.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let parts = split[0].split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        var numbers: [Int] = []
        numbers.reserveCapacity(parts.count)
        for part in parts {
            guard !part.isEmpty, part.allSatisfy(\.isASCII), let value = Int(part), value >= 0 else { return nil }
            numbers.append(value)
        }
        return (numbers, split.count == 1)
    }

    private static func stripLeadingV(_ value: String) -> String {
        if value.first == "v" || value.first == "V" {
            return String(value.dropFirst())
        }
        return value
    }

    static func managedEnvironment(for executable: String) -> [String: String] {
        let marker = "/node_modules/@openai/codex/node_modules/"
        guard let range = executable.range(of: marker) else {
            return [:]
        }
        let packageRoot = String(executable[..<range.lowerBound]) + "/node_modules/@openai/codex"
        return [
            "CODEX_MANAGED_BY_NPM": "1",
            "CODEX_MANAGED_PACKAGE_ROOT": packageRoot,
        ]
    }

    static func commandSpec(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        systemCandidates: [String] = [
            "/Applications/Codex.app/Contents/Resources/codex",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
        ],
        globalPackageRoots: [URL] = [
            URL(fileURLWithPath: "/opt/homebrew/lib/node_modules/@openai/codex"),
            URL(fileURLWithPath: "/usr/local/lib/node_modules/@openai/codex"),
        ]
    ) -> (executable: String, arguments: [String]) {
        let candidates = ([environment["CODEX_BIN"]].compactMap { $0 }
            + nativeCodexCandidates(home: home, globalPackageRoots: globalPackageRoots)
            + systemCandidates).filter { !$0.isEmpty }
        for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate) {
            return (candidate, [])
        }
        return ("/usr/bin/env", ["codex"])
    }

    static func environment(codexExecutable: String) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["NO_COLOR"] = "1"
        let path = [
            "/Applications/Codex.app/Contents/Resources",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            env["PATH"] ?? "",
        ].joined(separator: ":")
        env["PATH"] = path
        env.merge(managedEnvironment(for: codexExecutable)) { _, new in new }
        return env
    }

}
