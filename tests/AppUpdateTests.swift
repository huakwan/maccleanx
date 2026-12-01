import Foundation

struct AppUpdateTests {
    static func runAll() async throws {
        let tests: [(String, () async throws -> Void)] = [
            ("AppVersionComparator orders semantic, suffixed, prerelease, and rolling versions", { testVersionComparator() }),
            ("AppUpdateService parses Sparkle appcast XML and selects highest macOS release", { testSparkleAppcastParsing() }),
            ("AppUpdateService parses Homebrew cask catalog and rejects false-positive bundle IDs", { try testCaskCatalogAndMatching() }),
            ("AppUpdateService checks Homebrew direct-update eligibility guards", { try testHomebrewUpdateEligibility() }),
            ("AppUpdateService checks App Store, Sparkle, Homebrew Cask, and groups unableToCheck apps", { try await testEndToEndUpdateChecking() })
        ]

        for (name, test) in tests {
            try await test()
            print("PASS \(name)")
        }
    }

    private static func testVersionComparator() {
        expect(AppVersionComparator.isNewer("5.3.3", than: "5.2.1"))
        expect(AppVersionComparator.isNewer("1.10.0", than: "1.9.0"))
        expect(AppVersionComparator.isNewer("0.0.424", than: "0.0.423"))
        expect(AppVersionComparator.isNewer("2.36.0,5596661662220288", than: "2.35.1"))
        expect(AppVersionComparator.isNewer("v1.5.0+build9", than: "1.4.9"))
        expect(!AppVersionComparator.isNewer("1.2", than: "1.2.0"))
        expect(!AppVersionComparator.isNewer("1.2.0", than: "1.2"))
        expect(AppVersionComparator.isNewer("1.0.0", than: "1.0.0-beta.1"))
        expect(!AppVersionComparator.isNewer("1.0.0-beta.1", than: "1.0.0"))
        expect(AppVersionComparator.isRollingVersion("latest"))
        expect(AppVersionComparator.isRollingVersion("AUTO"))
        expect(!AppVersionComparator.isNewer("latest", than: "1.0.0"))
    }

