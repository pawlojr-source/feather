//
//  ReadyToInstall.swift
//  Kwill
//

import Foundation

/// Finds imported apps that arrived already signed, so they can be installed as they are.
///
/// iOS has the final say. This only decides which button Kwill offers first, so when
/// anything doesn't add up the answer is no.
@MainActor
enum ReadyToInstall {
	/// How long each app's signature lasts, or `.distantPast` when it can't be used.
	/// Imported apps don't change, so each one is only read once.
	private static var _expirations: [String: Date] = [:]
	
	/// The devices Kwill's own profile allows. This iPhone is one of them.
	private static let _ownDevices: Set<String> = {
		let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
		return Set(url.flatMap { CertificateReader($0).decoded?.ProvisionedDevices } ?? [])
	}()
	
	static func check(_ app: AppInfoPresentable) -> Bool {
		guard !app.isSigned, let uuid = app.uuid else { return false }
		// these are never signed by Kwill
		if AppStoreCopy.isLocked(app) { return true }
		if let known = _expirations[uuid] { return known > Date() }
		// still being imported, so look again later
		guard let url = Storage.shared.getAppDirectory(for: app) else { return false }
		let expiration = _expiration(of: url) ?? .distantPast
		_expirations[uuid] = expiration
		return expiration > Date()
	}
	
	private static func _expiration(of app: URL) -> Date? {
		let profileURL = app.appendingPathComponent("embedded.mobileprovision")
		guard
			FileManager.default.fileExists(atPath: profileURL.path),
			let profile = CertificateReader(profileURL).decoded,
			let info = NSDictionary(contentsOf: app.appendingPathComponent("Info.plist")),
			let bundleID = info["CFBundleIdentifier"] as? String,
			let executable = info["CFBundleExecutable"] as? String,
			profile.covers(bundleID) == true,
			let binary = BinaryInfo(app.appendingPathComponent(executable)),
			!binary.isEncrypted,
			!binary.isForSimulator,
			// a profile left behind by an older signature doesn't match the app itself
			let signedID = binary.entitlements["application-identifier"] as? String,
			(profile.ApplicationIdentifierPrefix ?? profile.TeamIdentifier).contains(where: { "\($0).\(bundleID)" == signedID })
		else {
			return nil
		}
		
		// company certificates cover every device, the rest list the ones they allow
		guard
			profile.ProvisionsAllDevices == true ||
			!_ownDevices.isDisjoint(with: profile.ProvisionedDevices ?? [])
		else {
			return nil
		}
		return profile.ExpirationDate
	}
}
