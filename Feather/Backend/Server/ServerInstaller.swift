//
//  Server.swift
//  feather
//
//  Created by samara on 22.08.2024.
//  Copyright © 2024 Lakr Aream. All Rights Reserved.
//  ORIGINALLY LICENSED UNDER GPL-3.0, MODIFIED FOR USE FOR FEATHER
//

import Foundation
import Vapor
import NIOSSL
import NIOTLS
import SwiftUI
import IDeviceSwift

// MARK: - Class
class ServerInstaller: Identifiable, ObservableObject {
	let id = UUID()
	let port = Int.random(in: 4000...8000)
	let backendPort = Int.random(in: 20000...40000)
	let log = InstallLog()
	private var _needsShutdown = false
	private var _front: LocalTLSServer?
	
	var packageUrl: URL?
	var app: AppInfoPresentable
	@ObservedObject var viewModel: InstallerStatusViewModel
	private var _server: Application?

	init(app: AppInfoPresentable, viewModel: InstallerStatusViewModel) throws {
		self.app = app
		self.viewModel = viewModel
		try _setup()
		try _configureRoutes()
		try _server?.server.start()
		_needsShutdown = true
		_startSecureServer()
	}
	
	deinit {
		_shutdownServer()
	}
	
	private func _setup() throws {
		do {
			self._server = try setupApp(port: port)
		} catch {
			log.startupFailed("\(error)")
		}
	}
	
	/// Fully Local needs HTTPS, which is handled in front of the plain server
	private func _startSecureServer() {
		guard getServerMethod() != 1 else { return }
		do {
			guard let tls = try Self.tls() else {
				log.startupFailed("certificate files are missing")
				return
			}
			let front = LocalTLSServer(port: port, backendPort: backendPort, tls: tls, log: log)
			_front = front
			try front.start()
		} catch {
			log.startupFailed("\(error)")
		}
	}
	
	/// Starts saving the log for this install
	func beginLog() {
		let isSecure = getServerMethod() != 1
		var details = [
			"App: \(app.name ?? "?") \(app.version ?? "?") (\(app.identifier ?? "?"))",
			"Server type: \(isSecure ? "Fully Local" : "Semi Local")",
			"App description: \(isSecure ? plistEndpoint.absoluteString : "api.palera.in")",
			"App download: \(payloadEndpoint.absoluteString)"
		]
		if isSecure {
			details += Self.certificateDetails()
		}
		log.begin(title: "Install", isSecure: isSecure, details: details)
		log.note("Handing over to iOS")
	}
		
	private func _configureRoutes() throws {
		_server?.get("*") { [weak self] req in
			guard let self else { return Response(status: .badGateway) }
			let agent = req.headers.first(name: .userAgent) ?? "unknown"
			switch req.url.path {
			case plistEndpoint.path:
				self.log.manifestRequested(by: agent)
				self._updateStatus(.sendingManifest)
				return Response(status: .ok, version: req.version, headers: [
					"Content-Type": "text/xml",
				], body: .init(data: installManifestData))
			case displayImageSmallEndpoint.path:
				return Response(status: .ok, version: req.version, headers: [
					"Content-Type": "image/png",
				], body: .init(data: displayImageSmallData))
			case displayImageLargeEndpoint.path:
				return Response(status: .ok, version: req.version, headers: [
					"Content-Type": "image/png",
				], body: .init(data: displayImageLargeData))
			case payloadEndpoint.path:
				guard let packageUrl = packageUrl else {
					return Response(status: .notFound)
				}
				
				self.log.payloadRequested(by: agent)
				self._updateStatus(.sendingPayload)
				
				return req.fileio.streamFile(
					at: packageUrl.path
				) { result in
					switch result {
					case .success:
						self.log.payloadDelivered()
						self._updateStatus(.installing)
					case .failure(let error):
						self.log.note("App download failed, \(error)")
						self._updateStatus(.broken(error))
					}

				}
			case "/install":
				self.log.note("Install page opened by \(agent)")
				var headers = HTTPHeaders()
				headers.add(name: .contentType, value: "text/html")
				return Response(status: .ok, headers: headers, body: .init(string: self.html))
			default:
				return Response(status: .notFound)
			}
		}
	}
	
	private func _shutdownServer() {
		guard _needsShutdown else { return }
		
		_needsShutdown = false
		_front?.stop()
		_server?.server.shutdown()
		_server?.shutdown()
	}
	
	private func _updateStatus(_ newStatus: InstallerStatusViewModel.InstallerStatus) {
		DispatchQueue.main.async {
			self.viewModel.status = newStatus
		}
	}
		
	func getServerMethod() -> Int {
		UserDefaults.standard.integer(forKey: "Feather.serverMethod")
	}
	
	func getIPFix() -> Bool {
		UserDefaults.standard.bool(forKey: "Feather.ipFix")
	}
}
