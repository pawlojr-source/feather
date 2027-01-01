//
//  TVDevice.swift
//  Kwill
//

import Foundation
import IDeviceSwift

/// An Apple TV that's paired with Kwill
struct TVDevice: Codable, Identifiable, Equatable {
	let udid: String
	let name: String
	let model: String
	/// Recognizes the TV on the network, whatever it's called there
	let altIRK: Data
	/// Its address by name when it was paired, in case the above doesn't work out
	let hostName: String?
	
	var id: String { udid }
	
	/// Pairings open the TV to whoever has them, so they're kept out of Documents.
	static var folder: URL {
		URL.applicationSupportDirectory.appendingPathComponent("AppleTV", isDirectory: true)
	}
	
	var pairingFile: URL {
		Self.folder.appendingPathComponent("\(udid).plist")
	}
	
	private var _remoteFile: URL {
		Self.folder.appendingPathComponent("\(udid).remote.json")
	}
	
	/// From pairing the remote, which the TV keeps apart from installing
	var remoteKeys: CompanionLink.Keys? {
		get {
			(try? Data(contentsOf: _remoteFile)).flatMap { try? JSONDecoder().decode(CompanionLink.Keys.self, from: $0) }
		}
		nonmutating set {
			if let newValue, let data = try? JSONEncoder().encode(newValue) {
				try? data.write(to: _remoteFile, options: [.atomic, .completeFileProtection])
			} else {
				try? FileManager.default.removeItem(at: _remoteFile)
			}
		}
	}
	
	/// Whether an announcement on the network came from this TV
	func matches(_ service: TVFinder.Service) -> Bool {
		if
			let identifier = service.txt["identifier"],
			let tag = service.txt["authTag"].flatMap({ Data(base64Encoded: $0) }),
			AuthTag.make(key: altIRK, identifier: identifier) == tag
		{
			return true
		}
		guard let hostName, let other = service.hostName else { return false }
		return hostName.caseInsensitiveCompare(other) == .orderedSame
	}
}

/// What a paired device adds to its announcements, so only devices it paired with know it's the one.
enum AuthTag {
	/// The first six bytes of SipHash-2-4, in reverse
	static func make(key: Data, identifier: String) -> Data? {
		guard key.count == 16 else { return nil }
		let hash = _sipHash(key: [UInt8](key), message: Array(identifier.utf8))
		return Data((0..<6).map { UInt8(truncatingIfNeeded: hash >> UInt64(8 * (5 - $0))) })
	}
	
	private static func _sipHash(key: [UInt8], message: [UInt8]) -> UInt64 {
		func word(_ bytes: ArraySlice<UInt8>) -> UInt64 {
			bytes.reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
		}
		let k0 = word(key[0..<8])
		let k1 = word(key[8..<16])
		var v0 = k0 ^ 0x736f6d6570736575
		var v1 = k1 ^ 0x646f72616e646f6d
		var v2 = k0 ^ 0x6c7967656e657261
		var v3 = k1 ^ 0x7465646279746573
		
		func rotate(_ value: UInt64, _ count: UInt64) -> UInt64 {
			value << count | value >> (64 - count)
		}
		func mix() {
			v0 = v0 &+ v1; v1 = rotate(v1, 13); v1 ^= v0; v0 = rotate(v0, 32)
			v2 = v2 &+ v3; v3 = rotate(v3, 16); v3 ^= v2
			v0 = v0 &+ v3; v3 = rotate(v3, 21); v3 ^= v0
			v2 = v2 &+ v1; v1 = rotate(v1, 17); v1 ^= v2; v2 = rotate(v2, 32)
		}
		func add(_ value: UInt64) {
			v3 ^= value
			mix()
			mix()
			v0 ^= value
		}
		
		var start = 0
		while start + 8 <= message.count {
			add(word(message[start..<start + 8]))
			start += 8
		}
		// what's left, with the length in the last byte
		add(UInt64(message.count & 0xff) << 56 | word(message[start...]))
		v2 ^= 0xff
		for _ in 0..<4 { mix() }
		return v0 ^ v1 ^ v2 ^ v3
	}
}
