//
//  TVApp.swift
//  Kwill
//

import Foundation

/// Tells apps made for Apple TV apart from the ones made for iPhone and iPad.
@MainActor
enum TVApp {
	/// By UUID. An app in the Library never changes, so each one is only read once.
	private static var _known: [String: Bool] = [:]
	
	static func isTV(_ app: AppInfoPresentable) -> Bool {
		// Kwill Lite has nowhere to put them
		guard !LiteHost.isActive, let uuid = app.uuid else { return false }
		if let known = _known[uuid] { return known }
		guard
			let url = Storage.shared.getAppDirectory(for: app),
			let info = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist")) as? [String: Any]
		else {
			// still being imported, so look again later
			return false
		}
		let result = Self.isTV(info)
		_known[uuid] = result
		return result
	}
	
	nonisolated static func isTV(_ info: [String: Any]) -> Bool {
		if let platforms = info["CFBundleSupportedPlatforms"] as? [String] {
			return platforms.contains("AppleTVOS")
		}
		if let platform = info["DTPlatformName"] as? String {
			return platform.lowercased() == "appletvos"
		}
		return (info["UIDeviceFamily"] as? [Int])?.contains(3) == true
	}
}
