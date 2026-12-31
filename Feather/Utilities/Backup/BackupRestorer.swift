//
//  BackupRestorer.swift
//  Kwill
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
	
	private struct Displacement {
		let original: URL
		let backup: URL
	}
	
	private struct ExistingCertificate {
		let uuid: String
		let pattern: String?
		let expiration: Date
		let revoked: Bool
	}
	
	private struct AppToCreate {
		let uuid: String
		let record: BackupAppRecord
	}
	
	@MainActor
	static func apply(
		manifest: BackupManifest,
		staged: [URL],
		staging: URL,
		choices: BackupRestoreChoices
	) async throws -> BackupRestoreResult {
		guard staged.count == manifest.entries.count else {
			throw BackupError.damagedData
		}
		
		let manager = FileManager.default
		let storage = Storage.shared
		let context = storage.context
		let expiryWasEnabled = UserDefaults.standard.bool(forKey: ExpiryReminders.enabledKey)
		var result = BackupRestoreResult(
			certificates: 0,
			sources: 0,
			apps: 0,
			existingCertificates: 0,
			existingSources: 0,
			existingApps: 0,
			signingMemories: 0,
			settings: 0,
			settingsChanged: false,
			developerAccountKey: false,
			existingDeveloperAccountKey: false,
			appsNeedingSign: 0,
			replacedApps: 0
		)
		
		// Validate and prepare settings before touching anything.
		var settingsToApply: [(String, Any)] = []
		var githubAdded = 0
		var githubExisting = 0
		for (key, data) in manifest.settings.values {
			guard BackupSettingsPolicy.allowedSet.contains(key) else {
				throw BackupError.unsafeArchive
			}
			do {
				let value = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
				_ = try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
				switch key {
				case ExpiryReminders.enabledKey:
					guard boolValue(value) != nil else { throw BackupError.unsafeArchive }
					settingsToApply.append((key, value))
				case "Kwill.githubProjects":
					guard let raw = value as? Data else { throw BackupError.unsafeArchive }
					let merged = try mergedGitHubProjects(backup: raw)
					githubAdded = merged.added
					githubExisting = merged.existing
					settingsToApply.append((key, merged.data))
				case "signing_options":
					guard let raw = value as? Data else { throw BackupError.unsafeArchive }
					let merged = try mergedSigningOptions(backup: raw)
					settingsToApply.append((key, merged))
				default:
					settingsToApply.append((key, value))
				}
			} catch {
				throw BackupError.unsafeArchive
			}
		}
		
		var stagedPatterns: [String: String] = [:]
		var expiredBackupApps: Set<String> = []
		for (index, entry) in manifest.entries.enumerated() {
			guard index < staged.count, !choices.skips(entry) else { continue }
			if
				entry.kind == .certificate,
				entry.path.lowercased().hasSuffix(".mobileprovision"),
				let owner = entry.ownerUUID,
				let profile = CertificateReader(staged[index]).decoded,
				let pattern = profile.appIDPattern
			{
				stagedPatterns[owner] = pattern
			}
			if
				entry.kind == .signedApp,
				entry.path.hasSuffix("/embedded.mobileprovision"),
				let owner = entry.ownerUUID,
				let profile = CertificateReader(staged[index]).decoded,
				profile.ExpirationDate <= Date()
			{
				expiredBackupApps.insert(owner)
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
				result.existingDeveloperAccountKey = true
			}
		}
		
		// Existing data
		let existingCerts = storage.getAllCertificates()
		var certByUUID: [String: CertificatePair] = [:]
		var certByFingerprint: [String: String] = [:]
		var certsByP12: [String: [ExistingCertificate]] = [:]
		for cert in existingCerts {
			guard let uuid = cert.uuid else { continue }
			certByUUID[uuid] = cert
			let p12 = storage.getFile(.certificate, from: cert).flatMap { fingerprint(at: $0) }
			let provision = storage.getFile(.provision, from: cert).flatMap { fingerprint(at: $0) }
			if let key = certificateKey(p12: p12, provision: provision) {
				certByFingerprint[key] = uuid
			}
			if let p12 {
				let profile = storage.getProvisionFileDecoded(for: cert)
				certsByP12[p12, default: []].append(ExistingCertificate(
					uuid: uuid,
					pattern: profile?.appIDPattern,
					expiration: profile?.ExpirationDate ?? cert.expiration ?? .distantPast,
					revoked: cert.revoked
				))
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
			let key = certificateKey(p12: record.p12Fingerprint, provision: record.provisionFingerprint)
			if let key, let existingUUID = certByFingerprint[key] {
				certMap[record.uuid] = existingUUID
				result.existingCertificates += 1
				continue
			}
			if
				let p12 = record.p12Fingerprint,
				let pattern = stagedPatterns[record.uuid],
				!pattern.isEmpty
			{
				let newer = (certsByP12[p12] ?? []).filter { existing in
					!existing.revoked &&
					existing.expiration > record.expiration &&
					existing.pattern == pattern
				}.max { $0.expiration < $1.expiration }
				if let newer {
					certMap[record.uuid] = newer.uuid
					result.existingCertificates += 1
					continue
				}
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
			if let key {
				certByFingerprint[key] = uuid
			}
			certsToCreate.append(CertToCreate(uuid: uuid, record: record))
		}
		
		var appMap: [String: String] = [:]
		var appsToCreate: [AppToCreate] = []
		var newAppIDs: [String: BackupAppKind] = [:]
		var displacements: [Displacement] = []
		for record in manifest.apps where !choices.skippedApps.contains(record.uuid) {
			if existingAppUUIDs.contains(record.uuid) {
				appMap[record.uuid] = record.uuid
				result.existingApps += 1
				continue
			}
			let directory = record.kind == .signed
				? manager.signed(record.uuid)
				: manager.unsigned(record.uuid)
			if manager.fileExists(atPath: directory.path) {
				displacements.append(Displacement(
					original: directory,
					backup: staging.appendingPathComponent("Displaced-\(UUID().uuidString)", isDirectory: true)
				))
			}
			appMap[record.uuid] = record.uuid
			newAppIDs[record.uuid] = record.kind
			appsToCreate.append(AppToCreate(uuid: record.uuid, record: record))
		}
		
		// Other copies of the restored apps, which go once everything is in place
		var replaced: [AppInfoPresentable] = []
		if choices.replacesApps {
			let backupUUIDs = Set(manifest.apps.map(\.uuid))
			@MainActor
			func others(of kind: BackupAppKind, in apps: [AppInfoPresentable]) -> [AppInfoPresentable] {
				let identifiers = Set(appsToCreate.filter { $0.record.kind == kind }.compactMap(\.record.identifier))
				return apps.filter { app in
					guard let uuid = app.uuid, let identifier = app.identifier, !identifier.isEmpty else { return false }
					return identifiers.contains(identifier)
						&& identifier != KwillUpdate.ownID
						&& !backupUUIDs.contains(uuid)
						&& !AppUpdater.shared.isInUse(uuid)
				}
			}
			replaced = others(of: .signed, in: storage.getAllSigned()) + others(of: .imported, in: existingImported)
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
			let isGitHubContainer = source.identifier == GitHubSource.identifier
			if seenSourceIDs.insert(source.identifier).inserted {
				sourcesToCreate.append(source)
			} else if !isGitHubContainer {
				result.existingSources += 1
			}
		}
		
		var metadataToCreate: [BackupAppMetadataRecord] = []
		var seenMetadataUUIDs = existingMetadataUUIDs
		for item in manifest.appMetadata where !choices.skippedApps.contains(item.appUUID) {
			let mapped = appMap[item.appUUID] ?? item.appUUID
			if seenMetadataUUIDs.insert(mapped).inserted {
				var copy = item
				copy.appUUID = mapped
				metadataToCreate.append(copy)
			}
		}
		
		let standaloneEntryFilenames = Set(manifest.entries.compactMap { entry -> String? in
			entry.kind == .standaloneP12 ? entry.path : nil
		})
		var standaloneToCreate: [BackupStandaloneP12] = []
		for item in manifest.standaloneP12s {
			guard standaloneEntryFilenames.contains(item.filename) else {
				continue
			}
			let destination = DeveloperAccount.folder.appendingPathComponent(item.filename)
			if manager.fileExists(atPath: destination.path) || SecretStore.read(item.secretName) != nil {
				continue
			} else {
				standaloneToCreate.append(item)
			}
		}
		
		for (index, entry) in manifest.entries.enumerated() where !choices.skips(entry) {
			let destination: URL
			let root: URL
			switch entry.kind {
			case .certificate:
				guard
					let owner = entry.ownerUUID,
					let newUUID = certMap[owner],
					newCertIDs.contains(newUUID)
				else {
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
					continue
				}
				root = manager.unsigned(newUUID)
				destination = root.appendingPathComponent(entry.path)
				addRoot(root)
			case .signingMemory:
				let components = try BackupValidation.safeComponents(entry.path)
				let key = "\(components[0])/\(components[1])"
				if existingMemoryKeys.contains(key) {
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
					continue
				}
				root = destination
				addRoot(root)
			case .standaloneP12:
				guard standaloneToCreate.contains(where: { $0.filename == entry.path }) else {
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
		
		func restoreDisplacements() {
			for displacement in displacements.reversed() {
				guard manager.fileExists(atPath: displacement.backup.path) else { continue }
				try? manager.createDirectory(
					at: displacement.original.deletingLastPathComponent(),
					withIntermediateDirectories: true
				)
				try? manager.removeItem(at: displacement.original)
				try? manager.moveItem(at: displacement.backup, to: displacement.original)
			}
		}
		
		var createdSecrets: [String] = []
		var createdParents: [URL] = []
		var contextSaved = false
		do {
			for displacement in displacements {
				try manager.moveItem(at: displacement.original, to: displacement.backup)
			}
			for move in moves {
				let entry = manifest.entries[move.stagedIndex]
				if entry.kind == .signingMemory, entry.path.hasSuffix("/entry.json") {
					remapSigningMemoryCertificate(at: staged[move.stagedIndex], certMap: certMap)
					if let permissions = entry.permissions {
						try? manager.setAttributes(
							[.posixPermissions: Int(permissions)],
							ofItemAtPath: staged[move.stagedIndex].path
						)
					}
				}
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
				if source.identifier != GitHubSource.identifier {
					result.sources += 1
				}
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
			restoreDisplacements()
			for name in createdSecrets {
				SecretStore.remove(name)
			}
			throw error
		}
		
		for displacement in displacements {
			try? manager.removeItem(at: displacement.backup)
		}
		for app in replaced {
			storage.deleteApp(for: app)
			result.replacedApps += 1
		}
		
		// Settings are validated above and cannot throw here.
		if !settingsToApply.isEmpty {
			for (key, value) in settingsToApply {
				if key != "Kwill.githubProjects", settingDiffers(key: key, newValue: value) {
					result.settingsChanged = true
				}
				UserDefaults.standard.set(value, forKey: key)
				result.settings += 1
			}
			result.sources += githubAdded
			result.existingSources += githubExisting
			OptionsManager.shared.reload()
			KwillTheme.applyAppearance()
		}
		
		if let expirySetting = settingsToApply.first(where: { $0.0 == ExpiryReminders.enabledKey }) {
			if boolValue(expirySetting.1) == true, !expiryWasEnabled {
				let granted = await ExpiryReminders.requestPermission()
				if !granted {
					UserDefaults.standard.set(false, forKey: ExpiryReminders.enabledKey)
				}
			}
			ExpiryReminders.refresh()
		}
		
		result.developerAccountKey = developerKeyToRestore != nil
		result.appsNeedingSign = expiredBackupApps.filter { owner in
			guard let mapped = appMap[owner] else { return false }
			return newAppIDs[mapped] != nil
		}.count
		DeveloperAccount.shared.refreshLinkState()
		return result
	}
	
	
	private static func remapSigningMemoryCertificate(at url: URL, certMap: [String: String]) {
		guard
			let data = try? Data(contentsOf: url),
			var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
			let old = object["certificateUUID"] as? String,
			let new = certMap[old],
			new != old
		else {
			return
		}
		object["certificateUUID"] = new
		guard let updated = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
			return
		}
		try? updated.write(to: url, options: .atomic)
	}
	
	private static func settingDiffers(key: String, newValue: Any) -> Bool {
		let oldValue = UserDefaults.standard.object(forKey: key)
		switch key {
		case "Kwill.githubProjects":
			guard let oldData = oldValue as? Data, let newData = newValue as? Data else {
				return oldValue != nil
			}
			guard
				let old = try? JSONDecoder().decode([GitHubSource.Project].self, from: oldData),
				let new = try? JSONDecoder().decode([GitHubSource.Project].self, from: newData)
			else {
				return oldData != newData
			}
			return old != new
		case "signing_options":
			guard let oldData = oldValue as? Data, let newData = newValue as? Data else {
				return oldValue != nil
			}
			guard
				let old = try? JSONDecoder().decode(Options.self, from: oldData),
				let new = try? JSONDecoder().decode(Options.self, from: newData)
			else {
				return oldData != newData
			}
			return old != new
		default:
			guard let oldValue else { return true }
			if let old = oldValue as? NSObject, let new = newValue as? NSObject {
				return !old.isEqual(new)
			}
			return true
		}
	}
	private static func certificateKey(p12: String?, provision: String?) -> String? {
		guard let p12, let provision else { return nil }
		return "\(p12)|\(provision)"
	}
	
	private static func boolValue(_ value: Any) -> Bool? {
		if let number = value as? NSNumber {
			return number.boolValue
		}
		if let value = value as? Bool {
			return value
		}
		return nil
	}
	
	private static func mergedGitHubProjects(backup: Data) throws -> (data: Data, added: Int, existing: Int) {
		let incoming = try JSONDecoder().decode([GitHubSource.Project].self, from: backup)
		let key = "Kwill.githubProjects"
		guard let existingData = UserDefaults.standard.data(forKey: key) else {
			return (try JSONEncoder().encode(incoming), incoming.count, 0)
		}
		guard let existing = try? JSONDecoder().decode([GitHubSource.Project].self, from: existingData) else {
			return (existingData, 0, incoming.count)
		}
		var merged = existing
		var ids = Set(existing.map(\.id))
		var added = 0
		var already = 0
		for project in incoming {
			if ids.insert(project.id).inserted {
				merged.append(project)
				added += 1
			} else {
				already += 1
			}
		}
		return (try JSONEncoder().encode(merged), added, already)
	}
	
	private static func mergedSigningOptions(backup: Data) throws -> Data {
		let backupOptions: Options
		if let decoded = try? JSONDecoder().decode(Options.self, from: backup) {
			backupOptions = decoded
		} else if let decoded = Options.decode(backup) {
			backupOptions = decoded
		} else {
			throw BackupError.unsafeArchive
		}
		
		let current = OptionsManager.shared.options
		var merged = backupOptions
		for (key, value) in current.identifiers {
			merged.identifiers[key] = value
		}
		for (key, value) in current.displayNames {
			merged.displayNames[key] = value
		}
		return try JSONEncoder().encode(merged)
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
