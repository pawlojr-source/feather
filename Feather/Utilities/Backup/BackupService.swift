//
//  BackupService.swift
//  Kwill
//

import CoreData
import CryptoKit
import Foundation

struct BackupPendingFile {
	let kind: BackupEntryKind
	let ownerUUID: String?
	let path: String
	let url: URL
}

struct BackupPendingRoot {
	let kind: BackupEntryKind
	let ownerUUID: String?
	let url: URL
	let ipaOnly: Bool
}

struct BackupCapture {
	var manifest: BackupManifest
	var roots: [BackupPendingRoot]
	var files: [BackupPendingFile]
}

private struct ResolvedBackupFile {
	let entry: BackupEntry
	let url: URL
}

enum BackupService {
	@MainActor
	static func capture(includeApps: Bool, includeDeveloperAccountKey: Bool) throws -> BackupCapture {
		let storage = Storage.shared
		var roots: [BackupPendingRoot] = []
		var files: [BackupPendingFile] = []
		
		// Certificates and profiles
		let certificates = storage.getAllCertificates().compactMap { cert -> BackupCertificateRecord? in
			guard let uuid = cert.uuid else { return nil }
			let fingerprint = storage.getFile(.certificate, from: cert).flatMap { Self.p12Fingerprint(at: $0) }
			let provisionFingerprint = storage.getFile(.provision, from: cert).flatMap { Self.p12Fingerprint(at: $0) }
			let appIDPattern = storage.getProvisionFileDecoded(for: cert)?.appIDPattern
			if let directory = storage.getUuidDirectory(for: cert) {
				roots.append(BackupPendingRoot(kind: .certificate, ownerUUID: uuid, url: directory, ipaOnly: false))
			}
			return BackupCertificateRecord(
				uuid: uuid,
				date: cert.date ?? Date(),
				password: cert.password,
				nickname: cert.nickname,
				ppQCheck: cert.ppQCheck,
				expiration: cert.expiration ?? Date(),
				revoked: cert.revoked,
				isDefault: cert.isDefault,
				p12Fingerprint: fingerprint,
				provisionFingerprint: provisionFingerprint,
				appIDPattern: appIDPattern
			)
		}
		
		// Standalone .p12 files kept for the developer account
		let standaloneDefinitions = [
			("Kwill.p12", "p12Password"),
			("Imported.p12", "importedP12Password")
		]
		var standalone: [BackupStandaloneP12] = []
		for (filename, secretName) in standaloneDefinitions {
			let url = DeveloperAccount.folder.appendingPathComponent(filename)
			guard
				FileManager.default.fileExists(atPath: url.path),
				let passwordData = SecretStore.read(secretName),
				let password = String(data: passwordData, encoding: .utf8)
			else {
				continue
			}
			standalone.append(BackupStandaloneP12(filename: filename, password: password, secretName: secretName))
			files.append(BackupPendingFile(kind: .standaloneP12, ownerUUID: nil, path: filename, url: url))
		}
		
		// Remembered signing choices
		let signingMemoryRoot = SigningMemory.folder
		if FileManager.default.fileExists(atPath: signingMemoryRoot.path) {
			roots.append(BackupPendingRoot(kind: .signingMemory, ownerUUID: nil, url: signingMemoryRoot, ipaOnly: false))
		}
		
		// Sources
		let sources = storage.getSources().map { source in
			BackupSourceRecord(
				identifier: source.identifier ?? "",
				date: source.date ?? Date(),
				name: source.name,
				sourceURL: source.sourceURL,
				iconURL: source.iconURL
			)
		}
		
		// Settings allowlist
		var settings: [String: Data] = [:]
		for key in BackupSettingsPolicy.allowedKeys {
			guard let value = UserDefaults.standard.object(forKey: key) else { continue }
			guard
				let data = try? PropertyListSerialization.data(
					fromPropertyList: value,
					format: .binary,
					options: 0
				),
				data.count <= BackupSettingsPolicy.maximumValueSize
			else {
				continue
			}
			settings[key] = data
		}
		
		var apps: [BackupAppRecord] = []
		var metadata: [BackupAppMetadataRecord] = []
		if includeApps {
			for signed in storage.getAllSigned() {
				guard let uuid = signed.uuid else { continue }
				apps.append(BackupAppRecord(
					kind: .signed,
					uuid: uuid,
					date: signed.date ?? Date(),
					identifier: signed.identifier,
					name: signed.name,
					version: signed.version,
					icon: signed.icon,
					sourceURL: signed.source,
					certificateUUID: signed.certificate?.uuid
				))
				roots.append(BackupPendingRoot(kind: .signedApp, ownerUUID: uuid, url: FileManager.default.signed(uuid), ipaOnly: false))
			}
			
			let importedRequest: NSFetchRequest<Imported> = Imported.fetchRequest()
			let imported = (try? storage.context.fetch(importedRequest)) ?? []
			for app in imported {
				guard let uuid = app.uuid else { continue }
				apps.append(BackupAppRecord(
					kind: .imported,
					uuid: uuid,
					date: app.date ?? Date(),
					identifier: app.identifier,
					name: app.name,
					version: app.version,
					icon: app.icon,
					sourceURL: app.source,
					certificateUUID: nil
				))
				roots.append(BackupPendingRoot(kind: .unsignedApp, ownerUUID: uuid, url: FileManager.default.unsigned(uuid), ipaOnly: false))
			}
			
			metadata = storage.getSourceMetadata().map { item in
				BackupAppMetadataRecord(
					appKind: item.appKind ?? "",
					appUUID: item.appUUID ?? "",
					createdAt: item.createdAt ?? Date(),
					sourceAppDownloadURL: item.sourceAppDownloadURL,
					sourceAppIdentifier: item.sourceAppIdentifier ?? "",
					sourceAppName: item.sourceAppName,
					sourceAppVersion: item.sourceAppVersion,
					sourceAppVersionDate: item.sourceAppVersionDate,
					sourceRepositoryIdentifier: item.sourceRepositoryIdentifier,
					sourceRepositoryName: item.sourceRepositoryName,
					sourceRepositoryURL: item.sourceRepositoryURL,
					sourceVersionID: item.sourceVersionID ?? "",
					updatedAt: item.updatedAt ?? Date()
				)
			}
			
			if FileManager.default.fileExists(atPath: FileManager.default.archives.path) {
				roots.append(BackupPendingRoot(kind: .archive, ownerUUID: nil, url: FileManager.default.archives, ipaOnly: true))
			}
		}
		
		let developerKey = includeDeveloperAccountKey ? SecretStore.read("apiKey") : nil
		let manifest = BackupManifest(
			formatVersion: BackupManifest.currentVersion,
			createdAt: Date(),
			appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
			includesApps: includeApps,
			includesDeveloperAccountKey: includeDeveloperAccountKey && developerKey != nil,
			certificates: certificates,
			standaloneP12s: standalone,
			sources: sources,
			settings: BackupSettingsPayload(values: settings),
			apps: apps,
			appMetadata: metadata,
			developerAccountKey: developerKey,
			entries: []
		)
		return BackupCapture(manifest: manifest, roots: roots, files: files)
	}
	
