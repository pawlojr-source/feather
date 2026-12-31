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
			throw SigningFileHandlerError.missingCertifcate
		}
		guard
			let provisionPath = Storage.shared.getFile(.provision, from: cert)?.path,
			let p12Path = Storage.shared.getFile(.certificate, from: cert)?.path
		else {
			throw SigningFileHandlerError.signFailed
		}

		hadError = nil
		let succeeded = Zsign.sign(
			appPath: _appUrl.relativePath,
			provisionPath: provisionPath,
			p12Path: p12Path,
			p12Password: cert.password ?? "",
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
	
	func adhocSign() async throws {
		hadError = nil
		let succeeded = Zsign.sign(
			appPath: _appUrl.relativePath,
			entitlementsPath: _options.appEntitlementsFile?.path ?? "",
			adhoc: true,
			removeProvision: !_options.removeProvisioning,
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
