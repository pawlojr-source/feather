//
//  ArchiveSafety.swift
//  Kwill
//

import Foundation

/// Names inside an archive can point outside the folder it's unpacked into, with "..",
/// and overwrite Kwill's own files. The libraries that unpack them don't look.
enum ArchiveSafety {
	enum Failure: LocalizedError {
		case damaged
		case escapes
		
		var errorDescription: String? {
			switch self {
			case .damaged: .localized("That file is incomplete or damaged. If you just downloaded it, make sure it finished, then try again.")
			case .escapes: .localized("That file tries to write outside its own folder, so Kwill didn't open it.")
			}
		}
	}
	
	/// Where something from an archive goes, or nil for the folder itself.
	static func destination(of name: String, in folder: URL) throws -> URL? {
		let parts = name
			.split(whereSeparator: { $0 == "/" || $0 == "\\" })
			.filter { $0 != "." }
		guard !parts.contains("..") else { throw Failure.escapes }
		guard !parts.isEmpty else { return nil }
		return parts.reduce(folder) { $0.appendingPathComponent(String($1)) }
	}
	
	/// Looks at every name in a .zip or .ipa before any of it is unpacked.
	///
	/// This finds the list of files the same way minizip does, which is what unpacks it.
	/// If the two disagreed, a file could show one list here and another one there.
	static func checkZip(at url: URL) throws {
		let data = try Data(contentsOf: url, options: .mappedIfSafe)
		let count = data.count
		
		func number(_ offset: Int, _ length: Int) -> UInt64? {
			guard offset >= 0, offset <= count - length else { return nil }
			return (0..<length).reduce(0) { $0 | UInt64(data[offset + $1]) << UInt64(8 * $1) }
		}
		
		// the end record is within the last 64 KB, plus its own size
		let end = Data([0x50, 0x4b, 0x05, 0x06])
		guard
			count >= 22,
			let found = data.range(of: end, options: .backwards, in: max(0, count - 0xffff - 22)..<count)?.lowerBound,
			let size = number(found + 12, 4)
		else {
			throw Failure.damaged
		}
		var starts = [found - Int(size)]
		
		// big files have a second, larger end record
		if
			number(found - 20, 4) == 0x07064b50,
			let place = number(found - 12, 8).flatMap({ Int(exactly: $0) }),
			number(place, 4) == 0x06064b50,
			let bigSize = number(place + 40, 8).flatMap({ Int(exactly: $0) }),
			bigSize <= place
		{
			starts.append(place - bigSize)
		}
		
		var isReadable = false
		for start in starts where number(start, 4) == 0x02014b50 {
			isReadable = true
			var offset = start
			while
				number(offset, 4) == 0x02014b50,
				let nameLength = number(offset + 28, 2),
				let extraLength = number(offset + 30, 2),
				let commentLength = number(offset + 32, 2)
			{
				let nameStart = offset + 46
				let nameEnd = nameStart + Int(nameLength)
				guard nameEnd <= count else { throw Failure.damaged }
				// a name stops at its first zero
				let name = data[nameStart..<nameEnd].prefix { $0 != 0 }
				let parts = name.split { $0 == UInt8(ascii: "/") || $0 == UInt8(ascii: "\\") }
				guard !parts.contains(where: { $0.elementsEqual("..".utf8) }) else { throw Failure.escapes }
				offset = nameEnd + Int(extraLength) + Int(commentLength)
			}
		}
		guard isReadable else { throw Failure.damaged }
	}
}
