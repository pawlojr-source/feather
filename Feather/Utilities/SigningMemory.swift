//
//  SigningMemory.swift
//  Kwill
//

import UIKit

/// How an app was signed last time, so it can be signed the same way again.
///
/// Kept twice: by the bundle ID the app came with, for signing a fresh copy, and by
/// the bundle ID it was signed as, for updating that exact app.
struct SigningMemory {
	var options: Options
	/// Only set if the certificate was picked by hand
	var certificateUUID: String?
	var icon: UIImage?
	
	private struct Entry: Codable {
		var options: Data
		var certificateUUID: String?
		var tweaks: [String]
		var entitlements: String?
	}
	
	static var folder: URL {
		URL.applicationSupportDirectory.appendingPathComponent("SigningMemory", isDirectory: true)
	}

	private static var _root: URL {
		folder
	}
	
	private static func _folder(for identifier: String, signed: Bool) -> URL {
		_root
			.appendingPathComponent(signed ? "Signed" : "Original", isDirectory: true)
			.appendingPathComponent(identifier.replacingOccurrences(of: "/", with: "_"), isDirectory: true)
	}
	
	// MARK: Loading
	
	static func load(for identifier: String?, signed: Bool) -> SigningMemory? {
		guard let identifier, !identifier.isEmpty else { return nil }
		let folder = _folder(for: identifier, signed: signed)
		
		guard
			let data = try? Data(contentsOf: folder.appendingPathComponent("entry.json")),
			let entry = try? JSONDecoder().decode(Entry.self, from: data),
			var options = Options.decode(entry.options)
		else {
			return nil
		}
		
		// work on copies, as files picked while signing can be deleted from there
		let copy = FileManager.default.temporaryDirectory
			.appendingPathComponent("KwillMemory_\(UUID().uuidString)", isDirectory: true)
		let files = folder.appendingPathComponent("Files", isDirectory: true)
		if FileManager.default.fileExists(atPath: files.path) {
			guard (try? FileManager.default.copyItem(at: files, to: copy)) != nil else { return nil }
		}
		options.injectionFiles = entry.tweaks.map { copy.appendingPathComponent($0) }
		options.appEntitlementsFile = entry.entitlements.map { copy.appendingPathComponent($0) }
		
		// these are about Kwill rather than the app
		let current = OptionsManager.shared.options
		options.identifiers = current.identifiers
		options.displayNames = current.displayNames
		options.ppqString = current.ppqString
		options.post_installAppAfterSigned = current.post_installAppAfterSigned
		options.autopilot_signImported = current.autopilot_signImported
		options.autopilot_archiveOriginals = current.autopilot_archiveOriginals
		
		return SigningMemory(
			options: options,
			certificateUUID: entry.certificateUUID,
			icon: UIImage(contentsOfFile: folder.appendingPathComponent("icon.png").path)
		)
	}
	
	/// The identifier an app was given the last time it was signed from this original
	static func signedIdentifier(for original: String) -> String? {
		guard
			let data = try? Data(contentsOf: _folder(for: original, signed: false).appendingPathComponent("entry.json")),
			let entry = try? JSONDecoder().decode(Entry.self, from: data)
		else {
			return nil
		}
		return Options.decode(entry.options)?.appIdentifier
	}
	
	// MARK: Saving
	
	func save(identifier: String?, isSigned: Bool) {
		if !isSigned {
			_save(to: identifier, signed: false)
		}
		_save(to: options.appIdentifier ?? identifier, signed: true)
	}
	
	private func _save(to identifier: String?, signed: Bool) {
		guard let identifier, !identifier.isEmpty else { return }
		let fileManager = FileManager.default
		let folder = Self._folder(for: identifier, signed: signed)
		let work = fileManager.temporaryDirectory
			.appendingPathComponent("KwillMemory_\(UUID().uuidString)", isDirectory: true)
		
		do {
			let files = work.appendingPathComponent("Files", isDirectory: true)
			try fileManager.createDirectory(at: files, withIntermediateDirectories: true)
			
			func keep(_ url: URL, in name: String) throws -> String {
				let path = "\(name)/\(url.lastPathComponent)"
				try fileManager.createDirectory(
					at: files.appendingPathComponent(name, isDirectory: true),
					withIntermediateDirectories: true
				)
				try fileManager.copyItem(at: url, to: files.appendingPathComponent(path))
				return path
			}
			
			let tweaks = try options.injectionFiles.enumerated().map { index, url in
				try keep(url, in: "\(index)")
			}
			let entitlements = try options.appEntitlementsFile.map { url in
				try keep(url, in: "entitlements")
			}
			
			var kept = options
			kept.injectionFiles = []
			kept.appEntitlementsFile = nil
			// a fixed version would hide every later one
			kept.appVersion = nil
			
			let entry = Entry(
				options: try JSONEncoder().encode(kept),
				certificateUUID: certificateUUID,
				tweaks: tweaks,
				entitlements: entitlements
			)
			try JSONEncoder().encode(entry).write(to: work.appendingPathComponent("entry.json"))
			if let icon {
				try icon.pngData()?.write(to: work.appendingPathComponent("icon.png"))
			}
			
			try fileManager.createDirectory(
				at: folder.deletingLastPathComponent(),
				withIntermediateDirectories: true
			)
			try? fileManager.removeItem(at: folder)
			try fileManager.moveItem(at: work, to: folder)
		} catch {
			// an outdated memory is worse than none
			try? fileManager.removeItem(at: folder)
			try? fileManager.removeItem(at: work)
		}
	}
	
	static func removeAll() {
		try? FileManager.default.removeItem(at: _root)
	}
}
