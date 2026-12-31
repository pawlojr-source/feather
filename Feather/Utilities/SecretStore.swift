//
//  SecretStore.swift
//  Quill
//

import Foundation
import Security

extension Notification.Name {
	static let secretHealthNeedsHelp = Notification.Name("Quill.secretHealthNeedsHelp")
}

enum SecretSurvival {
	case unknown
	case survives
	case shared
	case notSurvives
}

struct SecretStoreHealth {
	var survival: SecretSurvival = .unknown
	var message: String?
	var needsHelp = false
}

/// Keeps secrets in the Keychain so they survive deleting Quill.
///
/// Quill can be signed with a wildcard App ID, so the default Keychain group may be
/// shared with other apps from the same team. A file fallback is only used when the
/// Keychain cannot be written at all.
enum SecretStore {
	private static let _service = "com.kewp.quill.developer"
	private static let _knownNames = [
		"apiKey",
		"p12Password",
		"importedP12Password",
		"p12File",
		"importedP12File",
		"fullyLocal",
		"settingsShortcut",
		"installedApps"
	]
	
	private static let _profile: Certificate? = Bundle.main
		.url(forResource: "embedded", withExtension: "mobileprovision")
		.flatMap { CertificateReader($0).decoded }
	
	private static let _prefix: String? = _profile?.ApplicationIdentifierPrefix?.first ?? _profile?.TeamIdentifier.first
	
	private static let _bundleID: String? = Bundle.main.bundleIdentifier
	
	private static let _appIdentifier: String? = _profile?.Entitlements?["application-identifier"]?.value as? String
	
	private static let _profileGroups: [String] = {
		(_profile?.Entitlements?["keychain-access-groups"]?.value as? [String]) ?? []
	}()
	
	private static let _isWildcard = _appIdentifier?.hasSuffix(".*") == true
	
	private static var _specificGroup: String? {
		guard let prefix = _prefix, let bundleID = _bundleID else { return nil }
		return "\(prefix).\(bundleID)"
	}
	
	private static var _candidateGroups: [String] {
		var groups: [String] = []
		if let specific = _specificGroup {
			groups.append(specific)
		}
		groups += _profileGroups.sorted { !$0.contains("*") && $1.contains("*") }
		var seen = Set<String>()
		return groups.filter { seen.insert($0).inserted }
	}
	private static func _baseQuery(_ name: String) -> [String: Any] {
		[
			kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: _service,
			kSecAttrAccount as String: name
		]
	}
	
	private static func _query(_ name: String, group: String?) -> [String: Any] {
		var query = _baseQuery(name)
		if let group {
			query[kSecAttrAccessGroup as String] = group
		}
		return query
	}
	
	private static func _fileURL(_ name: String) -> URL {
		DeveloperAccount.folder.appendingPathComponent("\(name).secret")
	}
	
	private static func _readKeychain(_ name: String, group: String?) -> Data? {
		var query = _query(name, group: group)
		query[kSecReturnData as String] = true
		query[kSecMatchLimit as String] = kSecMatchLimitOne
		var result: CFTypeRef?
		guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else {
			return nil
		}
		return result as? Data
	}
	
	private static func _readKeychain(_ name: String) -> Data? {
		for group in _candidateGroups {
			if let data = _readKeychain(name, group: group) {
				return data
			}
		}
		return _readKeychain(name, group: nil)
	}
	
	private static func _writeKeychain(_ data: Data, name: String, group: String?) -> Bool {
		let query = _query(name, group: group)
		let values: [String: Any] = [
			kSecValueData as String: data,
			kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
		]
		let update = SecItemUpdate(query as CFDictionary, values as CFDictionary)
		if update == errSecSuccess { return true }
		if update != errSecItemNotFound { return false }
		
		var insert = query
		for (key, value) in values {
			insert[key] = value
		}
		return SecItemAdd(insert as CFDictionary, nil) == errSecSuccess
	}
	
	private static func _writeKeychainPreferred(_ data: Data, name: String) -> (success: Bool, group: String?) {
		var groups = _candidateGroups
		groups.append("")
		for group in groups {
			let actual: String? = group.isEmpty ? nil : group
			if _writeKeychain(data, name: name, group: actual) {
				let check = actual == nil ? _readKeychain(name, group: nil) : _readKeychain(name, group: actual)
				if check == data {
					return (true, actual)
				}
			}
		}
		return (false, nil)
	}
	
	private static func _removeKeychain(_ name: String) {
		for group in _candidateGroups {
			SecItemDelete(_query(name, group: group) as CFDictionary)
		}
		SecItemDelete(_query(name, group: nil) as CFDictionary)
	}
	
	static func save(_ data: Data, as name: String) throws {
		if _writeKeychainPreferred(data, name: name).success {
			try? FileManager.default.removeItem(at: _fileURL(name))
			return
		}
		
		var url = _fileURL(name)
		try FileManager.default.createDirectory(
			at: url.deletingLastPathComponent(),
			withIntermediateDirectories: true
		)
		try data.write(to: url, options: [.atomic, .completeFileProtection])
		var values = URLResourceValues()
		values.isExcludedFromBackup = true
		try url.setResourceValues(values)
	}
	
