//
//  OPACK.swift
//  Kwill
//

import Foundation

/// The format Apple devices use for messages between each other
enum OPACK: Equatable {
	case null
	case bool(Bool)
	case integer(UInt64)
	case double(Double)
	case string(String)
	case data(Data)
	case array([OPACK])
	case dictionary([String: OPACK])
	
	enum Failure: Error {
		case unreadable
	}
	
	subscript(key: String) -> OPACK? {
		if case .dictionary(let values) = self { values[key] } else { nil }
	}
	
	var integer: UInt64? {
		if case .integer(let value) = self { value } else { nil }
	}
	
	var string: String? {
		if case .string(let value) = self { value } else { nil }
	}
	
	var data: Data? {
		if case .data(let value) = self { value } else { nil }
	}
	
	// MARK: Writing
	
	var encoded: Data {
		switch self {
		case .null:
			return Data([0x04])
		case .bool(let value):
			return Data([value ? 0x01 : 0x02])
		case .integer(let value):
			switch value {
			case 0..<0x28: return Data([UInt8(value) + 8])
			case 0...0xff: return Data([0x30]) + Self._bytes(value, 1)
			case 0...0xffff: return Data([0x31]) + Self._bytes(value, 2)
			case 0...0xffff_ffff: return Data([0x32]) + Self._bytes(value, 4)
			default: return Data([0x33]) + Self._bytes(value, 8)
			}
		case .double(let value):
			return Data([0x36]) + Self._bytes(value.bitPattern, 8)
		case .string(let value):
			let bytes = Data(value.utf8)
			let count = UInt64(bytes.count)
			switch count {
			case 0...0x20: return Data([0x40 + UInt8(count)]) + bytes
			case 0...0xff: return Data([0x61]) + Self._bytes(count, 1) + bytes
			case 0...0xffff: return Data([0x62]) + Self._bytes(count, 2) + bytes
			default: return Data([0x64]) + Self._bytes(count, 4) + bytes
			}
		case .data(let bytes):
			let count = UInt64(bytes.count)
			switch count {
			case 0...0x20: return Data([0x70 + UInt8(count)]) + bytes
			case 0...0xff: return Data([0x91]) + Self._bytes(count, 1) + bytes
			case 0...0xffff: return Data([0x92]) + Self._bytes(count, 2) + bytes
			default: return Data([0x93]) + Self._bytes(count, 4) + bytes
			}
		case .array(let values):
			// longer ones are closed with a 3
			let content = values.reduce(into: Data()) { $0 += $1.encoded }
			return Data([0xd0 + UInt8(min(values.count, 15))]) + content + (values.count < 15 ? Data() : Data([0x03]))
		case .dictionary(let values):
			let content = values.reduce(into: Data()) { $0 += OPACK.string($1.key).encoded + $1.value.encoded }
			return Data([0xe0 + UInt8(min(values.count, 15))]) + content + (values.count < 15 ? Data() : Data([0x03]))
		}
	}
	
	private static func _bytes(_ value: UInt64, _ count: Int) -> Data {
		Data((0..<count).map { UInt8(truncatingIfNeeded: value >> UInt64(8 * $0)) })
	}
	
	// MARK: Reading
	
	static func decode(_ data: Data) throws -> OPACK {
		var reader = Reader(bytes: [UInt8](data))
		return try reader.value()
	}
	
	private struct Reader {
		let bytes: [UInt8]
		private var _index = 0
		/// Everything that was spelled out so far, as repeats only point back to it
		private var _seen: [OPACK] = []
		private var _depth = 0
		
		init(bytes: [UInt8]) {
			self.bytes = bytes
		}
		
		private mutating func _take(_ count: Int) throws -> [UInt8] {
			guard count >= 0, count <= bytes.count - _index else { throw Failure.unreadable }
			defer { _index += count }
			return Array(bytes[_index..<_index + count])
		}
		
		private mutating func _number(_ count: Int) throws -> UInt64 {
			try _take(count).reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
		}
		
		private mutating func _length(_ count: Int) throws -> Int {
			guard let length = Int(exactly: try _number(count)) else { throw Failure.unreadable }
			return length
		}
		
