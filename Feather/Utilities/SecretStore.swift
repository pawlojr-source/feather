//
//  SecretStore.swift
//  Quill
//

import Foundation
import Security

/// Keeps secrets that only Quill may read.
///
/// Apps signed with a wildcard profile can share a Keychain group, so items go in Quill's
/// own group by name. If iOS refuses that, they go in an encrypted file only Quill can open.
enum SecretStore {
	private static let _service = "com.kewp.quill.developer"
	
	private static var _group: String? {
		guard
			let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
			let prefix = CertificateReader(url).decoded?.ApplicationIdentifierPrefix?.first,
			let bundleID = Bundle.main.bundleIdentifier
		else {
			return nil
		}
		return "\(prefix).\(bundleID)"
	}
	
	private static func _query(_ name: String, group: String) -> [String: Any] {
		[
			kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: _service,
			kSecAttrAccount as String: name,
			kSecAttrAccessGroup as String: group
		]
	}
	
	private static func _fileURL(_ name: String) -> URL {
		DeveloperAccount.folder.appendingPathComponent("\(name).secret")
	}
	
	static func save(_ data: Data, as name: String) throws {
		remove(name)
		
		if let group = _group {
			var item = _query(name, group: group)
			item[kSecValueData as String] = data
			item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
			if SecItemAdd(item as CFDictionary, nil) == errSecSuccess {
				return
			}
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
		if let group = _group {
			var query = _query(name, group: group)
			query[kSecReturnData as String] = true
			var result: CFTypeRef?
			if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data {
				return data
			}
		}
		return try? Data(contentsOf: _fileURL(name))
	}
	
	static func remove(_ name: String) {
		if let group = _group {
			SecItemDelete(_query(name, group: group) as CFDictionary)
		}
		try? FileManager.default.removeItem(at: _fileURL(name))
	}
}
