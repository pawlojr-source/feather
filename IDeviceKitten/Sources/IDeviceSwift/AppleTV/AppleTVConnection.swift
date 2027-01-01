//
//  AppleTVConnection.swift
//  Kwill
//

import Foundation
import IDevice
import OSLog

/// Pairs with an Apple TV on the same network, and installs apps on it.
///
/// tvOS offers two services. One only pairs, and is there while Remote App and Devices is
/// open on the TV. The other installs, and is there once something has paired.
///
/// Everything here blocks, so don't call it on the main thread.
public enum AppleTVConnection {
	public static let pairingServiceType = "_remotepairing-manual-pairing._tcp."
	public static let serviceType = "_remotepairing._tcp."
	
	/// What the TV says about itself while it pairs
	public struct Identity: Sendable {
		public let name: String
		public let model: String
		public let udid: String
		/// Recognizes the TV's announcements later on
		public let altIRK: Data
	}
	
	public enum Phase: Sendable {
		case connecting
		case sending(Double)
		case installing(Double)
	}
	
	public enum Failure: LocalizedError {
		case cancelled
		case unreachable(String)
		case pairing(String)
		case connection(String)
		case transfer(String)
		case install(String)
		
		public var errorDescription: String? {
			switch self {
			case .cancelled:
				nil
			case .unreachable(let message):
				"Kwill couldn't connect to the Apple TV. Make sure it's on and on the same Wi-Fi. (\(message))"
			case .pairing(let message):
				"Pairing didn't finish. Check the code and try again. (\(message))"
			case .connection(let message):
				"The Apple TV didn't accept the connection. If it keeps happening, remove it here and pair again. (\(message))"
			case .transfer(let message):
				"The app couldn't be sent to the Apple TV. (\(message))"
			case .install(let message):
				"tvOS didn't install the app. (\(message))"
			}
		}
	}
	
	// MARK: The code
	
	/// Waits for the code on the TV to be typed in. Good for one try at pairing.
	public final class CodeEntry: @unchecked Sendable {
		private let _onWanted: @Sendable () -> Void
		private let _signal = DispatchSemaphore(value: 0)
		private let _lock = NSLock()
		// has to outlive the call it's given to
		private var _code: UnsafeMutablePointer<CChar>?
		private var _isCancelled = false
		private var _wasWanted = false
		
		/// - Parameter onWanted: Runs on another thread once the TV shows its code
		public init(onWanted: @escaping @Sendable () -> Void) {
			_onWanted = onWanted
		}
		
		deinit {
			free(_code)
		}
		
		/// The library can't handle any other length.
		public static func isValid(_ code: String) -> Bool {
			code.utf8.count == 6 && code.utf8.allSatisfy { (48...57).contains($0) }
		}
		
		public func enter(_ code: String) {
			guard Self.isValid(code) else { return }
			_lock.lock()
			let isFirst = _code == nil
			if isFirst {
				_code = strdup(code)
			}
			_lock.unlock()
			if isFirst {
				_signal.signal()
			}
		}
		
		public func cancel() {
			_lock.lock()
			_isCancelled = true
			_lock.unlock()
			_signal.signal()
		}
		
		var isCancelled: Bool {
			_lock.lock()
			defer { _lock.unlock() }
			return _isCancelled
		}
		
		var wasWanted: Bool {
			_lock.lock()
			defer { _lock.unlock() }
			return _wasWanted
		}
		
		fileprivate func wait() -> UnsafePointer<CChar>? {
			_lock.lock()
			_wasWanted = true
			_lock.unlock()
			_onWanted()
			_ = _signal.wait(timeout: .now() + 180)
			_lock.lock()
			defer { _lock.unlock() }
			// without a code the library sends a wrong one, which ends the attempt
			return _isCancelled ? nil : UnsafePointer(_code)
		}
	}
	
	// MARK: Pairing
	
