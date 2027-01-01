//
//  TVSigner.swift
//  Kwill
//

import Foundation
import ZsignSwift

/// Signs a copy of an app for Apple TV and packs it. The app in the Library stays as it is.
enum TVSigner {
	struct Identity {
		let profile: URL
		let p12: URL
		let password: String
	}
	
	/// The .ipa is in a folder of its own, for whoever asked to remove when they're done.
	static func sign(_ app: URL, with identity: Identity) throws -> URL {
		let manager = FileManager.default
		let parts = AppPart.all(in: app)
		guard !parts.contains(where: { $0.info?.isEncrypted == true }) else {
			throw SigningFileHandlerError.appLocked
		}
		guard !parts.contains(where: { $0.info?.isForSimulator == true }) else {
			throw TVError.badFile
		}
		
		let work = manager.temporaryDirectory.appendingPathComponent("KwillTV_\(UUID().uuidString)", isDirectory: true)
		do {
			try manager.createDirectory(at: work, withIntermediateDirectories: true)
			let copy = work.appendingPathComponent(app.lastPathComponent)
			try manager.copyItem(at: app, to: copy)
			try _clean(copy, parts: parts)
			
			var problem: Error?
			let isSigned = Zsign.sign(
				appPath: copy.path,
				provisionPath: identity.profile.path,
				p12Path: identity.p12.path,
				p12Password: identity.password,
				// named the wrong way round: this is what puts the profile in the app
				removeProvision: true,
				completion: { _, error in problem = error }
			)
			if let problem { throw problem }
			guard
				isSigned,
				manager.fileExists(atPath: copy.appendingPathComponent("embedded.mobileprovision").path)
			else {
				throw SigningFileHandlerError.signFailed
			}
			
			let ipa = try AppPackager.pack(copy, into: work.appendingPathComponent("Packed", isDirectory: true), named: "App")
			// big apps would otherwise take their size twice
			try? manager.removeItem(at: copy)
			return ipa
		} catch {
			try? manager.removeItem(at: work)
			throw error
		}
	}
	
	/// Removes what was signed for someone else
	private static func _clean(_ app: URL, parts: [AppPart]) throws {
		let manager = FileManager.default
		for part in parts {
			let profile = app.appendingPathComponent(part.path).appendingPathComponent("embedded.mobileprovision")
			if manager.fileExists(atPath: profile.path) {
				try manager.removeItem(at: profile)
			}
		}
		let signatures = (manager.enumerator(atPath: app.path)?.allObjects as? [String] ?? [])
			.filter { ($0 as NSString).lastPathComponent == "_CodeSignature" }
		for signature in signatures {
			try manager.removeItem(at: app.appendingPathComponent(signature))
		}
		
		// a list of older devices would keep it off newer ones
		let plist = app.appendingPathComponent("Info.plist")
		if let info = NSMutableDictionary(contentsOf: plist), info["UISupportedDevices"] != nil {
			info.removeObject(forKey: "UISupportedDevices")
			try info.write(to: plist)
		}
	}
}
