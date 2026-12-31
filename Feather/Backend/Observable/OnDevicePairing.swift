//
//  OnDevicePairing.swift
//  Kwill
//

import Foundation
import IDeviceSwift
import UIKit
import UserNotifications

/// Pairs this iPhone with Kwill without a computer (iOS 27).
///
/// iOS finds Kwill on the local network from Settings, Privacy & Security, Developer
/// Mode, and asks for a code. The person is in Settings by then, so Kwill picks the
/// code first, shows it before they leave and sends it along as a notification. It also
/// has to stay awake in the background, or iOS gets no answer.
@MainActor
final class OnDevicePairing: NSObject, ObservableObject {
	enum Stage: Equatable {
		case idle
		case starting
		/// Settings can find Kwill now, and this is the code to type there
		case waiting(code: String)
		case failed(String)
	}
	
	static let shared = OnDevicePairing()
	
	/// What Settings calls Kwill
	nonisolated static let hostName = "Kwill"
	
	nonisolated static var isSupported: Bool {
		if #available(iOS 27.0, *) { true } else { false }
	}
	
	@Published private(set) var stage: Stage = .idle
	@Published private(set) var isPaired = false
	
	private static let _codeNotificationID = "Kwill.onDevicePairing"
	private static let _doneNotificationID = "Kwill.onDevicePaired"
	private static let _timeLimit: UInt64 = 300
	
	private var _host: PairingHost?
	private var _service: NetService?
	private var _limit: Task<Void, Never>?
	private var _observers: [NSObjectProtocol] = []
	private var _backgroundTask: UIBackgroundTaskIdentifier = .invalid
	private var _code = ""
	
	/// What happened last, for when pairing doesn't get any further
	@Published private(set) var note: String?
	
	var isRunning: Bool {
		switch stage {
		case .starting, .waiting: true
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
		note = nil
		let code = PairingHost.makeCode()
		_code = code
		
		let host = PairingHost()
		_host = host
		
		Task { @MainActor in
			// the code is on screen already; this puts it within reach in Settings too
			_ = await ExpiryReminders.requestPermission()
			guard self._host === host else { return }
			
			#if !targetEnvironment(macCatalyst)
			BackgroundAudioManager.shared.isHeld = true
			BackgroundAudioManager.shared.start()
			#endif
			self._followBackground()
			self._limit = Task { @MainActor [weak self] in
				try? await Task.sleep(nanoseconds: Self._timeLimit * 1_000_000_000)
				guard !Task.isCancelled, let self, self._host === host else { return }
				self._end(.failed(.localized("Pairing took too long, so Kwill stopped waiting.")))
				host.cancel()
			}
			
			// this waits for minutes, so it gets a thread of its own
			let thread = Thread {
				let result = Result {
					try host.run(
						name: Self.hostName,
						code: code,
						saveTo: HeartbeatManager.onDevicePairingFile,
						onReady: { port, identifier, txt in
							Task { @MainActor in
								self._announce(port: port, identifier: identifier, txt: txt, for: host)
							}
						},
						onEvent: { event in
							Task { @MainActor in
								self._heard(event, for: host)
							}
						}
					)
				}
				Task { @MainActor in
					self._finished(result, for: host)
				}
			}
			thread.name = "Kwill Pairing"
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
		KwillReadiness.shared.refresh()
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
	
	private func _heard(_ event: PairingHost.Event, for host: PairingHost) {
		guard _host === host else { return }
		switch event {
		case .connected:
			note = .localized("Your iPhone found Kwill.")
		case .wantsCode:
			note = .localized("Your iPhone is waiting for the code.")
		case .attemptEnded(let reason):
			note = .localized("That try didn't finish. Tap the option in Settings again. (%@)", arguments: reason)
		}
	}
	
	/// Kwill has to answer while Settings is open. The silent audio normally does it; the
	/// background task covers the first half minute in case iOS ignores that.
	private func _followBackground() {
		let center = NotificationCenter.default
		_observers = [
			center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
				MainActor.assumeIsolated { self?._enteredBackground() }
			},
			center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
				MainActor.assumeIsolated { self?._endBackgroundTask() }
			}
		]
	}
	
	private func _enteredBackground() {
		guard isRunning else { return }
		#if !targetEnvironment(macCatalyst)
		// a call or Siri may have stopped it since
		BackgroundAudioManager.shared.start()
		if !BackgroundAudioManager.shared.isPlaying {
			note = .localized("iOS may pause Kwill while Settings is open, so be quick.")
		}
		#endif
		if _backgroundTask == .invalid {
			_backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Kwill Pairing") { [weak self] in
				MainActor.assumeIsolated { self?._endBackgroundTask() }
			}
		}
		_notify(
			id: Self._codeNotificationID,
			title: .localized("Pairing Code: %@", arguments: _code),
			body: .localized("Enter this code in Settings to pair this iPhone with Kwill.")
		)
	}
	
	private func _endBackgroundTask() {
		guard _backgroundTask != .invalid else { return }
		UIApplication.shared.endBackgroundTask(_backgroundTask)
		_backgroundTask = .invalid
	}
	
	private func _finished(_ result: Result<Void, Error>, for host: PairingHost) {
		// already cancelled or out of time
		guard _host === host else { return }
		
		switch result {
		case .success:
			_end(.idle)
			refresh()
			KwillReadiness.shared.refresh()
			if UIApplication.shared.applicationState != .active {
				_notify(
					id: Self._doneNotificationID,
					title: .localized("iPhone Paired"),
					body: .localized("You can go back to Kwill now.")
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
		_observers.forEach { NotificationCenter.default.removeObserver($0) }
		_observers = []
		UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self._codeNotificationID])
		#if !targetEnvironment(macCatalyst)
		BackgroundAudioManager.shared.isHeld = false
		// an install or download may still need it
		if AppActivityCenter.shared.activities.allSatisfy(\.isSettled) {
			BackgroundAudioManager.shared.stop()
		}
		#endif
		_endBackgroundTask()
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
				self.stage = .waiting(code: self._code)
			}
		}
	}
	
	nonisolated func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
		let code = errorDict[NetService.errorCode]?.intValue ?? 0
		Task { @MainActor in
			guard self.isRunning else { return }
			let host = self._host
			self._end(.failed(.localized("Kwill couldn't be found on your network. Join Wi-Fi, and allow Local Network for Kwill in Settings. (%@)", arguments: "\(code)")))
			host?.cancel()
		}
	}
}
