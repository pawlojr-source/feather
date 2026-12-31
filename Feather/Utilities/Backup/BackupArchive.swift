//
//  BackupArchive.swift
//  Quill
//

import CryptoKit
import Foundation
import Security

final class BackupArchiveWriter {
	private let _destination: URL
	private let _header: BackupHeader
	private let _headerData: Data
	private let _key: SymmetricKey
	private let _chunkSize: Int
	private var _handle: FileHandle
	private var _index: UInt64 = 0
	private var _closed = false
	
	init(destination: URL, password: String, manifest: BackupManifest) throws {
		try BackupCrypto.validateNewPassword(password)
		let manifestData = try JSONEncoder().encode(manifest)
		guard manifestData.count <= BackupHeader.maximumManifestLength else {
			throw BackupError.unsafeArchive
		}
		
		var salt = Data(count: BackupHeader.saltLength)
		let saltStatus = salt.withUnsafeMutableBytes {
			SecRandomCopyBytes(kSecRandomDefault, BackupHeader.saltLength, $0.baseAddress!)
		}
		guard saltStatus == errSecSuccess else { throw BackupError.badHeader }
		
		var noncePrefix = Data(count: BackupHeader.noncePrefixLength)
		let nonceStatus = noncePrefix.withUnsafeMutableBytes {
			SecRandomCopyBytes(kSecRandomDefault, BackupHeader.noncePrefixLength, $0.baseAddress!)
		}
		guard nonceStatus == errSecSuccess else { throw BackupError.badHeader }
		
		let header = try BackupHeader(
			iterations: BackupCrypto.defaultIterations,
			salt: salt,
			chunkSize: BackupCrypto.chunkSize,
			noncePrefix: noncePrefix,
			manifestLength: UInt32(manifestData.count)
		)
		let key = try BackupCrypto.deriveKey(password: password, salt: salt, iterations: header.iterations)
		
		try FileManager.default.createDirectory(
			at: destination.deletingLastPathComponent(),
			withIntermediateDirectories: true
		)
		guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
			throw BackupError.insufficientSpace
		}
		try? FileManager.default.setAttributes(
			[.protectionKey: FileProtectionType.complete],
			ofItemAtPath: destination.path
		)
		let handle = try FileHandle(forWritingTo: destination)
		do {
			let headerData = header.encoded
			try handle.write(contentsOf: headerData)
			self._destination = destination
			self._header = header
			self._headerData = headerData
			self._key = key
			self._chunkSize = Int(header.chunkSize)
			self._handle = handle
			try _writeBlob(manifestData, allowEmpty: false)
		} catch {
			try? handle.close()
			try? FileManager.default.removeItem(at: destination)
			throw error
		}
	}
	
	deinit {
		_close()
	}
	
	func writeFile(at source: URL, size: UInt64, progress: ((UInt64) -> Void)? = nil) throws {
		guard let readHandle = try? FileHandle(forReadingFrom: source) else {
			throw BackupError.changedDuringBackup
		}
		defer { try? readHandle.close() }
		
		var remaining = size
		var written: UInt64 = 0
		while remaining > 0 {
			let wanted = Int(min(UInt64(_chunkSize), remaining))
			var chunk = Data()
			chunk.reserveCapacity(wanted)
			while chunk.count < wanted {
				guard let part = try readHandle.read(upToCount: wanted - chunk.count), !part.isEmpty else {
					throw BackupError.changedDuringBackup
				}
				chunk.append(part)
			}
			try _writeRecord(chunk)
			remaining -= UInt64(chunk.count)
			written += UInt64(chunk.count)
			progress?(written)
		}
	}
	
	func finish() throws {
		guard !_closed else { return }
		try _writeRecord(Data())
		try _handle.close()
		_closed = true
	}
	
	private func _writeBlob(_ data: Data, allowEmpty: Bool) throws {
		if data.isEmpty {
			if !allowEmpty { throw BackupError.damagedData }
			return
		}
		var offset = 0
		while offset < data.count {
			let end = min(offset + _chunkSize, data.count)
			try _writeRecord(data.subdata(in: offset..<end))
			offset = end
		}
	}
	
	private func _writeRecord(_ plaintext: Data) throws {
		let sealed = try BackupCrypto.seal(
			plaintext,
			key: _key,
			header: _headerData,
			index: _index,
			prefix: _header.noncePrefix
		)
		guard sealed.count <= Int(UInt32.max) else {
			throw BackupError.unsafeArchive
		}
		var prefix = Data()
		prefix.appendUInt32BE(UInt32(sealed.count))
		try _handle.write(contentsOf: prefix)
		try _handle.write(contentsOf: sealed)
		_index += 1
	}
	
	private func _close() {
		guard !_closed else { return }
		try? _handle.close()
		_closed = true
	}
}