	/// - Parameters:
	///   - addresses: Where the pairing service was found, the best one first
	///   - hostName: What the TV lists this device as
	///   - folder: Where the pairing is kept, as `<udid>.plist`
	public static func pair(
		addresses: [Data],
		hostName: String,
		code: CodeEntry,
		folder: URL
	) throws -> Identity {
		var file: OpaquePointer?
		try _check(rp_pairing_file_generate(hostName, &file), Failure.pairing)
		guard let file else { throw Failure.pairing("No pairing file") }
		defer { rp_pairing_file_free(file) }
		
		var last: Failure = .unreachable("No address")
		for address in addresses {
			guard !code.isCancelled else { throw Failure.cancelled }
			var peer: UnsafeMutablePointer<RpPairingPeerDeviceC>?
			defer { rppairing_peer_device_free(peer) }
			
			let error = withExtendedLifetime(code) {
				_withAddress(address) { pointer, length in
					rppairing_pair_network(
						pointer,
						length,
						hostName,
						file,
						{ context in
							guard let context else { return nil }
							return Unmanaged<CodeEntry>.fromOpaque(context).takeUnretainedValue().wait()
						},
						Unmanaged.passUnretained(code).toOpaque(),
						&peer
					)
				}
			}
			
			if let message = _message(error) {
				guard !code.isCancelled else { throw Failure.cancelled }
				// the TV was reached, so another address won't help
				guard !code.wasWanted else { throw Failure.pairing(message) }
				last = .unreachable(message)
				continue
			}
			guard let peer, let udid = _text(peer.pointee.udid), !udid.isEmpty else {
				throw Failure.pairing("The Apple TV didn't say which one it is")
			}
			let identity = Identity(
				name: _text(peer.pointee.name) ?? "Apple TV",
				model: _text(peer.pointee.model) ?? "",
				udid: udid,
				altIRK: withUnsafeBytes(of: peer.pointee.alt_irk) { Data($0) }
			)
			try PairingHost.save(file, to: folder.appendingPathComponent("\(udid).plist"))
			return identity
		}
		throw last
	}
	
	// MARK: Installing
	
	/// Sends an .ipa that's signed for this TV, and waits until tvOS has installed it.
	/// - Parameter onPhase: Runs on another thread
	public static func install(
		_ ipa: URL,
		addresses: [Data],
		pairing: URL,
		onPhase: @escaping @Sendable (Phase) -> Void
	) throws {
		onPhase(.connecting)
		var file: OpaquePointer?
		try _check(rp_pairing_file_read(pairing.path, &file), Failure.connection)
		guard let file else { throw Failure.connection("No pairing file") }
		defer { rp_pairing_file_free(file) }
		
		let tunnel = try _connect(to: addresses, with: file)
		defer {
			rsd_handshake_free(tunnel.handshake)
			adapter_free(tunnel.adapter)
		}
		
		var afc: OpaquePointer?
		try _check(afc_client_connect_rsd(tunnel.adapter, tunnel.handshake, &afc), Failure.transfer)
		let remotePath = "/PublicStaging/\(UUID().uuidString).ipa"
		defer {
			// installed or not, the copy that was sent is only taking up space now
			idevice_error_free(afc_remove_path(afc, remotePath))
			afc_client_free(afc)
		}
		try _check(afc_make_directory(afc, "PublicStaging"), Failure.transfer)
		try _send(ipa, to: remotePath, with: afc, onPhase: onPhase)
		
		onPhase(.installing(0))
		var proxy: OpaquePointer?
		try _check(installation_proxy_connect_rsd(tunnel.adapter, tunnel.handshake, &proxy), Failure.install)
		defer { installation_proxy_client_free(proxy) }
		
		let reporter = Reporter(onPhase)
		try withExtendedLifetime(reporter) {
			try _check(
				installation_proxy_install_with_callback(
					proxy,
					remotePath,
					nil,
					{ progress, context in
						guard let context else { return }
						Unmanaged<Reporter>.fromOpaque(context).takeUnretainedValue()
							.report(.installing(min(1, Double(progress) / 100)))
					},
					Unmanaged.passUnretained(reporter).toOpaque()
				),
				Failure.install
			)
		}
	}
	