    private static func testSparkleAppcastParsing() {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>
            <item>
              <title>Version 5.2.0</title>
              <enclosure url="https://example.com/App-5.2.0.zip" sparkle:shortVersionString="5.2.0" sparkle:version="520" sparkle:os="macos" />
            </item>
            <item>
              <title>Version 5.3.3</title>
              <sparkle:shortVersionString>5.3.3</sparkle:shortVersionString>
              <description><![CDATA[Bug fixes and improvements]]></description>
              <enclosure url="https://example.com/App-5.3.3.dmg" sparkle:version="533" />
            </item>
            <item>
              <title>Windows 9.0.0</title>
              <enclosure url="https://example.com/App-9.0.0.exe" sparkle:shortVersionString="9.0.0" sparkle:os="windows" />
            </item>
          </channel>
        </rss>
        """
        let release = AppUpdateService.parseSparkleAppcast(Data(xml.utf8))
        expectEqual(release?.version, "5.3.3")
        expectEqual(release?.downloadURL, URL(string: "https://example.com/App-5.3.3.dmg"))
        expectEqual(release?.releaseNotes, "Bug fixes and improvements")
    }

    private static func testCaskCatalogAndMatching() throws {
        let catalogJSON = """
        [
          {
            "token": "betterdisplay",
            "version": "5.3.3",
            "homepage": "https://betterdisplay.pro/",
            "url": "https://betterdisplay.pro/BetterDisplay.dmg",
            "artifacts": [
              { "app": ["BetterDisplay.app"] },
              { "uninstall": [{ "quit": "pro.betterdisplay.BetterDisplay" }] }
            ]
          },
          {
            "token": "pearcleaner",
            "version": "5.4.3",
            "homepage": "https://itsalin.com/appInfo/?id=pearcleaner",
            "artifacts": [
              { "app": ["Pearcleaner.app"] },
              { "zap": [{ "trash": ["~/Library/Preferences/com.alienator88.Pearcleaner.plist"] }] }
            ]
          },
          {
            "token": "calyx",
            "version": "0.50.1",
            "homepage": "https://example.com/calyx",
            "artifacts": [
              { "app": ["Calyx.app"] },
              { "zap": [{ "trash": ["~/Library/Preferences/com.other.calyx.plist"] }] }
            ]
          },
          {
            "token": "rolling-app",
            "version": "latest",
            "homepage": "https://example.com/rolling",
            "artifacts": [
              { "app": ["Rolling.app"] }
            ]
          }
        ]
        """

        let entries = try AppUpdateService.parseCaskCatalog(Data(catalogJSON.utf8))
        expectEqual(entries.count, 4)

        let betterDisplay = makeApp(name: "BetterDisplay", bundleID: "pro.betterdisplay.BetterDisplay", version: "5.2.1")
        let matchedBD = AppUpdateService.matchCask(for: betterDisplay, in: entries)
        expectEqual(matchedBD?.token, "betterdisplay")

        let pearcleaner = makeApp(name: "Pearcleaner", bundleID: "com.alienator88.Pearcleaner", version: "5.4.3")
        let matchedPear = AppUpdateService.matchCask(for: pearcleaner, in: entries)
        expectEqual(matchedPear?.token, "pearcleaner")

        let localCalyx = makeApp(name: "Calyx", bundleID: "com.huakwan.calyx", version: "1.0.0")
        let matchedCalyx = AppUpdateService.matchCask(for: localCalyx, in: entries)
        expectEqual(matchedCalyx, nil)

        let rollingApp = makeApp(name: "Rolling", bundleID: "com.example.rolling", version: "1.0.0")
        let matchedRolling = AppUpdateService.matchCask(for: rollingApp, in: entries)
        expectEqual(matchedRolling?.token, "rolling-app")
        expect(AppVersionComparator.isRollingVersion(matchedRolling?.version ?? ""))
    }

    private static func testHomebrewUpdateEligibility() throws {
        let catalogJSON = """
        [
          {
            "token": "betterdisplay",
            "version": "5.3.3",
            "homepage": "https://betterdisplay.pro/",
            "artifacts": [
              { "app": ["BetterDisplay.app"] }
            ]
          },
          {
            "token": "gpg-suite",
            "version": "2024.1",
            "homepage": "https://gpgtools.org/",
            "artifacts": [
              { "pkg": ["Install.pkg"] },
              { "app": ["GPG Keychain.app"] }
            ]
          }
        ]
        """

        let entries = try AppUpdateService.parseCaskCatalog(Data(catalogJSON.utf8))
        let appCask = entries.first { $0.token == "betterdisplay" }
        let pkgCask = entries.first { $0.token == "gpg-suite" }

        let systemAppURL = URL(fileURLWithPath: "/Applications/BetterDisplay.app", isDirectory: true)
        let userAppURL = URL(fileURLWithPath: "/Users/test/Applications/BetterDisplay.app", isDirectory: true)

        expect(AppUpdateService.canUpdateViaHomebrew(appURL: systemAppURL, cask: appCask, isHomebrewAvailable: true))
        expect(!AppUpdateService.canUpdateViaHomebrew(appURL: systemAppURL, cask: pkgCask, isHomebrewAvailable: true))
        expect(!AppUpdateService.canUpdateViaHomebrew(appURL: userAppURL, cask: appCask, isHomebrewAvailable: true))
        expect(!AppUpdateService.canUpdateViaHomebrew(appURL: systemAppURL, cask: appCask, isHomebrewAvailable: false))
        expect(!AppUpdateService.canUpdateViaHomebrew(appURL: systemAppURL, cask: nil, isHomebrewAvailable: true))
    }

    private static func testEndToEndUpdateChecking() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacZestKit-AppUpdateTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // 1. App Store app
        let lineAppURL = try createAppBundle(
            in: root,
            name: "LINE",
            bundleID: "jp.naver.line.mac",
            version: "26.6.0",
            hasMASReceipt: true
        )
        // 2. Sparkle app
        let sparkleAppURL = try createAppBundle(
            in: root,
            name: "BetterDisplay",
            bundleID: "pro.betterdisplay.BetterDisplay",
            version: "5.2.1",
            sparkleFeedURL: "https://mock.local/sparkle.xml"
        )
        // 3. Homebrew Cask app (update available, installed via brew)
        let discordAppURL = try createAppBundle(
            in: root,
            name: "Discord",
            bundleID: "com.hnc.Discord",
            version: "0.0.423"
        )
        // 4. Homebrew Cask app (up to date)
        let pearAppURL = try createAppBundle(
            in: root,
            name: "Pearcleaner",
            bundleID: "com.alienator88.Pearcleaner",
            version: "5.4.3"
        )
        // 5. Rolling latest cask -> unableToCheck
        let rollingAppURL = try createAppBundle(
            in: root,
            name: "RollingTool",
            bundleID: "com.example.rollingtool",
            version: "1.0.0"
        )
        // 6. Unmatched third-party app -> unableToCheck
        let customAppURL = try createAppBundle(
            in: root,
            name: "MailX",
            bundleID: "com.huakwan.mailx",
            version: "1.0.4"
        )
        // 7. Apple system app -> unableToCheck
        let safariAppURL = try createAppBundle(
            in: root,
            name: "Safari",
            bundleID: "com.apple.Safari",
            version: "27.2"
        )

        let apps = [
            makeApp(url: lineAppURL, name: "LINE", bundleID: "jp.naver.line.mac", version: "26.6.0"),
            makeApp(url: sparkleAppURL, name: "BetterDisplay", bundleID: "pro.betterdisplay.BetterDisplay", version: "5.2.1"),
            makeApp(url: discordAppURL, name: "Discord", bundleID: "com.hnc.Discord", version: "0.0.423"),
            makeApp(url: pearAppURL, name: "Pearcleaner", bundleID: "com.alienator88.Pearcleaner", version: "5.4.3"),
            makeApp(url: rollingAppURL, name: "RollingTool", bundleID: "com.example.rollingtool", version: "1.0.0"),
            makeApp(url: customAppURL, name: "MailX", bundleID: "com.huakwan.mailx", version: "1.0.4"),
            makeApp(url: safariAppURL, name: "Safari", bundleID: "com.apple.Safari", version: "27.2")
        ]

        let mockCaskJSON = """
        [
          {
            "token": "betterdisplay",
            "version": "5.3.0",
            "homepage": "https://betterdisplay.pro/",
            "artifacts": [
              { "app": ["BetterDisplay.app"] },
              { "uninstall": [{ "quit": "pro.betterdisplay.BetterDisplay" }] }
            ]
          },
          {
            "token": "discord",
            "version": "0.0.424",
            "homepage": "https://discord.com/",
            "artifacts": [
              { "app": ["Discord.app"] },
              { "uninstall": [{ "quit": "com.hnc.Discord" }] }
            ]
          },
          {
            "token": "pearcleaner",
            "version": "5.4.3",
            "homepage": "https://itsalin.com/appInfo/?id=pearcleaner",
            "artifacts": [
              { "app": ["Pearcleaner.app"] },
              { "zap": [{ "trash": ["~/Library/Preferences/com.alienator88.Pearcleaner.plist"] }] }
            ]
          },
          {
            "token": "rollingtool",
            "version": "latest",
            "homepage": "https://example.com/rollingtool",
            "artifacts": [
              { "app": ["RollingTool.app"] }
            ]
          },
          {
            "token": "mockadopt",
            "version": "2.0.0",
            "homepage": "https://example.com/mockadopt",
            "artifacts": [
              { "app": ["MacZestKitMockAdopt.app"] },
              { "uninstall": [{ "quit": "com.example.mockadopt" }] }
            ]
          }
        ]
        """

        let mockSparkleXML = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>
            <item>
              <enclosure url="https://mock.local/BetterDisplay-5.3.3.dmg" sparkle:shortVersionString="5.3.3" sparkle:os="macos" />
            </item>
          </channel>
        </rss>
        """

        let mockITunesJSON = """
        {
          "resultCount": 1,
          "results": [
            { "version": "26.7.0", "trackId": 539883307 }
          ]
        }
        """

        let service = AppUpdateService(
            fetcher: { url in
                if url == AppUpdateService.defaultCaskAPIURL {
                    return Data(mockCaskJSON.utf8)
                }
                if url.absoluteString == "https://mock.local/sparkle.xml" {
                    return Data(mockSparkleXML.utf8)
                }
                if url.host == "itunes.apple.com" {
                    return Data(mockITunesJSON.utf8)
                }
                throw URLError(.fileDoesNotExist)
            },
            installedCaskTokensProvider: { ["discord"] },
            isHomebrewAvailableProvider: { true }
        )

        let summary = await service.checkUpdates(for: apps)
        expectEqual(summary.updatesAvailable.map(\.appName), ["BetterDisplay", "Discord", "LINE"])
        expectEqual(summary.upToDate.map(\.appName), ["Pearcleaner"])
        expectEqual(summary.unableToCheck.map(\.appName), ["MailX", "RollingTool", "Safari"])

        let bdResult = summary.updatesAvailable.first { $0.appName == "BetterDisplay" }
        expectEqual(bdResult?.source, .sparkle)
        expectEqual(bdResult?.latestVersion, "5.3.3")
        // Bundle lives in temp dir (not /Applications), so direct Homebrew update is ineligible.
        expectEqual(bdResult?.canUpdateViaHomebrew, false)

        let discordResult = summary.updatesAvailable.first { $0.appName == "Discord" }
        expectEqual(discordResult?.source, .homebrewCask)
        expectEqual(discordResult?.caskToken, "discord")
        expectEqual(discordResult?.installedViaHomebrew, true)
        expectEqual(discordResult?.canUpdateViaHomebrew, false)

        // When the app resides directly in /Applications and Homebrew is available, direct update is eligible.
        let systemAdoptCheck = await service.checkUpdates(for: [
            makeApp(
                url: URL(fileURLWithPath: "/Applications/MacZestKitMockAdopt.app", isDirectory: true),
                name: "MacZestKitMockAdopt",
                bundleID: "com.example.mockadopt",
                version: "1.0.0"
            )
        ])
        expectEqual(systemAdoptCheck.updatesAvailable.first?.canUpdateViaHomebrew, true)
        expectEqual(systemAdoptCheck.updatesAvailable.first?.installedViaHomebrew, false)

        let noBrewService = AppUpdateService(
            fetcher: { url in
                if url == AppUpdateService.defaultCaskAPIURL {
                    return Data(mockCaskJSON.utf8)
                }
                throw URLError(.fileDoesNotExist)
            },
            installedCaskTokensProvider: { [] },
            isHomebrewAvailableProvider: { false }
        )
        let noBrewAdoptCheck = await noBrewService.checkUpdates(for: [
            makeApp(
                url: URL(fileURLWithPath: "/Applications/MacZestKitMockAdopt.app", isDirectory: true),
                name: "MacZestKitMockAdopt",
                bundleID: "com.example.mockadopt",
                version: "1.0.0"
            )
        ])
        expectEqual(noBrewAdoptCheck.updatesAvailable.first?.canUpdateViaHomebrew, false)

        let lineResult = summary.updatesAvailable.first { $0.appName == "LINE" }
        expectEqual(lineResult?.source, .appStore)
        expectEqual(lineResult?.actionURL, URL(string: "macappstore://itunes.apple.com/app/id539883307"))
        expectEqual(lineResult?.canUpdateViaHomebrew, false)

        // Graceful fallback when cask.json fails: Sparkle and App Store still work, Cask-only falls into unableToCheck
        let failingCatalogService = AppUpdateService(
            fetcher: { url in
                if url == AppUpdateService.defaultCaskAPIURL {
                    throw URLError(.notConnectedToInternet)
                }
                if url.absoluteString == "https://mock.local/sparkle.xml" {
                    return Data(mockSparkleXML.utf8)
                }
                if url.host == "itunes.apple.com" {
                    return Data(mockITunesJSON.utf8)
                }
                throw URLError(.fileDoesNotExist)
            },
            installedCaskTokensProvider: { [] },
            isHomebrewAvailableProvider: { true }
        )

        let fallbackSummary = await failingCatalogService.checkUpdates(for: apps)
        expectEqual(fallbackSummary.updatesAvailable.map(\.appName), ["BetterDisplay", "LINE"])
        expect(fallbackSummary.unableToCheck.contains { $0.appName == "Discord" })
    }

