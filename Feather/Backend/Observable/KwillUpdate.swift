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
	
	/// iOS only installs over an app from the same team, and Kwill's saved keys need it too.
	static var certificate: CertificatePair? {
		guard
			let own = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
				.flatMap({ CertificateReader($0).decoded })
		else {
			return nil
		}
		let certificates = Storage.shared.getAllCertificates().filter {
			Storage.shared.getProvisionFileDecoded(for: $0)?.TeamIdentifier == own.TeamIdentifier
		}
		return ProfileMatcher.bestIndex(in: certificates, for: ownID).map { certificates[$0] }
	}
	
	// MARK: The file
	
	/// GitHub hands builds out as a .zip with the .ipa inside, so both work.
	nonisolated static func app(in file: URL) throws -> URL {
		guard file.pathExtension.lowercased() == "zip" else { return file }
		let folder = FileManager.default.temporaryDirectory
			.appendingPathComponent("KwillUpdate_\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		try Zip.unzipFile(file, destination: folder, overwrite: true, password: nil)
		let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
		guard let app = files.first(where: { $0.pathExtension.lowercased() == "ipa" }) else {
			throw Failure.noApp
		}
		return app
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
	
	enum Failure: LocalizedError {
		case noApp
		
		var errorDescription: String? {
			.localized("There's no .ipa in that file.")
		}
	}
}
