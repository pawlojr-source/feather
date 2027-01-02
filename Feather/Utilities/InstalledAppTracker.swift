//
//  InstalledAppTracker.swift
//  Kwill
//

import CryptoKit
import Foundation
import UIKit
import UniformTypeIdentifiers

/// Works out whether a signed app is still installed.
///
/// iOS doesn't let sandboxed apps list other apps, so signing adds a unique
/// exported type to each app's Info.plist. iOS registers the type when the app
/// is installed and drops it when the app is removed or replaced.
final class InstalledAppTracker: ObservableObject {
	enum VersionRelation: Equatable {
		case notInstalled
		case same
		case newer
		case older
		case unknown
	}
	
	private struct Record: Codable {
		var bundleID: String
		var version: String
		var uuid: String
	}
	
	private static let _historyName = "installedApps"
	
	static let shared = InstalledAppTracker()
	
	/// Changes whenever views should look the types up again.
	@Published private(set) var revision = 0
	private var _observer: NSObjectProtocol?
	private var _resignObserver: NSObjectProtocol?
	private var _lastResign = Date.distantPast
	/// Apps that didn't launch when asked, so they're treated as not installed
	private var _failedToOpen: Set<String> = []
	/// App Store copies have to stay as they are, so they can't carry a marker. These are
	/// the ones Kwill installed, by identifier, until one doesn't open.
	private var _asIs = UserDefaults.standard.dictionary(forKey: InstalledAppTracker._asIsKey) as? [String: String] ?? [:]
	private static let _asIsKey = "Kwill.installedAsIs"
	
	private init() {
		_observer = NotificationCenter.default.addObserver(
			forName: UIApplication.didBecomeActiveNotification,
			object: nil,
			queue: .main
		) { [weak self] _ in
			self?.refresh()
		}
		_resignObserver = NotificationCenter.default.addObserver(
			forName: UIApplication.willResignActiveNotification,
			object: nil,
			queue: .main
		) { [weak self] _ in
			self?._lastResign = Date()
		}
	}
	
	/// Opens an app. If Kwill is still in front a moment later the app isn't there.
	@MainActor
	func open(identifier: String, uuid: String?) {
		let start = Date()
		UIApplication.openApp(with: identifier)
		
		Task { @MainActor in
			try? await Task.sleep(nanoseconds: 3_000_000_000)
			guard
				let uuid,
				_lastResign < start,
				UIApplication.shared.applicationState == .active
			else {
				return
			}
			_failedToOpen.insert(uuid)
			forgetAsIs(identifier)
			revision += 1
		}
	}
	
	/// Call this when an app is being installed again.
	func clearFailure(uuid: String?) {
		guard let uuid, _failedToOpen.remove(uuid) != nil else { return }
		revision += 1
	}
	
