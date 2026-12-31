//
//  DeviceConnectionError.swift
//  Quill
//

import Foundation

/// Why Quill couldn't reach the part of iOS that installs apps.
public enum DeviceConnectionError: LocalizedError {
	case vpnUnreachable
	case pairingMissing
	case pairingUnreadable
	case refused(String)
	
	public var errorDescription: String? {
		switch self {
		case .vpnUnreachable:
			"Quill can't reach this iPhone through a VPN. Turn on your local VPN app and try again."
		case .pairingMissing:
			"This iPhone isn't paired with Quill yet. Finish setup in Settings, Installation."
		case .pairingUnreadable:
			"Quill can't read the pairing for this iPhone. Pair again, or import a new remote pairing file, in Settings, Installation."
		case .refused(let message):
			"iOS didn't accept the connection. If it keeps happening, pair again in Settings, Installation. (\(message))"
		}
	}
}
