//
//  SystemChange.swift
//  Kwill
//

import Foundation

/// Notices when iOS was updated. That's when installing most often stops working, because
/// Apple changed something or the update cleared the pairing.
@MainActor
enum SystemChange {
	private static let _seenKey = "Kwill.seenSystem"
	private static let _workedKey = "Kwill.installedOnSystem"
	
	/// Also different between betas, which can share a version number
	private static let _current = ProcessInfo.processInfo.operatingSystemVersionString
	
	/// True once after every update of iOS
	static func isNew() -> Bool {
		let defaults = UserDefaults.standard
		let seen = defaults.string(forKey: _seenKey)
		guard seen != _current else { return false }
		defaults.set(_current, forKey: _seenKey)
		return seen != nil
	}
	
	/// An install without a server just worked.
	static func installWorked() {
		guard UserDefaults.standard.string(forKey: _workedKey) != _current else { return }
		UserDefaults.standard.set(_current, forKey: _workedKey)
	}
	
	/// It used to work, and hasn't since iOS was updated.
	static var brokeInstalls: Bool {
		guard let worked = UserDefaults.standard.string(forKey: _workedKey) else { return false }
		return worked != _current
	}
}
