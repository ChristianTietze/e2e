import Foundation

/// `e2e usage`; it does not load the config, so it works without a project, a worker or a valid config.
struct UsageCommand {
    let project: ProjectDirectory

    func run() throws {
        let guidance = Bundle.module.resourceURL!.appendingPathComponent("Usage.md")
        let projectConfig = project.hasProjectFile ? project.named(ProjectDirectory.projectFile) : "none; `e2e init` creates it"
        print("e2e \(Version.current)\nproject config: \(projectConfig)\n")
        print(try String(contentsOf: guidance, encoding: .utf8), terminator: "")
    }
}
