//
//  SwiftAR.swift
//  SwiftAR
//
//  Created by nekohaxx on 8/18/24.
//

import Foundation

/// Reads the archive a .deb is made of. Tweaks come from anywhere, so nothing in the
/// file is trusted to be right.
class AR: NSObject {
	private let _data: Data
	
	init(with url: URL) throws {
		self._data = try Data(contentsOf: url)
		super.init()
	}
	
	func extract() async throws -> [ARFileModel] {
		guard _data.starts(with: Data("!<arch>\n".utf8)) else {
			throw ARError.badArchive("Invalid magic")
		}
		
		let data = _data.subdata(in: 8..<_data.endIndex)
		
		var offset = 0
		var files: [ARFileModel] = []
		while offset < data.count {
			let fileInfo = try _getFileInfo(data, offset)
			files.append(fileInfo)
			offset += fileInfo.size + 60
			offset += offset % 2
		}
		return files
	}
	
	private func _getFileInfo(_ data: Data, _ offset: Int) throws -> ARFileModel {
		guard offset + 60 <= data.count else {
			throw ARError.badArchive("Unexpected end")
		}
		func field(_ start: Int, _ length: Int) -> String {
			let text = String(data: data.subdata(in: offset + start..<offset + start + length), encoding: .ascii) ?? ""
			return String(text.prefix { $0 != " " })
		}
		
		guard let size = Int(field(48, 10)), size > 0, size <= data.count - offset - 60 else {
			throw ARError.badArchive("Invalid size")
		}
		
		// some tools end the name with a slash
		var name = field(0, 16)
		if name.hasSuffix("/") {
			name.removeLast()
		}
		// it becomes a file name, so it can't lead to another folder
		guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else {
			throw ARError.badArchive("Invalid name")
		}
		
		return ARFileModel(
			name: name,
			modificationDate: Date(timeIntervalSince1970: Double(field(16, 12)) ?? 0),
			ownerId: Int(field(28, 6)) ?? 0,
			groupId: Int(field(34, 6)) ?? 0,
			mode: Int(field(40, 8)) ?? 0,
			size: size,
			content: data.subdata(in: offset + 60..<offset + 60 + size)
		)
	}
}

enum ARError: LocalizedError {
	case badArchive(String)
	
	var errorDescription: String? {
		.localized("That .deb file is damaged.")
	}
}
