//
//  IPAHandler.swift
//  Feather
//
//  Created by samara on 11.04.2025.
//

import Foundation
import Zip
import SwiftUI

final class AppFileHandler: NSObject, @unchecked Sendable {
	private let _fileManager = FileManager.default
	private let _uuid = UUID().uuidString
	private let _uniqueWorkDir: URL
	var uniqueWorkDirPayload: URL?

	private var _ipa: URL
	private let _download: Download?
	private let _sourceProvenance: SourceAppProvenance?
	
	init(
		file ipa: URL,
		download: Download? = nil,
		sourceProvenance: SourceAppProvenance? = nil
	) {
		self._ipa = ipa
		self._download = download
		self._sourceProvenance = sourceProvenance ?? download?.sourceProvenance
		self._uniqueWorkDir = _fileManager.temporaryDirectory
			.appendingPathComponent("FeatherImport_\(_uuid)", isDirectory: true)
		
		super.init()
	}
	
	func copy() async throws {
		try _fileManager.createDirectoryIfNeeded(at: _uniqueWorkDir)
		
		// whatever it was called, because only names ending in .ipa can be unpacked
		let destinationURL = _uniqueWorkDir.appendingPathComponent("App.ipa")

		try _fileManager.removeFileIfNeeded(at: destinationURL)
		
		try _fileManager.copyItem(at: _ipa, to: destinationURL)
		_ipa = destinationURL
	}
	
	func extract() async throws {
		Zip.addCustomFileExtension("ipa")
		
		let download = self._download
		
		try await withCheckedThrowingContinuation { continuation in
			DispatchQueue.global(qos: .utility).async {
				do {
					try ArchiveSafety.checkZip(at: self._ipa)
					try Zip.unzipFile(
						self._ipa,
						destination: self._uniqueWorkDir,
						overwrite: true,
						password: nil,
						progress: { progress in
							if let download = download {
								DispatchQueue.main.async {
									download.unpackageProgress = progress
									
									Task { @MainActor in
										AppActivityCenter.shared.updatePreparing(id: download.id, progress: progress)
									}
									
									#if !targetEnvironment(macCatalyst)
									if #available(iOS 26.0, *) {
										BackgroundTaskManager.shared.updateProgress(for: download.id, progress: download.overallProgress)
									}
									#endif
								}
							}
						}
					)
					
					self.uniqueWorkDirPayload = self._uniqueWorkDir.appendingPathComponent("Payload")
					continuation.resume()
				} catch {
					continuation.resume(throwing: error)
				}
			}
		}
	}
	
	func move() async throws {
		guard let payloadURL = uniqueWorkDirPayload else {
			throw ImportedFileHandlerError.payloadNotFound
		}
		
		let destinationURL = try await _directory()
		
		guard _fileManager.fileExists(atPath: payloadURL.path) else {
			throw ImportedFileHandlerError.payloadNotFound
		}
		let keepsOriginal = try _keepsOriginal(payloadURL)
		
		try _fileManager.moveItem(at: payloadURL, to: destinationURL)
		if keepsOriginal {
			do {
				try _fileManager.moveItem(at: _ipa, to: destinationURL.appendingPathComponent(AppStoreCopy.fileName))
			} catch {
				try? _fileManager.removeItem(at: destinationURL)
				throw error
			}
			// only used to say whose copy it is
			try? _fileManager.moveItem(
				at: _uniqueWorkDir.appendingPathComponent(AppStoreCopy.detailsName),
				to: destinationURL.appendingPathComponent(AppStoreCopy.detailsName)
			)
		}
		
		try? _fileManager.removeItem(at: _uniqueWorkDir)
	}
	
	/// App Store copies are installed from the very file they came as, so it has to stay.
	private func _keepsOriginal(_ payload: URL) throws -> Bool {
		let bundle = _fileManager.getPath(in: payload, for: "app")
		let isLocked = bundle.map { AppStoreCopy.isLocked($0) } ?? false
		if !isLocked, _download?.id.hasPrefix(AppActivityCenter.storePrefix) == true {
			throw ImportedFileHandlerError.notFromAppStore
		}
		guard isLocked, !LiteHost.isActive, let bundle else { return false }
		let info = NSDictionary(contentsOf: bundle.appendingPathComponent("Info.plist")) as? [String: Any] ?? [:]
		return !TVApp.isTV(info)
	}
	
	func addToDatabase() async throws {
		let app = try await _directory()
		
		guard let appUrl = _fileManager.getPath(in: app, for: "app") else {
			return
		}
		
		let bundle = Bundle(url: appUrl)
		
		// the database behind the Library may only be used on the main thread
		await MainActor.run {
			Storage.shared.addImported(
				uuid: _uuid,
				source: _sourceProvenance?.sourceRepositoryURL,
				appName: bundle?.name,
				appIdentifier: bundle?.bundleIdentifier,
				appVersion: bundle?.version,
				appIcon: bundle?.iconFileName
			) { _ in }
			
			if let sourceProvenance = _sourceProvenance {
				Storage.shared.addSourceMetadata(
					for: _uuid,
					kind: .imported,
					provenance: sourceProvenance
				)
			}
			_download?.importedUUID = _uuid
		}
	}
	
	private func _directory() async throws -> URL {
		// Documents/Feather/Unsigned/\(UUID)
		_fileManager.unsigned(_uuid)
	}
	
	func clean() async throws {
		try _fileManager.removeFileIfNeeded(at: _uniqueWorkDir)
	}
}

private enum ImportedFileHandlerError: LocalizedError {
	case payloadNotFound
	case notFromAppStore
	
	var errorDescription: String? {
		switch self {
		case .payloadNotFound:
			.localized("That file isn't an app Kwill can read.")
		case .notFromAppStore:
			.localized("This copy was changed after it left the App Store, so iOS won't install it as it is. Use one that your own Apple Account downloaded.")
		}
	}
}
