//
//  PairingHost.swift
//  Kwill
//

import Foundation
import IDevice

/// Lets this iPhone pair with Kwill, the way it would with a computer (iOS 27).
///
/// The caller announces the host with Bonjour once `onReady` gives it the details.
/// Keys never leave the pairing file.
public final class PairingHost: @unchecked Sendable {
	public static let serviceType = "_remotepairing-pairable-host._tcp."
	
	public enum PairingError: LocalizedError {
		case cancelled
		case failed(String)
		
		public var errorDescription: String? {
			switch self {
			case .cancelled: nil
			case .failed(let message): message
			}
		}
	}
	
	public enum Event {
		/// The iPhone found Kwill and connected
		case connected
		/// It's waiting for the code
		case wantsCode
		/// An attempt ended early; Kwill is still waiting for another
		case attemptEnded(String)
	}
	
	private final class Callbacks {
		let onReady: (UInt16, String, [String: String]) -> Void
		let onEvent: (Event) -> Void
		
		init(
			onReady: @escaping (UInt16, String, [String: String]) -> Void,
			onEvent: @escaping (Event) -> Void
		) {
			self.onReady = onReady
			self.onEvent = onEvent
		}
	}
	
	/// Six digits to type into Settings
	public static func makeCode() -> String {
		String(format: "%06d", Int.random(in: 0..<1_000_000))
	}
	
	private let _token: OpaquePointer?
	private let _lock = NSLock()
	private var _isCancelled = false
	
	public init() {
		_token = pairable_host_cancel_new()
	}
	
	deinit {
		pairable_host_cancel_free(_token)
	}
	
	/// Stops waiting. Safe from any thread, more than once.
	public func cancel() {
		_lock.lock()
		_isCancelled = true
		_lock.unlock()
		pairable_host_cancel_signal(_token)
	}
	
	/// Blocks until the iPhone has paired, so don't call this on the main thread.
	/// Both closures run on another thread.
	public func run(
		name: String,
		code: String,
		saveTo url: URL,
		onReady: @escaping (_ port: UInt16, _ identifier: String, _ txt: [String: String]) -> Void,
		onEvent: @escaping (Event) -> Void
	) throws {
		let callbacks = Callbacks(onReady: onReady, onEvent: onEvent)
		var file: OpaquePointer?
		
		let error = withExtendedLifetime(callbacks) {
			quill_pairable_host_accept(
				name,
				code,
				{ port, identifier, txt, context in
					guard let identifier, let txt, let context else { return }
					var records: [String: String] = [:]
					for line in String(cString: txt).split(separator: "\n") {
						let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
						guard parts.count == 2 else { continue }
						records[String(parts[0])] = String(parts[1])
					}
					Unmanaged<Callbacks>.fromOpaque(context).takeUnretainedValue()
						.onReady(port, String(cString: identifier), records)
				},
				{ status, message, context in
					guard let context else { return }
					let event: Event
					switch status {
					case 1: event = .connected
					case 2: event = .wantsCode
					default: event = .attemptEnded(message.map { String(cString: $0) } ?? "")
					}
					Unmanaged<Callbacks>.fromOpaque(context).takeUnretainedValue()
						.onEvent(event)
				},
				Unmanaged.passUnretained(callbacks).toOpaque(),
				_token,
				&file
			)
		}
		
		if let error {
			let message = error.pointee.message.map { String(cString: $0) } ?? ""
			idevice_error_free(error)
			_lock.lock()
			let isCancelled = _isCancelled
			_lock.unlock()
			throw isCancelled ? PairingError.cancelled : PairingError.failed(message)
		}
		guard let file else { throw PairingError.failed("No pairing file") }
		defer { rp_pairing_file_free(file) }
		try Self._save(file, to: url)
	}
	
	private static func _save(_ file: OpaquePointer, to url: URL) throws {
		let manager = FileManager.default
		try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
		
		// written beside the old one first, so a failure can't lose a working pairing
		let temporary = url.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString).plist")
		defer { try? manager.removeItem(at: temporary) }
		if let error = rp_pairing_file_write(file, temporary.path) {
			let message = error.pointee.message.map { String(cString: $0) } ?? ""
			idevice_error_free(error)
			throw PairingError.failed(message)
		}
		try manager.setAttributes(
			[.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication, .posixPermissions: 0o600],
			ofItemAtPath: temporary.path
		)
		if manager.fileExists(atPath: url.path) {
			_ = try manager.replaceItemAt(url, withItemAt: temporary)
		} else {
			try manager.moveItem(at: temporary, to: url)
		}
		var saved = url
		var values = URLResourceValues()
		values.isExcludedFromBackup = true
		try? saved.setResourceValues(values)
	}
}
