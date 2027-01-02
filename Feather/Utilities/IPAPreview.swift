//
//  IPAPreview.swift
//  Kwill
//

import Compression
import UIKit

/// An app's name and icon, read straight out of its .ipa. Unpacking a big one takes a
/// while, and a file name says little about what's on its way.
struct IPAPreview: @unchecked Sendable {
	let name: String?
	let icon: UIImage?
	
	/// Nil when there's nothing to show yet. Unpacking finds out what's really wrong.
	/// Don't call this on the main thread.
	static func read(_ url: URL) -> IPAPreview? {
		guard let archive = _Archive(url) else { return nil }
		// Payload/Name.app/Info.plist, and not the ones of extensions inside it
		guard
			let entry = archive.entries.first(where: {
				let parts = $0.name.split(separator: "/")
				return parts.count == 3 && parts[0] == "Payload" && parts[1].hasSuffix(".app") && parts[2] == "Info.plist"
			}),
			let data = archive.contents(of: entry),
			let info = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
		else {
			return nil
		}
		let names = [info["CFBundleDisplayName"], info["CFBundleName"]].compactMap { $0 as? String }
		let folder = String(entry.name.dropLast("Info.plist".count))
		return IPAPreview(name: names.first { !$0.isEmpty }, icon: _icon(info, folder: folder, in: archive))
	}
	
	private static func _icon(_ info: [String: Any], folder: String, in archive: _Archive) -> UIImage? {
		var files: [String] = []
		for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
			let primary = (info[key] as? [String: Any])?["CFBundlePrimaryIcon"] as? [String: Any]
			files += primary?["CFBundleIconFiles"] as? [String] ?? []
		}
		files += info["CFBundleIconFiles"] as? [String] ?? []
		guard !files.isEmpty else { return nil }
		
		// "AppIcon60x60" is really AppIcon60x60@2x.png and so on; the largest looks best
		let best = archive.entries
			.filter { entry in
				guard entry.name.hasPrefix(folder), entry.name.lowercased().hasSuffix(".png") else { return false }
				let file = entry.name.dropFirst(folder.count)
				return !file.contains("/") && files.contains { !$0.isEmpty && file.hasPrefix($0) }
			}
			.max { $0.size < $1.size }
		return best.flatMap { archive.contents(of: $0) }.flatMap { UIImage(data: $0) }
	}
}

/// Just enough of a .zip to take out one small file
private struct _Archive {
	struct Entry {
		let name: String
		let method: Int
		let packedSize: Int
		let size: Int
		let offset: Int
	}
	
	let entries: [Entry]
	private let _data: Data
	
	init?(_ url: URL) {
		guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
		_data = data
		let count = data.count
		// the list of files is found through a record at the very end
		guard
			count >= 22,
			let end = data.range(
				of: Data([0x50, 0x4b, 0x05, 0x06]),
				options: .backwards,
				in: max(0, count - 0xffff - 22)..<count
			)?.lowerBound,
			let start = Self._number(data, end + 16, 4)
		else {
			return nil
		}
		
		var found: [Entry] = []
		var offset = start
		while
			Self._number(data, offset, 4) == 0x02014b50,
			let method = Self._number(data, offset + 10, 2),
			let packedSize = Self._number(data, offset + 20, 4),
			let size = Self._number(data, offset + 24, 4),
			let nameLength = Self._number(data, offset + 28, 2),
			let extraLength = Self._number(data, offset + 30, 2),
			let commentLength = Self._number(data, offset + 32, 2),
			let place = Self._number(data, offset + 42, 4),
			offset + 46 + nameLength <= count
		{
			let name = String(decoding: data[(offset + 46)..<(offset + 46 + nameLength)], as: UTF8.self)
			// the rest of what's in an app doesn't matter here
			if name.hasPrefix("Payload/"), name.hasSuffix("/Info.plist") || name.lowercased().hasSuffix(".png") {
				found.append(Entry(name: name, method: method, packedSize: packedSize, size: size, offset: place))
			}
			offset += 46 + nameLength + extraLength + commentLength
		}
		entries = found
	}
	
	func contents(of entry: Entry) -> Data? {
		// an icon or a list of settings is never this big, so the file is lying
		let limit = 16 * 1024 * 1024
		guard
			entry.size > 0, entry.size <= limit, entry.packedSize <= limit,
			Self._number(_data, entry.offset, 4) == 0x04034b50,
			let nameLength = Self._number(_data, entry.offset + 26, 2),
			let extraLength = Self._number(_data, entry.offset + 28, 2)
		else {
			return nil
		}
		let start = entry.offset + 30 + nameLength + extraLength
		guard start + entry.packedSize <= _data.count else { return nil }
		let packed = Data(_data[start..<(start + entry.packedSize)])
		
		switch entry.method {
		case 0:
			return packed
		case 8:
			guard !packed.isEmpty else { return nil }
			var result = Data(count: entry.size)
			let written = result.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) -> Int in
				packed.withUnsafeBytes { (input: UnsafeRawBufferPointer) -> Int in
					guard
						let to = output.bindMemory(to: UInt8.self).baseAddress,
						let from = input.bindMemory(to: UInt8.self).baseAddress
					else {
						return 0
					}
					return compression_decode_buffer(to, output.count, from, input.count, nil, COMPRESSION_ZLIB)
				}
			}
			return written == entry.size ? result : nil
		default:
			return nil
		}
	}
	
	private static func _number(_ data: Data, _ offset: Int, _ length: Int) -> Int? {
		guard offset >= 0, offset <= data.count - length else { return nil }
		var value = 0
		for index in 0..<length {
			value |= Int(data[offset + index]) << (8 * index)
		}
		return value
	}
}
