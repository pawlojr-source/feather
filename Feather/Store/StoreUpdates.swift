//
//  StoreUpdates.swift
//  Kwill
//

import Foundation

/// Knows when the App Store has something newer than an app in the Library that came from
/// no source.
@MainActor
final class StoreUpdates: ObservableObject {
	static let shared = StoreUpdates()
	nonisolated static let enabledKey = "Kwill.checkAppStore"
	
	/// What the App Store has of the Library's apps, by identifier
	@Published private(set) var listings: [String: StoreResult] = [:]
	
	private var _lastCheck = Date.distantPast
	private var _isChecking = false
	
	static var isOn: Bool {
		UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
	}
	
	private init() {}
	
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
		guard Self.isOn, !_isChecking else { return }
		_isChecking = true
		defer { _isChecking = false }
		if await _checkLibrary() { _lastCheck = Date() }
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
		for region in StoreRegion.major {
			guard !missing.isEmpty else { break }
			guard let apps = try? await StoreService.lookup(bundleIDs: missing, in: region) else {
				// what was known is better than nothing
				return false
			}
			for app in apps {
				found[app.bundleID.lowercased()] = StoreResult(app: app, isAtHome: region == home)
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
		return found
	}
}
