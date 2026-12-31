//
//  QuillReadiness.swift
//  Quill
//

import Combine
import CoreData
import Foundation
import UIKit

struct QuillReadinessIssue: Identifiable, Equatable {
	enum Kind: String {
		case signing
		case installation
	}
	
	enum Fix {
		case developerAccount
		case certificates
		case signingOptions
		case installation
	}
	
	let id: String
	let kind: Kind
	let message: String
	let fix: Fix
}

@MainActor
final class QuillReadiness: ObservableObject {
	static let shared = QuillReadiness()
	
	@Published private(set) var issues: [QuillReadinessIssue] = []
	@Published private(set) var isReady = true
	
	private var _localCertificateStatus: LocalCertificate.Status?
	private var _isCheckingLocal = false
	private var _observers: [NSObjectProtocol] = []
	
	private init() {
		let names: [Notification.Name] = [
			.NSManagedObjectContextDidSave,
			UIApplication.didBecomeActiveNotification,
			UserDefaults.didChangeNotification,
			.quillDidRestoreBackup
		]
		_observers = names.map { name in
			NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
				Task { @MainActor in self?.refresh() }
			}
		}
		refresh()
	}
	
	func refresh() {
		_evaluate()
		checkLocalCertificate()
	}
	
	private func checkLocalCertificate() {
		guard !_isCheckingLocal else { return }
		_isCheckingLocal = true
		Task.detached(priority: .utility) {
			let status = LocalCertificate.status()
			await MainActor.run { [weak self] in
				self?._localCertificateStatus = status
				self?._isCheckingLocal = false
				self?._evaluate()
			}
		}
	}
	
	private func _evaluate() {
		var found: [QuillReadinessIssue] = []
		
		if let signing = _signingIssue() {
			found.append(signing)
		}
		if let installation = _installationIssue() {
			found.append(installation)
		}
		issues = found
		isReady = found.isEmpty
	}
	
	private func _signingIssue() -> QuillReadinessIssue? {
		let certificates: [CertificatePair]
		do {
			certificates = try Storage.shared.context.fetch(CertificatePair.fetchRequest())
		} catch {
			// If local storage can't be checked yet, never claim Quill is broken.
			return nil
		}
		let validCertificate = certificates.contains { cert in
			guard
				!cert.revoked,
				let provision = Storage.shared.getProvisionFileDecoded(for: cert),
				provision.ExpirationDate > Date(),
				let p12 = Storage.shared.getFile(.certificate, from: cert)
			else {
				return false
			}
			return SavedP12.certificate(at: p12, password: cert.password ?? "") != nil
		}
		if validCertificate { return nil }
		
		let linked = DeveloperAccount.shared.isLinked
		let workingP12 = linked && DeveloperAccount.shared.p12Files.contains { file in
			SavedP12.certificate(at: file.url, password: file.password) != nil
		}
		if workingP12 { return nil }
		
		return QuillReadinessIssue(
			id: "signing",
			kind: .signing,
			message: linked
				? .localized("Your developer account is linked, but Quill needs a working .p12 to sign apps.")
				: .localized("Link a developer account with a .p12, or add a certificate and profile."),
			fix: linked ? .developerAccount : .certificates
		)
	}
	
	private func _installationIssue() -> QuillReadinessIssue? {
		let method = UserDefaults.standard.integer(forKey: "Feather.installationMethod")
		let serverMethod = UserDefaults.standard.integer(forKey: "Feather.serverMethod")
		if method == 0 {
			if serverMethod == 0, let status = _localCertificateStatus {
				switch status {
				case .ready:
					return nil
				case .missing:
					return QuillReadinessIssue(id: "install", kind: .installation, message: .localized("Fully Local needs its certificate and trust setup finished."), fix: .installation)
				case .expired:
					return QuillReadinessIssue(id: "install", kind: .installation, message: .localized("The Fully Local certificate has expired. Replace it in Installation."), fix: .installation)
				case .untrusted:
					return QuillReadinessIssue(id: "install", kind: .installation, message: .localized("The Fully Local certificate isn't trusted yet. Finish the trust steps in Installation."), fix: .installation)
				case .unreadable:
					return QuillReadinessIssue(id: "install", kind: .installation, message: .localized("The Fully Local certificate can't be read. Set it up again in Installation."), fix: .installation)
				}
			}
			return nil
		}
		if !FileManager.default.fileExists(atPath: HeartbeatManager.pairingFile().path) {
			return QuillReadinessIssue(id: "install", kind: .installation, message: .localized("Add a pairing file in Installation for the iDevice method."), fix: .installation)
		}
		return nil
	}
}
