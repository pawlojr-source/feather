//
//  BackupValidation.swift
//  Kwill
//

import Foundation

enum BackupSettingsPolicy {
	/// Only these keys are copied out of, or written back into, UserDefaults.
	static let allowedKeys: [String] = [
		"signing_options",
		"Kwill.githubProjects",
		"Kwill.pinnedSources",
		"Feather.userInterfaceStyle",
		"Feather.shouldTintIcons",
		"Feather.shouldChangeIconsBasedOffStyle",
		"Feather.storeCellAppearance",
		"Feather.userTintColor",
		"Kwill.startTab",
		"Feather.installationMethod",
		"Feather.serverMethod",
		// not used anymore, but older backups have it
		"Feather.ipFix",
		"Kwill.libraryGrid",
		"Kwill.librarySort",
		"Feather.shouldStar",
		"Feather.sortOptionRawValue",
		"Feather.sortAscending",
		"Feather.tabCustomization",
		"Kwill.expiryReminders",
		"Kwill.protectInstalled"
	]
	
	static let allowedSet = Set(allowedKeys)
	static let maximumValueSize = 1024 * 1024
	static let maximumTotalSize = 4 * 1024 * 1024
}

enum BackupValidation {
	private static let maximumStringLength = 4096
	private static let maximumEntries = 250_000
	private static let maximumPayloadSize: UInt64 = 1024 * 1024 * 1024 * 1024
	private static let maximumCertificateCount = 1000
	private static let maximumSourceCount = 2000
	private static let maximumAppCount = 10_000
	private static let maximumMetadataCount = 10_000
	private static let maximumPathLength = 4096
	
	static func validate(_ manifest: BackupManifest) throws {
		guard manifest.formatVersion == BackupManifest.currentVersion else {
			throw BackupError.unsupportedVersion(manifest.formatVersion)
		}
		guard
			manifest.certificates.count <= maximumCertificateCount,
			manifest.standaloneP12s.count <= maximumCertificateCount,
			manifest.sources.count <= maximumSourceCount,
			manifest.apps.count <= maximumAppCount,
			manifest.appMetadata.count <= maximumMetadataCount,
			manifest.entries.count <= maximumEntries
		else {
			throw BackupError.unsafeArchive
		}
		
		try validateSettings(manifest.settings)
		try validateRecords(manifest)
		
		var total: UInt64 = 0
		var roots: [String: Set<String>] = [:]
		var filePaths: Set<String> = []
		
		for entry in manifest.entries {
			guard entry.size <= maximumPayloadSize else { throw BackupError.unsafeArchive }
			guard let permissions = entry.permissions, permissions <= 0o777 else {
				throw BackupError.unsafeArchive
			}
			let (sum, overflow) = total.addingReportingOverflow(entry.size)
			guard !overflow, sum <= maximumPayloadSize else { throw BackupError.unsafeArchive }
			total = sum
			
			let components = try safeComponents(entry.path)
			try validate(entry: entry, components: components, manifest: manifest)
			let normalized = components.joined(separator: "/")
			let rootKey = "\(entry.kind.rawValue)|\(entry.ownerUUID ?? "")"
			let fullPath = "\(rootKey)|\(normalized)"
			guard filePaths.insert(fullPath).inserted else { throw BackupError.unsafeArchive }
			roots[rootKey, default: []].insert(normalized)
		}
		
		for (rootKey, paths) in roots {
			_ = rootKey
			for path in paths {
				let components = path.split(separator: "/").map(String.init)
				guard components.count > 1 else { continue }
				var prefix = ""
				for component in components.dropLast() {
					prefix = prefix.isEmpty ? component : "\(prefix)/\(component)"
					if paths.contains(prefix) {
						throw BackupError.unsafeArchive
					}
				}
			}
		}
	}
	
