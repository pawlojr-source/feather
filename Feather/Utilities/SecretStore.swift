//
//  SecretStore.swift
//  Kwill
//

import Foundation
import Security

extension Notification.Name {
	static let secretHealthNeedsHelp = Notification.Name("Kwill.secretHealthNeedsHelp")
}

enum SecretSurvival {
	case unknown
	case survives
	case notSurvives
}

struct SecretStoreHealth {
	var survival: SecretSurvival = .unknown
	var message: String?
	var needsHelp = false
}

/// Keeps secrets private. Exact-App-ID builds use their private Keychain group;
/// wildcard builds use files inside Kwill's container so other team apps can't read them.
enum SecretStore {
	enum StoreError: LocalizedError {
		case writeFailed
		
		var errorDescription: String? {
			.localized("Couldn't save the key securely.")
		}
	}

	private static let _service = "com.kewp.kwill.developer"
	private static let _historyName = "installedApps"
	private static let _knownNames = [
		"apiKey",
		"p12Password",
		"importedP12Password",
		"p12File",
		"importedP12File",
		"fullyLocal",
		"settingsShortcut"
	]
	
	private static let _profile: Certificate? = Bundle.main
		.url(forResource: "embedded", withExtension: "mobileprovision")
		.flatMap { CertificateReader($0).decoded }
	private static let _appIdentifier: String? = _profile?.Entitlements?["application-identifier"]?.value as? String
	private static let _isExact = _appIdentifier?.contains("*") == false && _appIdentifier != nil
	private static let _privateGroup: String? = _isExact ? _appIdentifier : nil
	private static let _profileGroups: [String] = {
		(_profile?.Entitlements?["keychain-access-groups"]?.value as? [String]) ?? []
	}()
	private static let _bundleID = Bundle.main.bundleIdentifier
	private static let _prefix = _profile?.ApplicationIdentifierPrefix?.first ?? _profile?.TeamIdentifier.first
	
	private static var _legacyGroups: [String] {
		var groups = _profileGroups
		if let prefix = _prefix, let bundleID = _bundleID {
			groups.append("\(prefix).\(bundleID)")
		}
		var seen = Set<String>()
		return groups.filter { seen.insert($0).inserted }
	}
	
	private static func _displayName(_ name: String) -> String {
		switch name {
		case "apiKey": return .localized("Developer Account key")
		case "p12Password", "importedP12Password": return .localized(".p12 password")
		case "p12File", "importedP12File": return .localized(".p12 file")
		case "fullyLocal": return .localized("Fully Local key")
		case "settingsShortcut": return .localized("Settings shortcut")
		case _historyName: return .localized("install history")
		default: return .localized("saved key")
		}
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
		guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
		return result as? Data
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
		for (key, value) in values { insert[key] = value }
		return SecItemAdd(insert as CFDictionary, nil) == errSecSuccess
	}
	
	private static func _readPrivate(_ name: String) -> Data? {
		if let group = _privateGroup, let data = _readKeychain(name, group: group) {
			return data
		}
		return try? Data(contentsOf: _fileURL(name))
	}
	
	private static func _writePrivate(_ data: Data, name: String) -> Bool {
		if let group = _privateGroup {
			guard _writeKeychain(data, name: name, group: group), _readKeychain(name, group: group) == data else {
				return false
			}
			try? FileManager.default.removeItem(at: _fileURL(name))
			return true
		}
		var url = _fileURL(name)
		do {
			try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
			try data.write(to: url, options: [.atomic, .completeFileProtection])
			var values = URLResourceValues()
			values.isExcludedFromBackup = true
			try url.setResourceValues(values)
			guard try Data(contentsOf: url) == data else { return false }
			return true
		} catch {
			return false
		}
	}
	
	private static func _readLegacyShared(_ name: String) -> Data? {
		let groups = _isExact ? _legacyGroups.filter { $0 != _privateGroup } : _legacyGroups
		for group in groups {
			if let data = _readKeychain(name, group: group) { return data }
		}
		return _readKeychain(name, group: nil)
	}
	
	private static func _removeLegacyShared(_ name: String) {
		let groups = _isExact ? _legacyGroups.filter { $0 != _privateGroup } : _legacyGroups
		for group in groups {
			SecItemDelete(_query(name, group: group) as CFDictionary)
		}
		if !_isExact {
			SecItemDelete(_query(name, group: nil) as CFDictionary)
		}
	}
	
	private static func _readHistoryKeychain(_ name: String) -> Data? {
		for group in _legacyGroups {
			if let data = _readKeychain(name, group: group) { return data }
		}
		if let data = _readKeychain(name, group: nil) { return data }
		return nil
	}
	
	private static func _writeHistoryKeychain(_ data: Data, name: String) -> Bool {
		for group in _legacyGroups {
			if _writeKeychain(data, name: name, group: group), _readKeychain(name, group: group) == data {
				return true
			}
		}
		return _writeKeychain(data, name: name, group: nil) && _readKeychain(name, group: nil) == data
	}
	
