//
//  ArchiveHandler.swift
//  Feather
//
//  Created by samara on 22.04.2025.
//

import Foundation
import Zip
import IDeviceSwift

/// Packs an app from the Library into an .ipa, to install or to share.
final class ArchiveHandler: @unchecked Sendable {
	private let _viewModel: InstallerStatusViewModel
	private let _fileManager = FileManager.default
	private let _workFolder: URL
	
	// read up front, because the database may only be used on the main thread
	private let _appURL: URL?
	private let _fileName: String
	
	@MainActor
	init(app: AppInfoPresentable, viewModel: InstallerStatusViewModel) {
		_viewModel = viewModel
		_appURL = Storage.shared.getAppDirectory(for: app)
		_fileName = Self._fileName(name: app.name, version: app.version)
		_workFolder = _fileManager.temporaryDirectory
			.appendingPathComponent("KwillPackage_\(UUID().uuidString)", isDirectory: true)
	}
	
	/// Leaves the .ipa in a folder of its own, for whoever asked to remove when they're done.
	/// Installs stay on this device, so only exports are worth making smaller.
	func archive(compressed: Bool) async throws -> URL {
		try await Task.detached(priority: .userInitiated) { [self] in
			do {
				return try _archive(compressed: compressed)
			} catch {
				try? _fileManager.removeItem(at: _workFolder)
				throw error
			}
		}.value
	}
	
	private func _archive(compressed: Bool) throws -> URL {
		guard let appURL = _appURL else {
			throw SigningFileHandlerError.appNotFound
		}
		let payload = _workFolder.appendingPathComponent("Payload", isDirectory: true)
		try _fileManager.createDirectoryIfNeeded(at: payload)
		try _fileManager.copyItem(at: appURL, to: payload.appendingPathComponent(appURL.lastPathComponent))
		
		let zip = _workFolder.appendingPathComponent("Archive.zip")
		let viewModel = _viewModel
		try Zip.zipFiles(
			paths: [payload],
			zipFilePath: zip,
			password: nil,
			compression: compressed ? .DefaultCompression : .NoCompression,
			progress: { progress in
				DispatchQueue.main.async {
					viewModel.packageProgress = progress
				}
			}
		)
		// big apps would otherwise take their size twice
		try? _fileManager.removeItem(at: payload)
		
		let ipa = _workFolder.appendingPathComponent(compressed ? _fileName : "Archive.ipa")
		try _fileManager.moveItem(at: zip, to: ipa)
		return ipa
	}
	
	/// "My App 1.2.ipa", without anything a file name can't have
	private static func _fileName(name: String?, version: String?) -> String {
		let title = [name, version]
			.compactMap { $0 }
			.joined(separator: " ")
			.components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.controlCharacters))
			.joined(separator: "-")
			.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
		return "\(title.isEmpty ? "App" : String(title.prefix(100))).ipa"
	}
}