	static func safeComponents(_ path: String) throws -> [String] {
		guard
			!path.isEmpty,
			path.utf8.count <= maximumPathLength,
			!path.hasPrefix("/"),
			!path.contains("\0")
		else {
			throw BackupError.unsafeArchive
		}
		let components = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
		guard !components.isEmpty else { throw BackupError.unsafeArchive }
		for component in components {
			guard
				!component.isEmpty,
				component != ".",
				component != "..",
				!component.contains("\0"),
				component.utf8.count <= 255
			else {
				throw BackupError.unsafeArchive
			}
		}
		return components
	}
	
	static func validateStrings(_ manifest: BackupManifest) throws {
		for cert in manifest.certificates {
			try checkPathComponent(cert.uuid)
			try checkOptional(cert.password)
			try checkOptional(cert.nickname)
			try checkOptional(cert.p12Fingerprint)
			try checkOptional(cert.provisionFingerprint)
			try checkOptional(cert.appIDPattern)
		}
		let allowedStandalone = [
			"Kwill.p12": "p12Password",
			"Imported.p12": "importedP12Password"
		]
		for p12 in manifest.standaloneP12s {
			try checkPathComponent(p12.filename)
			try check(p12.password)
			guard allowedStandalone[p12.filename] == p12.secretName else {
				throw BackupError.unsafeArchive
			}
		}
		for source in manifest.sources {
			try checkAllowEmpty(source.identifier)
			try checkOptional(source.name)
		}
		for app in manifest.apps {
			try checkPathComponent(app.uuid)
			try checkOptional(app.identifier)
			try checkOptional(app.name)
			try checkOptional(app.version)
			try checkOptional(app.icon)
			try checkOptional(app.certificateUUID)
		}
		for metadata in manifest.appMetadata {
			try check(metadata.appUUID)
			try checkAllowEmpty(metadata.appKind)
			try checkAllowEmpty(metadata.sourceAppIdentifier)
			try checkAllowEmpty(metadata.sourceVersionID)
			try checkOptional(metadata.sourceRepositoryIdentifier)
			try checkOptional(metadata.sourceRepositoryName)
			try checkOptional(metadata.sourceAppName)
			try checkOptional(metadata.sourceAppVersion)
		}
	}
	
	private static func validateSettings(_ settings: BackupSettingsPayload) throws {
		var total = 0
		for (key, data) in settings.values {
			guard BackupSettingsPolicy.allowedSet.contains(key) else {
				throw BackupError.unsafeArchive
			}
			guard data.count <= BackupSettingsPolicy.maximumValueSize else {
				throw BackupError.unsafeArchive
			}
			let (sum, overflow) = total.addingReportingOverflow(data.count)
			guard !overflow, sum <= BackupSettingsPolicy.maximumTotalSize else {
				throw BackupError.unsafeArchive
			}
			total = sum
		}
	}
	
	private static func validateRecords(_ manifest: BackupManifest) throws {
		try validateStrings(manifest)
		let certificateIDs = Set(manifest.certificates.map(\.uuid))
		let signedIDs = Set(manifest.apps.filter { $0.kind == .signed }.map(\.uuid))
		let importedIDs = Set(manifest.apps.filter { $0.kind == .imported }.map(\.uuid))
		let standalone = Set(manifest.standaloneP12s.map(\.filename))
		guard
			certificateIDs.count == manifest.certificates.count,
			signedIDs.count + importedIDs.count == manifest.apps.count,
			signedIDs.isDisjoint(with: importedIDs),
			standalone.count == manifest.standaloneP12s.count
		else {
			throw BackupError.unsafeArchive
		}
	}
	
	private static func validate(entry: BackupEntry, components: [String], manifest: BackupManifest) throws {
		switch entry.kind {
		case .certificate:
			guard let owner = entry.ownerUUID, manifest.certificates.contains(where: { $0.uuid == owner }) else {
				throw BackupError.unsafeArchive
			}
		case .standaloneP12:
			guard
				entry.ownerUUID == nil,
				components.count == 1,
				manifest.standaloneP12s.contains(where: { $0.filename == components[0] })
			else {
				throw BackupError.unsafeArchive
			}
		case .signingMemory:
			guard
				entry.ownerUUID == nil,
				components.count >= 3,
				["Signed", "Original"].contains(components[0])
			else {
				throw BackupError.unsafeArchive
			}
		case .signedApp:
			guard let owner = entry.ownerUUID, manifest.apps.contains(where: { $0.kind == .signed && $0.uuid == owner }) else {
				throw BackupError.unsafeArchive
			}
		case .unsignedApp:
			guard let owner = entry.ownerUUID, manifest.apps.contains(where: { $0.kind == .imported && $0.uuid == owner }) else {
				throw BackupError.unsafeArchive
			}
		case .archive:
			guard entry.ownerUUID == nil else { throw BackupError.unsafeArchive }
		}
	}
	