    // MARK: - Helpers

    private static func createAppBundle(
        in root: URL,
        name: String,
        bundleID: String,
        version: String,
        hasMASReceipt: Bool = false,
        sparkleFeedURL: String? = nil
    ) throws -> URL {
        let appURL = root.appendingPathComponent("\(name).app", isDirectory: true)
        let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)

        var plist: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleName": name,
            "CFBundleShortVersionString": version,
            "CFBundlePackageType": "APPL"
        ]
        if let sparkleFeedURL {
            plist["SUFeedURL"] = sparkleFeedURL
        }
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))

        if hasMASReceipt {
            let receiptDir = contents.appendingPathComponent("_MASReceipt", isDirectory: true)
            try FileManager.default.createDirectory(at: receiptDir, withIntermediateDirectories: true)
            try Data([0x01]).write(to: receiptDir.appendingPathComponent("receipt"))
        }

        return appURL
    }

    private static func makeApp(
        url: URL? = nil,
        name: String,
        bundleID: String,
        version: String
    ) -> InstalledApplication {
        let resolvedURL = url ?? URL(fileURLWithPath: "/Applications/\(name).app", isDirectory: true)
        return InstalledApplication(
            url: resolvedURL,
            name: name,
            bundleID: bundleID,
            version: version,
            size: 100,
            identity: FileIdentity(URL(fileURLWithPath: "/Applications", isDirectory: true))
                ?? FileIdentity(URL(fileURLWithPath: "/tmp", isDirectory: true))!,
            relatedFiles: [],
            sharesSupportFiles: false,
            isRunning: false
        )
    }
}

private func expect(_ condition: Bool, line: UInt = #line) {
    precondition(condition, "AppUpdateTests assertion failed at line \(line)")
}

private func expectEqual<Value: Equatable>(_ actual: Value, _ expected: Value, line: UInt = #line) {
    precondition(actual == expected, "AppUpdateTests line \(line): expected \(expected), got \(actual)")
}
