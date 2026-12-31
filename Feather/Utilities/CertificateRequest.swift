//
//  CertificateRequest.swift
//  Kwill
//

import Foundation
import NIOSSL
import Security

/// A new key made on this device, with the request that asks Apple to certify it.
/// Only the request is sent. The key ends up in a .p12 and nowhere else.
struct CertificateRequest {
	/// The request to send, as PEM text
	let pem: String
	private let _key: Data
	
	enum Failure: LocalizedError {
		case key(String)
		case mismatch
		
		var errorDescription: String? {
			switch self {
			case .key(let reason): String.localized("Couldn't make a key.") + " " + reason
			case .mismatch: .localized("The certificate Apple sent doesn't fit the key Kwill made.")
			}
		}
	}
	
	init(commonName: String) throws {
		var error: Unmanaged<CFError>?
		func reason() -> String {
			(error?.takeRetainedValue() as Error?)?.localizedDescription ?? ""
		}
		
		let attributes: [String: Any] = [
			kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
			kSecAttrKeySizeInBits as String: 2048
		]
		guard
			let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error),
			let keyData = SecKeyCopyExternalRepresentation(key, &error) as Data?,
			let publicKey = SecKeyCopyPublicKey(key),
			let publicData = SecKeyCopyExternalRepresentation(publicKey, &error) as Data?
		else {
			throw Failure.key(reason())
		}
		
		let info = DER.sequence(
			DER.integer(Data([0])),
			DER.name(commonName),
			DER.sequence(
				DER.sequence(DER.oid([1, 2, 840, 113549, 1, 1, 1]), DER.null),
				DER.tag(0x03, Data([0]) + publicData)
			),
			DER.tag(0xa0, Data())
		)
		guard let signature = SecKeyCreateSignature(
			key,
			.rsaSignatureMessagePKCS1v15SHA256,
			info as CFData,
			&error
		) as Data? else {
			throw Failure.key(reason())
		}
		
		let request = DER.sequence(
			info,
			DER.sequence(DER.oid([1, 2, 840, 113549, 1, 1, 11]), DER.null),
			DER.tag(0x03, Data([0]) + signature)
		)
		self.pem = Self._pem("CERTIFICATE REQUEST", request)
		self._key = keyData
	}
	
	/// Puts the key and Apple's certificate together in a .p12
	func p12(certificate: Data, password: String) throws -> Data {
		let bundle = NIOSSLPKCS12Bundle(
			certificateChain: [try NIOSSLCertificate(bytes: [UInt8](certificate), format: .der)],
			privateKey: try NIOSSLPrivateKey(bytes: [UInt8](Self._pem("RSA PRIVATE KEY", _key).utf8), format: .pem)
		)
		let data = Data(try bundle.serialize(passphrase: Array(password.utf8)))
		
		// iOS only opens it if the key and certificate belong together
		let check = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).p12")
		try data.write(to: check, options: .completeFileProtection)
		defer { try? FileManager.default.removeItem(at: check) }
		guard
			let stored = SavedP12.certificate(at: check, password: password),
			SecCertificateCopyData(stored) as Data == certificate
		else {
			throw Failure.mismatch
		}
		return data
	}
	
	private static func _pem(_ label: String, _ data: Data) -> String {
		let body = data.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
		return "-----BEGIN \(label)-----\n\(body)\n-----END \(label)-----\n"
	}
}
