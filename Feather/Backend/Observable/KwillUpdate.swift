//
//  KwillUpdate.swift
//  Kwill
//

import UIKit
import Zip

/// Updates Kwill from inside Kwill: the new file is signed like the one that's running
/// and installed over it.
@MainActor
enum KwillUpdate {
	/// What Kwill's own builds are called before anyone signs them
	private nonisolated static let _originalID = "com.kewp.kwill"
	
	nonisolated static var ownID: String { Bundle.main.bundleIdentifier ?? _originalID }
	
	static var build: String {
		String((Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "").prefix(7))
	}
	
	enum Blocker {
		case installation
		case certificate
		
		var message: String {
			switch self {
			case .installation:
				.localized("iOS won't let Kwill replace itself with the Server method. Switch to On-Device or iDevice first.")
			case .certificate:
				.localized("Kwill needs a certificate from the same team it's signed with now, and it has to cover %@. Anything else would install as a separate app.", arguments: KwillUpdate.ownID)
			}
		}
	}
	
	static var blocker: Blocker? {
		if UserDefaults.standard.integer(forKey: "Feather.installationMethod") == 0 { return .installation }
		return certificate == nil ? .certificate : nil
	}
	
	/// What the running copy was signed with
	private static let _ownProfile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
		.flatMap { CertificateReader($0).decoded }
	
	/// When the running copy stops opening
	static var expiration: Date? { _ownProfile?.ExpirationDate }
	
	/// iOS only installs over an app from the same team, and Kwill's saved keys need it too.
	static var certificate: CertificatePair? {
		guard let own = _ownProfile else { return nil }
		let certificates = Storage.shared.getAllCertificates().filter {
			Storage.shared.getProvisionFileDecoded(for: $0)?.TeamIdentifier == own.TeamIdentifier
		}
		// one that allows the VPN beats one that doesn't
		let withVPN = certificates.filter {
			Storage.shared.getProvisionFileDecoded(for: $0)?.Entitlements?["com.apple.developer.networking.networkextension"] != nil
		}
		return ProfileMatcher.bestIndex(in: withVPN, for: ownID).map { withVPN[$0] }
			?? ProfileMatcher.bestIndex(in: certificates, for: ownID).map { certificates[$0] }
	}
	
	/// Whether every part gets a profile with the permissions it needs
	static func canSign(_ parts: [AppPart], with certificate: CertificatePair) -> Bool {
		guard let profile = Storage.shared.getProvisionFileDecoded(for: certificate) else { return false }
		return ExtensionSigning.match(parts, signedWith: certificate).missing.isEmpty
			&& !parts.filter(\.isMain).contains {
				ExtensionSigning.missingPermissions(for: $0, in: profile).contains(where: \.isEssential)
			}
	}
	
	// MARK: The file
	