	static func create(
		password: String,
		includeApps: Bool,
		includeDeveloperAccountKey: Bool,
		progress: (@Sendable (Double) -> Void)? = nil
	) async throws -> URL {
		let capture = try await MainActor.run {
			try Self.capture(includeApps: includeApps, includeDeveloperAccountKey: includeDeveloperAccountKey)
		}
		return try await Task.detached(priority: .userInitiated) {
			var manifest = capture.manifest
			let files = try Self.resolveFiles(in: capture)
			manifest.entries = files.map(\.entry)
			try BackupValidation.validate(manifest)
			
			let manifestData = try JSONEncoder().encode(manifest)
			let estimated = BackupStaging.estimatedBackupSize(
				manifestLength: manifestData.count,
				entries: manifest.entries,
				chunkSize: BackupCrypto.chunkSize
			)
			try BackupStaging.ensureFreeSpace(at: FileManager.default.temporaryDirectory, additionalBytes: estimated)
			
			let destination = FileManager.default.temporaryDirectory
				.appendingPathComponent("Kwill Backup \(Self.dateString(Date())).kwillbackup")
			let uniqueDestination: URL
			if FileManager.default.fileExists(atPath: destination.path) {
				uniqueDestination = FileManager.default.temporaryDirectory
					.appendingPathComponent("Kwill Backup \(Self.dateString(Date())) \(UUID().uuidString.prefix(8)).kwillbackup")
			} else {
				uniqueDestination = destination
			}
			
			var completed: UInt64 = 0
			let total = max(manifest.totalPayloadSize, 1)
			do {
				let writer = try BackupArchiveWriter(destination: uniqueDestination, password: password, manifest: manifest)
				for file in files {
					try writer.writeFile(at: file.url, size: file.entry.size) { written in
						let current = completed + written
						progress?(min(1, Double(current) / Double(total)))
					}
					completed += file.entry.size
				}
				try writer.finish()
				progress?(1)
				return uniqueDestination
			} catch {
				try? FileManager.default.removeItem(at: uniqueDestination)
				throw error
			}
		}.value
	}
	