final class BackupArchiveReader {
	private let _handle: FileHandle
	private let _header: BackupHeader
	private let _headerData: Data
	private let _key: SymmetricKey
	private let _manifest: BackupManifest
	private var _index: UInt64 = 0
	private var _closed = false
	
	let manifest: BackupManifest
	
	init(url: URL, password: String) throws {
		let handle = try FileHandle(forReadingFrom: url)
		do {
			let header = try BackupHeader.read(from: handle)
			let key = try BackupCrypto.deriveKey(password: password, salt: header.salt, iterations: header.iterations)
			let headerData = header.encoded
			var index: UInt64 = 0
			
			func readRecord() throws -> Data {
				let chunk = try BackupArchiveReader.readRecord(
					from: handle,
					header: header,
					headerData: headerData,
					key: key,
					index: index
				)
				index += 1
				return chunk
			}
			
			var manifestData = Data()
			var remaining = Int(header.manifestLength)
			while remaining > 0 {
				let chunk = try readRecord()
				guard !chunk.isEmpty, chunk.count <= remaining else {
					throw BackupError.damagedData
				}
				manifestData.append(chunk)
				remaining -= chunk.count
			}
			
			let manifest: BackupManifest
			do {
				manifest = try JSONDecoder().decode(BackupManifest.self, from: manifestData)
			} catch {
				throw BackupError.damagedData
			}
			guard manifest.formatVersion == BackupManifest.currentVersion else {
				throw BackupError.unsupportedVersion(manifest.formatVersion)
			}
			self._handle = handle
			self._header = header
			self._headerData = headerData
			self._key = key
			self._index = index
			self._manifest = manifest
			self.manifest = manifest
		} catch {
			try? handle.close()
			throw error
		}
	}
	
	deinit {
		_close()
	}
	
	func extractNextEntry(size: UInt64, to destination: URL, progress: ((UInt64) -> Void)? = nil) throws {
		try FileManager.default.createDirectory(
			at: destination.deletingLastPathComponent(),
			withIntermediateDirectories: true
		)
		guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
			throw BackupError.insufficientSpace
		}
		let output = try FileHandle(forWritingTo: destination)
		defer { try? output.close() }
		_applyProtection(to: destination)
		
		var remaining = size
		var written: UInt64 = 0
		while remaining > 0 {
			let chunk = try _readRecord()
			guard !chunk.isEmpty, UInt64(chunk.count) <= remaining else {
				throw BackupError.damagedData
			}
			try output.write(contentsOf: chunk)
			remaining -= UInt64(chunk.count)
			written += UInt64(chunk.count)
			progress?(written)
		}
	}
	
	func finishPayload() throws {
		let final = try _readRecord()
		guard final.isEmpty else {
			throw BackupError.damagedData
		}
		if let trailing = try _handle.read(upToCount: 1), !trailing.isEmpty {
			throw BackupError.damagedData
		}
	}
	
	func close() {
		_close()
	}
	
	private func _readRecord() throws -> Data {
		let plaintext = try BackupArchiveReader.readRecord(
			from: _handle,
			header: _header,
			headerData: _headerData,
			key: _key,
			index: _index
		)
		_index += 1
		return plaintext
	}
	
	private static func readRecord(
		from handle: FileHandle,
		header: BackupHeader,
		headerData: Data,
		key: SymmetricKey,
		index: UInt64
	) throws -> Data {
		guard let lengthData = try handle.readExactly(4), lengthData.count == 4, let length = lengthData.uint32BE(at: 0) else {
			throw BackupError.damagedData
		}
		let cipherLength = Int(length)
		guard
			cipherLength >= BackupCrypto.gcmTagLength,
			cipherLength <= Int(header.chunkSize) + BackupCrypto.gcmTagLength
		else {
			throw BackupError.damagedData
		}
		guard let combined = try handle.readExactly(cipherLength), combined.count == cipherLength else {
			throw BackupError.damagedData
		}
		return try BackupCrypto.open(
			combined,
			key: key,
			header: headerData,
			index: index,
			prefix: header.noncePrefix,
			chunkSize: header.chunkSize
		)
	}
	
	private func _applyProtection(to url: URL) {
		try? FileManager.default.setAttributes(
			[.protectionKey: FileProtectionType.complete],
			ofItemAtPath: url.path
		)
	}
	
	private func _close() {
		guard !_closed else { return }
		try? _handle.close()
		_closed = true
	}
}
