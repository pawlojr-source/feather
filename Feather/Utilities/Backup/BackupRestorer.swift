//
//  BackupRestorer.swift
//  Quill
//

import CoreData
import CryptoKit
import Foundation

enum BackupRestorer {
	private struct PlannedMove {
		let stagedIndex: Int
		let destination: URL
		let root: URL
	}
	
	private struct CertToCreate {
		let uuid: String
		let record: BackupCertificateRecord
	}
	
	private struct AppToCreate {
		let uuid: String
		let record: BackupAppRecord
	}
	
	@MainActor
	static func apply(manifest: BackupManifest, staged: [URL]) throws -> BackupRestoreResult {
		guard staged.count == manifest.entries.count else {
			throw BackupError.damagedData
		}
		
		let manager = FileManager.default
		let storage = Storage.shared
		let context = storage.context
		var skipped = 0
		var result = BackupRestoreResult(
			certificates: 0,
			sources: 0,
			apps: 0,
			signingMemories: 0,
			settings: 0,
			developerAccountKey: false,
			skipped: 0
		)
		
		// Validate settings before touching anything.
		var settingsToApply: [(String, Any)] = []
		for (key, data) in manifest.settings.values {
			guard BackupSettingsPolicy.allowedSet.contains(key) else {
				throw BackupError.unsafeArchive
			}
			do {
				let value = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
				_ = try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
				settingsToApply.append((key, value))
			} catch {
				throw BackupError.unsafeArchive
			}
		}
		
		var developerKeyToRestore: Data?
		if
			manifest.includesDeveloperAccountKey,
			let key = manifest.developerAccountKey
		{
			do {
				_ = try JSONDecoder().decode(DeveloperAPI.Credentials.self, from: key)
			} catch {
				throw BackupError.unsafeArchive
			}
			if SecretStore.read("apiKey") == nil {
				developerKeyToRestore = key
			} else {
				skipped += 1
			}
		}
		
		// Existing data
		let existingCerts = storage.getAllCertificates()
		var certByUUID: [String: CertificatePair] = [:]
		var certByFingerprint: [String: String] = [:]
		for cert in existingCerts {
			guard let uuid = cert.uuid else { continue }
			certByUUID[uuid] = cert
			if
				let url = storage.getFile(.certificate, from: cert),
				let fingerprint = fingerprint(at: url)
			{
				certByFingerprint[fingerprint] = uuid
			}
		}
		
		var existingAppUUIDs: Set<String> = []
		for signed in storage.getAllSigned() {
			if let uuid = signed.uuid { existingAppUUIDs.insert(uuid) }
		}
		let importedRequest: NSFetchRequest<Imported> = Imported.fetchRequest()
		let existingImported = (try? context.fetch(importedRequest)) ?? []
		for app in existingImported {
			if let uuid = app.uuid { existingAppUUIDs.insert(uuid) }
		}
		
		let existingSourceIDs = Set(storage.getSources().compactMap { $0.identifier })
		let existingMetadataUUIDs = Set(storage.getSourceMetadata().compactMap { $0.appUUID })
		let existingMemoryKeys = existingSigningMemoryKeys()
		
		var certMap: [String: String] = [:]
		var certsToCreate: [CertToCreate] = []
		var newCertIDs: Set<String> = []
		for record in manifest.certificates {
			if
				let fingerprint = record.p12Fingerprint,
				let existingUUID = certByFingerprint[fingerprint]
			{
				certMap[record.uuid] = existingUUID
				skipped += 1
				continue
			}
			var uuid = record.uuid
			if
				certByUUID[uuid] != nil ||
				newCertIDs.contains(uuid) ||
				manager.fileExists(atPath: manager.certificates(uuid).path)
			{
				uuid = UUID().uuidString
			}
			certMap[record.uuid] = uuid
			newCertIDs.insert(uuid)
			if let fingerprint = record.p12Fingerprint {
				certByFingerprint[fingerprint] = uuid
			}
			certsToCreate.append(CertToCreate(uuid: uuid, record: record))
		}
		
		var appMap: [String: String] = [:]
		var appsToCreate: [AppToCreate] = []
		var newAppIDs: [String: BackupAppKind] = [:]
		for record in manifest.apps {
			if existingAppUUIDs.contains(record.uuid) {
				appMap[record.uuid] = record.uuid
				skipped += 1
				continue
			}
			var uuid = record.uuid
			if appMap[record.uuid] != nil || newAppIDs[uuid] != nil {
				uuid = UUID().uuidString
			}
			let directory = record.kind == .signed
				? manager.signed(uuid)
				: manager.unsigned(uuid)
			if manager.fileExists(atPath: directory.path) {
				uuid = UUID().uuidString
			}
			appMap[record.uuid] = uuid
			newAppIDs[uuid] = record.kind
			appsToCreate.append(AppToCreate(uuid: uuid, record: record))
		}
		
		var moves: [PlannedMove] = []
		var newRootSet: Set<String> = []
		var createdRootOrder: [URL] = []
		
		func addRoot(_ url: URL) {
			let key = url.standardizedFileURL.path
			if newRootSet.insert(key).inserted {
				createdRootOrder.append(url)
			}
		}
		
		var memoryKeysToCreate: Set<String> = []
		var sourcesToCreate: [BackupSourceRecord] = []
		var seenSourceIDs = existingSourceIDs
		for source in manifest.sources {
			if seenSourceIDs.insert(source.identifier).inserted {
				sourcesToCreate.append(source)
			} else {
				skipped += 1
			}
		}
		
		var metadataToCreate: [BackupAppMetadataRecord] = []
		var seenMetadataUUIDs = existingMetadataUUIDs
		for item in manifest.appMetadata {
			let mapped = appMap[item.appUUID] ?? item.appUUID
			if seenMetadataUUIDs.insert(mapped).inserted {
				var copy = item
				copy.appUUID = mapped
				metadataToCreate.append(copy)
			} else {
				skipped += 1
			}
		}
		
		let standaloneEntryFilenames = Set(manifest.entries.compactMap { entry -> String? in
			entry.kind == .standaloneP12 ? entry.path : nil
		})
		var standaloneToCreate: [BackupStandaloneP12] = []
		for item in manifest.standaloneP12s {
			guard standaloneEntryFilenames.contains(item.filename) else {
				skipped += 1
				continue
			}
			let destination = DeveloperAccount.folder.appendingPathComponent(item.filename)
			if manager.fileExists(atPath: destination.path) || SecretStore.read(item.secretName) != nil {
				skipped += 1
			} else {
				standaloneToCreate.append(item)
			}
		}
		
		for (index, entry) in manifest.entries.enumerated() {
			let destination: URL
			let root: URL
			switch entry.kind {
			case .certificate:
				guard
					let owner = entry.ownerUUID,
					let newUUID = certMap[owner],
					newCertIDs.contains(newUUID)
				else {
					skipped += 1
					continue
				}
				root = manager.certificates(newUUID)
				destination = root.appendingPathComponent(entry.path)
				addRoot(root)
			case .signedApp:
				guard
					let owner = entry.ownerUUID,
					let newUUID = appMap[owner],
					newAppIDs[newUUID] == .signed
				else {
					skipped += 1
					continue
				}
				root = manager.signed(newUUID)
				destination = root.appendingPathComponent(entry.path)
				addRoot(root)
			case .unsignedApp:
				guard
					let owner = entry.ownerUUID,
					let newUUID = appMap[owner],
					newAppIDs[newUUID] == .imported
				else {
					skipped += 1
					continue
				}
				root = manager.unsigned(newUUID)
				destination = root.appendingPathComponent(entry.path)
				addRoot(root)
			case .signingMemory:
				let components = try BackupValidation.safeComponents(entry.path)
				let key = "\(components[0])/\(components[1])"
				if existingMemoryKeys.contains(key) {
					skipped += 1
					continue
				}
				root = SigningMemory.folder
					.appendingPathComponent(components[0], isDirectory: true)
					.appendingPathComponent(components[1], isDirectory: true)
				if memoryKeysToCreate.insert(key).inserted {
					result.signingMemories += 1
					addRoot(root)
				}
				destination = SigningMemory.folder.appendingPathComponent(entry.path)
			case .archive:
				let archiveRoot = manager.archives
				destination = archiveRoot.appendingPathComponent(entry.path)
				if manager.fileExists(atPath: destination.path) {
					skipped += 1
					continue
				}
				root = destination
				addRoot(root)
			case .standaloneP12:
				guard standaloneToCreate.contains(where: { $0.filename == entry.path }) else {
					skipped += 1
					continue
				}
				destination = DeveloperAccount.folder.appendingPathComponent(entry.path)
				root = destination
				addRoot(root)
			}
			moves.append(PlannedMove(stagedIndex: index, destination: destination, root: root))
		}
		
		func cleanupFiles() {
			for url in createdRootOrder.reversed() {
				try? manager.removeItem(at: url)
			}
		}
		
		var createdSecrets: [String] = []
		var createdParents: [URL] = []
		var contextSaved = false
		do {
			for move in moves {
				let parent = move.destination.deletingLastPathComponent()
				if !manager.fileExists(atPath: parent.path) {
					createdParents.append(parent)
				}
				try manager.createDirectory(at: parent, withIntermediateDirectories: true)
				guard !manager.fileExists(atPath: move.destination.path) else {
					throw BackupError.unsafeArchive
				}
				try manager.moveItem(at: staged[move.stagedIndex], to: move.destination)
			}
			
			// Save secrets before saving the database, so they can be rolled back if the save fails.
			for item in standaloneToCreate {
				try SecretStore.save(Data(item.password.utf8), as: item.secretName)
				createdSecrets.append(item.secretName)
			}
			if let developerKeyToRestore {
				try SecretStore.save(developerKeyToRestore, as: "apiKey")
				createdSecrets.append("apiKey")
			}
			
			// Insert database records.
			var certEntityByUUID: [String: CertificatePair] = certByUUID
			for item in certsToCreate {
				let entity = CertificatePair(context: context)
				entity.uuid = item.uuid
				entity.date = item.record.date
				entity.nickname = item.record.nickname
				entity.password = item.record.password
				entity.ppQCheck = item.record.ppQCheck
				entity.expiration = item.record.expiration
				entity.revoked = item.record.revoked ?? false
				entity.isDefault = item.record.isDefault ?? false
				certEntityByUUID[item.uuid] = entity
				result.certificates += 1
			}
			
			for source in sourcesToCreate {
				let entity = AltSource(context: context)
				entity.identifier = source.identifier
				entity.date = source.date
				entity.name = source.name
				entity.sourceURL = source.sourceURL
				entity.iconURL = source.iconURL
				result.sources += 1
			}
			
			for item in appsToCreate {
				switch item.record.kind {
				case .signed:
					let entity = Signed(context: context)
					entity.uuid = item.uuid
					entity.date = item.record.date
					entity.identifier = item.record.identifier
					entity.name = item.record.name
					entity.version = item.record.version
					entity.icon = item.record.icon
					entity.source = item.record.sourceURL
					if let oldCert = item.record.certificateUUID, let newCert = certMap[oldCert] {
						entity.certificate = certEntityByUUID[newCert]
					}
				case .imported:
					let entity = Imported(context: context)
					entity.uuid = item.uuid
					entity.date = item.record.date
					entity.identifier = item.record.identifier
					entity.name = item.record.name
					entity.version = item.record.version
					entity.icon = item.record.icon
					entity.source = item.record.sourceURL
				}
				result.apps += 1
			}
			
			for item in metadataToCreate {
				let entity = AppSourceMetadata(context: context)
				entity.appKind = item.appKind
				entity.appUUID = item.appUUID
				entity.createdAt = item.createdAt
				entity.sourceAppDownloadURL = item.sourceAppDownloadURL
				entity.sourceAppIdentifier = item.sourceAppIdentifier
				entity.sourceAppName = item.sourceAppName
				entity.sourceAppVersion = item.sourceAppVersion
				entity.sourceAppVersionDate = item.sourceAppVersionDate
				entity.sourceRepositoryIdentifier = item.sourceRepositoryIdentifier
				entity.sourceRepositoryName = item.sourceRepositoryName
				entity.sourceRepositoryURL = item.sourceRepositoryURL
				entity.sourceVersionID = item.sourceVersionID
				entity.updatedAt = item.updatedAt
			}
			
			try context.save()
			contextSaved = true
		} catch {
			if !contextSaved {
				context.rollback()
			}
			cleanupFiles()
			for parent in createdParents.reversed() {
				try? manager.removeItem(at: parent)
			}
			for name in createdSecrets {
				SecretStore.remove(name)
			}
			throw error
		}
		
		// Settings are validated above and cannot throw here.
		if !settingsToApply.isEmpty {
			for (key, value) in settingsToApply {
				UserDefaults.standard.set(value, forKey: key)
				result.settings += 1
			}
			OptionsManager.shared.reload()
		}
		
		result.developerAccountKey = developerKeyToRestore != nil
		DeveloperAccount.shared.refreshLinkState()
		result.skipped = skipped
		return result
	}
	
	private static func fingerprint(at url: URL) -> String? {
		guard let data = try? Data(contentsOf: url) else { return nil }
		return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
	}
	
	private static func existingSigningMemoryKeys() -> Set<String> {
		let manager = FileManager.default
		var keys: Set<String> = []
		for group in ["Signed", "Original"] {
			let root = SigningMemory.folder.appendingPathComponent(group, isDirectory: true)
			guard let children = try? manager.contentsOfDirectory(
				at: root,
				includingPropertiesForKeys: nil,
				options: []
			) else {
				continue
			}
			for child in children {
				keys.insert("\(group)/\(child.lastPathComponent)")
			}
		}
		return keys
	}
}
