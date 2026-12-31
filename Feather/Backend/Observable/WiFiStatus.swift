//
//  WiFiStatus.swift
//  Kwill
//

import Combine
import Foundation
import IDeviceSwift
import Network

/// iOS only answers On-Device and iDevice installs while it's on Wi-Fi, even though
/// nothing leaves the device. Signing works anywhere.
@MainActor
final class WiFiStatus: ObservableObject {
	static let shared = WiFiStatus()
	
	@Published private(set) var isConnected: Bool
	/// The chosen install method needs Wi-Fi and there is none
	@Published private(set) var blocksInstalls = false
	
	private let _monitor = NWPathMonitor(requiredInterfaceType: .wifi)
	private var _settings: AnyCancellable?
	
	private init() {
		// right from the start, so the banner doesn't flash while the monitor warms up
		isConnected = ServerInstaller.isOnWiFi
		_refresh()
		
		_monitor.pathUpdateHandler = { path in
			let isConnected = path.status == .satisfied
			Task { @MainActor in
				WiFiStatus.shared._update(isConnected)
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
