import AppKit
import SwiftUI
import XCTest
@testable import OpenUsage

@MainActor
final class RefreshIntervalTests: QuietWindowTestCase {
    func testTheDefaultCadenceIsFiveMinutes() {
        XCTAssertEqual(RefreshSetting.effectiveInterval(in: isolatedDefaults()), 5 * 60)
        XCTAssertEqual(RefreshSetting.minutes(in: isolatedDefaults()), 5)
    }

    func testAStoredPresetIsUsed() {
        let defaults = isolatedDefaults()
        defaults.set(15, forKey: RefreshSetting.key)
        XCTAssertEqual(RefreshSetting.minutes(in: defaults), 15)
        XCTAssertEqual(RefreshSetting.effectiveInterval(in: defaults), 15 * 60)
    }

    func testAnUnsupportedStoredValueFallsBackToTheDefault() {
        let defaults = isolatedDefaults()
        for value in [0, 7, 60] {
            defaults.set(value, forKey: RefreshSetting.key)
            XCTAssertEqual(RefreshSetting.effectiveInterval(in: defaults), 5 * 60, "\(value) is not an offered cadence")
        }
        defaults.set("15", forKey: RefreshSetting.key)
        XCTAssertEqual(RefreshSetting.effectiveInterval(in: defaults), 5 * 60, "a string is not an offered cadence")
    }

    func testChangingTheSettingUpdatesTheContainerAndPersists() {
        let defaults = isolatedDefaults()
        let container = testContainer(defaults)
        container.setRefreshInterval(minutes: 15)

        XCTAssertEqual(container.refreshInterval, 15 * 60)
        XCTAssertEqual(container.refreshIntervalMinutes, 15)
        XCTAssertEqual(container.dataStore.refreshInterval, 15 * 60, "the cache window follows the setting")
        XCTAssertEqual(defaults.integer(forKey: RefreshSetting.key), 15)
    }

    func testAnUnsupportedMinuteCountChangesNothing() {
        let defaults = isolatedDefaults()
        let container = testContainer(defaults)
        container.setRefreshInterval(minutes: 7)

        XCTAssertEqual(container.refreshInterval, 5 * 60)
        XCTAssertNil(defaults.object(forKey: RefreshSetting.key))
    }

    func testTheCacheWindowFollowsTheSetting() async {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let defaults = isolatedDefaults()
        defaults.set(15, forKey: RefreshSetting.key)
        ProviderSnapshotCache(userDefaults: defaults, storageKey: "snapshots").save([
            "test": snapshot(used: 20, refreshedAt: now.addingTimeInterval(-10 * 60))
        ])
        let runtime = makeRuntime(used: 80)
        let store = WidgetDataStore.forTesting([runtime], defaults: defaults, now: { now })

        await store.refreshAll()

        XCTAssertEqual(runtime.refreshCount, 0, "a snapshot 10 minutes old is fresh at a 15-minute cadence")
    }

    func testASnapshotGoesStaleAtTwiceTheSetting() {
        let refreshedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let snapshot = snapshot(used: 20, refreshedAt: refreshedAt)

        XCTAssertFalse(snapshot.isStale(at: refreshedAt.addingTimeInterval(29 * 60), interval: 15 * 60))
        XCTAssertTrue(snapshot.isStale(at: refreshedAt.addingTimeInterval(31 * 60), interval: 15 * 60))
        XCTAssertTrue(snapshot.isStale(at: refreshedAt.addingTimeInterval(11 * 60)), "the default stays 5 minutes")
    }

    func testSettingsShowsTheStoredCadence() async throws {
        NSApplication.shared.setValue(true, forKey: "accessibilityEnhancedUserInterface")
        defer { NSApplication.shared.setValue(false, forKey: "accessibilityEnhancedUserInterface") }

        let defaults = isolatedDefaults()
        defaults.set(15, forKey: RefreshSetting.key)
        let container = testContainer(defaults)
        container.popover.screen = .settings
        container.popover.settingsTab = .general
        let settings = SettingsScreen()
            .defaultAppStorage(defaults)
            .environment(container)
            .environment(container.layout)
            .environment(container.popover)
            .environment(container.dataStore)
            .environment(UpdaterController())
        let (window, host) = show(settings, size: CGSize(width: PanelMetrics.width, height: 900))
        defer { window.close() }

        try await waitUntil {
            host.layoutSubtreeIfNeeded()
            return pickerValues(in: host).contains("15 minutes")
        }
    }

    private func testContainer(_ defaults: UserDefaults) -> AppContainer {
        AppContainer.forTesting(
            accounts: AccountStore(defaults: defaults, vault: InMemoryCredentialVault()),
            defaults: defaults
        )
    }

    private func snapshot(used: Double, refreshedAt: Date) -> ProviderSnapshot {
        ProviderSnapshot(
            providerID: "test",
            displayName: "Test",
            lines: [.progress(label: "Session", used: used, limit: 100, format: .percent)],
            refreshedAt: refreshedAt
        )
    }

    private func makeRuntime(used: Double) -> StubRuntime {
        let provider = Provider(id: "test", kind: .codex)
        let descriptor = WidgetDescriptor(
            provider: provider,
            key: "session",
            metricLabel: "Session",
            sample: WidgetData(title: "Session", kind: .percent, used: used, limit: 100)
        )
        return StubRuntime(
            provider: provider,
            descriptors: [descriptor],
            snapshot: snapshot(used: used, refreshedAt: Date(timeIntervalSince1970: 1_800_000_000))
        )
    }

    /// Skips text fields: walking into the Global Shortcut recorder's search field aborts the test process.
    private func pickerValues(in element: Any) -> [String] {
        guard let node = element as? NSObject,
              node.value(forKey: "accessibilityRole") as? String != NSAccessibility.Role.textField.rawValue else { return [] }
        let value: String? = if (node.value(forKey: "accessibilityRole") as? String) == NSAccessibility.Role.popUpButton.rawValue {
            node.value(forKey: "accessibilityValue") as? String
        } else {
            nil
        }
        return [value].compactMap { $0 }
            + (node.value(forKey: "accessibilityChildren") as? [Any] ?? []).flatMap { pickerValues(in: $0) }
    }
}
