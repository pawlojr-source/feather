//
//  CompanionLink.swift
//  Kwill
//

import CryptoKit
import Foundation
import Network

/// A connection to an Apple TV's remote control service, the one Apple's own remote uses.
///
/// Worked out by the pyatv project (MIT), which this follows.
final class CompanionLink: @unchecked Sendable {
	static let serviceType = "_companion-link._tcp."
	
	enum Failure: LocalizedError {
		case closed
		case noAnswer
		case wrongCode
		case tooManyTries
		/// The TV doesn't know this remote anymore
		case notPaired
		case refused(String)
		
		var errorDescription: String? {
			switch self {
			case .closed, .noAnswer:
				.localized("Your Apple TV didn't answer. Make sure it's on and on the same Wi-Fi.")
			case .wrongCode:
				.localized("That code isn't right. Try again with the new one on your TV.")
			case .tooManyTries:
				.localized("Your Apple TV wants a break after too many tries. Wait a few minutes, then try again.")
			case .notPaired:
				.localized("Your Apple TV doesn't recognize this remote anymore.")
			case .refused(let reason):
				.localized("Your Apple TV said no. (%@)", arguments: reason)
			}
		}
	}
	
	/// What both sides remember from pairing
	struct Keys: Codable {
		let clientID: String
		let clientKey: Data
		let deviceID: Data
		let deviceKey: Data
	}
	
	/// What the TV sent along with the code on its screen
	struct Challenge {
		let salt: Data
		let publicKey: Data
	}
	
	enum Button: UInt64 {
		case up = 1
		case down = 2
		case left = 3
		case right = 4
		case back = 5
		case select = 6
		case home = 7
		case volumeUp = 8
		case volumeDown = 9
		case sleep = 12
		case wake = 13
		case playPause = 14
	}
	
	enum TouchPhase: UInt64 {
		case began = 1
		case moved = 3
		case ended = 4
	}
	
	private enum Frame: UInt8 {
		case pairStart = 3
		case pairNext = 4
		case verifyStart = 5
		case verifyNext = 6
		case encrypted = 8
		
		var isPairing: Bool { self != .encrypted }
	}
	
	private enum Tag {
		static let method: UInt8 = 0
		static let identifier: UInt8 = 1
		static let salt: UInt8 = 2
		static let publicKey: UInt8 = 3
		static let proof: UInt8 = 4
		static let encrypted: UInt8 = 5
		static let step: UInt8 = 6
		static let error: UInt8 = 7
		static let signature: UInt8 = 10
		static let info: UInt8 = 17
	}
	
	private typealias Reply = CheckedContinuation<OPACK, Error>
	
	private let _queue = DispatchQueue(label: "com.kewp.kwill.companion", qos: .userInteractive)
	private let _connection: NWConnection
	private let _onClosed: @Sendable () -> Void
	private let _start = DispatchTime.now().uptimeNanoseconds
	
	// only touched on the queue
	private var _outKey: SymmetricKey?
	private var _inKey: SymmetricKey?
	private var _outCount: UInt64 = 0
	private var _inCount: UInt64 = 0
	private var _nextID = UInt64.random(in: 0..<0x10000)
	private var _opening: CheckedContinuation<Void, Error>?
	private var _pairingReply: (id: UInt64, continuation: Reply)?
	private var _replies: [UInt64: Reply] = [:]
	private var _isClosed = false
	
	/// - Parameter name: The service's name on the network
	/// - Parameter onClosed: Runs once, on another thread, if the connection ends by itself
	init(name: String, onClosed: @escaping @Sendable () -> Void) {
		let options = NWProtocolTCP.Options()
		options.noDelay = true
		options.enableKeepalive = true
		options.keepaliveIdle = 10
		_connection = NWConnection(
			to: .service(name: name, type: Self.serviceType, domain: "local.", interface: nil),
			using: NWParameters(tls: nil, tcp: options)
		)
		_onClosed = onClosed
	}
	
	// MARK: Connection
	
