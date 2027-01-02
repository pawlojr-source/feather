//
//  InstallationAppProxy.swift
//  IDeviceKit
//
//  Created by samara on 8.06.2025.
//

import Foundation
import IDevice

public class InstallationAppProxy: NSObject {
	typealias InstallationProxyClientHandle = OpaquePointer
	
	static public func deleteApp(for id: String) async throws {
		try await Task.detached(priority: .userInitiated) {
			guard FileManager.default.fileExists(atPath: HeartbeatManager.pairingFile()) else {
				throw DeviceConnectionError.pairingMissing
			}
			
			let heartbeat = HeartbeatManager.shared
			var installproxy: InstallationProxyClientHandle?
			defer { installation_proxy_client_free(installproxy) }
			
			if heartbeat.isRsd {
				try heartbeat.ensureRSDTunnel()
				guard let adapter = heartbeat.adapter, let handshake = heartbeat.handshake else {
					throw DeviceConnectionError.vpnUnreachable
				}
				let result = installation_proxy_connect_rsd(adapter, handshake, &installproxy)
				guard result == nil else {
					throw IDeviceSwiftError(result)
				}
			} else {
				guard heartbeat.checkSocketConnection().isConnected, let provider = heartbeat.provider else {
					throw DeviceConnectionError.vpnUnreachable
				}
				let result = installation_proxy_connect(provider, &installproxy)
				guard result == nil else {
					throw IDeviceSwiftError(result)
				}
			}
			
			let result = installation_proxy_uninstall(installproxy, id, nil)
			guard result == nil else {
				throw IDeviceSwiftError(result)
			}
		}.value
	}
}