	private static func check(_ value: String) throws {
		guard !value.isEmpty, value.count <= maximumStringLength else {
			throw BackupError.unsafeArchive
		}
	}
	
	private static func checkAllowEmpty(_ value: String) throws {
		guard value.count <= maximumStringLength else {
			throw BackupError.unsafeArchive
		}
	}
	
	private static func checkPathComponent(_ value: String) throws {
		guard
			!value.isEmpty,
			value.count <= 255,
			value != ".",
			value != "..",
			!value.contains("/"),
			!value.contains("\0")
		else {
			throw BackupError.unsafeArchive
		}
	}
	
	private static func checkOptional(_ value: String?) throws {
		if let value {
			guard value.count <= maximumStringLength else { throw BackupError.unsafeArchive }
		}
	}
}

enum BackupStaging {
	static let prefix = "KwillRestore-"
	
	static func make() throws -> URL {
		let url = FileManager.default.temporaryDirectory
			.appendingPathComponent("\(prefix)\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
		try? FileManager.default.setAttributes(
			[.protectionKey: FileProtectionType.complete],
			ofItemAtPath: url.path
		)
		return url
	}
	
	/// Removes only staging folders made by an interrupted restore.
	static func cleanupInterrupted() {
		let manager = FileManager.default
		let root = manager.temporaryDirectory
		guard let children = try? manager.contentsOfDirectory(
			at: root,
			includingPropertiesForKeys: nil,
			options: []
		) else {
			return
		}
		for child in children where child.lastPathComponent.hasPrefix(prefix) {
			try? manager.removeItem(at: child)
		}
	}
	
	static func ensureFreeSpace(at directory: URL, additionalBytes: UInt64) throws {
		guard additionalBytes < UInt64.max / 2 else { throw BackupError.insufficientSpace }
		let margin = additionalBytes / 5 + 8 * 1024 * 1024
		let required = additionalBytes + margin
		let values = try? directory.resourceValues(forKeys: [
			.volumeAvailableCapacityForImportantUsageKey,
			.volumeAvailableCapacityKey
		])
		let available: UInt64?
		if let important = values?.volumeAvailableCapacityForImportantUsage, important >= 0 {
			available = UInt64(important)
		} else if let capacity = values?.volumeAvailableCapacity, capacity >= 0 {
			available = UInt64(capacity)
		} else if
			let attributes = try? FileManager.default.attributesOfFileSystem(forPath: directory.path),
			let free = attributes[.systemFreeSize] as? NSNumber
		{
			available = free.uint64Value
		} else {
			available = nil
		}
		guard let available, available >= required else {
			throw BackupError.insufficientSpace
		}
	}
	
	static func estimatedBackupSize(manifestLength: Int, entries: [BackupEntry], chunkSize: UInt32) -> UInt64 {
		let chunk = UInt64(chunkSize)
		let manifestChunks = UInt64((manifestLength + Int(chunkSize) - 1) / Int(chunkSize))
		var records = manifestChunks + 1
		var payload: UInt64 = 0
		for entry in entries {
			records += (entry.size + chunk - 1) / chunk
			let (sum, overflow) = payload.addingReportingOverflow(entry.size)
			payload = overflow ? UInt64.max : sum
		}
		let overhead = records * UInt64(4 + BackupCrypto.gcmTagLength)
		let (total, overflow) = payload.addingReportingOverflow(overhead)
		if overflow { return UInt64.max }
		return UInt64(66) + UInt64(manifestLength) + total
	}
}
