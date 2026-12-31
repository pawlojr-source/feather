//
//  FR.swift
//  Feather
//
//  Created by samara on 22.04.2025.
//

import Foundation.NSURL
import UIKit.UIImage
import Zsign
import NimbleJSON
import AltSourceKit
import IDeviceSwift

enum FR {
	static func handlePackageFile(
		_ ipa: URL,
		download: Download? = nil,
		sourceProvenance: SourceAppProvenance? = nil,
		completion: @escaping (Error?) -> Void
	) {
		guard KwillReadiness.snapshotReady else {
			DispatchQueue.main.async {
				completion(KwillNotReadyError.notReady(.localized("Kwill isn't ready to import apps yet.")))
			}
			return
		}
		Task.detached {
			let handler = AppFileHandler(
				file: ipa,
				download: download,
				sourceProvenance: sourceProvenance
			)
			
			do {
				try await handler.copy()
				try await handler.extract()
				try await handler.move()
				try await handler.addToDatabase()
				try? await handler.clean()
				await MainActor.run {
					completion(nil)
				}
			} catch {
				try? await handler.clean()
				await MainActor.run {
					completion(error)
				}
			}
		}
	}
	
	static func signPackageFile(
		_ app: AppInfoPresentable,
		using options: Options,
		icon: UIImage?,
		certificate: CertificatePair?,
		didSign: ((String) -> Void)? = nil,
		completion: @escaping (Error?) -> Void
	) {
		let ready = options.signingOption == .default
			? KwillReadiness.snapshotSigningReady
			: KwillReadiness.snapshotInstallReady
		guard ready else {
			DispatchQueue.main.async {
				completion(KwillNotReadyError.notReady(.localized("Kwill isn't ready for this yet.")))
			}
			return
		}
		Task.detached {
			let handler = await SigningHandler(app: app, options: options)
			handler.appCertificate = certificate
			handler.appIcon = icon
			
			do {
				try await handler.copy()
				try await handler.modify()
				try? await handler.clean()
				await MainActor.run {
					didSign?(handler.signedUUID)
					completion(nil)
				}
			} catch {
				try? await handler.clean()
				await MainActor.run {
					completion(error)
				}
			}
		}
	}
	
	static func handleCertificateFiles(
		p12URL: URL,
		provisionURL: URL,
		p12Password: String,
		certificateName: String = "",
		isDefault: Bool = false,
		completion: @escaping (Error?) -> Void
	) {
		Task.detached {
			let handler = CertificateFileHandler(
				key: p12URL,
				provision: provisionURL,
				password: p12Password,
				nickname: certificateName.isEmpty ? nil : certificateName,
				isDefault: isDefault
			)
			
			do {
				try await handler.copy()
				try await handler.addToDatabase()
				await MainActor.run {
					completion(nil)
				}
			} catch {
				await MainActor.run {
					completion(error)
				}
			}
		}
	}
	
	static func checkPasswordForCertificate(
		for key: URL,
		with password: String,
		using provision: URL
	) -> Bool {
		defer {
			password_check_fix_WHAT_THE_FUCK_free(provision.path)
		}
		
		password_check_fix_WHAT_THE_FUCK(provision.path)
		
		if (!p12_password_check(key.path, password)) {
			return false
		}
		
		return true
	}
	
	static func movePairing(_ url: URL) {
		let fileManager = FileManager.default
		let dest = URL(fileURLWithPath: HeartbeatManager.importedPairingFile())
		
		try? fileManager.removeFileIfNeeded(at: dest)
		
		try? fileManager.copyItem(at: url, to: dest)
		
		HeartbeatManager.shared.start(true)
		Task { @MainActor in KwillReadiness.shared.refresh() }
	}
	
	static func handleSource(
		_ urlString: String,
		failure: (() -> Void)? = nil,
		completion: @escaping () -> Void
	) {
		Task { @MainActor in
			do {
				try await SourceLink.add(urlString)
			} catch is CancellationError {
				// they changed their mind
				failure?()
				return
			} catch {
				UIAlertController.showAlertWithOk(title: .localized("Error"), message: error.localizedDescription, copyable: true)
				failure?()
				return
			}
			completion()
		}
	}
	
	@MainActor
	static func exportCertificateAndOpenUrl(using template: String) {
		// The certificate and its password only go to LiveContainer, which this was made for.
		// Listing what's not allowed wouldn't do: browsers have link types of their own too.
		let scheme = template.prefix { $0 != ":" }.lowercased()
		guard scheme.range(of: "^livecontainer[0-9]*$", options: .regularExpression) != nil else {
			UIAlertController.showAlertWithOk(
				title: .localized("Certificate Not Shared"),
				message: .localized("A link asked for your certificate and its password. Kwill only shares them with LiveContainer, so nothing was sent.")
			)
			return
		}
		
		// Helper that performs the export for a given certificate
		func performExport(for certificate: CertificatePair) {
			guard
				let certificateKeyFile = Storage.shared.getFile(.certificate, from: certificate),
				let certificateKeyFileData = try? Data(contentsOf: certificateKeyFile)
			else {
				return
			}
			
			let base64encodedCert = certificateKeyFileData.base64EncodedString()
			
			var allowedQueryParamAndKey = NSCharacterSet.urlQueryAllowed
			allowedQueryParamAndKey.remove(charactersIn: ";/?:@&=+$, ")
			
			guard let encodedCert = base64encodedCert.addingPercentEncoding(withAllowedCharacters: allowedQueryParamAndKey) else {
				return
			}
			
			let urlStr = template
				.replacingOccurrences(of: "$(BASE64_CERT)", with: encodedCert)
				.replacingOccurrences(
					of: "$(PASSWORD)",
					with: (certificate.password ?? "").addingPercentEncoding(withAllowedCharacters: allowedQueryParamAndKey) ?? ""
				)
			
			guard let callbackUrl = URL(string: urlStr), callbackUrl.scheme?.lowercased() == scheme else {
				return
			}
			
			UIApplication.shared.open(callbackUrl)
		}
		
		let certificates = Storage.shared.getAllCertificates()
		guard !certificates.isEmpty else { return }
		
		DispatchQueue.main.async {
			var selectionActions: [UIAlertAction] = []
			
			for cert in certificates {
				var title: String
				let decoded = Storage.shared.getProvisionFileDecoded(for: cert)
				
				title = cert.nickname ?? decoded?.Name ?? .localized("Unknown")
				
				if let getTaskAllow = decoded?.Entitlements?["get-task-allow"]?.value as? Bool, getTaskAllow == true {
					title = .localized("%@ (Development)", arguments: title)
				}
				
				let selectAction = UIAlertAction(title: title, style: .default) { _ in
					performExport(for: cert)
				}
				selectionActions.append(selectAction)
			}
			
			UIAlertController.showAlertWithCancel(
				title: .localized("Export Certificate"),
				message: .localized("LiveContainer wants your certificate and its password. It will be able to sign apps as you. Only continue if you just asked for this in LiveContainer."),
				style: .alert,
				actions: selectionActions
			)
		}
	}
}
