//
//  BackupCrypto.swift
//  Kwill
//

import CommonCrypto
import CryptoKit
import Foundation

struct BackupHeader {
	static let magic = Data("KWILLBKP".utf8)
	static let currentVersion: UInt16 = 1
	static let saltLength = 32
	static let noncePrefixLength = 8
	static let fixedMetaLength = 4 + saltLength + 4 + noncePrefixLength + 4
	static let maximumMetaLength = 256
	static let maximumManifestLength = 32 * 1024 * 1024
	
	let version: UInt16
	let iterations: UInt32
	let salt: Data
	let chunkSize: UInt32
	let noncePrefix: Data
	let manifestLength: UInt32
	
	init(
		version: UInt16 = BackupHeader.currentVersion,
		iterations: UInt32,
		salt: Data,
		chunkSize: UInt32,
		noncePrefix: Data,
		manifestLength: UInt32
	) throws {
		guard version == Self.currentVersion else { throw BackupError.unsupportedVersion(Int(version)) }
		guard
			salt.count == Self.saltLength,
			noncePrefix.count == Self.noncePrefixLength,
			iterations >= BackupCrypto.minimumIterations,
			iterations <= BackupCrypto.maximumIterations,
			chunkSize >= BackupCrypto.minimumChunkSize,
			chunkSize <= BackupCrypto.maximumChunkSize,
			manifestLength > 0,
			manifestLength <= UInt32(Self.maximumManifestLength)
		else {
			throw BackupError.badHeader
		}
		self.version = version
		self.iterations = iterations
		self.salt = salt
		self.chunkSize = chunkSize
		self.noncePrefix = noncePrefix
		self.manifestLength = manifestLength
	}
	
	var encoded: Data {
		var data = Self.magic
		data.appendUInt16BE(version)
		data.appendUInt32BE(UInt32(Self.fixedMetaLength))
		data.appendUInt32BE(iterations)
		data.append(salt)
		data.appendUInt32BE(chunkSize)
		data.append(noncePrefix)
		data.appendUInt32BE(manifestLength)
		return data
	}
	
	static func read(from handle: FileHandle) throws -> BackupHeader {
		guard
			let prefix = try handle.readExactly(Self.magic.count + 2 + 4),
			prefix.count == Self.magic.count + 2 + 4,
			prefix.prefix(Self.magic.count) == magic,
			let version = prefix.uint16BE(at: Self.magic.count),
			let metaLength = prefix.uint32BE(at: Self.magic.count + 2)
		else {
			throw BackupError.notABackup
		}
		
		guard version == currentVersion else {
			throw BackupError.unsupportedVersion(Int(version))
		}
		guard metaLength == UInt32(fixedMetaLength), metaLength <= UInt32(maximumMetaLength) else {
			throw BackupError.badHeader
		}
		guard let meta = try handle.readExactly(Int(metaLength)) else {
			throw BackupError.badHeader
		}
		
		guard
			let iterations = meta.uint32BE(at: 0),
			let chunkSize = meta.uint32BE(at: 4 + saltLength),
			let manifestLength = meta.uint32BE(at: 4 + saltLength + 4 + noncePrefixLength)
		else {
			throw BackupError.badHeader
		}
		
		let saltStart = 4
		let nonceStart = 4 + saltLength + 4
		guard
			meta.count == fixedMetaLength,
			saltStart + saltLength <= meta.count,
			nonceStart + noncePrefixLength <= meta.count
		else {
			throw BackupError.badHeader
		}
		
		let salt = meta.subdata(in: saltStart..<(saltStart + saltLength))
		let noncePrefix = meta.subdata(in: nonceStart..<(nonceStart + noncePrefixLength))
		
		return try BackupHeader(
			version: version,
			iterations: iterations,
			salt: salt,
			chunkSize: chunkSize,
			noncePrefix: noncePrefix,
			manifestLength: manifestLength
		)
	}
}

enum BackupCrypto {
	static let defaultIterations: UInt32 = 600_000
	static let minimumIterations: UInt32 = 100_000
	static let maximumIterations: UInt32 = 2_000_000
	static let minimumPasswordLength = 8
	static let maximumPasswordLength = 4096
	static let chunkSize: UInt32 = 1024 * 1024
	static let minimumChunkSize: UInt32 = 64 * 1024
	static let maximumChunkSize: UInt32 = 4 * 1024 * 1024
	static let gcmTagLength = 16
	
	static func validateNewPassword(_ password: String) throws {
		guard password.count >= minimumPasswordLength else {
			throw BackupError.passwordTooShort
		}
		guard password.count <= maximumPasswordLength else {
			throw BackupError.unsafeArchive
		}
	}
	
