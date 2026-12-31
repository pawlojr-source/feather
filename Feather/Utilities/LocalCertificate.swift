//
//  LocalCertificate.swift
//  Kwill
//

import CryptoKit
import Foundation
import NIOSSL
import Security

/// The private certificate used by Fully Local, made and kept on this device.
///
/// iOS won't install from localhost or 127.0.0.1 directly, so this uses a normal
/// web address that leads back to this device. The root can only vouch for that
/// one address, and its key is thrown away as soon as the certificate is signed.
enum LocalCertificate {
	static let defaultAddress = "kwill.backloop.dev"
	static let addressKey = "Kwill.localAddress"
	
	private static let _days = 800.0
	
	enum Status: Equatable {
		case missing
		case unreadable
		case expired(Date)
		case untrusted
		case ready(Date)
	}
	
	enum Failure: LocalizedError {
		case invalidAddress
		case key(String)
		
		var errorDescription: String? {
			switch self {
			case .invalidAddress: "Enter a web address such as \(LocalCertificate.defaultAddress)."
			case .key(let reason): "Couldn't make the certificate. \(reason)"
			}
		}
	}
	
	// MARK: Files
	
	static var folder: URL {
		URL.applicationSupportDirectory.appendingPathComponent("LocalCertificate", isDirectory: true)
	}
	
	static var rootURL: URL {
		folder.appendingPathComponent("KwillRoot.crt")
	}
	
	private static let _names = ["server.crt", "server.pem", "commonName.txt"]
	
	/// Files placed in the app's folder by hand, but only if all three are there.
	/// Stray spaces and capitals in the names are ignored.
	private static var _customFiles: [String: URL]? {
		let files = (try? FileManager.default.contentsOfDirectory(
			at: URL.documentsDirectory,
			includingPropertiesForKeys: nil
		)) ?? []
		
		var found: [String: URL] = [:]
		for file in files {
			let clean = file.lastPathComponent.lowercased().filter { !$0.isWhitespace }
			if let name = _names.first(where: { $0.lowercased() == clean }) {
				found[name] = file
			}
		}
		return found.count == _names.count ? found : nil
	}
	
	static var isCustom: Bool {
		_customFiles != nil
	}
	
	static func url(for name: String) -> URL? {
		if let custom = _customFiles {
			return custom[name]
		}
		let url = folder.appendingPathComponent(name)
		return FileManager.default.fileExists(atPath: url.path) ? url : nil
	}
	
	static var address: String? {
		guard let url = Self.url(for: "commonName.txt") else { return nil }
		let text = try? String(contentsOf: url, encoding: .utf8)
			.trimmingCharacters(in: .whitespacesAndNewlines)
		return text?.isEmpty == false ? text : nil
	}
	
	static func isValid(address: String) -> Bool {
		address.count <= 200 && address.range(
			of: #"^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z][a-z0-9-]*[a-z0-9]$"#,
			options: .regularExpression
		) != nil
	}
	
	// MARK: Making
	