	private final class Reporter {
		let report: @Sendable (Phase) -> Void
		
		init(_ report: @escaping @Sendable (Phase) -> Void) {
			self.report = report
		}
	}
	
	private static func _connect(
		to addresses: [Data],
		with file: OpaquePointer
	) throws -> (adapter: OpaquePointer, handshake: OpaquePointer) {
		var last = "No address"
		for address in addresses {
			var adapter: OpaquePointer?
			var handshake: OpaquePointer?
			let error = _withAddress(address) { pointer, length in
				tunnel_create_rppairing(pointer, length, "Kwill", file, nil, nil, &adapter, &handshake)
			}
			if let message = _message(error) {
				Logger.heartbeat.error("Apple TV: \(message)")
				last = message
				continue
			}
			if let adapter, let handshake {
				return (adapter, handshake)
			}
		}
		throw Failure.connection(last)
	}
	
	private static func _send(
		_ ipa: URL,
		to remotePath: String,
		with afc: OpaquePointer?,
		onPhase: @Sendable (Phase) -> Void
	) throws {
		let source = try FileHandle(forReadingFrom: ipa)
		defer { try? source.close() }
		let size = try source.seekToEnd()
		try source.seek(toOffset: 0)
		guard size > 0 else { throw Failure.transfer("The packed app is empty") }
		
		var target: OpaquePointer?
		try _check(afc_file_open(afc, remotePath, AfcWrOnly, &target), Failure.transfer)
		guard let target else { throw Failure.transfer("No file on the Apple TV") }
		
		var sent: UInt64 = 0
		do {
			onPhase(.sending(0))
			while sent < size {
				// a big app doesn't fit in memory, so it goes over in pieces
				let count: Int = try autoreleasepool {
					guard let chunk = try source.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty else {
						throw Failure.transfer("The packed app changed while it was being sent")
					}
					try _check(
						chunk.withUnsafeBytes { buffer in
							afc_file_write(target, buffer.bindMemory(to: UInt8.self).baseAddress, chunk.count)
						},
						Failure.transfer
					)
					return chunk.count
				}
				sent += UInt64(count)
				onPhase(.sending(Double(sent) / Double(size)))
			}
		} catch {
			idevice_error_free(afc_file_close(target))
			throw error
		}
		try _check(afc_file_close(target), Failure.transfer)
	}
	
	// MARK: Helpers
	
	private static func _withAddress<Result>(
		_ address: Data,
		_ body: (UnsafePointer<idevice_sockaddr>, socklen_t) -> Result
	) -> Result {
		var storage = sockaddr_storage()
		let count = min(address.count, MemoryLayout<sockaddr_storage>.size)
		withUnsafeMutableBytes(of: &storage) { $0.copyBytes(from: address.prefix(count)) }
		return withUnsafePointer(to: &storage) { pointer in
			pointer.withMemoryRebound(to: idevice_sockaddr.self, capacity: 1) { body($0, socklen_t(count)) }
		}
	}
	
	private static func _text(_ pointer: UnsafeMutablePointer<CChar>?) -> String? {
		pointer.map { String(cString: $0) }
	}
	
	/// What went wrong, or nil if nothing did. Frees the error.
	private static func _message(_ error: UnsafeMutablePointer<IdeviceFfiError>?) -> String? {
		guard let error else { return nil }
		defer { idevice_error_free(error) }
		return IDeviceSwiftError(error).errorDescription ?? "Unknown"
	}
	
	private static func _check(
		_ error: UnsafeMutablePointer<IdeviceFfiError>?,
		_ failure: (String) -> Failure
	) throws {
		if let message = _message(error) {
			throw failure(message)
		}
	}
}
