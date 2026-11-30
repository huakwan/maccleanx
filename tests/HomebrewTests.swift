import Foundation

struct HomebrewTests {
    static func runAll() async throws {
        let tests: [(String, () async throws -> Void)] = [
            ("Homebrew validates package and tap names against malformed or flag-like input", { testValidation() }),
            ("Homebrew parses version, outdated JSON, doctor output, cleanup preview, and taps JSON", { testParsers() }),
            ("Homebrew parses catalog JSON, includes custom installed packages, and filters accurately", { try testCatalogAndFiltering() }),
            ("HomebrewService routes commands, environment flags, and missing-brew fallback cleanly", { try await testServiceRouting() })
        ]

        for (name, test) in tests {
            try await test()
            print("PASS \(name)")
        }
    }

    private static func testValidation() {
        expectEqual(validateHomebrewPackageName("jq"), "jq")
        expectEqual(validateHomebrewPackageName("  anomalyco/tap/opencode@2  "), "anomalyco/tap/opencode@2")
        expectEqual(validateHomebrewPackageName("python+tk_1.2"), "python+tk_1.2")

        expectEqual(validateHomebrewPackageName(""), nil)
        expectEqual(validateHomebrewPackageName("   "), nil)
        expectEqual(validateHomebrewPackageName("--cask"), nil)
        expectEqual(validateHomebrewPackageName("-rf"), nil)
        expectEqual(validateHomebrewPackageName("../evil"), nil)
        expectEqual(validateHomebrewPackageName("jq;rm"), nil)

        expectEqual(validateHomebrewTapName("homebrew/cask-fonts"), "homebrew/cask-fonts")
        expectEqual(validateHomebrewTapName("  anomalyco/tap  "), "anomalyco/tap")
        expectEqual(validateHomebrewTapName("user_1/repo.brew"), "user_1/repo.brew")

        expectEqual(validateHomebrewTapName(""), nil)
        expectEqual(validateHomebrewTapName("single"), nil)
        expectEqual(validateHomebrewTapName("a/b/c"), nil)
        expectEqual(validateHomebrewTapName("-flag/repo"), nil)
        expectEqual(validateHomebrewTapName("user/-flag"), nil)
        expectEqual(validateHomebrewTapName(".hidden/repo"), nil)
        expectEqual(validateHomebrewTapName("user/repo name"), nil)
    }