	/// Makes a new root and certificate, replacing any earlier ones.
	static func generate(for input: String) throws {
		let address = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		guard isValid(address: address) else { throw Failure.invalidAddress }
		
		let rootKey = try _makeKey()
		let serverKey = try _makeKey()
		let rootPublic = try _publicData(of: rootKey)
		let serverPublic = try _publicData(of: serverKey)
		let rootID = Data(Insecure.SHA1.hash(data: rootPublic))
		let serverID = Data(Insecure.SHA1.hash(data: serverPublic))
		
		let rootName = "Kwill Fully Local"
		let start = Date().addingTimeInterval(-86400)
		let end = start.addingTimeInterval(_days * 86400)
		let dnsName = DER.tag(0x82, Data(address.utf8))
		
		let root = try _certificate(
			subject: rootName,
			issuer: rootName,
			from: start,
			to: end.addingTimeInterval(86400),
			publicKey: rootPublic,
			extensions: [
				DER.ext([2, 5, 29, 19], critical: true, DER.sequence(DER.tag(0x01, Data([0xff])), DER.integer(Data([0])))),
				DER.ext([2, 5, 29, 15], critical: true, DER.tag(0x03, Data([0x01, 0x06]))),
				DER.ext([2, 5, 29, 14], critical: false, DER.tag(0x04, rootID)),
				DER.ext([2, 5, 29, 30], critical: true, DER.sequence(DER.tag(0xa0, DER.sequence(dnsName))))
			],
			signedBy: rootKey
		)
		
		let server = try _certificate(
			subject: address,
			issuer: rootName,
			from: start,
			to: end,
			publicKey: serverPublic,
			extensions: [
				DER.ext([2, 5, 29, 19], critical: true, DER.sequence()),
				DER.ext([2, 5, 29, 15], critical: true, DER.tag(0x03, Data([0x05, 0xa0]))),
				DER.ext([2, 5, 29, 37], critical: false, DER.sequence(DER.oid([1, 3, 6, 1, 5, 5, 7, 3, 1]))),
				DER.ext([2, 5, 29, 17], critical: false, DER.sequence(dnsName)),
				DER.ext([2, 5, 29, 14], critical: false, DER.tag(0x04, serverID)),
				DER.ext([2, 5, 29, 35], critical: false, DER.sequence(DER.tag(0x80, rootID)))
			],
			signedBy: rootKey
		)
		
		guard
			SecCertificateCreateWithData(nil, root as CFData) != nil,
			SecCertificateCreateWithData(nil, server as CFData) != nil
		else {
			throw Failure.key("iOS couldn't read the result.")
		}
		
		try _save([
			"server.crt": _pem("CERTIFICATE", server),
			"server.pem": _pem("RSA PRIVATE KEY", try _data(of: serverKey)),
			"commonName.txt": Data(address.utf8),
			"KwillRoot.crt": root
		])
		_setAsideCustomFiles()
		_backUp()
	}
	
	// MARK: Backup
	
	private static let _backupName = "fullyLocal"
	private static let _madeFiles = ["server.crt", "server.pem", "commonName.txt", "KwillRoot.crt"]
	
