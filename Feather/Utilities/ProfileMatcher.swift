//
//  ProfileMatcher.swift
//  Kwill
//

import Foundation

// MARK: - Certificate extension: App ID
extension Certificate {
	/// The bundle IDs this profile covers, without the team prefix, such as "com.*"
	var appIDPattern: String? {
		guard
			let full = Entitlements?["application-identifier"]?.value as? String,
			let dot = full.firstIndex(of: ".")
		else {
			return nil
		}
		let pattern = String(full[full.index(after: dot)...])
		return pattern.isEmpty ? nil : pattern
	}
	
	/// Made for Apple TV, which makes it no use for apps on this device
	var isForTV: Bool { Platform.contains("tvOS") && !Platform.contains("iOS") }
	
	/// Whether this profile can be used for a bundle ID, or nil if that can't be worked out.
	func covers(_ bundleID: String) -> Bool? {
		guard let pattern = appIDPattern else { return nil }
		guard pattern.hasSuffix("*") else { return pattern == bundleID }
		
		let prefix = String(pattern.dropLast())
		return bundleID.hasPrefix(prefix) && bundleID.count > prefix.count
	}
}

// MARK: - ProfileMatcher
@MainActor
enum ProfileMatcher {
	/// The index of the certificate that fits a bundle ID best.
	///
	/// One made for exactly this app wins. Between wildcards, Ad Hoc goes first, because apps
	/// signed for development need Developer Mode. Then the closest, then the longest lasting.
	/// - Parameter onlyDevelopment: For apps that don't work with any other kind
	static func bestIndex(
		in certificates: [CertificatePair],
		for bundleID: String,
		onlyDevelopment: Bool = false
	) -> Int? {
		let candidates = certificates.enumerated().compactMap { index, pair -> (index: Int, isExact: Bool, isAdHoc: Bool, length: Int, end: Date)? in
			guard
				!pair.revoked,
				let profile = Storage.shared.getProvisionFileDecoded(for: pair),
				profile.ExpirationDate > Date(),
				profile.covers(bundleID) == true,
				!profile.isForTV,
				!onlyDevelopment || profile.isDevelopment,
				let pattern = profile.appIDPattern
			else {
				return nil
			}
			let isExact = !pattern.hasSuffix("*")
			return (index, isExact, !profile.isDevelopment, pattern.count, profile.ExpirationDate)
		}
		
		return candidates.max { a, b in
			if a.isExact != b.isExact { return b.isExact }
			if a.isAdHoc != b.isAdHoc { return b.isAdHoc }
			if a.length != b.length { return a.length < b.length }
			return a.end < b.end
		}?.index
	}
	
	/// Why signing with this certificate won't give an app that installs, or nil if it looks fine.
	static func problem(with pair: CertificatePair, for bundleID: String?) -> String? {
		if pair.revoked {
			return .localized("Apple has revoked this certificate, so the app won't open.")
		}
		guard let profile = Storage.shared.getProvisionFileDecoded(for: pair) else { return nil }
		
		if profile.ExpirationDate <= Date() {
			return .localized("This certificate has expired, so the app won't install.")
		}
		if profile.isForTV {
			return .localized("This profile is for Apple TV, so the app won't install on this device.")
		}
		if let bundleID, profile.covers(bundleID) == false {
			return .localized(
				"This certificate covers %@, but the app is %@. Add a certificate that covers it, or change the app's identifier.",
				arguments: profile.appIDPattern ?? "", bundleID
			)
		}
		return nil
	}
}