    private static func testParsers() {
        expectEqual(HomebrewService.parseVersion("Homebrew 7.0.17\nHomebrew/homebrew-core"), "7.0.17")
        expectEqual(HomebrewService.parseVersion("4.4.12"), "4.4.12")
        expectEqual(HomebrewService.parseVersion(""), "")

        expect(isNewerHomebrewVersion("7.0.18", than: "7.0.17"))
        expect(!isNewerHomebrewVersion("7.0.17", than: "7.0.17"))
        expect(!isNewerHomebrewVersion("7.0.16", than: "7.0.17"))
        expect(isNewerHomebrewVersion("7.1.0", than: "7.0.99"))
        expect(isNewerHomebrewVersion("v7.0.18", than: "7.0.17-dirty"))
        expect(!isNewerHomebrewVersion("7.0.17", than: "7.0.17-5-g1234"))
        expect(!isNewerHomebrewVersion("invalid", than: "7.0.17"))

        expect(!HomebrewEnvironment(executablePath: "/opt/homebrew/bin/brew", version: "7.0.17", prefix: "/opt/homebrew").hasNewerVersion)
        expect(!HomebrewEnvironment(executablePath: "/opt/homebrew/bin/brew", version: "7.0.17", prefix: "/opt/homebrew", latestVersion: "7.0.17").hasNewerVersion)
        expect(!HomebrewEnvironment(executablePath: "/opt/homebrew/bin/brew", version: "7.0.17", prefix: "/opt/homebrew", latestVersion: "7.0.16").hasNewerVersion)
        expect(HomebrewEnvironment(executablePath: "/opt/homebrew/bin/brew", version: "7.0.17", prefix: "/opt/homebrew", latestVersion: "7.0.18").hasNewerVersion)

        expectEqual(HomebrewService.parseLatestReleaseTag(Data(#"{"tag_name":"v7.0.18"}"#.utf8)), "7.0.18")
        expectEqual(HomebrewService.parseLatestReleaseTag(Data(#"{"tag_name":"7.0.18"}"#.utf8)), "7.0.18")
        expectEqual(HomebrewService.parseLatestReleaseTag(Data()), nil)

        let outdatedJSON = """
        {
          "formulae": [
            {
              "name": "awscli",
              "installed_versions": ["2.42.6"],
              "current_version": "2.42.7",
              "pinned": false
            },
            {
              "name": "node",
              "installed_versions": ["20.0.0"],
              "current_version": "22.1.0",
              "pinned": true
            }
          ],
          "casks": [
            {
              "name": "raycast",
              "installed_versions": "1.80.0",
              "current_version": "1.81.0"
            }
          ]
        }
        """
        let outdated = HomebrewService.parseOutdatedJSON(Data(outdatedJSON.utf8))
        expectEqual(outdated.count, 3)
        expectEqual(outdated[0].name, "awscli")
        expectEqual(outdated[0].kind, .formula)
        expectEqual(outdated[0].installedVersion, "2.42.6")
        expectEqual(outdated[0].currentVersion, "2.42.7")
        expect(!outdated[0].isPinned)
        expectEqual(outdated[1].name, "node")
        expect(outdated[1].isPinned)
        expectEqual(outdated[2].name, "raycast")
        expectEqual(outdated[2].kind, .cask)
        expectEqual(outdated[2].installedVersion, "1.80.0")

        let healthyDoctor = HomebrewService.parseDoctorOutput(
            stdout: "Your system is ready to brew.\n",
            stderr: "",
            exitCode: 0
        )
        expect(healthyDoctor.isHealthy)
        expect(healthyDoctor.warnings.isEmpty)

        let warningDoctor = HomebrewService.parseDoctorOutput(
            stdout: "",
            stderr: """
            Please note that these warnings are just used to help the Homebrew maintainers.

            Warning: Some directories in the Caskroom do not have valid metadata.
            The following cask cannot be upgraded as-is:
              /opt/homebrew/Caskroom/git-credential-manager-core

            To fix this, run:
              brew reinstall --cask --force git-credential-manager-core

            Warning: Some installed formulae are deprecated or disabled.
            You should find replacements for the following formulae:

              node@22
            """,
            exitCode: 1
        )
        expect(!warningDoctor.isHealthy)
        expectEqual(warningDoctor.warnings.count, 2)
        expect(warningDoctor.warnings[0].contains("Caskroom"))
        expect(warningDoctor.warnings[0].contains("To fix this, run:"))
        expect(warningDoctor.warnings[0].contains("brew reinstall --cask --force git-credential-manager-core"))
        expect(warningDoctor.warnings[1].contains("node@22"))

        let cleanupOutput = """
        Would remove: /opt/homebrew/Library/Homebrew/vendor/portable-ruby/4.0.3 (1,704 files, 34.6MB)
        Would remove (empty directory): /opt/homebrew/lib/gio
        ==> This operation would free approximately 276.9MB of disk space.
        """
        let preview = HomebrewService.parseCleanupPreview(cleanupOutput)
        expectEqual(preview.itemCount, 2)
        expectEqual(preview.estimatedReclaimable, "276.9MB")
        expectEqual(preview.entries.count, 2)

        let tapsJSON = """
        [
          {
            "name": "anomalyco/tap",
            "user": "anomalyco",
            "repo": "tap",
            "path": "/opt/homebrew/Library/Taps/anomalyco/homebrew-tap",
            "remote": "https://github.com/anomalyco/homebrew-tap",
            "official": false,
            "formula_names": ["anomalyco/tap/opencode"],
            "cask_tokens": ["anomalyco/tap/hex", "anomalyco/tap/spaceman"]
          },
          {
            "name": "homebrew/core",
            "user": "homebrew",
            "repo": "core",
            "path": "/opt/homebrew/Library/Taps/homebrew/homebrew-core",
            "official": true,
            "formula_names": ["jq"],
            "cask_tokens": []
          }
        ]
        """
        let taps = HomebrewService.parseTapsJSON(Data(tapsJSON.utf8))
        expectEqual(taps.count, 2)
        expectEqual(taps[0].name, "homebrew/core")
        expect(taps[0].isOfficial)
        expectEqual(taps[1].name, "anomalyco/tap")
        expectEqual(taps[1].formulaCount, 1)
        expectEqual(taps[1].caskCount, 2)
        expectEqual(taps[1].totalPackages, 3)
        expectEqual(taps[1].remoteURL, "https://github.com/anomalyco/homebrew-tap")
    }

    private static func testCatalogAndFiltering() throws {
        let formulaJSON = """
        [
          {
            "name": "jq",
            "desc": "Lightweight and flexible command-line JSON processor",
            "homepage": "https://jqlang.github.io/jq/",
            "tap": "homebrew/core",
            "versions": { "stable": "1.8.2" },
            "deprecated": false
          },
          {
            "name": "jq-helper",
            "desc": "Helper for JSON queries",
            "homepage": "https://example.com/jq-helper",
            "tap": "homebrew/core",
            "versions": { "stable": "0.2.0" },
            "deprecated": true
          }
        ]
        """
        let caskJSON = """
        [
          {
            "token": "raycast",
            "name": ["Raycast"],
            "desc": "Control your tools with a few keystrokes",
            "homepage": "https://raycast.com/",
            "tap": "homebrew/cask",
            "version": "1.81.0",
            "deprecated": false
          }
        ]
        """

        let packages = try HomebrewService.parseCatalog(
            formulaData: Data(formulaJSON.utf8),
            caskData: Data(caskJSON.utf8),
            installedFormulae: ["jq", "anomalyco/tap/opencode"],
            installedCasks: ["raycast"]
        )

        expectEqual(packages.count, 4)

        let installedOnly = filterHomebrewPackages(packages, query: "", filter: .installed)
        expectEqual(Set(installedOnly.map(\.name)), Set(["jq", "anomalyco/tap/opencode", "raycast"]))

        let casksOnly = filterHomebrewPackages(packages, query: "", filter: .casks)
        expectEqual(casksOnly.map(\.name), ["raycast"])

        let queryMatches = filterHomebrewPackages(packages, query: "jq", filter: .all)
        expectEqual(queryMatches.map(\.name), ["jq", "jq-helper"])

        let customTapItem = packages.first { $0.name == "anomalyco/tap/opencode" }
        expectEqual(customTapItem?.tap, "anomalyco/tap")
        expectEqual(customTapItem?.displayName, "opencode")

        let taps = [
            HomebrewTap(
                name: "anomalyco/tap",
                user: "anomalyco",
                repo: "tap",
                path: "/opt/homebrew/Library/Taps/anomalyco/homebrew-tap",
                remoteURL: nil,
                isOfficial: false,
                formulaCount: 1,
                caskCount: 0,
                formulaNames: ["anomalyco/tap/opencode"],
                caskTokens: []
            ),
            HomebrewTap(
                name: "homebrew/core",
                user: "homebrew",
                repo: "core",
                path: "/opt/homebrew/Library/Taps/homebrew/homebrew-core",
                remoteURL: nil,
                isOfficial: true,
                formulaCount: 1,
                caskCount: 0,
                formulaNames: ["jq"],
                caskTokens: []
            )
        ]
        expectEqual(filterHomebrewTaps(taps, query: "opencode").map(\.name), ["anomalyco/tap"])
        expectEqual(filterHomebrewTaps(taps, query: "").map(\.name), ["homebrew/core", "anomalyco/tap"])
    }

    private static func testServiceRouting() async throws {
        let missingService = HomebrewService(
            candidatePaths: ["/missing/brew"],
            isExecutable: { _ in false }
        )
        expectEqual(missingService.detectExecutablePath(), nil)
        expectEqual(missingService.loadStatus(), .missing)
        let missingResult = missingService.updateBrew()
        expectEqual(missingResult.exitCode, 127)

        let recorder = CallRecorder()
        let service = HomebrewService(
            candidatePaths: ["/opt/homebrew/bin/brew"],
            isExecutable: { $0 == "/opt/homebrew/bin/brew" },
            runner: { executable, arguments, environment in
                recorder.record(executable: executable, arguments: arguments, environment: environment)
                let joined = arguments.joined(separator: " ")
                switch joined {
                case "--version":
                    return HomebrewCommandResult(command: "brew --version", exitCode: 0, stdout: "Homebrew 7.0.17\n", stderr: "")
                case "--prefix":
                    return HomebrewCommandResult(command: "brew --prefix", exitCode: 0, stdout: "/opt/homebrew\n", stderr: "")
                case "list --formula -1":
                    return HomebrewCommandResult(command: "brew list --formula -1", exitCode: 0, stdout: "jq\nawscli\n", stderr: "")
                case "list --cask -1":
                    return HomebrewCommandResult(command: "brew list --cask -1", exitCode: 0, stdout: "raycast\n", stderr: "")
                case "outdated --json=v2":
                    return HomebrewCommandResult(
                        command: "brew outdated --json=v2",
                        exitCode: 0,
                        stdout: #"{"formulae":[{"name":"awscli","installed_versions":["2.42.6"],"current_version":"2.42.7","pinned":false}],"casks":[]}"#,
                        stderr: ""
                    )
                case "tap-info --json --installed":
                    return HomebrewCommandResult(command: "brew tap-info --json --installed", exitCode: 0, stdout: "[]", stderr: "")
                case "cleanup --dry-run":
                    return HomebrewCommandResult(
                        command: "brew cleanup --dry-run",
                        exitCode: 0,
                        stdout: "Would remove: /tmp/cache (10MB)\n==> This operation would free approximately 10MB of disk space.\n",
                        stderr: ""
                    )
                case "doctor":
                    return HomebrewCommandResult(command: "brew doctor", exitCode: 0, stdout: "Your system is ready to brew.\n", stderr: "")
                default:
                    return HomebrewCommandResult(command: "brew \(joined)", exitCode: 0, stdout: "ok", stderr: "")
                }
            },
            fetcher: { url in
                if url.lastPathComponent == "latest" {
                    return Data(#"{"tag_name":"7.0.18"}"#.utf8)
                }
                if url.lastPathComponent == "formula.json" {
                    return Data(#"[{"name":"jq","desc":"JSON tool","tap":"homebrew/core","versions":{"stable":"1.8.2"}}]"#.utf8)
                }
                return Data(#"[{"token":"raycast","name":["Raycast"],"desc":"Launcher","tap":"homebrew/cask","version":"1.81.0"}]"#.utf8)
            }
        )

        let latestVersion = await service.fetchLatestVersion()
        expectEqual(latestVersion, "7.0.18")

        let snapshot = service.loadStatus()
        expectEqual(snapshot.environment?.version, "7.0.17")
        expectEqual(snapshot.environment?.prefix, "/opt/homebrew")
        expectEqual(snapshot.installedFormulae, Set(["jq", "awscli"]))
        expectEqual(snapshot.installedCasks, Set(["raycast"]))
        expectEqual(snapshot.outdated.count, 1)
        expectEqual(snapshot.cleanupPreview?.estimatedReclaimable, "10MB")

        let runningSession = HomebrewCLISession(
            id: UUID(),
            title: "Updating Homebrew",
            command: "brew update",
            output: "",
            isRunning: true,
            exitCode: nil,
            isRefreshingStatus: false
        )
        expect(!runningSession.isFinished)
        expect(!runningSession.isSuccess)

        let refreshingSession = HomebrewCLISession(
            id: runningSession.id,
            title: runningSession.title,
            command: runningSession.command,
            output: "Already up-to-date.\n",
            isRunning: false,
            exitCode: 0,
            isRefreshingStatus: true
        )
        expect(!refreshingSession.isFinished)

        let finishedSession = HomebrewCLISession(
            id: runningSession.id,
            title: runningSession.title,
            command: runningSession.command,
            output: "Already up-to-date.\n",
            isRunning: false,
            exitCode: 0,
            isRefreshingStatus: false
        )
        expect(finishedSession.isFinished)
        expect(finishedSession.isSuccess)

        let streamedChunks = OutputCollector()
        _ = service.updateBrew { chunk in
            streamedChunks.append(chunk)
        }
        let updateCall = recorder.lastCall!
        expectEqual(updateCall.arguments, ["update"])
        expectEqual(updateCall.environment["HOMEBREW_NO_AUTO_UPDATE"], nil)
        expectEqual(updateCall.environment["NONINTERACTIVE"], "1")
        expectEqual(streamedChunks.joined(), "ok")

        _ = service.upgradeAll()
        let upgradeAllCall = recorder.lastCall!
        expectEqual(upgradeAllCall.arguments, ["upgrade"])
        expectEqual(upgradeAllCall.environment["HOMEBREW_NO_AUTO_UPDATE"], "1")

        _ = service.upgradePackage(
            HomebrewOutdatedPackage(name: "raycast", kind: .cask, installedVersion: "1.0", currentVersion: "1.1", isPinned: false)
        )
        expectEqual(recorder.lastCall?.arguments, ["upgrade", "--cask", "raycast"])

        let (doctorReport, _) = service.runDoctor()
        expect(doctorReport.isHealthy)
        expectEqual(recorder.lastCall?.arguments, ["doctor"])

        _ = service.runCleanup(pruneAll: false)
        expectEqual(recorder.lastCall?.arguments, ["cleanup"])

        streamedChunks.reset()
        _ = service.runCleanup(pruneAll: true) { chunk in
            streamedChunks.append(chunk)
        }
        expectEqual(recorder.lastCall?.arguments, ["cleanup", "--prune=all"])
        expectEqual(streamedChunks.joined(), "ok")

        _ = service.installPackage(name: "jq", kind: .formula)
        expectEqual(recorder.lastCall?.arguments, ["install", "jq"])

        _ = service.uninstallPackage(name: "raycast", kind: .cask)
        expectEqual(recorder.lastCall?.arguments, ["uninstall", "--cask", "raycast"])

        let invalidTap = service.addTap("--bad-tap")
        expectEqual(invalidTap.exitCode, 2)

        _ = service.addTap("homebrew/cask-fonts")
        expectEqual(recorder.lastCall?.arguments, ["tap", "homebrew/cask-fonts"])

        _ = service.removeTap("homebrew/cask-fonts")
        expectEqual(recorder.lastCall?.arguments, ["untap", "homebrew/cask-fonts"])

        let catalog = try await service.fetchCatalog(
            installedFormulae: snapshot.installedFormulae,
            installedCasks: snapshot.installedCasks
        )
        expectEqual(catalog.count, 3)
        expect(catalog.first(where: { $0.name == "jq" })?.isInstalled == true)
        expect(catalog.first(where: { $0.name == "raycast" })?.isInstalled == true)

        let baselineCalls = recorder.count
        let cancelledSnapshot = service.loadStatus(shouldCancel: { recorder.count > baselineCalls })
        expectEqual(cancelledSnapshot, .missing)
        expectEqual(recorder.count, baselineCalls + 1)

        let forceInstall = service.installCaskForce(name: "discord")
        expect(forceInstall.isSuccess)
        expectEqual(recorder.lastCall?.arguments, ["install", "--cask", "--force", "discord"])

        let invalidForceInstall = service.installCaskForce(name: "--evil")
        expectEqual(invalidForceInstall.exitCode, 2)
    }
}

private final class CallRecorder: @unchecked Sendable {
    struct Call: Sendable {
        let executable: String
        let arguments: [String]
        let environment: [String: String]
    }

    private let lock = NSLock()
    private var calls: [Call] = []

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return calls.count
    }

    var lastCall: Call? {
        lock.lock()
        defer { lock.unlock() }
        return calls.last
    }

    func record(executable: String, arguments: [String], environment: [String: String]) {
        lock.lock()
        calls.append(Call(executable: executable, arguments: arguments, environment: environment))
        lock.unlock()
    }
}

private final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var chunks: [String] = []

    func append(_ chunk: String) {
        lock.lock()
        chunks.append(chunk)
        lock.unlock()
    }

    func reset() {
        lock.lock()
        chunks.removeAll()
        lock.unlock()
    }

    func joined() -> String {
        lock.lock()
        defer { lock.unlock() }
        return chunks.joined()
    }
}

private func expect(_ condition: Bool, line: UInt = #line) {
    precondition(condition, "HomebrewTests assertion failed at line \(line)")
}

private func expectEqual<Value: Equatable>(_ actual: Value, _ expected: Value, line: UInt = #line) {
    precondition(actual == expected, "HomebrewTests line \(line): expected \(expected), got \(actual)")
}