	private static func _backUp() {
		var files: [String: Data] = [:]
		for name in _madeFiles {
			guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return }
			files[name] = data
		}
		guard let data = try? JSONEncoder().encode(files) else { return }
		try? SecretStore.save(data, as: _backupName)
	}
	
	/// Deleting Kwill deletes its files but not what's in the Keychain, and iOS still trusts
	/// the profile. So keep a copy there and put it back after a reinstall.
	static func syncBackup() {
		let isPresent = _madeFiles.allSatisfy {
			FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
		}
		let backup = SecretStore.read(_backupName)
		
		if isPresent {
			if backup == nil {
				_backUp()
			}
			return
		}
		guard
			let backup,
			let files = try? JSONDecoder().decode([String: Data].self, from: backup),
			Set(files.keys) == Set(_madeFiles)
		else {
			return
		}
		
		try? _save(files)
		if
			UserDefaults.standard.string(forKey: addressKey) == nil,
			let address = files["commonName.txt"].flatMap({ String(data: $0, encoding: .utf8) })
		{
			UserDefaults.standard.set(address, forKey: addressKey)
		}
	}
	
	private static func _save(_ files: [String: Data]) throws {
		let manager = FileManager.default
		let staging = URL.applicationSupportDirectory.appendingPathComponent("LocalCertificate-\(UUID().uuidString)", isDirectory: true)
		try manager.createDirectory(at: staging, withIntermediateDirectories: true)
		defer { try? manager.removeItem(at: staging) }
		
		for (name, data) in files {
			try data.write(
				to: staging.appendingPathComponent(name),
				options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
			)
		}
		
		if manager.fileExists(atPath: folder.path) {
			try manager.removeItem(at: folder)
		}
		try manager.moveItem(at: staging, to: folder)
	}
	
	/// Files in the app's folder would win over the new certificate, so move them out of the way.
	private static func _setAsideCustomFiles() {
		guard let custom = _customFiles else { return }
		let manager = FileManager.default
		let old = URL.documentsDirectory.appendingPathComponent("Old Certificate", isDirectory: true)
		try? manager.createDirectory(at: old, withIntermediateDirectories: true)
		for (name, url) in custom {
			let target = old.appendingPathComponent(name)
			try? manager.removeItem(at: target)
			try? manager.moveItem(at: url, to: target)
		}
	}
	
	// MARK: Checking
	
	/// Reads the certificate and asks iOS if it's trusted. Don't call this on the main thread.
	static func status() -> Status {
		guard
			let url = Self.url(for: "server.crt"),
			Self.url(for: "server.pem") != nil,
			let address = Self.address
		else {
			return .missing
		}
		guard
			let pem = try? String(contentsOf: url, encoding: .utf8),
			let certificate = _certificates(in: pem).first,
			let end = _expiry(of: certificate)
		else {
			return .unreadable
		}
		guard end > Date() else { return .expired(end) }
		
		var trust: SecTrust?
		let policy = SecPolicyCreateSSL(true, address as CFString)
		guard
			SecTrustCreateWithCertificates(_certificates(in: pem) as CFArray, policy, &trust) == errSecSuccess,
			let trust
		else {
			return .unreadable
		}
		return SecTrustEvaluateWithError(trust, nil) ? .ready(end) : .untrusted
	}
	
	/// Whether the profile is installed, even if it isn't trusted for web addresses yet.
	/// iOS only holds back trust for those, so a plain check passes. Don't call this on the main thread.
	static func isProfileInstalled() -> Bool {
		guard
			let url = Self.url(for: "server.crt"),
			let pem = try? String(contentsOf: url, encoding: .utf8)
		else {
			return false
		}
		var trust: SecTrust?
		guard
			SecTrustCreateWithCertificates(
				_certificates(in: pem) as CFArray,
				SecPolicyCreateBasicX509(),
				&trust
			) == errSecSuccess,
			let trust
		else {
			return false
		}
		return SecTrustEvaluateWithError(trust, nil)
	}
	
	private static func _certificates(in pem: String) -> [SecCertificate] {
		pem.components(separatedBy: "-----BEGIN CERTIFICATE-----").dropFirst().compactMap { part in
			guard
				let body = part.components(separatedBy: "-----END CERTIFICATE-----").first,
				let data = Data(base64Encoded: body, options: .ignoreUnknownCharacters)
			else {
				return nil
			}
			return SecCertificateCreateWithData(nil, data as CFData)
		}
	}
	
	/// Expiry is read by the TLS library, as iOS 16 has no call for it.
	private static func _expiry(of certificate: SecCertificate) -> Date? {
		let bytes = [UInt8](SecCertificateCopyData(certificate) as Data)
		guard let parsed = try? NIOSSLCertificate(bytes: bytes, format: .der) else { return nil }
		return Date(timeIntervalSince1970: Double(parsed.notValidAfter))
	}
	
	// MARK: Keys
	
	private static func _makeKey() throws -> SecKey {
		var error: Unmanaged<CFError>?
		let attributes: [String: Any] = [
			kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
			kSecAttrKeySizeInBits as String: 2048
		]
		guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
			throw Failure.key(_describe(error))
		}
		return key
	}
	
	private static func _data(of key: SecKey) throws -> Data {
		var error: Unmanaged<CFError>?
		guard let data = SecKeyCopyExternalRepresentation(key, &error) else {
			throw Failure.key(_describe(error))
		}
		return data as Data
	}
	
	private static func _publicData(of key: SecKey) throws -> Data {
		guard let publicKey = SecKeyCopyPublicKey(key) else {
			throw Failure.key("The public key is missing.")
		}
		return try _data(of: publicKey)
	}
	
	private static func _describe(_ error: Unmanaged<CFError>?) -> String {
		guard let error = error?.takeRetainedValue() else { return "Unknown reason." }
		return (error as Error).localizedDescription
	}
	
	private static func _pem(_ label: String, _ data: Data) -> Data {
		let body = data.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
		return Data("-----BEGIN \(label)-----\n\(body)\n-----END \(label)-----\n".utf8)
	}
	
	// MARK: Certificate
	
	private static func _certificate(
		subject: String,
		issuer: String,
		from start: Date,
		to end: Date,
		publicKey: Data,
		extensions: [Data],
		signedBy key: SecKey
	) throws -> Data {
		let algorithm = DER.sequence(DER.oid([1, 2, 840, 113549, 1, 1, 11]), DER.null)
		let keyInfo = DER.sequence(
			DER.sequence(DER.oid([1, 2, 840, 113549, 1, 1, 1]), DER.null),
			DER.tag(0x03, Data([0]) + publicKey)
		)
		let random: [UInt8] = (0..<15).map { _ in UInt8.random(in: 0...255) }
		let serial = Data([0x7f] + random)
		
		let body = DER.sequence(
			DER.tag(0xa0, DER.integer(Data([2]))),
			DER.integer(serial),
			algorithm,
			DER.name(issuer),
			DER.sequence(DER.time(start), DER.time(end)),
			DER.name(subject),
			keyInfo,
			DER.tag(0xa3, DER.sequence(extensions))
		)
		
		var error: Unmanaged<CFError>?
		guard let signature = SecKeyCreateSignature(
			key,
			.rsaSignatureMessagePKCS1v15SHA256,
			body as CFData,
			&error
		) else {
			throw Failure.key(_describe(error))
		}
		return DER.sequence(body, algorithm, DER.tag(0x03, Data([0]) + (signature as Data)))
	}
}