	static func inspect(url: URL, password: String) async throws -> BackupManifest {
		let scoped = url.startAccessingSecurityScopedResource()
		defer {
			if scoped { url.stopAccessingSecurityScopedResource() }
		}
		return try await Task.detached(priority: .userInitiated) {
			let reader = try BackupArchiveReader(url: url, password: password)
			defer { reader.close() }
			try BackupValidation.validate(reader.manifest)
			return reader.manifest
		}.value
	}
	
	static func restore(
		url: URL,
		password: String,
		choices: BackupRestoreChoices = BackupRestoreChoices(),
		progress: (@Sendable (Double) -> Void)? = nil
	) async throws -> BackupRestoreResult {
		let scoped = url.startAccessingSecurityScopedResource()
		defer {
			if scoped { url.stopAccessingSecurityScopedResource() }
		}
		let staging = try BackupStaging.make()
		defer { try? FileManager.default.removeItem(at: staging) }
		
		return try await Task.detached(priority: .userInitiated) {
			let reader = try BackupArchiveReader(url: url, password: password)
			defer { reader.close() }
			let manifest = reader.manifest
			try BackupValidation.validate(manifest)
			// skipped files are read one at a time and thrown away
			let skipped = manifest.entries.filter { choices.skips($0) }.map(\.size)
			let needed = manifest.totalPayloadSize - skipped.reduce(0, +) + (skipped.max() ?? 0)
			try BackupStaging.ensureFreeSpace(at: staging, additionalBytes: needed)
			
			let total = max(manifest.totalPayloadSize, 1)
			var completed: UInt64 = 0
			var staged: [URL] = []
			staged.reserveCapacity(manifest.entries.count)
			for (index, entry) in manifest.entries.enumerated() {
				let destination = staging.appendingPathComponent("entry-\(index)")
				try reader.extractNextEntry(size: entry.size, to: destination) { written in
					let current = completed + written
					progress?(min(0.95, 0.95 * Double(current) / Double(total)))
				}
				let permissions = Int(entry.permissions ?? 0o644)
				try FileManager.default.setAttributes(
					[.posixPermissions: permissions],
					ofItemAtPath: destination.path
				)
				completed += entry.size
				staged.append(destination)
				if choices.skips(entry) {
					try? FileManager.default.removeItem(at: destination)
				}
			}
			try reader.finishPayload()
			reader.close()
			let result = try await BackupRestorer.apply(
				manifest: manifest,
				staged: staged,
				staging: staging,
				choices: choices
			)
			await MainActor.run {
				NotificationCenter.default.post(name: .kwillDidRestoreBackup, object: nil)
			}
			progress?(1)
			return result
		}.value
	}
	
	static func appsSize() async -> UInt64 {
		let roots = await MainActor.run {
			Self.appRoots()
		}
		return await Task.detached(priority: .utility) {
			Self.size(of: roots)
		}.value
	}
	
