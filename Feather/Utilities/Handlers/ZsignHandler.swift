//
//  ZsignHandler.swift
//  Feather
//
//  Created by samara on 17.04.2025.
//

import Foundation
import ZsignSwift
import UIKit

final class ZsignHandler {
	var hadError: Error?
	/// Profiles for extensions, by their path in the app
	var nestedProvisions: [String: String] = [:]
	
	private var _appUrl: URL
	private var _options: Options
	private var _certificate: CertificatePair?
	
	init(
		appUrl: URL,
		options: Options = OptionsManager.shared.options,
		cert: CertificatePair? = nil
	) {
		self._appUrl = appUrl
		self._options = options
		self._certificate = cert
	}
	
	func disinject() async throws {
		guard !_options.disInjectionFiles.isEmpty else {
			return
		}
		
		let bundle = Bundle(url: _appUrl)
		let execPath = _appUrl.appendingPathComponent(bundle?.exec ?? "").relativePath
		
		if !Zsign.removeDylibs(appExecutable: execPath, using: _options.disInjectionFiles) {
			throw SigningFileHandlerError.disinjectFailed
		}
	}
	
	func sign() async throws {
		guard let cert = _certificate else {
			throw SigningFileHandlerError.missingCertificate
		}
		// the database may only be used on the main thread
		let files = await MainActor.run {
			(
				provision: Storage.shared.getFile(.provision, from: cert)?.path,
				p12: Storage.shared.getFile(.certificate, from: cert)?.path,
				password: cert.password ?? ""
			)
		}
		guard
			let provisionPath = files.provision,
			let p12Path = files.p12
		else {
			throw SigningFileHandlerError.signFailed
		}

		hadError = nil
		let succeeded = Zsign.sign(
			appPath: _appUrl.relativePath,
			provisionPath: provisionPath,
			p12Path: p12Path,
			p12Password: files.password,
			entitlementsPath: _options.appEntitlementsFile?.path ?? "",
			removeProvision: !_options.removeProvisioning,
			nestedProvisions: nestedProvisions,
			completion: { _, error in
				self.hadError = error
			}
		)
		if let error = hadError {
			throw error
		}
		if !succeeded {
			let error = SigningFileHandlerError.signFailed
			hadError = error
			throw error
		}
	}
}