// MARK: - DER

/// Just enough of the DER format to write a certificate.
enum DER {
	static let null = Data([0x05, 0x00])
	
	static func tag(_ tag: UInt8, _ content: Data) -> Data {
		var length = Data()
		if content.count < 128 {
			length.append(UInt8(content.count))
		} else {
			var value = content.count
			var bytes: [UInt8] = []
			while value > 0 {
				bytes.insert(UInt8(value & 0xff), at: 0)
				value >>= 8
			}
			length.append(0x80 | UInt8(bytes.count))
			length.append(contentsOf: bytes)
		}
		return Data([tag]) + length + content
	}
	
	static func sequence(_ items: [Data]) -> Data {
		tag(0x30, items.reduce(into: Data()) { $0.append($1) })
	}
	
	static func sequence(_ items: Data...) -> Data {
		sequence(items)
	}
	
	static func integer(_ bytes: Data) -> Data {
		let isNegative = (bytes.first ?? 0) & 0x80 != 0
		return tag(0x02, isNegative ? Data([0]) + bytes : bytes)
	}
	
	static func oid(_ parts: [Int]) -> Data {
		var bytes = [UInt8(parts[0] * 40 + parts[1])]
		for part in parts.dropFirst(2) {
			var value = part >> 7
			var group = [UInt8(part & 0x7f)]
			while value > 0 {
				group.insert(UInt8(value & 0x7f) | 0x80, at: 0)
				value >>= 7
			}
			bytes += group
		}
		return tag(0x06, Data(bytes))
	}
	
	static func name(_ commonName: String) -> Data {
		sequence(tag(0x31, sequence(oid([2, 5, 4, 3]), tag(0x0c, Data(commonName.utf8)))))
	}
	
	static func time(_ date: Date) -> Data {
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.timeZone = TimeZone(secondsFromGMT: 0)
		formatter.dateFormat = "yyMMddHHmmss'Z'"
		return tag(0x17, Data(formatter.string(from: date).utf8))
	}
	
	static func ext(_ id: [Int], critical: Bool, _ value: Data) -> Data {
		var items = [oid(id)]
		if critical {
			items.append(tag(0x01, Data([0xff])))
		}
		items.append(tag(0x04, value))
		return sequence(items)
	}
}
