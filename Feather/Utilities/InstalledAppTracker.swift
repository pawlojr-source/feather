//
//  InstalledAppTracker.swift
//  Quill
//

import Foundation
import UIKit
import UniformTypeIdentifiers

/// Works out whether a signed app is still installed.
///
/// iOS doesn't let sandboxed apps list other apps, so signing adds a unique
/// exported type to each app's Info.plist. iOS registers the type when the app
/// is installed and drops it when the app is removed or replaced.
final class InstalledAppTracker: ObservableObject {
	static let shared = InstalledAppTracker()
	
	/// Changes whenever views should look the types up again.
	@Published private(set) var revision = 0
	private var _observer: NSObjectProtocol?
	private var _resignObserver: NSObjectProtocol?
	private var _lastResign = Date.distantPast
	/// Apps that didn't launch when asked, so they're treated as not installed
	private var _failedToOpen: Set<String> = []
	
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
	
	/// Opens an app. If Quill is still in front a moment later the app isn't there.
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
		return UTType(Self.typeIdentifier(for: uuid)) != nil
	}
	
	static func typeIdentifier(for uuid: String) -> String {
		"com.kewp.quill.installed.\(uuid.lowercased())"
	}
	
	static func addMarker(to infoDictionary: NSMutableDictionary, uuid: String) {
		let prefix = typeIdentifier(for: "")
		var types = infoDictionary["UTExportedTypeDeclarations"] as? [[String: Any]] ?? []
		
		// drop markers left over from an earlier signing
		types.removeAll { ($0["UTTypeIdentifier"] as? String)?.hasPrefix(prefix) == true }
		types.append([
			"UTTypeIdentifier": typeIdentifier(for: uuid),
			"UTTypeDescription": "Quill Install Marker",
			"UTTypeConformsTo": ["public.data"],
			"UTTypeTagSpecification": [String: Any]()
		])
		
		infoDictionary["UTExportedTypeDeclarations"] = types
	}
}
