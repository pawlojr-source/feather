//
//  Server+TLS.swift
//  feather
//
//  Created by samara on 22.08.2024.
//  Copyright © 2024 Lakr Aream. All Rights Reserved.
//  ORIGINALLY LICENSED UNDER GPL-3.0, MODIFIED FOR USE FOR FEATHER
//

import Foundation
import NIOSSL
import NIOTLS
import Vapor
import SystemConfiguration.CaptiveNetwork

// MARK: - Class extension: TLS/Setup
extension ServerInstaller {
	// MARK: Setup
	static let env: Environment = {
		var env = try! Environment.detect()
		try! LoggingSystem.bootstrap(from: &env)
		return env
	}()
	
	func setupApp(port: Int) throws -> Application {
		let app = Application(Self.env)
		app.threadPool = .init(numberOfThreads: 1)
		
		app.http.server.configuration.tcpNoDelay = true
		if getServerMethod() == 1 {
			// nothing outside this device can reach it on localhost
			app.http.server.configuration.address = .hostname(usesWiFiAddress() ? "0.0.0.0" : "127.0.0.1", port: port)
		} else {
			// only LocalTLSServer talks to this one
			app.http.server.configuration.address = .hostname("127.0.0.1", port: backendPort)
		}
		app.routes.defaultMaxBodySize = "128mb"
		app.routes.caseInsensitive = false
		
		return app
	}
	
	// MARK: Files/IP
	func sni() -> String {
		let localhost = "127.0.0.1"
		
		if getServerMethod() == 1 {
			// Localhost works with and without Wi-Fi. A cellular address is never used, because
			// it looks like it's out on the internet and iCloud Private Relay warns about it.
			guard usesWiFiAddress(), Self.isOnWiFi else { return localhost }
			return Self.getLocalAddress(on: "en0") ?? localhost
		} else {
			return Self.readCommonName() ?? localhost
		}
	}
	
	static func tls() throws -> TLSConfiguration? {
		guard
			let crt = Self.getUrl("server", ext: "crt"),
			let pem = Self.getUrl("server", ext: "pem")
		else {
			return nil
		}
		
		return try TLSConfiguration.makeServerConfiguration(
			certificateChain: NIOSSLCertificate.fromPEMFile(crt.path).map {
				NIOSSLCertificateSource.certificate($0)
			},
			privateKey: .privateKey(
				try NIOSSLPrivateKey(file: pem.path, format: .pem)
			)
		)
	}
	
	static func readCommonName() -> String? {
		LocalCertificate.address
	}

}

extension ServerInstaller {
	static let noCertificate = "Fully Local isn't set up yet. Go to Settings, Installation and tap Generate Certificate."
	
	/// Describes the files in use, without any key material
	static func certificateDetails() -> [String] {
		guard let url = getUrl("server", ext: "crt") else {
			return ["Certificate: none"]
		}
		
		var lines = [
			"Certificate: \(LocalCertificate.isCustom ? "from Files" : "made on this device")",
			"Address: \(readCommonName() ?? "unreadable")"
		]
		if let certificate = try? NIOSSLCertificate.fromPEMFile(url.path).first {
			let end = Date(timeIntervalSince1970: Double(certificate.notValidAfter))
			lines.append("Expires: \(end.formatted(date: .abbreviated, time: .omitted))")
		}
		return lines
	}
	
	static func getUrl(_ name: String, ext: String) -> URL? {
		LocalCertificate.url(for: "\(name).\(ext)")
	}
	
	static func getLocalAddress(on interface: String) -> String? {
		_localAddresses().last { $0.interface == interface }?.address
	}
	
	/// Whether Wi-Fi is connected, even if it isn't what the internet goes through
	static var isOnWiFi: Bool {
		_localAddresses().contains { $0.interface == "en0" }
	}
	
	static func isThisDevice(_ address: String) -> Bool {
		address.hasPrefix("127.") || _localAddresses().contains { $0.address == address }
	}
	
	/// Every IPv4 address this device has right now
	private static func _localAddresses() -> [(interface: String, address: String)] {
		var first: UnsafeMutablePointer<ifaddrs>?
		guard getifaddrs(&first) == 0 else { return [] }
		defer { freeifaddrs(first) }
		
		var found: [(interface: String, address: String)] = []
		var next = first
		while let current = next {
			next = current.pointee.ifa_next
			// some interfaces have no address
			guard
				let address = current.pointee.ifa_addr,
				address.pointee.sa_family == UInt8(AF_INET)
			else {
				continue
			}
			var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
			guard getnameinfo(
				address, socklen_t(address.pointee.sa_len),
				&host, socklen_t(host.count),
				nil, 0, NI_NUMERICHOST
			) == 0 else {
				continue
			}
			found.append((String(cString: current.pointee.ifa_name), String(cString: host)))
		}
		return found
	}
}
