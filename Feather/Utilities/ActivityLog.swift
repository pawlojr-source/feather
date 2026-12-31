//
//  ActivityLog.swift
//  Quill
//

import Foundation

/// A short plain-language record of what Quill did to one app, so the progress card
/// always has something to share. Saved beside the install logs in Documents/Logs.
///
/// Never pass passwords, keys or certificate material to this class.
final class ActivityLog: @unchecked Sendable {
	private let _lock = NSLock()
	private var _lines: [String] = []
	private var _fileURL: URL?
	private let _created = Date()
	
	private static let _folder = URL.documentsDirectory.appendingPathComponent("Logs", isDirectory: true)
	
	private static let _stamp: DateFormatter = {
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "HH:mm:ss"
		return formatter
	}()
	
	/// Adds a timestamped line.
	func note(_ text: String) {
		_lock.lock()
		_lines.append("\(Self._stamp.string(from: Date()))  \(text)")
		_lock.unlock()
	}
	
	/// Adds a line describing a failure.
	func failed(_ text: String) {
		note("Failed: \(text)")
	}
	
	/// Writes the log out and returns its URL, reusing the same file when asked again.
	/// Returns nil if the app's folder can't be written to.
	func fileURL(appName: String) -> URL? {
		_lock.lock()
		defer { _lock.unlock() }
		
		if let _fileURL {
			return _fileURL
		}
		
		do {
			try FileManager.default.createDirectory(at: Self._folder, withIntermediateDirectories: true)
		} catch {
			return nil
		}
		Self._removeOldLogs()
		
		let safeName = appName
			.replacingOccurrences(of: "/", with: "-")
			.replacingOccurrences(of: ":", with: "-")
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
		let url = Self._folder.appendingPathComponent(
			"Quill Activity \(formatter.string(from: _created)) \(safeName).txt"
		)
		
		guard !_lines.isEmpty else {
			_lines.append("Nothing was recorded.")
		}
		do {
			try _lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
			_fileURL = url
			return url
		} catch {
			return nil
		}
	}
	
	/// Activity logs are only useful while the problem is fresh; a week is plenty.
	private static func _removeOldLogs() {
		guard
			let files = try? FileManager.default.contentsOfDirectory(
				at: _folder,
				includingPropertiesForKeys: nil
			)
		else { return }
		
		for file in files where file.lastPathComponent.hasPrefix("Quill Activity") {
			let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?
				.contentModificationDate
			if let modified, Date().timeIntervalSince(modified) < 7 * 86400 {
				continue
			}
			try? FileManager.default.removeItem(at: file)
		}
	}
}
