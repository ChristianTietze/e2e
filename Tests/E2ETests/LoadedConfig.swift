@testable import e2e

/// The config `ConfigLoader` resolves for builder@vm.local syncing `/host/project` to `/worker/project`, with `overrides` applied and relative paths against `/work`.
func loadedConfig(_ overrides: [String: String] = [:]) throws -> E2EConfig {
    let keys = [
        "E2E_SSH_HOST": "vm.local",
        "E2E_SSH_USER": "builder",
        "E2E_HOST_ROOT": "/host/project",
        "E2E_WORKER_ROOT": "/worker/project",
        "E2E_WORKER_OUT": "/worker/project/out",
        "E2E_HOST_OUT": "/host/out",
    ]
    return try ConfigLoader.load(from: keys.merging(overrides) { _, override in override }, workingDirectory: "/work")
}

/// `loadedConfig` as a run takes it.
func loadedRunConfig(_ overrides: [String: String] = [:]) throws -> RunConfig {
    try RunConfig(loadedConfig(overrides))
}

extension ConfigLoader {
    /// The config `environment` alone resolves to.
    static func load(from environment: [String: String], workingDirectory: String = "/work") throws -> E2EConfig {
        try load(ConfigSources(project: ProjectDirectory(containing: workingDirectory), environment: environment))
    }

    /// The config that the env file at `envFilePath` and `environment` resolve to.
    static func load(from environment: [String: String], envFilePath: String, workingDirectory: String) throws -> E2EConfig {
        try load(ConfigSources.read(environment: environment, envFilePath: envFilePath, workingDirectory: workingDirectory))
    }
}

/// `line` as one word in single quotes, the way printed commands show it.
func singleQuoted(_ line: String) -> String {
    "'" + line.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}
