//
//  PacketTunnelProvider.swift
//  KwillTunnel
//
//  Based on LocalDevVPN and StosVPN (https://github.com/jkcoxson/LocalDevVPN)
//
//  MIT License
//
//  Copyright (c) 2025 SideStore Team
//
//  Permission is hereby granted, free of charge, to any person obtaining a copy
//  of this software and associated documentation files (the "Software"), to deal
//  in the Software without restriction, including without limitation the rights
//  to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
//  copies of the Software, and to permit persons to whom the Software is
//  furnished to do so, subject to the following conditions:
//
//  The above copyright notice and this permission notice shall be included in all
//  copies or substantial portions of the Software.
//
//  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
//  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
//  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
//  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
//  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
//  OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
//  SOFTWARE.
//

import NetworkExtension

/// Leads one address back to this iPhone, so Kwill can reach the part of iOS that
/// installs apps. Nothing else goes through it, and nothing leaves the device.
final class PacketTunnelProvider: NEPacketTunnelProvider {
	private static let _ownAddress = "10.7.1.1"
	private static let _deviceAddress = "10.7.0.1"
	
	override func startTunnel(
		options: [String: NSObject]?,
		completionHandler: @escaping (Error?) -> Void
	) {
		let addresses = NEIPv4Settings(addresses: [Self._ownAddress], subnetMasks: ["255.255.255.255"])
		addresses.includedRoutes = [
			NEIPv4Route(destinationAddress: Self._deviceAddress, subnetMask: "255.255.255.255")
		]
		addresses.excludedRoutes = [.default()]
		
		let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: Self._deviceAddress)
		settings.ipv4Settings = addresses
		
		setTunnelNetworkSettings(settings) { [weak self] error in
			if error == nil {
				self?._returnPackets()
			}
			completionHandler(error)
		}
	}
	
	override func stopTunnel(
		with reason: NEProviderStopReason,
		completionHandler: @escaping () -> Void
	) {
		completionHandler()
	}
	
	/// Swaps where each packet came from and where it's going, then hands it back.
	/// The checksums stay right, because they only add the two addresses up.
	private func _returnPackets() {
		packetFlow.readPackets { [weak self] packets, protocols in
			guard let self else { return }
			var returned = packets
			for index in returned.indices
			where protocols[index].int32Value == AF_INET && returned[index].count >= 20 {
				returned[index].withUnsafeMutableBytes { bytes in
					for offset in 12..<16 {
						bytes.swapAt(offset, offset + 4)
					}
				}
			}
			self.packetFlow.writePackets(returned, withProtocols: protocols)
			self._returnPackets()
		}
	}
}
