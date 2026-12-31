//
//  OnDevicePairing.swift
//  Quill
//

import Foundation
import IDeviceSwift
import UIKit
import UserNotifications

/// Pairs this iPhone with Quill without a computer (iOS 27).
///
/// iOS finds Quill on the local network from Settings, Privacy & Security, Developer
/// Mode, and asks for a code. The person is in Settings by then, so the code also
/// arrives as a notification, and Quill stays awake in the background until it's done.
@MainActor
final class OnDevicePairing: NSObject, ObservableObject {
	enum Stage: Equatable {
		case idle
		case starting
		/// Settings can find Quill now
		case waiting
		/// The code to type into Settings
		case code(String)
		case failed(String)
	}
	
	static let shared = OnDevicePairing()
	
	/// What Settings calls Quill
	static let hostName = "Quill"
	
	nonisolated static var isSupported: Bool {
		if #available(iOS 27.0, *) { true } else { false }
	}
	
	@Published private(set) var stage: Stage = .idle
	@Published private(set) var isPaired = false
	
	private static let _codeNotificationID = "Quill.onDevicePairing"
	private static let _doneNotificationID = "Quill.onDevicePaired"
	private static let _timeLimit: UInt64 = 300
	
	private var _host: PairingHost?
	private var _service: NetService?
	private var _limit: Task<Void, Never>?
	
	var isRunning: Bool {
		switch stage {
		case .starting, .waiting, .code: true
		case .idle, .failed: false
		}
	}
	
	private override init() {
		super.init()
		refresh()
	}
	
	func refresh() {
		isPaired = FileManager.default.fileExists(atPath: HeartbeatManager.onDevicePairingFile.path)
	}
	
	// MARK: Pairing
	
	func start() {
		guard Self.isSupported, !isRunning else { return }
		stage = .starting
		
		let host = PairingHost()
		_host = host
		
		Task { @MainActor in
			// without this the code can only be read by coming back to Quill
			_ = await ExpiryReminders.requestPermission()
			guard self._host === host else { return }
			
			#if !targetEnvironment(macCatalyst)
			BackgroundAudioManager.shared.start()
			#endif
			self._limit = Task { @MainActor [weak self] in
				try? await Task.sleep(nanoseconds: Self._timeLimit * 1_000_000_000)
				guard !Task.isCancelled, let self, self._host === host else { return }
				self._end(.failed(.localized("Pairing took too long, so Quill stopped waiting.")))
				host.cancel()
			}
			
			// this waits for minutes, so it gets a thread of its own
			let thread = Thread {
				let result = Result {
					try host.run(
						name: Self.hostName,
						saveTo: HeartbeatManager.onDevicePairingFile,
						onReady: { port, identifier, txt in
							Task { @MainActor in
								self._announce(port: port, identifier: identifier, txt: txt, for: host)
							}
						},
						onPin: { code in
							Task { @MainActor in
								self._show(code, for: host)
							}
						}
					)
				}
				Task { @MainActor in
					self._finished(result, for: host)
				}
			}
			thread.name = "Quill Pairing"
			thread.qualityOfService = .userInitiated
			thread.start()
		}
	}
	
	func cancel() {
		guard isRunning else { return }
		let host = _host
		_end(.idle)
		host?.cancel()
	}
	
	/// Forgets the pairing. iOS keeps its own side until it's removed in Settings.
	func removePairing() {
		cancel()
		try? FileManager.default.removeItem(at: HeartbeatManager.onDevicePairingFile)
		refresh()
		QuillReadiness.shared.refresh()
	}
	
	// MARK: Steps
	
	private func _announce(port: UInt16, identifier: String, txt: [String: String], for host: PairingHost) {
		guard _host === host else { return }
		let service = NetService(
			domain: "local.",
			type: PairingHost.serviceType,
			name: identifier,
			port: Int32(port)
		)
		service.setTXTRecord(NetService.data(fromTXTRecord: txt.mapValues { Data($0.utf8) }))
		service.delegate = self
		_service = service
		service.publish()
	}
	
	private func _show(_ code: String, for host: PairingHost) {
		guard _host === host else { return }
		stage = .code(code)
		_notify(
			id: Self._codeNotificationID,
			title: .localized("Pairing Code: %@", arguments: code),
			body: .localized("Enter this code in Settings to pair this iPhone with Quill.")
		)
	}
	
	private func _finished(_ result: Result<Void, Error>, for host: PairingHost) {
		// already cancelled or out of time
		guard _host === host else { return }
		
		switch result {
		case .success:
			_end(.idle)
			refresh()
			QuillReadiness.shared.refresh()
			if UIApplication.shared.applicationState != .active {
				_notify(
					id: Self._doneNotificationID,
					title: .localized("iPhone Paired"),
					body: .localized("You can go back to Quill now.")
				)
			}
		case .failure(let error):
			if let error = error as? PairingHost.PairingError, case .cancelled = error {
				_end(.idle)
				return
			}
			_end(.failed(.localized("Pairing didn't finish. Check the code and try again. (%@)", arguments: error.localizedDescription)))
		}
	}
	
	private func _end(_ stage: Stage) {
		self.stage = stage
		_host = nil
		_limit?.cancel()
		_limit = nil
		_service?.delegate = nil
		_service?.stop()
		_service = nil
		UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self._codeNotificationID])
		#if !targetEnvironment(macCatalyst)
		// an install or download may still need it
		if AppActivityCenter.shared.activities.allSatisfy(\.isSettled) {
			BackgroundAudioManager.shared.stop()
		}
		#endif
	}
	
	private func _notify(id: String, title: String, body: String) {
		let content = UNMutableNotificationContent()
		content.title = title
		content.body = body
		content.sound = .default
		UNUserNotificationCenter.current().add(UNNotificationRequest(
			identifier: id,
			content: content,
			trigger: nil
		))
	}
}

// MARK: - Bonjour

extension OnDevicePairing: NetServiceDelegate {
	nonisolated func netServiceDidPublish(_ sender: NetService) {
		Task { @MainActor in
			if self.stage == .starting {
				self.stage = .waiting
			}
		}
	}
	
	nonisolated func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
		let code = errorDict[NetService.errorCode]?.intValue ?? 0
		Task { @MainActor in
			guard self.isRunning else { return }
			let host = self._host
			self._end(.failed(.localized("Quill couldn't be found on your network. Join Wi-Fi, and allow Local Network for Quill in Settings. (%@)", arguments: "\(code)")))
			host?.cancel()
		}
	}
}
