import Testing
@testable import e2e

@Suite("Config Loader")
struct ConfigLoaderSuite {
    @Test
    func `loads required keys from env`() throws {
        let config = try ConfigLoader.load(from: [
            "E2E_SSH_HOST": "vm.local",
            "E2E_SSH_USER": "runner",
            "E2E_HOST_ROOT": "/host",
            "E2E_GUEST_ROOT": "/guest",
            "E2E_GUEST_OUT": "/guest/out",
            "E2E_HOST_OUT": "/host/out"
        ])

        #expect(config.sshHost == "vm.local")
        #expect(config.sshUser == "runner")
        #expect(config.hostRoot == "/host")
        #expect(config.guestRoot == "/guest")
        #expect(config.guestOut == "/guest/out")
        #expect(config.hostOut == "/host/out")
    }

    @Test
    func `applies documented defaults for optional values`() throws {
        let config = try ConfigLoader.load(from: [
            "E2E_SSH_HOST": "vm.local",
            "E2E_SSH_USER": "runner",
            "E2E_HOST_ROOT": "/host",
            "E2E_GUEST_ROOT": "/guest",
            "E2E_GUEST_OUT": "/guest/out",
            "E2E_HOST_OUT": "/host/out"
        ])

        #expect(config.sshPort == 22)
        #expect(config.sshOpts == "-o BatchMode=yes -o StrictHostKeyChecking=accept-new")
        #expect(config.rsyncOpts == "-az --delete --mkpath")
        #expect(config.rsyncExcludes == "")
        #expect(config.clearGuestOut == true)
        #expect(config.timeoutSSH == 5)
        #expect(config.logDir == "./.e2e-logs")
        #expect(config.saveLog == false)
        #expect(config.printCommand == false)
    }

    @Test
    func `env overrides dotenv values`() throws {
        let config = try ConfigLoader.load(
            from: [
                "E2E_SSH_HOST": "env-vm.local",
                "E2E_SSH_USER": "env-runner",
                "E2E_HOST_ROOT": "/env-host",
                "E2E_GUEST_ROOT": "/env-guest",
                "E2E_GUEST_OUT": "/env-guest/out",
                "E2E_HOST_OUT": "/env-host/out",
                "E2E_TIMEOUT_SSH": "12"
            ],
            dotenv: [
                "E2E_SSH_HOST": "file-vm.local",
                "E2E_SSH_USER": "file-runner",
                "E2E_HOST_ROOT": "/file-host",
                "E2E_GUEST_ROOT": "/file-guest",
                "E2E_GUEST_OUT": "/file-guest/out",
                "E2E_HOST_OUT": "/file-host/out",
                "E2E_TIMEOUT_SSH": "8"
            ]
        )

        #expect(config.sshHost == "env-vm.local")
        #expect(config.timeoutSSH == 12)
    }

    @Test
    func `uses dotenv for missing env keys`() throws {
        let config = try ConfigLoader.load(
            from: [
                "E2E_SSH_HOST": "env-vm.local",
                "E2E_SSH_USER": "env-runner"
            ],
            dotenv: [
                "E2E_HOST_ROOT": "/file-host",
                "E2E_GUEST_ROOT": "/file-guest",
                "E2E_GUEST_OUT": "/file-guest/out",
                "E2E_HOST_OUT": "/file-host/out"
            ]
        )

        #expect(config.hostRoot == "/file-host")
        #expect(config.guestRoot == "/file-guest")
        #expect(config.guestOut == "/file-guest/out")
        #expect(config.hostOut == "/file-host/out")
    }

    @Test
    func `ignores unknown keys`() throws {
        let config = try ConfigLoader.load(from: [
            "E2E_SSH_HOST": "vm.local",
            "E2E_SSH_USER": "runner",
            "E2E_HOST_ROOT": "/host",
            "E2E_GUEST_ROOT": "/guest",
            "E2E_GUEST_OUT": "/guest/out",
            "E2E_HOST_OUT": "/host/out",
            "E2E_UNKNOWN": "ignored"
        ])

        #expect(config.sshHost == "vm.local")
    }

    @Test
    func `throws for missing required keys`() {
        #expect(throws: ConfigLoaderError.self) {
            _ = try ConfigLoader.load(from: [
                "E2E_SSH_HOST": "vm.local"
            ])
        }
    }

    @Test
    func `throws for malformed integer values`() {
        #expect(throws: ConfigLoaderError.self) {
            _ = try ConfigLoader.load(from: [
                "E2E_SSH_HOST": "vm.local",
                "E2E_SSH_USER": "runner",
                "E2E_HOST_ROOT": "/host",
                "E2E_GUEST_ROOT": "/guest",
                "E2E_GUEST_OUT": "/guest/out",
                "E2E_HOST_OUT": "/host/out",
                "E2E_TIMEOUT_SSH": "not-int"
            ])
        }
    }

    @Test
    func `throws for malformed boolean values`() {
        #expect(throws: ConfigLoaderError.self) {
            _ = try ConfigLoader.load(from: [
                "E2E_SSH_HOST": "vm.local",
                "E2E_SSH_USER": "runner",
                "E2E_HOST_ROOT": "/host",
                "E2E_GUEST_ROOT": "/guest",
                "E2E_GUEST_OUT": "/guest/out",
                "E2E_HOST_OUT": "/host/out",
                "E2E_PRINT_COMMAND": "truthy"
            ])
        }
    }
}
