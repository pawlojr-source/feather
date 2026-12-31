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
		// Nothing outside this device can reach it on localhost. With Fully Local, only
		// LocalTLSServer talks to it.
		app.http.server.configuration.address = .hostname(
			Self._localhost,
			port: getServerMethod() == 1 ? port : backendPort
		)
		app.routes.defaultMaxBodySize = "128mb"
		app.routes.caseInsensitive = false
		
		return app
	}
	
	// MARK: Files/IP
	func sni() -> String {
		// Semi Local works on localhost with and without Wi-Fi. Any other address needs Wi-Fi,
		// or has iCloud Private Relay warning about it on cellular.
		getServerMethod() == 1 ? Self._localhost : (Self.readCommonName() ?? Self._localhost)
	}
	
	private static let _localhost = "127.0.0.1"
	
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
	
	/// Whether Wi-Fi is connected, even if it isn't what the internet goes through
	static var isOnWiFi: Bool {
		var first: UnsafeMutablePointer<ifaddrs>?
		guard getifaddrs(&first) == 0 else { return false }
		defer { freeifaddrs(first) }
		
		var next = first
		while let current = next {
			next = current.pointee.ifa_next
			// some interfaces have no address
			if
				let address = current.pointee.ifa_addr,
				address.pointee.sa_family == UInt8(AF_INET),
				String(cString: current.pointee.ifa_name) == "en0"
			{
				return true
			}
		}
		return false
	}
}
