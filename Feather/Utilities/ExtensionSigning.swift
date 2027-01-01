//
//  ExtensionSigning.swift
//  Kwill
//

import Foundation
import UIKit

/// Finds the right profile for every extension in an app. Apple wants each one signed
/// for its own identifier, and some, such as VPNs, need permissions of their own.
@MainActor
enum ExtensionSigning {
	struct Match {
		/// Profiles to use, by the extension's path. Anything else uses the app's profile.
		var profiles: [String: URL] = [:]
		/// Extensions that iOS won't accept with what Kwill has
		var missing: [AppPart] = []
	}
	
	/// - Parameter pair: The certificate the app itself is signed with
	static func match(_ parts: [AppPart], signedWith pair: CertificatePair) -> Match {
		let extensions = parts.filter { !$0.isMain }
		guard
			!extensions.isEmpty,
			let main = Storage.shared.getProvisionFileDecoded(for: pair)
		else {
			return Match()
		}
		
		let candidates = _candidates(for: pair, team: main.TeamIdentifier)
		var match = Match()
		for part in extensions {
			let fitting = candidates
				.filter { $0.profile.covers(part.bundleID) == true && _hasEssentials($0.profile, part) }
				.max { a, b in
					let isExactA = a.profile.appIDPattern == part.bundleID
					let isExactB = b.profile.appIDPattern == part.bundleID
					if isExactA != isExactB { return isExactB }
					return a.profile.ExpirationDate < b.profile.ExpirationDate
				}
			
			if let fitting, fitting.profile.appIDPattern == part.bundleID {
				match.profiles[part.path] = fitting.url
			} else if main.covers(part.bundleID) == true, _hasEssentials(main, part) {
				// a wildcard for the app covers this too
				continue
			} else if let fitting {
				match.profiles[part.path] = fitting.url
			} else {
				match.missing.append(part)
			}
		}
		return match
	}
	
	/// Permissions the app was built with that its profile doesn't give
	static func missingPermissions(for part: AppPart, in profile: Certificate) -> [AppPermission] {
		AppPermission.used(by: part).filter { !$0.isGranted(by: profile, to: part) }
	}
	
	private static func _hasEssentials(_ profile: Certificate, _ part: AppPart) -> Bool {
		!missingPermissions(for: part, in: profile).contains(where: \.isEssential)
	}
	
	/// Profiles that work with the same certificate, as an app can only have one
	private static func _candidates(
		for pair: CertificatePair,
		team: [String]
	) -> [(profile: Certificate, url: URL)] {
		guard let signer = DeveloperAccount.certificateData(of: pair) else { return [] }
		return Storage.shared.getAllCertificates().compactMap { other in
			guard
				!other.revoked,
				let url = Storage.shared.getFile(.provision, from: other),
				let profile = Storage.shared.getProvisionFileDecoded(for: other),
				profile.ExpirationDate > Date(),
				profile.TeamIdentifier == team,
				profile.DeveloperCertificates?.contains(signer) == true
			else {
				return nil
			}
			return (profile, url)
		}
	}
}

extension Certificate {
	/// Made for testing apps, which also lets them load code that was signed on the device
	var isDevelopment: Bool {
		Entitlements?["get-task-allow"]?.value as? Bool == true
	}
}

/// What could stop an app from working, worked out before it's signed.
struct AppCheck {
	struct Finding: Identifiable {
		enum Level {
			/// Signing it is pointless
			case blocker
			/// Something won't work until it's dealt with
			case warning
			/// Good to know
			case note
		}
		
		let id: String
		let level: Level
		let title: String
		let detail: String
	}
	
	var findings: [Finding] = []
	/// The parts that need a profile of their own
	var needsProfiles: [AppPart] = []
	
	var blocker: Finding? { findings.first { $0.level == .blocker } }
	var missingExtensions: [AppPart] { needsProfiles.filter { !$0.isMain } }
	
