//
//  LocalVPN.swift
//  Kwill
//

import Foundation
import IDeviceSwift
import UIKit

/// Whichever VPN leads back to this device. That's Kwill's own, or an app like LocalDevVPN.
@MainActor
enum LocalVPN {
	/// The README explains all of this at length
	static let helpURL = "https://github.com/pawlojr-source/kwill#on-device-and-vpns"
	
	private static let _appLink = "localdevvpn://enable?scheme=kwill"
	
	/// Whether LocalDevVPN is installed
	static var hasApp: Bool {
		URL(string: _appLink).map { UIApplication.shared.canOpenURL($0) } ?? false
	}
	
	static func openApp() {
		UIApplication.open(_appLink)
	}
	
	enum Check {
		case works
		/// Nothing leads back to this device without Wi-Fi
		case noWiFi
		/// A VPN is on, but it leads somewhere else
		case wrongKind
		case off
		
		var message: String {
			switch self {
			case .works: .localized("Your VPN works with Kwill.")
			case .noWiFi: .localized("Connect to Wi-Fi, then check again.")
			case .wrongKind: .localized("The VPN that's on isn't a local VPN, so Kwill can't use it.")
			case .off: .localized("No local VPN is on.")
			}
		}
	}
	
	/// Takes up to two seconds.
	static func check() async -> Check {
		if await Task.detached(operation: { HeartbeatManager.shared.isTunnelReachable() }).value { return .works }
		guard WiFiStatus.shared.isConnected else { return .noWiFi }
		return isAnyOn ? .wrongKind : .off
	}
	
	/// Whether any VPN app is connected. iOS has tunnels of its own, but those don't get
	/// an address like the ones VPN apps use.
	nonisolated static var isAnyOn: Bool {
		var first: UnsafeMutablePointer<ifaddrs>?
		guard getifaddrs(&first) == 0 else { return false }
		defer { freeifaddrs(first) }
		
		var next = first
		while let current = next {
			next = current.pointee.ifa_next
			if
				let address = current.pointee.ifa_addr,
				address.pointee.sa_family == UInt8(AF_INET),
				String(cString: current.pointee.ifa_name).hasPrefix("utun")
			{
				return true
			}
		}
		return false
	}
}