	/// Refreshes now and again shortly after, as iOS can take a moment to update.
	func refresh() {
		for delay in [0.0, 2.0, 6.0] {
			DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
				self?.revision += 1
			}
		}
	}
	
	func isInstalled(uuid: String?) -> Bool {
		guard let uuid, !_failedToOpen.contains(uuid) else { return false }
		return _asIs.values.contains(uuid) || UTType(Self.typeIdentifier(for: uuid)) != nil
	}
	
	// MARK: App Store copies
	
	func rememberAsIs(uuid: String?, bundleID: String?) {
		guard let uuid, let bundleID, !bundleID.isEmpty else { return }
		_asIs[bundleID.lowercased()] = uuid
		UserDefaults.standard.set(_asIs, forKey: Self._asIsKey)
		revision += 1
	}
	
	/// It was deleted, or replaced by a signed copy.
	func forgetAsIs(_ bundleID: String?) {
		guard let bundleID, _asIs.removeValue(forKey: bundleID.lowercased()) != nil else { return }
		UserDefaults.standard.set(_asIs, forKey: Self._asIsKey)
		revision += 1
	}
	
	func isAsIs(_ bundleID: String?) -> Bool {
		bundleID.map { _asIs[$0.lowercased()] != nil } ?? false
	}
	
	/// How an App Store copy relates to the one that's installed. Signed copies don't count,
	/// because it can't replace them.
	func asIsRelation(bundleID: String?, version: String?) -> VersionRelation {
		isAsIs(bundleID) ? relation(bundleID: bundleID, version: version) : .notInstalled
	}
	
	static func typeIdentifier(for uuid: String) -> String {
		// apps already installed carry this, so it must never change
		return "com.kewp.kwill.installed.\(uuid.lowercased())"
	}
	
	static func bundleTypeIdentifier(for bundleID: String) -> String {
		let hash = SHA256.hash(data: Data(bundleID.lowercased().utf8))
			.prefix(12)
			.map { String(format: "%02x", $0) }
			.joined()
		return "com.kewp.kwill.installed.bundle.\(hash)"
	}
	
	static func addMarker(to infoDictionary: NSMutableDictionary, uuid: String, bundleID: String?) {
		let prefix = typeIdentifier(for: "")
		var types = infoDictionary["UTExportedTypeDeclarations"] as? [[String: Any]] ?? []
		
		// drop markers left over from an earlier signing
		types.removeAll { ($0["UTTypeIdentifier"] as? String)?.hasPrefix(prefix) == true || ($0["UTTypeIdentifier"] as? String)?.hasPrefix("com.kewp.kwill.installed.bundle.") == true }
		types.append([
			"UTTypeIdentifier": typeIdentifier(for: uuid),
			"UTTypeDescription": "Kwill Install Marker",
			"UTTypeConformsTo": ["public.data"],
			"UTTypeTagSpecification": [String: Any]()
		])
		if let bundleID, !bundleID.isEmpty {
			types.append([
				"UTTypeIdentifier": bundleTypeIdentifier(for: bundleID),
				"UTTypeDescription": "Kwill Bundle Marker",
				"UTTypeConformsTo": ["public.data"],
				"UTTypeTagSpecification": [String: Any]()
			])
		}
		
		infoDictionary["UTExportedTypeDeclarations"] = types
	}
	
	func isInstalled(bundleID: String?) -> Bool {
		guard let bundleID, !bundleID.isEmpty else { return false }
		return UTType(Self.bundleTypeIdentifier(for: bundleID)) != nil
	}
	
	/// The Library asks for every app on every redraw, and the Keychain is slow
	private static var _keptHistory: [String: Record]?
	private static let _historyLock = NSLock()
	
	private static func _history() -> [String: Record] {
		_historyLock.lock()
		defer { _historyLock.unlock() }
		if let _keptHistory { return _keptHistory }
		guard
			let data = SecretStore.read(_historyName),
			let records = try? JSONDecoder().decode([String: Record].self, from: data)
		else {
			// not kept, because it may only be out of reach for now
			return [:]
		}
		_keptHistory = records
		return records
	}
	
	private static func _saveHistory(_ records: [String: Record]) {
		guard let data = try? JSONEncoder().encode(records) else { return }
		_historyLock.lock()
		defer { _historyLock.unlock() }
		try? SecretStore.save(data, as: _historyName)
		_keptHistory = records
	}
	
	func rememberInstalled(uuid: String?, bundleID: String?, version: String?) {
		guard let bundleID, !bundleID.isEmpty, let uuid, !uuid.isEmpty else { return }
		var records = Self._history()
		records[bundleID.lowercased()] = Record(bundleID: bundleID, version: version ?? "", uuid: uuid)
		Self._saveHistory(records)
	}
	
	func installedRecord(for bundleID: String) -> (version: String, uuid: String)? {
		guard let record = Self._history()[bundleID.lowercased()] else { return nil }
		guard isInstalled(bundleID: bundleID) || isInstalled(uuid: record.uuid) else { return nil }
		return (record.version, record.uuid)
	}
	
	func relation(bundleID: String?, version: String?) -> VersionRelation {
		guard let bundleID, !bundleID.isEmpty else { return .notInstalled }
		let record = Self._history()[bundleID.lowercased()]
		let markerInstalled = isInstalled(bundleID: bundleID) || (record != nil && isInstalled(uuid: record?.uuid))
		guard markerInstalled else { return .notInstalled }
		guard let record, !record.version.isEmpty, let version, !version.isEmpty else { return .unknown }
		return Self.compare(version, to: record.version)
	}
	
	/// How a version relates to the one that's installed
	static func compare(_ version: String, to installed: String) -> VersionRelation {
		if version == installed { return .same }
		let lhs = version.split(separator: ".").map { Int($0) ?? 0 }
		let rhs = installed.split(separator: ".").map { Int($0) ?? 0 }
		for i in 0..<max(lhs.count, rhs.count) {
			let a = i < lhs.count ? lhs[i] : 0
			let b = i < rhs.count ? rhs[i] : 0
			if a != b { return a > b ? .newer : .older }
		}
		return .same
	}
	
	@MainActor
	func backfillFromLibrary() {
		for app in Storage.shared.getAllSigned() {
			guard
				let uuid = app.uuid,
				let bundleID = app.identifier,
				isInstalled(uuid: uuid)
			else { continue }
			if Self._history()[bundleID.lowercased()] == nil {
				rememberInstalled(uuid: uuid, bundleID: bundleID, version: app.version)
			}
		}
	}
}
