//
//  WiFiStatus.swift
//  Kwill
//

import Combine
import Foundation
import IDeviceSwift
import Network
import UIKit

/// iOS only answers On-Device and iDevice installs while it's on Wi-Fi, even though
/// nothing leaves the device. Signing works anywhere.
@MainActor
final class WiFiStatus: ObservableObject {
	static let shared = WiFiStatus()
	
	@Published private(set) var isConnected: Bool
	/// The chosen install method needs Wi-Fi and there is none
	@Published private(set) var blocksInstalls = false
	
	private let _monitor = NWPathMonitor(requiredInterfaceType: .wifi)
	private var _isPathUp = false
	private var _disconnecting: Task<Void, Never>?
	private var _settings: AnyCancellable?
	
	private init() {
		// right from the start, so the banner doesn't flash while the monitor warms up
		isConnected = ServerInstaller.isOnWiFi
		_refresh()
		
		_monitor.pathUpdateHandler = { path in
			let isUp = path.status == .satisfied
			Task { @MainActor in
				WiFiStatus.shared._isPathUp = isUp
				WiFiStatus.shared._check()
			}
		}
		_monitor.start(queue: DispatchQueue(label: "kwill.wifi"))
		
		// the install method can change in several places
		_settings = NotificationCenter.default
			.publisher(for: UserDefaults.didChangeNotification)
			.receive(on: DispatchQueue.main)
			.sink { _ in
				Task { @MainActor in
					WiFiStatus.shared._refresh()
				}
			}
		
		// The monitor sometimes misses Wi-Fi coming back while cellular is on, which would
		// leave the install buttons off for good. Looking for the address is quick.
		Task { @MainActor [weak self] in
			while let self {
				if !self.isConnected, UIApplication.shared.applicationState == .active {
					self._check()
				}
				try? await Task.sleep(nanoseconds: 3_000_000_000)
			}
		}
	}
	
	/// Connecting counts right away. Disconnecting has to last a moment, because joining
	/// a network can look like that for a second.
	private func _check() {
		guard !(_isPathUp || ServerInstaller.isOnWiFi) else {
			_disconnecting?.cancel()
			_disconnecting = nil
			_update(true)
			return
		}
		guard isConnected, _disconnecting == nil else { return }
		_disconnecting = Task { @MainActor in
			try? await Task.sleep(nanoseconds: 1_500_000_000)
			guard !Task.isCancelled else { return }
			self._disconnecting = nil
			guard !(self._isPathUp || ServerInstaller.isOnWiFi) else { return }
			self._update(false)
		}
	}
	
	private func _update(_ isConnected: Bool) {
		if self.isConnected != isConnected {
			self.isConnected = isConnected
		}
		_refresh()
	}
	
	private func _refresh() {
		let blocks = !isConnected && UserDefaults.standard.integer(forKey: "Feather.installationMethod") != 0
		if blocksInstalls != blocks {
			blocksInstalls = blocks
		}
	}
	
	/// The chosen method, for a sentence
	var methodName: String {
		UserDefaults.standard.integer(forKey: "Feather.installationMethod") == HeartbeatManager.onDeviceMethod
			? .localized("On-Device")
			: .localized("iDevice")
	}
}