	static func save(_ data: Data, as name: String) throws {
		if name == _historyName {
			if !_writeHistoryKeychain(data, name: name) {
				do {
					try data.write(to: _fileURL(name), options: [.atomic, .completeFileProtection])
				} catch {
					throw StoreError.writeFailed
				}
			}
			return
		}
		if _isExact, _writePrivate(data, name: name) { return }
		do {
			try FileManager.default.createDirectory(at: DeveloperAccount.folder, withIntermediateDirectories: true)
			try data.write(to: _fileURL(name), options: [.atomic, .completeFileProtection])
		} catch {
			throw StoreError.writeFailed
		}
		// reading looks in the Keychain first, where the old copy would still win
		if let group = _privateGroup {
			SecItemDelete(_query(name, group: group) as CFDictionary)
		}
	}
	
	static func read(_ name: String) -> Data? {
		if name == _historyName {
			return _readHistoryKeychain(name) ?? (try? Data(contentsOf: _fileURL(name)))
		}
		if let data = _readPrivate(name) { return data }
		return _readLegacyShared(name)
	}
	
	static func remove(_ name: String) {
		if let group = _privateGroup { SecItemDelete(_query(name, group: group) as CFDictionary) }
		_removeLegacyShared(name)
		try? FileManager.default.removeItem(at: _fileURL(name))
	}
	
	// MARK: Health and migration
	
	private static func _secretNames() -> Set<String> {
		var names = Set(_knownNames)
		if let files = try? FileManager.default.contentsOfDirectory(at: DeveloperAccount.folder, includingPropertiesForKeys: nil) {
			for file in files where file.pathExtension == "secret" {
				names.insert(file.deletingPathExtension().lastPathComponent)
			}
		}
		return names
	}
	
	private static func _migrate() -> [String] {
		var issues: [String] = []
		for name in _secretNames() {
			let legacy = _readLegacyShared(name)
			if let legacy {
				if let privateData = _readPrivate(name), privateData != legacy {
					issues.append(String.localized("The %@ could not be moved to private storage without losing a different saved copy.", arguments: _displayName(name)))
					continue
				}
				if _readPrivate(name) == nil, !_writePrivate(legacy, name: name) {
					issues.append(String.localized("The %@ couldn't be moved to private storage.", arguments: _displayName(name)))
					continue
				}
				guard _readPrivate(name) == legacy else {
					issues.append(String.localized("The %@ didn't read back correctly after moving it.", arguments: _displayName(name)))
					continue
				}
				_removeLegacyShared(name)
			}
			if _isExact, let fileData = try? Data(contentsOf: _fileURL(name)) {
				if _readKeychain(name, group: _privateGroup) == nil, _writePrivate(fileData, name: name) {
					try? FileManager.default.removeItem(at: _fileURL(name))
				} else if _readPrivate(name) != fileData {
					issues.append(String.localized("The %@ file couldn't be moved into the private Keychain.", arguments: _displayName(name)))
				}
			}
			if !_isExact, let keychain = _readLegacyShared(name), _readPrivate(name) == nil {
				_ = _writePrivate(keychain, name: name)
			}
			if _readPrivate(name) == nil, _readLegacyShared(name) != nil {
				issues.append(String.localized("The %@ is still only in a shared place.", arguments: _displayName(name)))
			}
		}
		return issues
	}
	
	static func performHealthCheck() -> SecretStoreHealth {
		let issues = _migrate()
		if !_isExact {
			if !issues.isEmpty {
				return SecretStoreHealth(
					survival: .notSurvives,
					message: String.localized("Some saved keys need help moving to private storage. Make a backup that includes your Developer Account. %@", arguments: issues.joined(separator: " ")),
					needsHelp: true
				)
			}
			return SecretStoreHealth(
				survival: .notSurvives,
				message: .localized("Your saved keys will be erased if you delete Kwill. Make a backup that includes your Developer Account, or sign Kwill with its own app profile."),
				needsHelp: true
			)
		}
		
		let testName = "healthCheck-\(UUID().uuidString)"
		let testData = Data("KwillKeychainTest".utf8)
		let tested = _writePrivate(testData, name: testName) && _readPrivate(testName) == testData
		if let group = _privateGroup { SecItemDelete(_query(testName, group: group) as CFDictionary) }
		if !tested {
			return SecretStoreHealth(
				survival: .notSurvives,
				message: .localized("Saved keys can't use the private Keychain in this install, so they'll be erased with Kwill. Make a backup that includes your Developer Account."),
				needsHelp: true
			)
		}
		if !issues.isEmpty {
			return SecretStoreHealth(
				survival: .survives,
				message: String.localized("Some saved keys need help moving to the private Keychain. Make a backup that includes your Developer Account. %@", arguments: issues.joined(separator: " ")),
				needsHelp: true
			)
		}
		return SecretStoreHealth(
			survival: .survives,
			message: .localized("Your Developer Account key, .p12 passwords and Fully Local key are private and will survive deleting and reinstalling Kwill."),
			needsHelp: false
		)
	}
}

@MainActor
final class SecretHealth: ObservableObject {
	static let shared = SecretHealth()
	@Published private(set) var status = SecretStoreHealth()
	@Published private(set) var isChecking = false
	private static let _noticeKey = "Kwill.lastSecretHealthNotice"
	
	private init() {}
	
	func check() async {
		guard !isChecking else { return }
		isChecking = true
		let result = await Task.detached(priority: .utility) { SecretStore.performHealthCheck() }.value
		status = result
		isChecking = false
		KwillReadiness.shared.refresh()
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
