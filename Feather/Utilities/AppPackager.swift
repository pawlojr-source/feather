//
//  AppPackager.swift
//  Kwill
//

import Foundation
import Zip

/// Turns an unpacked app back into an .ipa.
enum AppPackager {
	/// - Parameter folder: Created if it isn't there. The .ipa ends up in it.
	static func pack(_ bundle: URL, into folder: URL, named name: String) throws -> URL {
		let manager = FileManager.default
		let payload = folder.appendingPathComponent("Payload", isDirectory: true)
		try manager.createDirectory(at: payload, withIntermediateDirectories: true)
		defer { try? manager.removeItem(at: payload) }
		try manager.copyItem(at: bundle, to: payload.appendingPathComponent(bundle.lastPathComponent))
		
		let zip = folder.appendingPathComponent("\(name).zip")
		// it's unpacked again right away, so making it smaller only takes time
		try Zip.zipFiles(paths: [payload], zipFilePath: zip, password: nil, compression: .NoCompression, progress: nil)
		let ipa = folder.appendingPathComponent("\(name).ipa")
		try manager.moveItem(at: zip, to: ipa)
		return ipa
	}
}
