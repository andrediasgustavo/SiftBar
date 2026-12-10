import XCTest
@testable import SiftBar

final class ProcessCollectorTests: XCTestCase {
    private let sample = """
      1234 andre    2048000 /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
      5678 root      512000 /usr/libexec/foo
      9999 andre      102400 /usr/bin/small
    not a valid line
      4321 andre     1048576 /Applications/Heavy.app/Contents/MacOS/Heavy
    """

    func testParsesValidProcessLinesAndSkipsMalformedOnes() {
        let entries = ProcessCollector.parse(sample)

        XCTAssertEqual(entries.count, 4)
        XCTAssertEqual(entries[0].pid, 1234)
        XCTAssertEqual(entries[0].user, "andre")
        XCTAssertEqual(entries[0].bytes, 2_048_000 * 1024)
        XCTAssertEqual(entries[0].command, "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
        XCTAssertEqual(entries[0].name, "Google Chrome")
    }

    func testKeepsSpacesInTheCommandPath() {
        let entries = ProcessCollector.parse(
            "42 andre 1000 /Users/a b/My App.app/Contents/MacOS/My App"
        )

        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].command, "/Users/a b/My App.app/Contents/MacOS/My App")
        XCTAssertEqual(entries[0].name, "My App")
    }

    func testSkipsLinesWithNonNumericPIDOrRSS() {
        let output = """
        12 andre 1000 /bin/ok
        abc andre 1000 /bin/bad-pid
        13 andre notnum /bin/bad-rss
        14 andre -5 /bin/negative
        """

        let entries = ProcessCollector.parse(output)

        XCTAssertEqual(entries.map(\.command), ["/bin/ok"])
    }

    func testFlagsProcessesAtOneGigabyteAsCaution() {
        XCTAssertEqual(ProcessCollector.risk(for: 0), .safe)
        XCTAssertEqual(ProcessCollector.risk(for: 999_999_999), .safe)
        XCTAssertEqual(ProcessCollector.risk(for: 1_000_000_000), .caution)
        XCTAssertEqual(ProcessCollector.risk(for: 4_000_000_000), .caution)
    }

    func testItemsIncludeOnlyHeavyProcessesSortedByMemory() {
        let items = ProcessCollector.items(from: ProcessCollector.parse(sample))

        // Summary plus Chrome, Heavy, and foo (small is below 150 MB).
        XCTAssertEqual(items.count, 4)
        XCTAssertEqual(items[0].title, "4 processes running")
        XCTAssertEqual(items[0].risk, .safe)
        XCTAssertEqual(items[0].action, .none)

        XCTAssertEqual(items[1].title, "Google Chrome")
        XCTAssertEqual(items[1].risk, .caution)
        XCTAssertEqual(items[1].impactBytes, 2_048_000 * 1024)

        XCTAssertEqual(items[2].title, "Heavy")
        XCTAssertEqual(items[2].risk, .caution)

        XCTAssertEqual(items[3].title, "foo")
        XCTAssertEqual(items[3].risk, .safe)
        XCTAssertEqual(items[3].action, .none)
        XCTAssertTrue(items[3].isProtected)
        XCTAssertTrue(items[3].isInformational)
        XCTAssertTrue(items[3].detail.contains("never terminate"))
    }

    func testItemsUseKillProcessActionWithPID() throws {
        let items = ProcessCollector.items(from: ProcessCollector.parse(sample))
        let chrome = try XCTUnwrap(items.first { $0.title == "Google Chrome" })

        guard case .killProcess(let pid, let name) = chrome.action else {
            return XCTFail("Expected killProcess action, got \(chrome.action).")
        }

        XCTAssertEqual(pid, 1234)
        XCTAssertEqual(name, "Google Chrome")
    }

    func testGroupedProcessesExposePerPIDChildren() throws {
        let entries = [
            ProcessCollector.Entry(
                pid: 101,
                user: "example",
                bytes: 600_000_000,
                command: "/Applications/Example.app/Contents/Helper"
            ),
            ProcessCollector.Entry(
                pid: 102,
                user: "example",
                bytes: 500_000_000,
                command: "/Applications/Example.app/Contents/Helper"
            ),
            ProcessCollector.Entry(
                pid: 103,
                user: "root",
                bytes: 400_000_000,
                command: "/Applications/Example.app/Contents/Helper"
            )
        ]

        let group = try XCTUnwrap(ProcessCollector.groups(from: entries).first)
        let parent = ProcessCollector.item(for: group)

        XCTAssertEqual(parent.action, .none)
        XCTAssertEqual(parent.children.count, 3)

        let first = parent.children[0]
        XCTAssertTrue(first.title.contains("PID 101"))
        guard case .killProcess(let pid, _) = first.action else {
            return XCTFail("Expected a per-PID kill action.")
        }
        XCTAssertEqual(pid, 101)

        let protected = try XCTUnwrap(parent.children.first { $0.detail.contains("root") })
        XCTAssertEqual(protected.risk, .safe)
        XCTAssertEqual(protected.action, .none)
        XCTAssertTrue(protected.isProtected)
        XCTAssertTrue(protected.isInformational)
    }

    func testItemsRespectTheDisplayLimit() {
        let entries = (0..<20).map { index in
            ProcessCollector.Entry(
                pid: Int32(index + 1),
                user: "andre",
                bytes: Int64(200_000_000 + index),
                command: "/bin/proc\(index)"
            )
        }

        let items = ProcessCollector.items(from: entries)

        XCTAssertEqual(items.count, 1 + ProcessCollector.limit)
    }

    func testItemsDoNotDisplayProcessesBelowMinimum() {
        let entries = [
            ProcessCollector.Entry(
                pid: 1,
                user: "andre",
                bytes: ProcessCollector.minimumBytes - 1,
                command: "/bin/small"
            )
        ]

        let items = ProcessCollector.items(from: entries)

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].title, "1 processes running")
    }

    func testEmptyInputStillReturnsSummary() {
        let items = ProcessCollector.items(from: [])

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].title, "0 processes running")
        XCTAssertEqual(items[0].impactLabel, "0 processes")
    }

    func testProtectedProcessIsInformationalAndNotKillable() {
        let entries = [
            ProcessCollector.Entry(
                pid: 42,
                user: "root",
                bytes: 2_000_000_000,
                command: "/usr/libexec/important-daemon"
            )
        ]

        let items = ProcessCollector.items(from: entries)

        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[1].title, "important-daemon")
        XCTAssertEqual(items[1].risk, .safe)
        XCTAssertEqual(items[1].action, .none)
        XCTAssertTrue(items[1].isProtected)
        XCTAssertTrue(items[1].isInformational)
        XCTAssertTrue(items[1].detail.contains("never terminate"))
    }

    func testKnownCriticalProcessIsProtectedEvenForTheCurrentUser() {
        let entries = [
            ProcessCollector.Entry(
                pid: 77,
                user: "andre",
                bytes: 900_000_000,
                command: "/tmp/WindowServer"
            )
        ]

        let items = ProcessCollector.items(from: entries)

        XCTAssertEqual(items[1].risk, .safe)
        XCTAssertEqual(items[1].action, .none)
        XCTAssertTrue(items[1].isProtected)
        XCTAssertTrue(items[1].isInformational)
    }

    func testGroupsAggregateProcessesFromTheSameAppBundle() {
        let entries = [
            ProcessCollector.Entry(
                pid: 10,
                user: "andre",
                bytes: 300 * 1024 * 1024,
                command: "/Applications/App.app/Contents/MacOS/Helper"
            ),
            ProcessCollector.Entry(
                pid: 11,
                user: "andre",
                bytes: 400 * 1024 * 1024,
                command: "/Applications/App.app/Contents/MacOS/Another Helper"
            ),
            ProcessCollector.Entry(
                pid: 12,
                user: "andre",
                bytes: 500 * 1024 * 1024,
                command: "/Applications/Other.app/Contents/MacOS/Other"
            )
        ]

        let items = ProcessCollector.items(from: entries)

        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items[1].title, "App")
        XCTAssertEqual(items[1].impactBytes, 700 * 1024 * 1024)
        XCTAssertEqual(items[1].action, .killProcess(pid: 11, name: "App"))
        XCTAssertTrue(items[1].detail.contains("2 processes"))
        XCTAssertTrue(items[1].detail.contains("main process"))
        XCTAssertEqual(items[2].title, "Other")
    }

    func testAppWithManySmallHelpersIsStillListed() {
        let entries = [
            ProcessCollector.Entry(
                pid: 20,
                user: "andre",
                bytes: 80 * 1024 * 1024,
                command: "/Applications/Chrome.app/Contents/MacOS/Chrome"
            ),
            ProcessCollector.Entry(
                pid: 21,
                user: "andre",
                bytes: 70 * 1024 * 1024,
                command: "/Applications/Chrome.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper"
            ),
            ProcessCollector.Entry(
                pid: 22,
                user: "andre",
                bytes: 60 * 1024 * 1024,
                command: "/Applications/Chrome.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper"
            )
        ]

        let items = ProcessCollector.items(from: entries)

        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[1].title, "Chrome")
        XCTAssertEqual(items[1].impactBytes, 210 * 1024 * 1024)
        XCTAssertEqual(items[1].children.count, 3)
    }

    func testGroupsFromEntriesPreserveInputOrder() {
        let entries = [
            ProcessCollector.Entry(pid: 1, user: "andre", bytes: 10, command: "/bin/a"),
            ProcessCollector.Entry(pid: 2, user: "andre", bytes: 20, command: "/bin/b"),
            ProcessCollector.Entry(pid: 3, user: "andre", bytes: 30, command: "/bin/a")
        ]

        let groups = ProcessCollector.groups(from: entries)

        XCTAssertEqual(groups.map(\.name), ["a", "b"])
        XCTAssertEqual(groups[0].entries.count, 2)
        XCTAssertEqual(groups[0].bytes, 40)
    }

    func testGroupOfProtectedProcessesIsProtected() {
        let entries = [
            ProcessCollector.Entry(pid: 21, user: "root", bytes: 200 * 1024 * 1024, command: "/usr/libexec/daemon"),
            ProcessCollector.Entry(pid: 22, user: "root", bytes: 200 * 1024 * 1024, command: "/usr/libexec/daemon")
        ]

        let items = ProcessCollector.items(from: entries)

        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[1].title, "daemon")
        XCTAssertEqual(items[1].risk, .safe)
        XCTAssertEqual(items[1].action, .none)
        XCTAssertTrue(items[1].isProtected)
        XCTAssertTrue(items[1].isInformational)
    }

    func testCollectReturnsARealProcessListWithoutPipeDeadlock() async {
        let items = await ProcessCollector().collect()

        XCTAssertFalse(items.isEmpty)
        XCTAssertEqual(items[0].category, .processes)
        XCTAssertTrue(items[0].title.hasSuffix("processes running"))
    }

    func testParsesSixColumnPSFormatWithStateAndCPU() {
        let output = """
          1234 S    andre   2048000  12.5 /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
          5678 R+   andre     51200  95,3 /usr/local/bin/worker tool
          9012 T    andre     10240   0.0 /Applications/Hung.app/Contents/MacOS/Hung
          9013 Z    andre         0   0.0 /usr/local/bin/zombie
        """

        let entries = ProcessCollector.parse(output)

        XCTAssertEqual(entries.count, 4)
        XCTAssertEqual(entries[0].state, "S")
        XCTAssertEqual(entries[0].cpuPercent, 12.5, accuracy: 0.001)
        XCTAssertEqual(entries[0].command, "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")

        XCTAssertEqual(entries[1].state, "R+")
        XCTAssertEqual(entries[1].cpuPercent, 95.3, accuracy: 0.001)
        XCTAssertEqual(entries[1].command, "/usr/local/bin/worker tool")

        XCTAssertEqual(entries[2].state, "T")
        XCTAssertTrue(entries[2].isUnresponsive)
        XCTAssertEqual(entries[3].state, "Z")
        XCTAssertTrue(entries[3].isUnresponsive)
        XCTAssertFalse(entries[0].isUnresponsive)
        XCTAssertFalse(entries[1].isUnresponsive)
    }

    func testHighCPUProcessIsIncludedEvenBelowMinimumBytes() {
        let entries = [
            ProcessCollector.Entry(
                pid: 400,
                user: "andre",
                bytes: 20 * 1024 * 1024,
                command: "/usr/local/bin/runaway",
                state: "R",
                cpuPercent: 85.4
            ),
            ProcessCollector.Entry(
                pid: 401,
                user: "andre",
                bytes: 20 * 1024 * 1024,
                command: "/usr/local/bin/idle",
                state: "S",
                cpuPercent: 1.0
            )
        ]

        let items = ProcessCollector.items(from: entries)

        XCTAssertEqual(items.map(\.title), ["2 processes running", "runaway"])
        XCTAssertEqual(items[1].cpuPercent ?? 0, 85.4, accuracy: 0.001)
        XCTAssertTrue(items[1].detail.contains("85% CPU"))
    }

    func testSmallUserAppIsIncludedInVisibleGroups() {
        let entries = [
            ProcessCollector.Entry(
                pid: 500,
                user: "andre",
                bytes: 60 * 1024 * 1024,
                command: "/Applications/Spotify.app/Contents/MacOS/Spotify",
                state: "S",
                cpuPercent: 2.0
            )
        ]

        let visible = ProcessCollector.visibleGroups(from: ProcessCollector.groups(from: entries))

        XCTAssertEqual(visible.map(\.name), ["Spotify"])
        XCTAssertEqual(visible.first?.appBundlePath, "/Applications/Spotify.app")
    }

    func testStoppedAndZombieStatesMarkGroupsUnresponsive() {
        let entries = [
            ProcessCollector.Entry(
                pid: 600,
                user: "andre",
                bytes: 25 * 1024 * 1024,
                command: "/usr/local/bin/paused-job",
                state: "T",
                cpuPercent: 0
            ),
            ProcessCollector.Entry(
                pid: 601,
                user: "andre",
                bytes: 25 * 1024 * 1024,
                command: "/usr/local/bin/zombie-job",
                state: "Z+",
                cpuPercent: 0
            ),
            ProcessCollector.Entry(
                pid: 602,
                user: "andre",
                bytes: 200 * 1024 * 1024,
                command: "/usr/local/bin/normal-job",
                state: "I",
                cpuPercent: 0
            )
        ]

        let items = ProcessCollector.items(from: entries)
        let paused = items.first { $0.title == "paused-job" }
        let zombie = items.first { $0.title == "zombie-job" }
        let normal = items.first { $0.title == "normal-job" }

        XCTAssertEqual(paused?.isUnresponsive, true)
        XCTAssertEqual(zombie?.isUnresponsive, true)
        XCTAssertEqual(normal?.isUnresponsive, false)
    }

    func testAppBundlePathExtractionPrefersMainAppExecutable() {
        let entries = [
            ProcessCollector.Entry(
                pid: 700,
                user: "andre",
                bytes: 50 * 1024 * 1024,
                command: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"
            ),
            ProcessCollector.Entry(
                pid: 701,
                user: "andre",
                bytes: 120 * 1024 * 1024,
                command: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
            )
        ]

        let group = ProcessCollector.groups(from: entries).first
        XCTAssertEqual(group?.appBundlePath, "/Applications/Google Chrome.app")

        let item = group.map(ProcessCollector.item(for:))
        XCTAssertEqual(item?.appBundlePath, "/Applications/Google Chrome.app")
    }
}
