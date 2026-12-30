//
//  OriginalArchive.swift
//  Quill
//

import UIKit
import Zip

/// What happens to an unsigned app once there's a signed one: it leaves the Library,
/// and if the user wants, an .ipa of it is kept in the Archives folder.
@MainActor
enum OriginalArchive {
	static func retire(_ app: AppInfoPresentable) {
		guard !app.isSigned else { return }
		
		if OptionsManager.shared.options.autopilot_archiveOriginals {
			_archive(app)
		}
		Storage.shared.deleteApp(for: app)
	}
	
	private static func _archive(_ app: AppInfoPresentable) {
		guard let bundle = Storage.shared.getAppDirectory(for: app) else { return }
		let manager = FileManager.default
		let work = manager.temporaryDirectory.appendingPathComponent("QuillArchive_\(UUID().uuidString)", isDirectory: true)
		let payload = work.appendingPathComponent("Payload", isDirectory: true)
		
		// one file per app, so an update takes the place of the older original
		let name = "\(app.name ?? "App") \(app.identifier ?? "")"
			.trimmingCharacters(in: .whitespaces)
			.replacingOccurrences(of: "/", with: "-")
			.replacingOccurrences(of: ":", with: "-")
		let destination = manager.archives.appendingPathComponent("\(name).ipa")
		
		do {
			// it's about to be deleted, so moving it saves the space of a copy
			try manager.createDirectory(at: payload, withIntermediateDirectories: true)
			try manager.createDirectory(at: manager.archives, withIntermediateDirectories: true)
			try manager.moveItem(at: bundle, to: payload.appendingPathComponent(bundle.lastPathComponent))
		} catch {
			_showFailure(error.localizedDescription)
			return
		}
		
		Task {
			let failure = await Task.detached(priority: .utility) { () -> String? in
				let manager = FileManager.default
				defer { try? manager.removeItem(at: work) }
				do {
					let zip = work.appendingPathComponent("Original.zip")
					try Zip.zipFiles(paths: [payload], zipFilePath: zip, password: nil, compression: .DefaultCompression, progress: nil)
					try? manager.removeItem(at: destination)
					try manager.moveItem(at: zip, to: destination)
					return nil
				} catch {
					return error.localizedDescription
				}
			}.value
			if let failure {
				_showFailure(failure)
			}
		}
	}
	
	private static func _showFailure(_ message: String) {
		UIAlertController.showAlertWithOk(
			title: String.localized("Couldn't Archive the Original"),
			message: message
		)
	}
}