	/// GitHub hands builds out as a .zip with the .ipa inside, so both work.
	nonisolated static func app(in file: URL) throws -> URL {
		guard file.pathExtension.lowercased() == "zip" else { return file }
		let folder = FileManager.default.temporaryDirectory
			.appendingPathComponent("KwillUpdate_\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		try ArchiveSafety.checkZip(at: file)
		try Zip.unzipFile(file, destination: folder, overwrite: true, password: nil)
		let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
		guard let app = files.first(where: { $0.pathExtension.lowercased() == "ipa" }) else {
			throw Failure.noApp
		}
		return app
	}
	
	/// Packs the running copy back into an .ipa, so it can be signed again without a file.
	nonisolated static func packRunningCopy() throws -> URL {
		let manager = FileManager.default
		// finished imports are cleaned out of this folder
		let folder = manager.temporaryDirectory
			.appendingPathComponent("FeatherDownloads", isDirectory: true)
			.appendingPathComponent(UUID().uuidString, isDirectory: true)
		let payload = folder.appendingPathComponent("Payload", isDirectory: true)
		try manager.createDirectory(at: payload, withIntermediateDirectories: true)
		try manager.copyItem(at: Bundle.main.bundleURL, to: payload.appendingPathComponent(Bundle.main.bundleURL.lastPathComponent))
		let zip = folder.appendingPathComponent("Kwill.zip")
		try Zip.zipFiles(paths: [payload], zipFilePath: zip, password: nil, compression: .NoCompression, progress: nil)
		try? manager.removeItem(at: payload)
		let ipa = folder.appendingPathComponent("Kwill.ipa")
		try manager.moveItem(at: zip, to: ipa)
		return ipa
	}
	
	/// The build inside, or nil when the app isn't Kwill
	static func buildNumber(of app: AppInfoPresentable) -> String? {
		guard
			let url = Storage.shared.getAppDirectory(for: app),
			let info = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist")),
			let identifier = info["CFBundleIdentifier"] as? String,
			identifier == _originalID || identifier == ownID
		else {
			return nil
		}
		return String((info["CFBundleVersion"] as? String ?? "").prefix(7))
	}
	
	// MARK: Afterwards
	
	/// The copy iOS was asked to install, kept so the next launch can tell if it did
	private struct Pending: Codable {
		let uuid: String
		let from: String
	}
	
	private static let _pendingKey = "Kwill.pendingUpdate"
	private static let _lastBuildKey = "Kwill.lastBuild"
	private static let _lastUpdatedKey = "Kwill.lastUpdated"
	private static var _didCheck = false
	
	static var fullVersion: String { "\(Bundle.main.version) (\(build))" }
	
	static var lastUpdated: Date? {
		UserDefaults.standard.object(forKey: _lastUpdatedKey) as? Date ?? _runningCopy?.date
	}
	
	/// The Library's copy of the Kwill that's running, when Kwill installed it itself
	private static var _runningCopy: Signed? {
		Storage.shared.getAllSigned().first { copy in
			guard let uuid = copy.uuid else { return false }
			return isRunning(uuid)
		}
	}
	
	/// Every signed copy carries its own mark, so this is right even for the same version.
	static func isRunning(_ uuid: String?) -> Bool {
		guard let uuid else { return false }
		return _marks.contains(InstalledAppTracker.typeIdentifier(for: uuid))
	}
	
	private static let _marks: Set<String> = {
		let types = Bundle.main.infoDictionary?["UTExportedTypeDeclarations"] as? [[String: Any]] ?? []
		return Set(types.compactMap { $0["UTTypeIdentifier"] as? String })
	}()
	
	static func willInstall(uuid: String?) {
		guard let uuid, let data = try? JSONEncoder().encode(Pending(uuid: uuid, from: fullVersion)) else { return }
		UserDefaults.standard.set(data, forKey: _pendingKey)
	}
	
	static func didNotInstall() {
		UserDefaults.standard.removeObject(forKey: _pendingKey)
	}
	
	/// Says how the update went, the first time Kwill opens after one.
	static func reportResult() {
		guard !_didCheck else { return }
		_didCheck = true
		
		let defaults = UserDefaults.standard
		let pending = defaults.data(forKey: _pendingKey).flatMap { try? JSONDecoder().decode(Pending.self, from: $0) }
		let lastBuild = defaults.string(forKey: _lastBuildKey)
		let copy = _runningCopy
		defaults.removeObject(forKey: _pendingKey)
		defaults.set(build, forKey: _lastBuildKey)
		
		let isUpdated: Bool
		if let pending, isRunning(pending.uuid) {
			isUpdated = true
		} else if let lastBuild {
			// also catches one that was installed some other way
			isUpdated = lastBuild != build
		} else {
			// versions before this one didn't keep track; a new Kwill has no copy of itself yet
			isUpdated = copy != nil
		}
		
		let title: String
		let message: String
		if isUpdated {
			defaults.set(copy?.date ?? Date(), forKey: _lastUpdatedKey)
			title = .localized("Update Complete")
			if let from = pending?.from, from != fullVersion {
				message = .localized("Kwill went from %@ to %@.", arguments: from, fullVersion)
			} else {
				message = .localized("You're on Kwill %@.", arguments: fullVersion)
			}
		} else if pending != nil {
			title = .localized("Update Didn't Finish")
			message = .localized("You're still on Kwill %@. Try again, and let its icon finish loading before you open it.", arguments: fullVersion)
		} else {
			return
		}
		
		Task { @MainActor in
			// lets the first screen settle
			try? await Task.sleep(nanoseconds: 800_000_000)
			UIAlertController.showAlertWithOk(title: title, message: message)
		}
	}
	
	enum Failure: LocalizedError {
		case noApp
		
		var errorDescription: String? {
			.localized("There's no .ipa in that file.")
		}
	}
}
