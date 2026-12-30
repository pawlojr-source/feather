//
//  InstallCheck.swift
//  Quill
//

import Foundation

/// Looks for things that would make iOS refuse an app, before the install starts.
enum InstallCheck {
	/// Plain descriptions of anything wrong. Don't call this on the main thread.
	static func problems(appURL: URL?, usesFullyLocal: Bool) -> [String] {
		var problems: [String] = []
		
		if usesFullyLocal {
			switch LocalCertificate.status() {
			case .untrusted:
				problems.append(.localized("The Fully Local certificate isn't trusted yet. Finish setting it up in Settings, Installation."))
			case .expired:
				problems.append(.localized("The Fully Local certificate has expired. Replace it in Settings, Installation."))
			case .unreadable:
				problems.append(.localized("The Fully Local certificate can't be read. Replace it in Settings, Installation."))
			case .missing, .ready:
				// a missing certificate has its own message
				break
			}
		}
		
		guard
			let appURL,
			let info = NSDictionary(contentsOf: appURL.appendingPathComponent("Info.plist"))
		else {
			return problems
		}
		
		if let minimum = info["MinimumOSVersion"] as? String, !_isSupported(minimum) {
			problems.append(.localized("This app needs iOS %@ or later.", arguments: minimum))
		}
		
		let profileURL = appURL.appendingPathComponent("embedded.mobileprovision")
		guard FileManager.default.fileExists(atPath: profileURL.path) else {
			problems.append(.localized("This app isn't signed. Sign it first."))
			return problems
		}
		
		if let profile = CertificateReader(profileURL).decoded {
			if profile.ExpirationDate <= Date() {
				problems.append(.localized("The certificate this app was signed with has expired. Sign it again with a newer one."))
			}
			if let bundleID = info["CFBundleIdentifier"] as? String, profile.covers(bundleID) == false {
				problems.append(.localized(
					"The app is %@, but the certificate it was signed with only covers %@.",
					arguments: bundleID, profile.appIDPattern ?? ""
				))
			}
		}
		
		return problems
	}
	
	private static func _isSupported(_ version: String) -> Bool {
		let parts = version.split(separator: ".").map { Int($0) ?? 0 }
		guard let major = parts.first else { return true }
		return ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(
			majorVersion: major,
			minorVersion: parts.count > 1 ? parts[1] : 0,
			patchVersion: parts.count > 2 ? parts[2] : 0
		))
	}
}
