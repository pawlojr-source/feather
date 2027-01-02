//
//  StoreUpdates.swift
//  Kwill
//

import Foundation

/// Knows when the App Store has something newer: than an app in the Library that came from
/// no source, or than an app that's being watched.
@MainActor
final class StoreUpdates: ObservableObject {
	static let shared = StoreUpdates()
	nonisolated static let enabledKey = "Kwill.checkAppStore"
	
	/// An app to hear about, whether or not Kwill has it
	struct Watched: Codable, Identifiable, Equatable {
		let id: Int
		var bundleID: String
		var name: String
		var seller: String
		var icon: URL?
		/// The store it was found in
		var region: String
		var latest: String
		/// The version that was last looked at
		var seen: String
		
		var isNew: Bool { InstalledAppTracker.compare(latest, to: seen) == .newer }
	}
	
	@Published private(set) var watched: [Watched] = []
	/// What the App Store has of the Library's apps, by identifier
	@Published private(set) var listings: [String: StoreResult] = [:]
	
	private static let _watchedKey = "Kwill.watchedApps"
	private var _lastCheck = Date.distantPast
	private var _isChecking = false
	
	static var isOn: Bool {
		UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
	}
	
	private init() {
		if
			let data = UserDefaults.standard.data(forKey: Self._watchedKey),
			let saved = try? JSONDecoder().decode([Watched].self, from: data)
		{
			watched = saved
		}
	}
	
	private func _save() {
		guard let data = try? JSONEncoder().encode(watched) else { return }
		UserDefaults.standard.set(data, forKey: Self._watchedKey)
	}
	
	// MARK: Watching
	
	func isWatching(_ id: Int) -> Bool {
		watched.contains { $0.id == id }
	}
	
	func watch(_ result: StoreResult) {
		guard !isWatching(result.id) else { return }
		let app = result.app
		watched.append(Watched(
			id: app.id,
			bundleID: app.bundleID,
			name: app.name,
			seller: app.developer,
			icon: app.icon,
			region: result.home == .yes ? StoreRegion.home : result.regions.first ?? StoreRegion.home,
			latest: app.version,
			seen: app.version
		))
		_save()
	}
	
	func stopWatching(_ id: Int) {
		watched.removeAll { $0.id == id }
		_save()
	}
	
	/// Its page was opened, so its newest version isn't news anymore.
	func looked(at app: StoreApp) {
		guard let index = watched.firstIndex(where: { $0.id == app.id }) else { return }
		watched[index].latest = app.version
		watched[index].seen = app.version
		_save()
	}
	
	// MARK: The Library
	
	/// What the App Store has, if it's newer and runs on this device
	func newer(than version: String?, of identifier: String?) -> StoreResult? {
		guard
			Self.isOn,
			let version, !version.isEmpty,
			let identifier,
			let listing = listings[identifier.lowercased()],
			listing.app.isSupported,
			InstalledAppTracker.compare(listing.app.version, to: version) == .newer
		else {
			return nil
		}
		return listing
	}
	
	/// The same, for an app in the Library. One with a source hears about updates from there.
	func newer(than app: AppInfoPresentable) -> StoreResult? {
		// the quick part first, because the Library asks for every app on every redraw
		guard let listing = newer(than: app.version, of: app.identifier), !Self._hasSource(app) else { return nil }
		return listing
	}
	
	private static func _hasSource(_ app: AppInfoPresentable) -> Bool {
		app.source != nil || Storage.shared.sourceMetadata(for: app) != nil
	}
	
	/// Everything in the Library that only the App Store could have news about
	var library: [(name: String, version: String, identifier: String)] {
		var seen: Set<String> = []
		var found: [(name: String, version: String, identifier: String)] = []
		func add(_ name: String?, _ version: String?, _ identifier: String?) {
			guard
				let identifier, !identifier.isEmpty,
				identifier.lowercased() != KwillUpdate.ownID.lowercased(),
				seen.insert(identifier.lowercased()).inserted
			else {
				return
			}
			found.append((name ?? .localized("Unknown"), version ?? "", identifier))
		}
		if LiteHost.isActive {
			LiteApps.shared.apps.forEach { add($0.name, $0.version, $0.identifier) }
		}
		let apps = Storage.shared.getAllSigned().map { $0 as AppInfoPresentable }
			+ Storage.shared.getAllImported().map { $0 as AppInfoPresentable }
		for app in apps where !Self._hasSource(app) && !TVApp.isTV(app) && !KwillUpdate.isRunning(app.uuid) {
			add(app.name, app.version, app.identifier)
		}
		return found
	}
	
	// MARK: Checking
	
	/// Looks again if the last time was a while ago.
	func checkIfDue() async {
		guard Date().timeIntervalSince(_lastCheck) > 3600 else { return }
		await check()
	}
	
	func check() async {
		guard !_isChecking else { return }
		_isChecking = true
		defer { _isChecking = false }
		var isReached = await _checkWatched()
		if Self.isOn {
			isReached = await _checkLibrary() && isReached
		}
		if isReached { _lastCheck = Date() }
	}
	
	private func _checkWatched() async -> Bool {
		guard !watched.isEmpty else { return true }
		var isReached = true
		for (region, apps) in Dictionary(grouping: watched, by: \.region) {
			guard let found = try? await StoreService.lookup(ids: apps.map(\.id), in: region) else {
				isReached = false
				continue
			}
			for app in found {
				// it may have been removed during the wait
				guard let index = watched.firstIndex(where: { $0.id == app.id }) else { continue }
				watched[index].latest = app.version
				watched[index].name = app.name
				watched[index].icon = app.icon ?? watched[index].icon
			}
		}
		_save()
		return isReached
	}
	
	/// Asks this country's store first, and a few others about what it doesn't have.
	private func _checkLibrary() async -> Bool {
		var missing = library.map { $0.identifier }
		guard !missing.isEmpty else {
			listings = [:]
			return true
		}
		var found: [String: StoreResult] = [:]
		let home = StoreRegion.home
		for region in StoreRegion.major.prefix(4) {
			guard !missing.isEmpty else { break }
			guard let apps = try? await StoreService.lookup(bundleIDs: missing, in: region) else {
				// what was known is better than nothing
				return false
			}
			for app in apps {
				found[app.bundleID.lowercased()] = StoreResult(app: app, regions: [region], home: region == home ? .yes : .no)
			}
			missing.removeAll { found[$0.lowercased()] != nil }
		}
		listings = found
		return true
	}
	
	// MARK: Notifications
	
	/// Everything worth a notification, by a key that stays the same for each version
	var news: [String: String] {
		var found: [String: String] = [:]
		for app in library {
			guard let listing = newer(than: app.version, of: app.identifier) else { continue }
			found["store|\(listing.id)|\(listing.app.version)"] = "\(app.name) \(listing.app.version)"
		}
		for app in watched where app.isNew {
			found["store|\(app.id)|\(app.latest)"] = "\(app.name) \(app.latest)"
		}
		return found
	}
}