	@MainActor
	private static func appRoots() -> [URL] {
		var roots: [URL] = []
		for signed in Storage.shared.getAllSigned() {
			if let uuid = signed.uuid {
				roots.append(FileManager.default.signed(uuid))
			}
		}
		let request: NSFetchRequest<Imported> = Imported.fetchRequest()
		for app in (try? Storage.shared.context.fetch(request)) ?? [] {
			if let uuid = app.uuid {
				roots.append(FileManager.default.unsigned(uuid))
			}
		}
		roots.append(FileManager.default.archives)
		return roots
	}
	
	private static func size(of roots: [URL]) -> UInt64 {
		var total: UInt64 = 0
		let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
		let manager = FileManager.default
		for root in roots {
			guard let enumerator = manager.enumerator(at: root, includingPropertiesForKeys: keys) else { continue }
			while let url = enumerator.nextObject() as? URL {
				guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
				if values.isSymbolicLink == true {
					continue
				}
				if values.isRegularFile == true {
					let size = UInt64(values.fileSize ?? 0)
					let (sum, overflow) = total.addingReportingOverflow(size)
					total = overflow ? UInt64.max : sum
				}
			}
		}
		return total
	}
	
	private static func resolveFiles(in capture: BackupCapture) throws -> [ResolvedBackupFile] {
		var result: [ResolvedBackupFile] = []
		let manager = FileManager.default
		let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
		
		func add(url: URL, kind: BackupEntryKind, ownerUUID: String?, path: String) throws {
			let values = try url.resourceValues(forKeys: Set(keys))
			guard values.isSymbolicLink != true, values.isRegularFile == true else { return }
			let size = UInt64(values.fileSize ?? 0)
			let attributes = try? manager.attributesOfItem(atPath: url.path)
			let storedPermissions = (attributes?[.posixPermissions] as? NSNumber)?.uint16Value ?? 0o644
			let permissions = storedPermissions & 0o777
			result.append(ResolvedBackupFile(
				entry: BackupEntry(
					kind: kind,
					ownerUUID: ownerUUID,
					path: path,
					size: size,
					permissions: permissions
				),
				url: url
			))
		}
		
		for file in capture.files {
			try add(url: file.url, kind: file.kind, ownerUUID: file.ownerUUID, path: file.path)
		}
		
		for root in capture.roots {
			var isDirectory: ObjCBool = false
			guard manager.fileExists(atPath: root.url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
				continue
			}
			let basePath = root.url.standardizedFileURL.path
			guard let enumerator = manager.enumerator(at: root.url, includingPropertiesForKeys: keys) else {
				continue
			}
			while let url = enumerator.nextObject() as? URL {
				let values = try? url.resourceValues(forKeys: Set(keys))
				if values?.isSymbolicLink == true {
					if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
						enumerator.skipDescendants()
					}
					continue
				}
				guard values?.isRegularFile == true else { continue }
				if root.ipaOnly && url.pathExtension.lowercased() != "ipa" {
					continue
				}
				let path = url.standardizedFileURL.path
				guard path.hasPrefix(basePath + "/") else {
					throw BackupError.unsafeArchive
				}
				let relative = String(path.dropFirst(basePath.count + 1))
				_ = try BackupValidation.safeComponents(relative)
				try add(url: url, kind: root.kind, ownerUUID: root.ownerUUID, path: relative)
			}
		}
		
		result.sort {
			if $0.entry.kind.rawValue != $1.entry.kind.rawValue {
				return $0.entry.kind.rawValue < $1.entry.kind.rawValue
			}
			if ($0.entry.ownerUUID ?? "") != ($1.entry.ownerUUID ?? "") {
				return ($0.entry.ownerUUID ?? "") < ($1.entry.ownerUUID ?? "")
			}
			return $0.entry.path < $1.entry.path
		}
		return result
	}
	
	private static func p12Fingerprint(at url: URL) -> String? {
		guard let data = try? Data(contentsOf: url) else { return nil }
		return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
	}
	
	private static func dateString(_ date: Date) -> String {
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "yyyy-MM-dd HH.mm"
		return formatter.string(from: date)
	}
}
