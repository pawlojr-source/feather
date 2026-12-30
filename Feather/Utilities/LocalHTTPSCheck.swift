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
/// The server stays up for two minutes so the address can be tried in Safari.
@MainActor
enum LocalHTTPSCheck {
	struct Report {
		let text: String
		let address: String?
		let logURL: URL?
	}
	
	private final class Running {
		let app: Application
		let front: LocalTLSServer
		
		init(app: Application, front: LocalTLSServer) {
			self.app = app
			self.front = front
		}
	}
	
	private static var _running: Running?
	
	static func run() async -> Report {
		await _stop()
		
		let log = InstallLog()
		let details = ServerInstaller.certificateDetails()
		log.begin(title: "Test Connection", isSecure: true, details: details)
		
		guard let host = ServerInstaller.readCommonName(), !host.isEmpty else {
			return _failed(ServerInstaller.noCertificate, details, log)
		}
		
		let port = Int.random(in: 4000...8000)
		let backendPort = Int.random(in: 20000...40000)
		
		guard let url = URL(string: "https://\(host):\(port)/health") else {
			return _failed("the address isn't valid.", details, log)
		}
		
		let app: Application
		let front: LocalTLSServer
		do {
			guard let tls = try ServerInstaller.tls() else {
				return _failed(ServerInstaller.noCertificate, details, log)
			}
			front = LocalTLSServer(port: port, backendPort: backendPort, tls: tls, log: log)
			app = try await Application.make(ServerInstaller.env)
		} catch {
			return _failed("couldn't load the certificate or key.\n\(error)", details, log)
		}
		
		let token = UUID().uuidString
		app.get("health") { _ in token }
		app.get("install") { req -> String in
			log.note("Test page opened by \(req.headers.first(name: .userAgent) ?? "unknown")")
			return "Quill is reachable and the certificate is trusted here."
		}
		
		do {
			try await app.server.start(address: .hostname("127.0.0.1", port: backendPort))
			try front.start()
		} catch {
			front.stop()
			await app.server.shutdown()
			try? await app.asyncShutdown()
			return _failed("the secure server didn't start.\n\(error)", details, log)
		}
		
		let running = Running(app: app, front: front)
		_running = running
		#if !targetEnvironment(macCatalyst)
		BackgroundAudioManager.shared.start()
		#endif
		
		let result = await _request(url, expected: token)
		log.note(result)
		log.conclude(result)
		
		Task { @MainActor in
			try? await Task.sleep(nanoseconds: 120_000_000_000)
			if _running === running {
				await _stop()
			}
		}
		
		return Report(
			text: (details + ["", result]).joined(separator: "\n"),
			address: "https://\(host):\(port)/install",
			logURL: log.fileURL
		)
	}
	
	private static func _stop() async {
		guard let running = _running else { return }
		_running = nil
		#if !targetEnvironment(macCatalyst)
		BackgroundAudioManager.shared.stop()
		#endif
		running.front.stop()
		await running.app.server.shutdown()
		try? await running.app.asyncShutdown()
	}
	
	private static func _failed(_ reason: String, _ details: [String], _ log: InstallLog) -> Report {
		log.startupFailed(reason)
		return Report(
			text: (details + ["", "FAILED: \(reason)"]).joined(separator: "\n"),
			address: nil,
			logURL: log.fileURL
		)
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
			return "PASSED: the server works and Quill trusts the certificate."
		} catch {
			let nsError = error as NSError
			return "FAILED: \(nsError.localizedDescription) (\(nsError.domain) \(nsError.code))\nTrust: \(delegate.summary)"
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