	func open() async throws {
		try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
			_queue.async { [self] in
				_opening = continuation
				_connection.stateUpdateHandler = { [weak self] state in
					self?._changed(to: state)
				}
				_connection.start(queue: _queue)
				_queue.asyncAfter(deadline: .now() + 8) { [weak self] in
					guard let self, self._opening != nil else { return }
					self._close(Failure.noAnswer)
				}
			}
		}
	}
	
	func close() {
		_queue.async { [self] in
			// this was on purpose, so nobody has to hear about it
			_close(Failure.closed, isExpected: true)
		}
	}
	
	private func _changed(to state: NWConnection.State) {
		switch state {
		case .ready:
			_opening?.resume()
			_opening = nil
			_receive()
		case .failed(let error):
			_close(error)
		case .cancelled:
			_close(Failure.closed)
		default:
			break
		}
	}
	
	private func _close(_ error: Error, isExpected: Bool = false) {
		guard !_isClosed else { return }
		_isClosed = true
		_connection.cancel()
		
		let isOpening = _opening != nil
		_opening?.resume(throwing: error)
		_opening = nil
		_pairingReply?.continuation.resume(throwing: error)
		_pairingReply = nil
		let replies = _replies.values
		_replies = [:]
		replies.forEach { $0.resume(throwing: error) }
		if !isExpected, !isOpening {
			_onClosed()
		}
	}
	
	// MARK: Receiving
	
	private func _receive() {
		_connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] header, _, _, _ in
			guard let self else { return }
			guard let header, header.count == 4 else {
				self._close(Failure.closed)
				return
			}
			let bytes = [UInt8](header)
			let count = Int(bytes[1]) << 16 | Int(bytes[2]) << 8 | Int(bytes[3])
			guard count > 0 else {
				self._receive()
				return
			}
			self._connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] content, _, _, _ in
				guard let self else { return }
				guard let content, content.count == count else {
					self._close(Failure.closed)
					return
				}
				self._handle(content, header: header)
				if !self._isClosed {
					self._receive()
				}
			}
		}
	}
	
	private func _handle(_ content: Data, header: Data) {
		var content = content
		if let key = _inKey {
			guard
				content.count >= 16,
				let box = try? ChaChaPoly.SealedBox(
					nonce: Self._nonce(_inCount),
					ciphertext: content.dropLast(16),
					tag: content.suffix(16)
				),
				let opened = try? ChaChaPoly.open(box, using: key, authenticating: header)
			else {
				// the counts don't match anymore, so nothing after this could be read either
				_close(Failure.closed)
				return
			}
			_inCount += 1
			content = opened
		}
		
		guard
			let type = header.first.flatMap({ Frame(rawValue: $0) }),
			let message = try? OPACK.decode(content)
		else {
			return
		}
		let reply: Reply?
		if type.isPairing {
			reply = _pairingReply?.continuation
			_pairingReply = nil
		} else {
			// 3 is an answer, and the rest are announcements
			guard message["_t"]?.integer == 3, let id = message["_x"]?.integer else { return }
			reply = _replies.removeValue(forKey: id)
		}
		if let problem = message["_em"]?.string {
			reply?.resume(throwing: Failure.refused(problem))
		} else {
			reply?.resume(returning: message)
		}
	}
	
	// MARK: Sending
	
	private static func _nonce(_ count: UInt64) throws -> ChaChaPoly.Nonce {
		try ChaChaPoly.Nonce(data: (0..<8).map { UInt8(truncatingIfNeeded: count >> UInt64(8 * $0)) } + [0, 0, 0, 0])
	}
	
	/// - Returns: The number its answer will have
	@discardableResult
	private func _send(_ type: Frame, _ message: [String: OPACK]) -> UInt64 {
		let id = _nextID
		_nextID += 1
		var message = message
		message["_x"] = .integer(id)
		var content = OPACK.dictionary(message).encoded
		
		let count = content.count + (_outKey == nil ? 0 : 16)
		let header = Data([type.rawValue, UInt8(count >> 16 & 0xff), UInt8(count >> 8 & 0xff), UInt8(count & 0xff)])
		if let key = _outKey {
			guard
				let nonce = try? Self._nonce(_outCount),
				let box = try? ChaChaPoly.seal(content, using: key, nonce: nonce, authenticating: header)
			else {
				_close(Failure.closed)
				return id
			}
			_outCount += 1
			content = box.ciphertext + box.tag
		}
		_connection.send(content: header + content, completion: .contentProcessed { [weak self] error in
			if let error { self?._close(error) }
		})
		return id
	}
	
	private func _exchange(_ type: Frame, _ message: [String: OPACK]) async throws -> OPACK {
		try await withCheckedThrowingContinuation { (continuation: Reply) in
			_queue.async { [self] in
				guard !_isClosed else {
					continuation.resume(throwing: Failure.closed)
					return
				}
				let id = _send(type, message)
				guard !_isClosed else {
					continuation.resume(throwing: Failure.closed)
					return
				}
				if type.isPairing {
					_pairingReply?.continuation.resume(throwing: Failure.closed)
					_pairingReply = (id, continuation)
				} else {
					_replies[id] = continuation
				}
				_queue.asyncAfter(deadline: .now() + 8) { [weak self] in
					guard let self else { return }
					if self._pairingReply?.id == id {
						self._pairingReply?.continuation.resume(throwing: Failure.noAnswer)
						self._pairingReply = nil
					}
					self._replies.removeValue(forKey: id)?.resume(throwing: Failure.noAnswer)
				}
			}
		}
	}
	
	@discardableResult
	private func _request(_ name: String, _ content: [String: OPACK]) async throws -> OPACK {
		try await _exchange(.encrypted, ["_i": .string(name), "_t": .integer(2), "_c": .dictionary(content)])
	}
	
	/// Sends something without waiting for an answer. These arrive in the order they were made.
	private func _post(_ name: String, kind: UInt64, _ content: [String: OPACK]) {
		_queue.async { [self] in
			guard !_isClosed else { return }
			_send(.encrypted, ["_i": .string(name), "_t": .integer(kind), "_c": .dictionary(content)])
		}
	}
	
	// MARK: Pairing
	
	private func _pairingExchange(_ type: Frame, _ items: [(tag: UInt8, value: Data)], _ extra: [String: OPACK]) async throws -> [UInt8: Data] {
		var message = extra
		message["_pd"] = .data(TLV.encode(items))
		guard let data = try await _exchange(type, message)["_pd"]?.data else {
			throw Failure.refused("_pd")
		}
		let answer = TLV.decode(data)
		switch answer[Tag.error]?.first {
		case nil: return answer
		case 2: throw Failure.wrongCode
		case 3, 5: throw Failure.tooManyTries
		case let code?: throw Failure.refused("\(code)")
		}
	}
	
	/// Makes the TV show a code.
	func startPairing() async throws -> Challenge {
		let answer = try await _pairingExchange(
			.pairStart,
			[(Tag.method, Data([0])), (Tag.step, Data([1]))],
			["_pwTy": .integer(1)]
		)
		guard let salt = answer[Tag.salt], let publicKey = answer[Tag.publicKey] else {
			throw Failure.refused("M2")
		}
		return Challenge(salt: salt, publicKey: publicKey)
	}
	
	func finishPairing(_ challenge: Challenge, code: String, name: String) async throws -> Keys {
		let solved = await Task.detached(priority: .userInitiated) {
			SRP.answer(code: code, salt: challenge.salt, serverKey: challenge.publicKey)
		}.value
		guard let solved else { throw Failure.refused("SRP") }
		
		let proof = try await _pairingExchange(
			.pairNext,
			[(Tag.step, Data([3])), (Tag.publicKey, solved.publicKey), (Tag.proof, solved.proof)],
			["_pwTy": .integer(1)]
		)
		guard proof[Tag.proof] == solved.expectedProof else { throw Failure.wrongCode }
		
		let clientID = UUID().uuidString.lowercased()
		let clientKey = Curve25519.Signing.PrivateKey()
		let publicKey = clientKey.publicKey.rawRepresentation
		let signed = Self._derive(solved.key, "Pair-Setup-Controller-Sign").withUnsafeBytes { Data($0) }
			+ Data(clientID.utf8) + publicKey
		let sealKey = Self._derive(solved.key, "Pair-Setup-Encrypt")
		let introduction = TLV.encode([
			(Tag.identifier, Data(clientID.utf8)),
			(Tag.publicKey, publicKey),
			(Tag.signature, try clientKey.signature(for: signed)),
			(Tag.info, OPACK.dictionary(["name": .string(name)]).encoded)
		])
		let last = try await _pairingExchange(
			.pairNext,
			[(Tag.step, Data([5])), (Tag.encrypted, try Self._seal(introduction, with: sealKey, nonce: "PS-Msg05"))],
			["_pwTy": .integer(1)]
		)
		guard let sealed = last[Tag.encrypted] else { throw Failure.refused("M6") }
		let device = TLV.decode(try Self._open(sealed, with: sealKey, nonce: "PS-Msg06"))
		guard let deviceID = device[Tag.identifier], let deviceKey = device[Tag.publicKey] else {
			throw Failure.refused("M6")
		}
		return Keys(clientID: clientID, clientKey: clientKey.rawRepresentation, deviceID: deviceID, deviceKey: deviceKey)
	}
	
	/// Shows the TV that this is the remote it paired with, and encrypts everything from here on.
	func verify(_ keys: Keys) async throws {
		let secret = Curve25519.KeyAgreement.PrivateKey()
		let publicKey = secret.publicKey.rawRepresentation
		let answer: [UInt8: Data]
		do {
			answer = try await _pairingExchange(
				.verifyStart,
				[(Tag.step, Data([1])), (Tag.publicKey, publicKey)],
				["_auTy": .integer(4)]
			)
		} catch Failure.wrongCode {
			throw Failure.notPaired
		}
		guard let deviceSession = answer[Tag.publicKey], let sealed = answer[Tag.encrypted] else {
			throw Failure.refused("PV2")
		}
		let shared = try secret.sharedSecretFromKeyAgreement(with: .init(rawRepresentation: deviceSession))
			.withUnsafeBytes { Data($0) }
		
		let sealKey = Self._derive(shared, "Pair-Verify-Encrypt")
		let device = TLV.decode(try Self._open(sealed, with: sealKey, nonce: "PV-Msg02"))
		guard
			let signature = device[Tag.signature],
			device[Tag.identifier] == keys.deviceID,
			try Curve25519.Signing.PublicKey(rawRepresentation: keys.deviceKey)
				.isValidSignature(signature, for: deviceSession + keys.deviceID + publicKey)
		else {
			// another device, or a TV that was erased
			throw Failure.notPaired
		}
		
		let clientID = Data(keys.clientID.utf8)
		let introduction = TLV.encode([
			(Tag.identifier, clientID),
			(Tag.signature, try Curve25519.Signing.PrivateKey(rawRepresentation: keys.clientKey)
				.signature(for: publicKey + clientID + deviceSession))
		])
		do {
			_ = try await _pairingExchange(
				.verifyNext,
				[(Tag.step, Data([3])), (Tag.encrypted, try Self._seal(introduction, with: sealKey, nonce: "PV-Msg03"))],
				[:]
			)
		} catch Failure.wrongCode {
			throw Failure.notPaired
		}
		
		let outKey = Self._derive(shared, salt: "", info: "ClientEncrypt-main")
		let inKey = Self._derive(shared, salt: "", info: "ServerEncrypt-main")
		_queue.sync {
			_outKey = outKey
			_inKey = inKey
		}
	}
	
	private static func _derive(_ secret: Data, _ name: String) -> SymmetricKey {
		_derive(secret, salt: "\(name)-Salt", info: "\(name)-Info")
	}
	
	private static func _derive(_ secret: Data, salt: String, info: String) -> SymmetricKey {
		HKDF<SHA512>.deriveKey(
			inputKeyMaterial: SymmetricKey(data: secret),
			salt: Data(salt.utf8),
			info: Data(info.utf8),
			outputByteCount: 32
		)
	}
	
	private static func _seal(_ data: Data, with key: SymmetricKey, nonce: String) throws -> Data {
		let box = try ChaChaPoly.seal(data, using: key, nonce: ChaChaPoly.Nonce(data: [0, 0, 0, 0] + Array(nonce.utf8)))
		return box.ciphertext + box.tag
	}
	
	private static func _open(_ data: Data, with key: SymmetricKey, nonce: String) throws -> Data {
		guard data.count >= 16 else { throw Failure.refused(nonce) }
		let box = try ChaChaPoly.SealedBox(
			nonce: ChaChaPoly.Nonce(data: [0, 0, 0, 0] + Array(nonce.utf8)),
			ciphertext: data.dropLast(16),
			tag: data.suffix(16)
		)
		return try ChaChaPoly.open(box, using: key)
	}
	
	// MARK: The remote
	
	/// The size of the trackpad, whatever it looks like here
	static let touchSize = 1000.0
	
	/// Has to come after `verify(_:)`, and before anything below.
	func startRemote(_ keys: Keys, name: String) async throws {
		let id = String(keys.clientID.filter { $0 != "-" }.prefix(12))
		try await _request("_systemInfo", [
			"_bf": .integer(0),
			"_cf": .integer(512),
			"_clFl": .integer(128),
			"_i": .string(id),
			"_idsID": .data(Data(keys.clientID.utf8)),
			"_pubID": .string("FF:70:79:61:74:76"),
			"_sf": .integer(256),
			"_sv": .string("170.18"),
			"model": .string("iPhone10,6"),
			"name": .string(name)
		])
		try await _request("_touchStart", [
			"_height": .double(Self.touchSize),
			"_width": .double(Self.touchSize),
			"_tFl": .integer(0)
		])
		try await _request("_sessionStart", [
			"_srvT": .string("com.apple.tvremoteservices"),
			"_sid": .integer(UInt64(UInt32.random(in: .min ... .max)))
		])
		// older versions of tvOS don't know this one
		_ = try? await _request("TVRCSessionStart", ["ProtocolVersionKey": .string("1.2")])
	}
	
	func press(_ button: Button, isDown: Bool) {
		_post("_hidC", kind: 2, ["_hBtS": .integer(isDown ? 1 : 2), "_hidC": .integer(button.rawValue)])
	}
	
	/// - Parameter x: From 0 to `touchSize`, like `y`
	func touch(x: Double, y: Double, phase: TouchPhase) {
		func clamp(_ value: Double) -> OPACK { .integer(UInt64(min(Self.touchSize, max(0, value)))) }
		_post("_hidT", kind: 1, [
			"_ns": .integer(DispatchTime.now().uptimeNanoseconds - _start),
			"_tFg": .integer(1),
			"_cx": clamp(x),
			"_cy": clamp(y),
			"_tPh": .integer(phase.rawValue)
		])
	}
}
