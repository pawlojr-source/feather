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
			app.http.server.configuration.address = .hostname("0.0.0.0", port: port)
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
			return !self.getIPFix()
				? (Self.getLocalAddress() ?? localhost)
				: localhost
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
		guard let url = Self.getUrl("commonName", ext: "txt") else {
			return nil
		}
		
		return try? String(contentsOf: url, encoding: .utf8)
			.trimmingCharacters(in: .whitespacesAndNewlines)
	}
}

extension ServerInstaller {
	/// 0 is the limited certificate (A), 1 is the plain one (B)
	static var testCertificate: Int {
		UserDefaults.standard.integer(forKey: "Quill.testCertificate")
	}
	
	/// Describes the files in use, without any key material
	static func certificateDetails() -> [String] {
		var lines = ["Certificate: \(testCertificate == 1 ? "B" : "A")"]
		
		for (name, ext) in [("server", "crt"), ("server", "pem"), ("commonName", "txt")] {
			guard let url = getUrl(name, ext: ext) else {
				lines.append("\(name).\(ext): missing")
				continue
			}
			let isCustom = url.path.hasPrefix(URL.documentsDirectory.path)
			lines.append("\(name).\(ext): \(isCustom ? "from Files" : "built in")")
		}
		
		lines.append("Address: \(readCommonName() ?? "unreadable")")
		
		if
			let url = getUrl("server", ext: "crt"),
			let certificate = try? NIOSSLCertificate.fromPEMFile(url.path).first
		{
			let end = Date(timeIntervalSince1970: Double(certificate.notValidAfter))
			lines.append("Expires: \(end.formatted(date: .abbreviated, time: .omitted))")
		}
		return lines
	}
	
	static func getUrl(_ name: String, ext: String) -> URL? {
		let fileManager = FileManager.default
		
		let documentsURL = URL.documentsDirectory.appendingPathComponent("\(name).\(ext)")
		let bundledName = (name == "server" && testCertificate == 1) ? "serverB" : name
		let bundlesURL = Bundle.main.url(forResource: bundledName, withExtension: ext)
		
		if fileManager.fileExists(atPath: documentsURL.path) {
			return documentsURL
		}
		
		if let bundlesURL, fileManager.fileExists(atPath: bundlesURL.path) {
			return bundlesURL
		}
		
		return nil
	}
	
	static func getLocalAddress() -> String? {
		var address: String?
		var ifaddr: UnsafeMutablePointer<ifaddrs>?
		
		if getifaddrs(&ifaddr) == 0 {
			var ptr = ifaddr
			while ptr != nil {
				let interface = ptr!.pointee
				let addrFamily = interface.ifa_addr.pointee.sa_family
				
				if addrFamily == UInt8(AF_INET) {
					
					let name = String(cString: interface.ifa_name)
					if name == "en0" || name == "pdp_ip0" {
						
						var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
						if getnameinfo(interface.ifa_addr, socklen_t(interface.ifa_addr.pointee.sa_len),
						               &hostname, socklen_t(hostname.count),
						               nil, socklen_t(0), NI_NUMERICHOST) == 0 {
							address = String(cString: hostname)
						}
						
					}
				}
				ptr = ptr!.pointee.ifa_next
			}
			freeifaddrs(ifaddr)
		}
		
		return address
	}
}
