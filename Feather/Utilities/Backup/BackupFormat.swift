//
//  BackupFormat.swift
//  Kwill
//

import Foundation

extension Notification.Name {
	static let kwillDidRestoreBackup = Notification.Name("Kwill.didRestoreBackup")
}

/// When a backup was last saved somewhere, to show how old it is
enum BackupHistory {
	private static let _key = "Kwill.lastBackup"
	
	static var last: Date? { UserDefaults.standard.object(forKey: _key) as? Date }
	
	static var lastText: String {
		last?.formatted(date: .abbreviated, time: .shortened) ?? .localized("Never")
	}
	
	static func saved() {
		UserDefaults.standard.set(Date(), forKey: _key)
	}
}

enum BackupError: LocalizedError {
	case notABackup
	case unsupportedVersion(Int)
	case badHeader
	case wrongPasswordOrDamaged
	case damagedData
	case passwordTooShort
	case weakKDF
	case unsafeArchive
	case insufficientSpace
	case changedDuringBackup
	
	var errorDescription: String? {
		switch self {
		case .notABackup:
			.localized("That file isn't a Kwill backup.")
		case .unsupportedVersion(let version):
			String.localized("This backup uses format version %@, which this version of Kwill can't read.", arguments: "\(version)")
		case .badHeader:
			.localized("This backup file is damaged.")
		case .wrongPasswordOrDamaged:
			.localized("The password is wrong or the backup file is damaged.")
		case .damagedData:
			.localized("The backup file is damaged or incomplete.")
		case .passwordTooShort:
			.localized("Use a password with at least %@ characters.", arguments: "\(BackupCrypto.minimumPasswordLength)")
		case .weakKDF:
			.localized("This backup uses unsupported encryption settings.")
		case .unsafeArchive:
			.localized("This backup contains unsafe file paths.")
		case .insufficientSpace:
			.localized("There isn't enough free space to do this safely.")
		case .changedDuringBackup:
			.localized("Something changed while the backup was being made. Try again.")
		}
	}
}

struct BackupManifest: Codable {
	static let currentVersion = 1
	
	var formatVersion: Int
	var createdAt: Date
	var appVersion: String?
	var includesApps: Bool
	var includesDeveloperAccountKey: Bool
	var certificates: [BackupCertificateRecord]
	var standaloneP12s: [BackupStandaloneP12]
	var sources: [BackupSourceRecord]
	var settings: BackupSettingsPayload
	var apps: [BackupAppRecord]
	var appMetadata: [BackupAppMetadataRecord]
	var developerAccountKey: Data?
	var entries: [BackupEntry]
	
	var totalPayloadSize: UInt64 {
		entries.reduce(0) { total, entry in
			let (sum, overflow) = total.addingReportingOverflow(entry.size)
			return overflow ? UInt64.max : sum
		}
	}
	
	var appsSize: UInt64 {
		entries.reduce(0) { total, entry in
			guard entry.kind == .signedApp || entry.kind == .unsignedApp || entry.kind == .archive else {
				return total
			}
			let (sum, overflow) = total.addingReportingOverflow(entry.size)
			return overflow ? UInt64.max : sum
		}
	}
	
	var signingMemoryKeys: Set<String> {
		Set(entries.compactMap { entry -> String? in
			guard entry.kind == .signingMemory else { return nil }
			let parts = entry.path.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false)
			guard parts.count >= 2 else { return nil }
			return "\(parts[0])/\(parts[1])"
		})
	}
	
	var githubProjectCount: Int {
		guard
			let encoded = settings.values["Kwill.githubProjects"],
			let plist = try? PropertyListSerialization.propertyList(from: encoded, options: [], format: nil),
			let data = plist as? Data,
			let projects = try? JSONDecoder().decode([GitHubSource.Project].self, from: data)
		else {
			return 0
		}
		return projects.count
	}
	
	var sourceSummaryCount: Int {
		sources.filter { $0.identifier != GitHubSource.identifier }.count + githubProjectCount
	}
}

struct BackupSettingsPayload: Codable {
	var values: [String: Data]
}

struct BackupCertificateRecord: Codable {
	var uuid: String
	var date: Date
	var password: String?
	var nickname: String?
	var ppQCheck: Bool
	var expiration: Date
	var revoked: Bool?
	var isDefault: Bool?
	var p12Fingerprint: String?
	var provisionFingerprint: String?
	var appIDPattern: String?
}

struct BackupStandaloneP12: Codable {
	var filename: String
	var password: String
	var secretName: String
}

struct BackupSourceRecord: Codable {
	var identifier: String
	var date: Date
	var name: String?
	var sourceURL: URL?
	var iconURL: URL?
}

enum BackupAppKind: String, Codable {
	case imported
	case signed
}

struct BackupAppRecord: Codable {
	var kind: BackupAppKind
	var uuid: String
	var date: Date
	var identifier: String?
	var name: String?
	var version: String?
	var icon: String?
	var sourceURL: URL?
	var certificateUUID: String?
}

struct BackupAppMetadataRecord: Codable {
	var appKind: String
	var appUUID: String
	var createdAt: Date
	var sourceAppDownloadURL: URL?
	var sourceAppIdentifier: String
	var sourceAppName: String?
	var sourceAppVersion: String?
	var sourceAppVersionDate: Date?
	var sourceRepositoryIdentifier: String?
	var sourceRepositoryName: String?
	var sourceRepositoryURL: URL?
	var sourceVersionID: String
	var updatedAt: Date
}

enum BackupEntryKind: String, Codable, CaseIterable {
	case certificate
	case standaloneP12
	case signingMemory
	case signedApp
	case unsignedApp
	case archive
}

struct BackupEntry: Codable, Hashable {
	var kind: BackupEntryKind
	var ownerUUID: String?
	var path: String
	var size: UInt64
	var permissions: UInt16?
}

/// What the person wants out of a backup
struct BackupRestoreChoices {
	/// The apps to leave out, by their UUID in the backup
	var skippedApps: Set<String> = []
	var includesOriginals = true
	/// Whether a restored app takes the place of other copies in the Library
	var replacesApps = false
	
	func skips(_ entry: BackupEntry) -> Bool {
		switch entry.kind {
		case .signedApp, .unsignedApp: return entry.ownerUUID.map { skippedApps.contains($0) } ?? false
		case .archive: return !includesOriginals
		default: return false
		}
	}
}

struct BackupRestoreResult {
	var certificates: Int
	var sources: Int
	var apps: Int
	var existingCertificates: Int
	var existingSources: Int
	var existingApps: Int
	var signingMemories: Int
	var settings: Int
	var settingsChanged: Bool
	var developerAccountKey: Bool
	var existingDeveloperAccountKey: Bool
	var appsNeedingSign: Int
	var replacedApps: Int
}
