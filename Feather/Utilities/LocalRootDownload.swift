//
//  LocalRootDownload.swift
//  Quill
//

import Foundation
import Vapor

/// Hands the root certificate to Safari, the only app iOS lets download a profile.
/// Only the public certificate is served, never a key.
@MainActor
enum LocalRootDownload {
	private static var _app: Application?
	
	static func start() async -> URL? {
		await _stop()
		
		guard let data = try? Data(contentsOf: LocalCertificate.rootURL) else { return nil }
		let port = Int.random(in: 4000...8000)
		
		guard let app = try? await Application.make(ServerInstaller.env) else { return nil }
		app.get("QuillRoot.crt") { _ -> Response in
			Task { @MainActor in
				LocalSetup.shared.didDownload = true
			}
			return Response(
				status: .ok,
				headers: ["Content-Type": "application/x-x509-ca-cert"],
				body: .init(data: data)
			)
		}
		
		do {
			try await app.server.start(address: .hostname("127.0.0.1", port: port))
		} catch {
			try? await app.asyncShutdown()
			return nil
		}
		
		_app = app
		#if !targetEnvironment(macCatalyst)
		BackgroundAudioManager.shared.start()
		#endif
		
		Task { @MainActor in
			try? await Task.sleep(nanoseconds: 120_000_000_000)
			if _app === app {
				await _stop()
			}
		}
		return URL(string: "http://127.0.0.1:\(port)/QuillRoot.crt")
	}
	
	private static func _stop() async {
		guard let app = _app else { return }
		_app = nil
		#if !targetEnvironment(macCatalyst)
		BackgroundAudioManager.shared.stop()
		#endif
		await app.server.shutdown()
		try? await app.asyncShutdown()
	}
}
