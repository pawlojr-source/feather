//
//  InstallLog.swift
//  Kwill
//

import CFNetwork
import Foundation

/// Records what happens during a local install and saves it to Logs in the app's folder.
///
/// Never pass passwords or key material to this class.
final class InstallLog: @unchecked Sendable {
	private enum Milestone: Int {
		case nothing, connected, hello, secured, manifest, payload, delivered, installed
	}
	
	private let _lock = NSLock()
	private let _created = Date()
	private var _lines: [String] = []
	private var _header: [String] = []
	private var _fileURL: URL?
	private var _milestone: Milestone = .nothing
	private var _isSecure = true
	private var _wasPaused = false
	private var _startupError: String?
	private var _conclusion: String?
	private var _lastBeat: Date?
	private var _heartbeat: DispatchSourceTimer?
	
	deinit {
		_heartbeat?.cancel()
	}
	
	var fileURL: URL? {
		_lock.lock()
		defer { _lock.unlock() }
		return _fileURL
	}
	
	// MARK: Setup
	
	/// Starts saving to disk. Anything noted earlier is included.
	func begin(title: String, isSecure: Bool, details: [String]) {
		let folder = URL.documentsDirectory.appendingPathComponent("Logs", isDirectory: true)
		try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		Self._removeOldLogs(in: folder)
		
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
		
		let info = Bundle.main.infoDictionary
		let version = info?["CFBundleShortVersionString"] as? String ?? "?"
		let build = info?["CFBundleVersion"] as? String ?? "?"
		
		_lock.lock()
		_isSecure = isSecure
		_header = [
			title,
			"Kwill \(version) (\(build.prefix(7)))",
			"iOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
			"VPN: \(Self._isVPNActive ? "appears to be on" : "not detected")"
		] + details
		_fileURL = folder.appendingPathComponent("\(title) \(formatter.string(from: Date())).txt")
		_save()
		_lock.unlock()
		
		_startHeartbeat()
	}
	
	// MARK: Events
	
	func note(_ text: String) {
		_add(text, nil)
	}
	
	func startupFailed(_ text: String) {
		_lock.lock()
		_startupError = text
		_lock.unlock()
		_add("Server failed to start: \(text)", nil)
	}
	
	/// Sets the result directly, for checks that aren't installs
	func conclude(_ text: String) {
		_lock.lock()
		defer { _lock.unlock() }
		_conclusion = text
		_save()
	}
	
	func connected(_ id: Int, from address: String) {
		_add("Connection \(id): opened from \(address)", .connected)
	}
	
	func hello(_ id: Int, bytes: Int) {
		_add("Connection \(id): secure handshake started (\(bytes) bytes)", .hello)
	}
	
	func secured(_ id: Int) {
		_add("Connection \(id): secure handshake finished, certificate accepted", .secured)
	}
	
	func manifestRequested(by agent: String) {
		_add("App description requested by \(agent)", .manifest)
	}
	
	func payloadRequested(by agent: String) {
		_add("App download started by \(agent)", .payload)
	}
	
	func payloadDelivered() {
		_add("App download finished", .delivered)
	}
	
	func installed() {
		_add("iOS reported the install as finished", .installed)
	}
	
	// MARK: Summary
	
	var verdict: String {
		_lock.lock()
		defer { _lock.unlock() }
		return _verdict
	}
	
	private var _verdict: String {
		if let _conclusion {
			return _conclusion
		}
		if let _startupError {
			return "Kwill's server didn't start: \(_startupError)"
		}
		
		var text: String
		switch _milestone {
		case .nothing:
			text = _isSecure
				? "Nothing connected to Kwill. This points to the address, the network or a VPN, not the certificate."
				: "Nothing asked Kwill for the app."
		case .connected:
			text = "Something connected to Kwill but closed before the secure handshake started."
		case .hello:
			text = "Something connected to Kwill but gave up during the secure handshake. The certificate was most likely rejected. Check that it's trusted in Settings and matches the address."
		case .secured:
			text = "The certificate was accepted, but nothing asked for the app description."
		case .manifest:
			text = "The app description was sent, but the app download never started."
		case .payload:
			text = "The app download started but didn't finish."
		case .delivered:
			text = "iOS downloaded the app. Any problem after this is in the install itself."
		case .installed:
			text = "The install finished."
		}
		
		if _wasPaused {
			text += " Kwill was also paused by iOS along the way."
		}
		return text
	}
	
	// MARK: Private
	
	private func _add(_ text: String, _ milestone: Milestone?) {
		_lock.lock()
		defer { _lock.unlock() }
		
		if let milestone, milestone.rawValue > _milestone.rawValue {
			_milestone = milestone
		}
		_lines.append(String(format: "%7.2fs  %@", Date().timeIntervalSince(_created), text))
		_save()
	}
	
	/// Call with the lock held.
	private func _save() {
		guard let _fileURL else { return }
		let text = (["RESULT: \(_verdict)", ""] + _header + ["", "TIMELINE"] + _lines)
			.joined(separator: "\n")
		try? Data((text + "\n").utf8).write(to: _fileURL, options: .atomic)
	}
	
	/// A gap between beats means iOS suspended the app.
	private func _startHeartbeat() {
		let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
		timer.schedule(deadline: .now() + 1, repeating: 1)
		timer.setEventHandler { [weak self] in
			self?._beat()
		}
		
		_lock.lock()
		_heartbeat?.cancel()
		_heartbeat = timer
		_lastBeat = Date()
		_lock.unlock()
		timer.resume()
	}
	
	private func _beat() {
		let now = Date()
		_lock.lock()
		let gap = _lastBeat.map { now.timeIntervalSince($0) } ?? 0
		_lastBeat = now
		if gap > 4 {
			_wasPaused = true
		}
		_lock.unlock()
		
		if gap > 4 {
			_add(String(format: "Kwill was paused for about %.0f seconds", gap), nil)
		}
	}
	
	static func savedLogs() -> [URL] {
		let folder = URL.documentsDirectory.appendingPathComponent("Logs", isDirectory: true)
		let files = (try? FileManager.default.contentsOfDirectory(
			at: folder,
			includingPropertiesForKeys: [.contentModificationDateKey],
			options: []
		)) ?? []
		return files
			.filter { $0.pathExtension == "txt" }
			.sorted { lhs, rhs in
				let left = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
				let right = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
				return left > right
			}
	}
	
	private static func _removeOldLogs(in folder: URL) {
		let files = (try? FileManager.default.contentsOfDirectory(
			at: folder,
			includingPropertiesForKeys: [.contentModificationDateKey]
		)) ?? []
		
		let sorted = files
			.filter { $0.pathExtension == "txt" }
			.map { url -> (URL, Date) in
				let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
				return (url, date ?? .distantPast)
			}
			.sorted { $0.1 > $1.1 }
		
		for (url, _) in sorted.dropFirst(9) {
			try? FileManager.default.removeItem(at: url)
		}
	}
	
	private static var _isVPNActive: Bool {
		guard
			let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any],
			let scoped = settings["__SCOPED__"] as? [String: Any]
		else {
			return false
		}
		let prefixes = ["tap", "tun", "ppp", "ipsec", "utun"]
		return scoped.keys.contains { key in
			prefixes.contains { key.hasPrefix($0) }
		}
	}
}