		private mutating func _remember(_ value: OPACK) -> OPACK {
			if !_seen.contains(value) {
				_seen.append(value)
			}
			return value
		}
		
		private func _recall(_ index: Int) throws -> OPACK {
			guard _seen.indices.contains(index) else { throw Failure.unreadable }
			return _seen[index]
		}
		
		mutating func value() throws -> OPACK {
			_depth += 1
			defer { _depth -= 1 }
			guard _depth < 32 else { throw Failure.unreadable }
			
			let tag = try _take(1)[0]
			switch tag {
			case 0x01: return .bool(true)
			case 0x02: return .bool(false)
			case 0x04: return .null
			case 0x05: return _remember(.data(Data(try _take(16))))
			case 0x06: return _remember(.double(Double(bitPattern: try _number(8))))
			case 0x08...0x2f: return .integer(UInt64(tag) - 8)
			case 0x30...0x33: return _remember(.integer(try _number(1 << Int(tag & 0x0f))))
			case 0x35: return _remember(.double(Double(Float(bitPattern: UInt32(try _number(4))))))
			case 0x36: return _remember(.double(Double(bitPattern: try _number(8))))
			case 0x40...0x60: return _remember(try _string(Int(tag) - 0x40))
			case 0x61: return _remember(try _string(try _length(1)))
			case 0x62: return _remember(try _string(try _length(2)))
			case 0x63: return _remember(try _string(try _length(3)))
			case 0x64: return _remember(try _string(try _length(4)))
			case 0x70...0x90: return _remember(.data(Data(try _take(Int(tag) - 0x70))))
			case 0x91...0x94: return _remember(.data(Data(try _take(try _length(1 << (Int(tag) - 0x91))))))
			case 0xa0...0xc0: return try _recall(Int(tag) - 0xa0)
			case 0xc1...0xc4: return try _recall(try _length(1 << (Int(tag) - 0xc1)))
			case 0xd0...0xdf: return try _array(tag == 0xdf ? nil : Int(tag) - 0xd0)
			case 0xe0...0xef: return try _dictionary(tag == 0xef ? nil : Int(tag) - 0xe0)
			default: throw Failure.unreadable
			}
		}
		
		private mutating func _string(_ count: Int) throws -> OPACK {
			.string(String(decoding: try _take(count), as: UTF8.self))
		}
		
		/// Whether a list without a count is over
		private mutating func _isClosed() throws -> Bool {
			guard _index < bytes.count else { throw Failure.unreadable }
			guard bytes[_index] == 0x03 else { return false }
			_index += 1
			return true
		}
		
		private mutating func _array(_ count: Int?) throws -> OPACK {
			var values: [OPACK] = []
			while true {
				if let count {
					if values.count == count { break }
				} else if try _isClosed() {
					break
				}
				values.append(try value())
			}
			return .array(values)
		}
		
		private mutating func _dictionary(_ count: Int?) throws -> OPACK {
			var values: [String: OPACK] = [:]
			var read = 0
			while true {
				if let count {
					if read == count { break }
				} else if try _isClosed() {
					break
				}
				let key = try value()
				let content = try value()
				if let name = key.string {
					values[name] = content
				}
				read += 1
			}
			return .dictionary(values)
		}
	}
}

/// The small records inside pairing messages
enum TLV {
	static func encode(_ items: [(tag: UInt8, value: Data)]) -> Data {
		var result = Data()
		for item in items {
			// longer ones are split up
			var rest = item.value[...]
			repeat {
				let piece = rest.prefix(255)
				result.append(item.tag)
				result.append(UInt8(piece.count))
				result.append(contentsOf: piece)
				rest = rest.dropFirst(255)
			} while !rest.isEmpty
		}
		return result
	}
	
	static func decode(_ data: Data) -> [UInt8: Data] {
		let bytes = [UInt8](data)
		var result: [UInt8: Data] = [:]
		var index = 0
		while index + 2 <= bytes.count {
			let end = index + 2 + Int(bytes[index + 1])
			guard end <= bytes.count else { break }
			result[bytes[index], default: Data()].append(contentsOf: bytes[(index + 2)..<end])
			index = end
		}
		return result
	}
}
