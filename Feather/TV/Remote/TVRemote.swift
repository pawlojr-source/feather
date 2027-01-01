//
//  TVRemote.swift
//  Kwill
//

import Foundation
import NimbleExtensions
import OSLog

/// Controls one Apple TV for as long as the remote is on screen.
@MainActor
final class TVRemote: ObservableObject {
	enum Stage: Equatable {
		case connecting
		/// The TV is showing a code. The text says what was wrong with the last one.
		case code(String?)
		case checking
		case ready
		case failed(String)
	}
	
	/// What the TV lists this remote as
	private static let _name = "Kwill"
	
	let device: TVDevice
	@Published private(set) var stage: Stage = .connecting
	
	private var _link: CompanionLink?
	private var _challenge: CompanionLink.Challenge?
	private var _work: Task<Void, Never>?
	/// Tells connections apart
	private var _attempt = 0
	
	init(device: TVDevice) {
		self.device = device
	}
	
	// MARK: Connecting
	
	func connect() {
		_start { [self] in try await _connect() }
	}
	
	func disconnect() {
		_work?.cancel()
		_work = nil
		_closeLink()
	}
	
	/// Picks up where it was when Kwill comes back to the front.
	func resume() {
		switch stage {
		case .ready where _link != nil: break
		// the code on the TV is still good
		case .code where _link != nil: break
		case .checking: break
		default: connect()
		}
	}
	
	private func _start(_ work: @escaping @MainActor () async throws -> Void) {
		_work?.cancel()
		_work = Task { @MainActor in
			do {
				try await work()
			} catch {
				// something newer took over, or the remote was closed
				guard !Task.isCancelled else { return }
				Logger.misc.error("Apple TV remote: \(error.localizedDescription)")
				_closeLink()
				stage = .failed(error.localizedDescription)
			}
		}
	}
	
	private func _connect() async throws {
		_closeLink()
		stage = .connecting
		let service = try await TVFinder.remoteService(of: device)
		
		if let keys = device.remoteKeys {
			do {
				let link = try await _open(service)
				try await link.verify(keys)
				try await link.startRemote(keys, name: Self._name)
				try Task.checkCancellation()
				stage = .ready
				return
			} catch CompanionLink.Failure.notPaired {
				// it was removed on the TV, so pair again
				device.remoteKeys = nil
				_closeLink()
			}
		}
		try await _askForCode(on: service, problem: nil)
	}
	
	private func _askForCode(on service: TVFinder.Service, problem: String?) async throws {
		let link = try await _open(service)
		let challenge = try await link.startPairing()
		try Task.checkCancellation()
		_challenge = challenge
		stage = .code(problem)
	}
	
	private func _open(_ service: TVFinder.Service) async throws -> CompanionLink {
		_closeLink()
		_attempt += 1
		let attempt = _attempt
		let link = CompanionLink(name: service.id) { [weak self] in
			Task { @MainActor [weak self] in
				// an older connection doesn't matter anymore
				guard let self, self._attempt == attempt else { return }
				self._closedByItself()
			}
		}
		_link = link
		try await link.open()
		try Task.checkCancellation()
		return link
	}
	
	private func _closeLink() {
		_link?.close()
		_link = nil
		_attempt += 1
		_challenge = nil
	}
	
	/// The TV went to sleep, or the code ran out.
	private func _closedByItself() {
		switch stage {
		case .ready, .code: connect()
		default: break
		}
	}
	
	// MARK: Pairing
	
	func enter(_ code: String) {
		guard case .code = stage, let link = _link, let challenge = _challenge else { return }
		stage = .checking
		_start { [self] in
			do {
				let keys = try await link.finishPairing(challenge, code: code, name: Self._name)
				device.remoteKeys = keys
			} catch CompanionLink.Failure.wrongCode {
				// a code is only good for one try
				let service = try await TVFinder.remoteService(of: device)
				try await _askForCode(on: service, problem: CompanionLink.Failure.wrongCode.errorDescription)
				return
			}
			try await _connect()
		}
	}
	
	// MARK: Controlling
	
	func press(_ button: CompanionLink.Button, isDown: Bool) {
		guard stage == .ready else { return }
		_link?.press(button, isDown: isDown)
	}
	
	func tap(_ button: CompanionLink.Button) {
		press(button, isDown: true)
		press(button, isDown: false)
	}
	
	/// - Parameter point: From 0 to 1 in both directions
	func touch(_ point: CGPoint, phase: CompanionLink.TouchPhase) {
		guard stage == .ready else { return }
		_link?.touch(x: point.x * CompanionLink.touchSize, y: point.y * CompanionLink.touchSize, phase: phase)
	}
}