	static func read(_ name: String) -> Data? {
		if let data = _readKeychain(name) {
			return data
		}
		return try? Data(contentsOf: _fileURL(name))
	}
	
	static func remove(_ name: String) {
		_removeKeychain(name)
		try? FileManager.default.removeItem(at: _fileURL(name))
	}
	
	// MARK: Health and migration
	
	private static func _legacyFiles() -> [(name: String, url: URL)] {
		let manager = FileManager.default
		guard let files = try? manager.contentsOfDirectory(
			at: DeveloperAccount.folder,
			includingPropertiesForKeys: nil,
			options: []
		) else {
			return []
		}
		return files.compactMap { url in
			guard url.pathExtension == "secret" else { return nil }
			return (url.deletingPathExtension().lastPathComponent, url)
		}
	}
	
	private static func _migrateLegacyFiles() -> [String] {
		var issues: [String] = []
		for item in _legacyFiles() {
			guard let data = try? Data(contentsOf: item.url) else {
				issues.append(String.localized("Couldn't read the saved %@ secret file.", arguments: item.name))
				continue
			}
			if let existing = _readKeychain(item.name) {
				if existing == data {
					try? FileManager.default.removeItem(at: item.url)
				} else {
					issues.append(String.localized("The saved %@ secret differs from the Keychain copy, so both were kept.", arguments: item.name))
				}
				continue
			}
			let written = _writeKeychainPreferred(data, name: item.name)
			guard written.success else {
				issues.append(String.localized("Couldn't move the %@ secret into the Keychain.", arguments: item.name))
				continue
			}
			guard _readKeychain(item.name) == data else {
				issues.append(String.localized("The %@ secret didn't read back correctly after moving it to the Keychain.", arguments: item.name))
				continue
			}
			try? FileManager.default.removeItem(at: item.url)
		}
		return issues
	}
	
	static func performHealthCheck() -> SecretStoreHealth {
		var issues = _migrateLegacyFiles()
		
		let testName = "healthCheck-\(UUID().uuidString)"
		let testData = Data("QuillKeychainTest".utf8)
		let test = _writeKeychainPreferred(testData, name: testName)
		let readBack = test.group.map { _readKeychain(testName, group: $0) } ?? _readKeychain(testName, group: nil)
		_removeKeychain(testName)
		
		if !test.success || readBack != testData {
			return SecretStoreHealth(
				survival: .notSurvives,
				message: .localized("Secrets won't survive deleting Quill here. Make a backup that includes your Developer Account."),
				needsHelp: true
			)
		}
		
		let chosenShared: Bool
		if let group = test.group {
			chosenShared = group.contains("*") || group != _specificGroup
		} else {
			chosenShared = _isWildcard || _profile == nil
		}
		
		for name in _knownNames {
			if _readKeychain(name) == nil, FileManager.default.fileExists(atPath: _fileURL(name).path) {
				issues.append(String.localized("The %@ secret is only in a file that will be deleted with Quill.", arguments: name))
			}
		}
		
		if !issues.isEmpty {
			return SecretStoreHealth(
				survival: chosenShared ? .shared : .survives,
				message: String.localized("Some secrets still need help moving to the Keychain. Make a backup that includes your Developer Account. %@", arguments: issues.joined(separator: " ")),
				needsHelp: true
			)
		}
		
		if chosenShared {
			return SecretStoreHealth(
				survival: .shared,
				message: .localized("Secrets will survive a reinstall, but other apps signed with your team's wildcard profile could read them. If that matters, make a backup that includes your Developer Account or install Quill signed with its own App ID."),
				needsHelp: true
			)
		}
		
		return SecretStoreHealth(
			survival: .survives,
			message: .localized("Your developer key, .p12 passwords and Fully Local key will survive deleting and reinstalling Quill."),
			needsHelp: false
		)
	}
}

@MainActor
final class SecretHealth: ObservableObject {
	static let shared = SecretHealth()
	
	@Published private(set) var status = SecretStoreHealth()
	@Published private(set) var isChecking = false
	private static let _noticeKey = "Quill.lastSecretHealthNotice"
	
	private init() {}
	
	func check() async {
		guard !isChecking else { return }
		isChecking = true
		let result = await Task.detached(priority: .utility) {
			SecretStore.performHealthCheck()
		}.value
		status = result
		isChecking = false
		QuillReadiness.shared.refresh()
		guard result.needsHelp, let message = result.message else {
			UserDefaults.standard.removeObject(forKey: Self._noticeKey)
			return
		}
		let key = "\(result.survival)-\(message)"
		if UserDefaults.standard.string(forKey: Self._noticeKey) != key {
			UserDefaults.standard.set(key, forKey: Self._noticeKey)
			NotificationCenter.default.post(name: .secretHealthNeedsHelp, object: message)
		}
	}
}
