//
//  LocalHTTPSCheck.swift
//  Quill
//
//  Adapted from Leaf (https://github.com/JackTYM/Leaf), GPL-3.0.
//

import Foundation
import NIOSSL
import Vapor

/// Starts the Fully Local server, connects to it over HTTPS and reports what happened.
@MainActor
enum LocalHTTPSCheck {
	static func run() async -> String {
		var lines: [String] = []
		
		for (name, ext) in [("server", "crt"), ("server", "pem"), ("commonName", "txt")] {
			guard let url = ServerInstaller.getUrl(name, ext: ext) else {
				lines.append("\(name).\(ext): missing")
				continue
			}
			let isCustom = url.path.hasPrefix(URL.documentsDirectory.path)
			lines.append("\(name).\(ext): \(isCustom ? "from Files" : "built in")")
		}
		
		guard let host = ServerInstaller.readCommonName(), !host.isEmpty else {
			lines.append("FAILED: couldn't read the address.")
			return lines.joined(separator: "\n")
		}
		lines.append("Address: \(host)")
		
		if
			let url = ServerInstaller.getUrl("server", ext: "crt"),
			let certificate = try? NIOSSLCertificate.fromPEMFile(url.path).first
		{
			let end = Date(timeIntervalSince1970: Double(certificate.notValidAfter))
			lines.append("Expires: \(end.formatted(date: .abbreviated, time: .omitted))")
		}
		
		lines.append(await _probe(host: host))
		return lines.joined(separator: "\n")
	}
	
	private static func _probe(host: String) async -> String {
		let port = Int.random(in: 4000...8000)
		var endpoint = URLComponents()
		endpoint.scheme = "https"
		endpoint.host = host
		endpoint.port = port
		endpoint.path = "/health"
		
		guard let url = endpoint.url else {
			return "FAILED: the address isn't valid."
		}
		
		let app: Application
		do {
			guard let tls = try ServerInstaller.tls() else {
				return "FAILED: certificate files are missing."
			}
			app = try await Application.make(ServerInstaller.env)
			app.http.server.configuration.tlsConfiguration = tls
		} catch {
			return "FAILED: couldn't load the certificate or key.\n\(error)"
		}
		
		let token = UUID().uuidString
		app.get("health") { _ in token }
		
		let result: String
		do {
			try await app.server.start(address: .hostname("0.0.0.0", port: port))
			result = await _request(url, expected: token)
			await app.server.shutdown()
		} catch {
			result = "FAILED: the secure server didn't start.\n\(error)"
		}
		
		try? await app.asyncShutdown()
		return result
	}
	
	private static func _request(_ url: URL, expected: String) async -> String {
		let delegate = TrustRecorder()
		let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
		defer { session.invalidateAndCancel() }
		
		do {
			let (body, _) = try await session.data(for: URLRequest(url: url, timeoutInterval: 8))
			guard body == Data(expected.utf8) else {
				return "FAILED: something else answered at this address."
			}
			return "PASSED: the server works and iOS trusts the certificate."
		} catch {
			let nsError = error as NSError
			return "Server started.\nTrust: \(delegate.summary)\nFAILED: \(nsError.localizedDescription) (\(nsError.domain) \(nsError.code))"
		}
	}
}

/// Notes why iOS did or didn't trust the certificate, without changing the outcome.
private final class TrustRecorder: NSObject, URLSessionDelegate, @unchecked Sendable {
	private let _lock = NSLock()
	private var _summary = "not checked, no secure connection was made"
	
	var summary: String {
		_lock.lock()
		defer { _lock.unlock() }
		return _summary
	}
	
	func urlSession(
		_ session: URLSession,
		didReceive challenge: URLAuthenticationChallenge,
		completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
	) {
		if let trust = challenge.protectionSpace.serverTrust {
			var error: CFError?
			let trusted = SecTrustEvaluateWithError(trust, &error)
			let reason = error.map { ($0 as Error).localizedDescription } ?? "unknown reason"
			_lock.lock()
			_summary = trusted ? "trusted" : "not trusted, \(reason)"
			_lock.unlock()
		}
		completionHandler(.performDefaultHandling, nil)
	}
}