	static func deriveKey(password: String, salt: Data, iterations: UInt32) throws -> SymmetricKey {
		guard !password.isEmpty, password.count <= maximumPasswordLength else {
			throw BackupError.unsafeArchive
		}
		guard
			iterations >= minimumIterations,
			iterations <= maximumIterations,
			salt.count == BackupHeader.saltLength
		else {
			throw BackupError.weakKDF
		}
		
		let passwordData = Data(password.utf8)
		var derived = Data(count: 32)
		let status = derived.withUnsafeMutableBytes { derivedBytes in
			salt.withUnsafeBytes { saltBytes in
				passwordData.withUnsafeBytes { passwordBytes in
					CCKeyDerivationPBKDF(
						CCPBKDFAlgorithm(kCCPBKDF2),
						passwordBytes.bindMemory(to: Int8.self).baseAddress!,
						passwordData.count,
						saltBytes.bindMemory(to: UInt8.self).baseAddress!,
						salt.count,
						CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
						iterations,
						derivedBytes.bindMemory(to: UInt8.self).baseAddress!,
						32
					)
				}
			}
		}
		guard status == kCCSuccess else {
			throw BackupError.badHeader
		}
		return SymmetricKey(data: derived)
	}
	
	static func nonce(prefix: Data, index: UInt64) throws -> AES.GCM.Nonce {
		guard index <= UInt64(UInt32.max) else {
			throw BackupError.unsafeArchive
		}
		var bytes = Data(prefix)
		bytes.appendUInt32BE(UInt32(index))
		return try AES.GCM.Nonce(data: bytes)
	}
	
	static func aad(header: Data, index: UInt64, cipherLength: UInt32) -> Data {
		var data = header
		data.appendUInt64BE(index)
		data.appendUInt32BE(cipherLength)
		return data
	}
	
	static func seal(_ plaintext: Data, key: SymmetricKey, header: Data, index: UInt64, prefix: Data) throws -> Data {
		let nonce = try nonce(prefix: prefix, index: index)
		let cipherLength = UInt32(plaintext.count + gcmTagLength)
		let aad = aad(header: header, index: index, cipherLength: cipherLength)
		let sealed = try AES.GCM.seal(plaintext, using: key, nonce: nonce, authenticating: aad)
		var combined = Data(sealed.ciphertext)
		combined.append(sealed.tag)
		return combined
	}
	
	static func open(
		_ combined: Data,
		key: SymmetricKey,
		header: Data,
		index: UInt64,
		prefix: Data,
		chunkSize: UInt32
	) throws -> Data {
		guard
			combined.count >= gcmTagLength,
			combined.count <= Int(chunkSize) + gcmTagLength
		else {
			throw BackupError.damagedData
		}
		let cipherLength = UInt32(combined.count)
		let nonce = try nonce(prefix: prefix, index: index)
		let aad = aad(header: header, index: index, cipherLength: cipherLength)
		let ciphertext = Data(combined.prefix(combined.count - gcmTagLength))
		let tag = Data(combined.suffix(gcmTagLength))
		do {
			let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
			return try AES.GCM.open(box, using: key, authenticating: aad)
		} catch {
			throw BackupError.wrongPasswordOrDamaged
		}
	}
}

extension Data {
	mutating func appendUInt16BE(_ value: UInt16) {
		append(UInt8((value >> 8) & 0xff))
		append(UInt8(value & 0xff))
	}
	
	mutating func appendUInt32BE(_ value: UInt32) {
		append(UInt8((value >> 24) & 0xff))
		append(UInt8((value >> 16) & 0xff))
		append(UInt8((value >> 8) & 0xff))
		append(UInt8(value & 0xff))
	}
	
	mutating func appendUInt64BE(_ value: UInt64) {
		appendUInt32BE(UInt32((value >> 32) & 0xffff_ffff))
		appendUInt32BE(UInt32(value & 0xffff_ffff))
	}
	
	func uint16BE(at offset: Int) -> UInt16? {
		guard offset >= 0, count >= offset + 2 else { return nil }
		let bytes = Array(self)
		return (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
	}
	
	func uint32BE(at offset: Int) -> UInt32? {
		guard offset >= 0, count >= offset + 4 else { return nil }
		let bytes = Array(self)
		return
			(UInt32(bytes[offset]) << 24) |
			(UInt32(bytes[offset + 1]) << 16) |
			(UInt32(bytes[offset + 2]) << 8) |
			UInt32(bytes[offset + 3])
	}
}

extension FileHandle {
	func readExactly(_ count: Int) throws -> Data? {
		var result = Data()
		while result.count < count {
			guard let part = try read(upToCount: count - result.count) else {
				return result.isEmpty ? nil : result
			}
			if part.isEmpty {
				return result.isEmpty ? nil : result
			}
			result.append(part)
		}
		return result
	}
}
