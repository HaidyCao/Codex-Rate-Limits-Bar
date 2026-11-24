import Foundation
import XCTest
@testable import CodexRateLimitsCore

final class CodexProcessTests: XCTestCase {
    private func makeTempHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("CodexProcessTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return CodexPaths.canonical(home)
    }

    private func installNvmCodex(home: URL, nodeVersion: String) throws -> URL {
        let versionDir = home.appendingPathComponent(".nvm/versions/node/\(nodeVersion)")
        try FileManager.default.createDirectory(at: versionDir, withIntermediateDirectories: true)
        #if arch(x86_64)
        let variant = ("@openai/codex-darwin-x64", "x86_64-apple-darwin")
        #else
        let variant = ("@openai/codex-darwin-arm64", "aarch64-apple-darwin")
        #endif
        let binary = versionDir
            .appendingPathComponent("lib/node_modules/@openai/codex/node_modules")
            .appendingPathComponent(variant.0)
            .appendingPathComponent("vendor")
            .appendingPathComponent(variant.1)
            .appendingPathComponent("bin/codex")
        try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        return binary
    }

    private func writeAlias(home: URL, name: String, value: String) throws {
        let url = home.appendingPathComponent(".nvm/alias/\(name)")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("\(value)\n".utf8).write(to: url)
    }

    func testOrdersNvmVersionsBySemanticVersionDescending() throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        _ = try installNvmCodex(home: home, nodeVersion: "v20.19.0")
        _ = try installNvmCodex(home: home, nodeVersion: "v22.2.0")
        let newest = try installNvmCodex(home: home, nodeVersion: "v22.14.0")
        _ = try installNvmCodex(home: home, nodeVersion: "v22.14.0-rc.1")
        _ = try installNvmCodex(home: home, nodeVersion: "v18.20.4")

        let ordered = CodexProcess.orderedNvmNodeVersions(home: home).map(\.lastPathComponent)
        XCTAssertEqual(ordered, ["v22.14.0", "v22.14.0-rc.1", "v22.2.0", "v20.19.0", "v18.20.4"])

        let spec = CodexProcess.commandSpec(environment: [:], home: home, systemCandidates: [], globalPackageRoots: [])
        XCTAssertEqual(spec.executable, newest.path)
        XCTAssertEqual(spec.arguments, [])
    }

    func testPrefersResolvedNvmDefaultAliasIncludingChainedLtsAndFallsBackWhenMissingCodex() throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let v20 = try installNvmCodex(home: home, nodeVersion: "v20.19.0")
        let v22 = try installNvmCodex(home: home, nodeVersion: "v22.14.0")
        let v24WithoutCodex = home.appendingPathComponent(".nvm/versions/node/v24.0.0")
        try FileManager.default.createDirectory(at: v24WithoutCodex, withIntermediateDirectories: true)

        // Chained alias: default -> lts/* -> lts/iron -> 20 (matches v20.19.0, not v2.x).
        try writeAlias(home: home, name: "default", value: "lts/*")
        try writeAlias(home: home, name: "lts/*", value: "lts/iron")
        try writeAlias(home: home, name: "lts/iron", value: "20")

        let preferred = CodexProcess.commandSpec(environment: [:], home: home, systemCandidates: [], globalPackageRoots: [])
        XCTAssertEqual(preferred.executable, v20.path)
        XCTAssertEqual(CodexProcess.managedEnvironment(for: v20.path)["CODEX_MANAGED_BY_NPM"], "1")

        // When default points to a Node version without @openai/codex, fall back to the highest version that has it.
        try writeAlias(home: home, name: "default", value: "v24.0.0")
        let fallback = CodexProcess.commandSpec(environment: [:], home: home, systemCandidates: [], globalPackageRoots: [])
        XCTAssertEqual(fallback.executable, v22.path)

        // Cyclic alias must terminate safely and still select the newest semantic version.
        try writeAlias(home: home, name: "default", value: "loop")
        try writeAlias(home: home, name: "loop", value: "default")
        let cyclic = CodexProcess.commandSpec(environment: [:], home: home, systemCandidates: [], globalPackageRoots: [])
        XCTAssertEqual(cyclic.executable, v22.path)
    }

    func testCodexBinOverrideTakesPrecedenceOverNvm() throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        _ = try installNvmCodex(home: home, nodeVersion: "v22.14.0")
        let overrideBin = home.appendingPathComponent("custom-codex")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: overrideBin)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: overrideBin.path)

        let spec = CodexProcess.commandSpec(
            environment: ["CODEX_BIN": overrideBin.path],
            home: home,
            systemCandidates: [],
            globalPackageRoots: []
        )
        XCTAssertEqual(spec.executable, overrideBin.path)
        XCTAssertEqual(spec.arguments, [])
    }
}