	/// - Parameters:
	///   - parts: The app and the extensions that stay in it, with their final identifiers
	///   - info: The app's Info.plist
	///   - ignoresMinimum: The app's minimum iOS version is being changed
	@MainActor
	static func run(
		_ parts: [AppPart],
		info: [String: Any],
		certificate: CertificatePair?,
		ignoresMinimum: Bool
	) -> AppCheck {
		var check = AppCheck()
		
		if parts.contains(where: { $0.info?.isEncrypted == true }) {
			check.findings.append(Finding(
				id: "encrypted",
				level: .blocker,
				title: .localized("Still Locked by the App Store"),
				detail: .localized("This copy only opens for the Apple Account that downloaded it, so signing it won't work.")
			))
		}
		if parts.first(where: \.isMain)?.info?.isForSimulator == true {
			check.findings.append(Finding(
				id: "simulator",
				level: .blocker,
				title: .localized("Not Made for iPhone"),
				detail: .localized("This was built for the simulator on a Mac. Look for the version for devices.")
			))
		}
		if
			!ignoresMinimum,
			let minimum = info["MinimumOSVersion"] as? String,
			UIDevice.current.systemVersion.compare(minimum, options: .numeric) == .orderedAscending
		{
			check.findings.append(Finding(
				id: "minimum",
				level: .blocker,
				title: .localized("Needs iOS %@", arguments: minimum),
				detail: .localized("This iPhone has iOS %@. Look for an older version of the app.", arguments: UIDevice.current.systemVersion)
			))
		}
		if
			UIDevice.current.userInterfaceIdiom == .phone,
			let families = info["UIDeviceFamily"] as? [Int],
			!families.isEmpty,
			!families.contains(1)
		{
			check.findings.append(Finding(
				id: "family",
				level: .blocker,
				title: .localized("Not Made for iPhone"),
				detail: .localized("This app only runs on other devices, such as an iPad.")
			))
		}
		
		guard
			let certificate,
			let main = parts.first(where: \.isMain),
			let profile = Storage.shared.getProvisionFileDecoded(for: certificate)
		else {
			return check
		}
		
		if runsOtherApps(info), !profile.isDevelopment {
			check.findings.append(Finding(
				id: "development",
				level: .blocker,
				title: .localized("Needs a Development Certificate"),
				detail: .localized("This app runs other apps inside itself, which iOS only allows with a Development certificate and profile.")
			))
		}
		
		let missing = ExtensionSigning.missingPermissions(for: main, in: profile)
		let essential = missing.filter(\.isEssential)
		if !essential.isEmpty {
			check.needsProfiles.append(main)
			check.findings.append(Finding(
				id: "permissions",
				level: .warning,
				title: .localized("Your Profile Is Missing a Permission"),
				detail: .localized("The app needs %@, and won't do much without it.", arguments: _list(essential))
			))
		}
		
		let match = ExtensionSigning.match(parts, signedWith: certificate)
		if !match.missing.isEmpty {
			check.needsProfiles += match.missing
			check.findings.append(Finding(
				id: "extensions",
				level: .warning,
				title: .localized("Extensions Need Their Own Profile"),
				detail: match.missing.map(\.name).joined(separator: ", ")
			))
		}
		
		let others = missing.filter { !$0.isEssential }
		if !others.isEmpty {
			check.findings.append(Finding(
				id: "others",
				level: .note,
				title: .localized("Some Features Won't Work"),
				detail: .localized("Your profile doesn't include %@. The rest of the app should be fine.", arguments: _list(others))
			))
		}
		return check
	}
	
	/// Whether an app only works when it's signed for development
	static func needsDevelopment(_ app: AppInfoPresentable) -> Bool {
		guard
			let url = Storage.shared.getAppDirectory(for: app),
			let info = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist")) as? [String: Any]
		else {
			return false
		}
		return runsOtherApps(info)
	}
	
	/// LiveContainer, and Kwill Lite, which is built on it
	static func runsOtherApps(_ info: [String: Any]) -> Bool {
		let types = info["CFBundleURLTypes"] as? [[String: Any]] ?? []
		return types.contains { ($0["CFBundleURLSchemes"] as? [String])?.contains("livecontainer") == true }
	}
	
	private static func _list(_ permissions: [AppPermission]) -> String {
		ListFormatter.localizedString(byJoining: permissions.map(\.title))
	}
}
