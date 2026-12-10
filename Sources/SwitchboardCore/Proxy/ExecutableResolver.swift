import Foundation

/// Resolves executable paths safely without spawning a shell (`/bin/sh -c`).
/// Auto-discovers trusted developer toolchain directories (sdkman, nvm, volta, bun, uv, cargo, go, pyenv, mise)
/// so Dock-launched Switchboard finds `java`, `node`, `npx`, `uv`, `cargo`, `go`, and `docker` automatically.
public enum ExecutableResolver {
    private static let systemFallbackPaths = [
        "/opt/homebrew/bin",
        "/opt/homebrew/opt/openjdk/bin",
        "/usr/local/bin",
        "/usr/local/go/bin",
        "/usr/local/share/dotnet",
        "/Applications/Docker.app/Contents/Resources/bin",
        "/usr/bin",
        "/bin",
    ]

    public static func developerToolchainSearchPaths(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [String] {
        let home = homeDirectory.path
        var candidates: [String] = [
            "\(home)/.sdkman/candidates/java/current/bin",
            "\(home)/.local/bin",
            "\(home)/.volta/bin",
            "\(home)/.bun/bin",
            "\(home)/.deno/bin",
            "\(home)/.cargo/bin",
            "\(home)/go/bin",
            "\(home)/.pyenv/shims",
            "\(home)/.local/share/mise/shims",
        ]

        let nvmDir = homeDirectory.appendingPathComponent(".nvm/versions/node", isDirectory: true)
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: nvmDir.path), !versions.isEmpty {
            let sorted = versions.sorted { $0.localizedStandardCompare($1) == .orderedDescending }
            if let newest = sorted.first {
                candidates.insert("\(nvmDir.path)/\(newest)/bin", at: 1)
            }
        }

        candidates.append(contentsOf: systemFallbackPaths)
        var seen = Set<String>()
        return candidates.filter { dir in
            guard dir.hasPrefix("/"), !seen.contains(dir) else { return false }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else {
                return false
            }
            seen.insert(dir)
            return true
        }
    }

    public static func isValidExecutable(atPath path: String) -> Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else {
            return false
        }
        return fm.isExecutableFile(atPath: path)
    }

    public static func resolve(
        _ command: String,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        let expanded = (command as NSString).expandingTildeInPath
        if expanded.contains("/") {
            return isValidExecutable(atPath: expanded) ? URL(fileURLWithPath: expanded) : nil
        }

        let pathEnv = environment["PATH"] ?? ""
        let searchDirs = pathEnv.split(separator: ":").map(String.init) + developerToolchainSearchPaths()
        for dir in searchDirs where dir.hasPrefix("/") {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent(command)
            if isValidExecutable(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    /// Constructs a minimal, allowlisted base environment so unrelated host secrets
    /// (e.g., AWS keys) and dangerous `DYLD_*` loader variables are not leaked to probed servers.
    public static func sanitizedBaseEnvironment(
        from hostEnv: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        let allowedKeys = ["PATH", "HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "LC_ALL", "SHELL", "JAVA_HOME"]
        var safe: [String: String] = [:]
        for key in allowedKeys {
            if let value = hostEnv[key] {
                safe[key] = value
            }
        }
        let existingPathParts = (safe["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
            .filter { $0.hasPrefix("/") }
        var combined: [String] = []
        var seen = Set<String>()
        for dir in existingPathParts + developerToolchainSearchPaths() where !seen.contains(dir) {
            seen.insert(dir)
            combined.append(dir)
        }
        safe["PATH"] = combined.joined(separator: ":")
        return safe
    }
}
