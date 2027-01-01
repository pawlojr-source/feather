//
//  KwillReadiness.swift
//  Kwill
//

import Combine
import CoreData
import Foundation
import UIKit
import IDeviceSwift

extension Notification.Name {
	static let kwillReadinessDidBecomeReady = Notification.Name("Kwill.readinessDidBecomeReady")
}

enum KwillNotReadyError: LocalizedError {
	case notReady(String)
	
	var errorDescription: String? {
		switch self {
		case .notReady(let message): message
		}
	}
}

struct KwillReadinessIssue: Identifiable, Equatable {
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

private final class KwillReadinessSnapshot: @unchecked Sendable {
	private let lock = NSLock()
	private var _ready = true
	private var _signingReady = true
	private var _installReady = true
	
	var ready: Bool { lock.lock(); defer { lock.unlock() }; return _ready }
	var signingReady: Bool { lock.lock(); defer { lock.unlock() }; return _signingReady }
	var installReady: Bool { lock.lock(); defer { lock.unlock() }; return _installReady }
	
	func update(ready: Bool, signing: Bool, install: Bool) {
		lock.lock()
		_ready = ready
		_signingReady = signing
		_installReady = install
		lock.unlock()
	}
}

private let kwillReadinessSnapshot = KwillReadinessSnapshot()

@MainActor
final class KwillReadiness: ObservableObject {
	static let shared = KwillReadiness()
	
	@Published private(set) var issues: [KwillReadinessIssue] = []
	@Published private(set) var isReady = true
	
	nonisolated static var snapshotReady: Bool { kwillReadinessSnapshot.ready }
	nonisolated static var snapshotSigningReady: Bool { kwillReadinessSnapshot.signingReady }
	nonisolated static var snapshotInstallReady: Bool { kwillReadinessSnapshot.installReady }

	private var _localCertificateStatus: LocalCertificate.Status?
	
	/// Whether Fully Local could install right now, whichever method is chosen
	var isFullyLocalReady: Bool {
		if case .some(.ready(_)) = _localCertificateStatus { true } else { false }
	}
	private var _lastLocalCheck = Date.distantPast
	private var _refreshTask: Task<Void, Never>?
	private var _pendingRefresh = false
	private var _lastEvaluation = Date.distantPast
	private var _localCheckTask: Task<Void, Never>?
	private var _needsLocalCheck = false
	private var _observers: [NSObjectProtocol] = []
	
	private init() {
		let names: [Notification.Name] = [
			.NSManagedObjectContextDidSave,
			UIApplication.didBecomeActiveNotification,
			UserDefaults.didChangeNotification,
			.kwillDidRestoreBackup
		]
		_observers = names.map { name in
			NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
				Task { @MainActor in self?.refresh() }
			}
		}
		refresh()
	}
	
	func refresh() {
		_pendingRefresh = true
		guard _refreshTask == nil else { return }
		_refreshTask = Task { @MainActor [weak self] in
			try? await Task.sleep(nanoseconds: 200_000_000)
			guard let self else { return }
			while self._pendingRefresh {
				self._pendingRefresh = false
				let elapsed = Date().timeIntervalSince(self._lastEvaluation)
				if elapsed < 0.75 {
					try? await Task.sleep(nanoseconds: UInt64((0.75 - elapsed) * 1_000_000_000))
				}
				self._lastEvaluation = Date()
				self._evaluate()
				self.checkLocalCertificate()
			}
			self._refreshTask = nil
		}
	}
	
	private func checkLocalCertificate() {
		_needsLocalCheck = true
		guard _localCheckTask == nil else { return }
		_localCheckTask = Task { @MainActor [weak self] in
			guard let self else { return }
			while self._needsLocalCheck {
				self._needsLocalCheck = false
				let elapsed = Date().timeIntervalSince(self._lastLocalCheck)
				if elapsed < 0.5 {
					try? await Task.sleep(nanoseconds: UInt64((0.5 - elapsed) * 1_000_000_000))
					self._needsLocalCheck = false
				}
				self._lastLocalCheck = Date()
				let status = await Task.detached(priority: .utility) {
					LocalCertificate.status()
				}.value
				self._localCertificateStatus = status
				self._evaluate()
			}
			self._localCheckTask = nil
		}
	}
	
	private func _evaluate() {
		var found: [KwillReadinessIssue] = []
		
		// LiveContainer does the signing and installing in Kwill Lite
		if !LiteHost.isActive {
			if let signing = _signingIssue() {
				found.append(signing)
			}
			if let installation = _installationIssue() {
				found.append(installation)
			}
		}
		let wasReady = isReady
		issues = found
		isReady = found.isEmpty
		kwillReadinessSnapshot.update(
			ready: !found.contains(where: { $0.kind == .signing || $0.kind == .installation }),
			signing: !found.contains(where: { $0.kind == .signing }),
			install: !found.contains(where: { $0.kind == .installation })
		)
		if isReady, !wasReady {
			NotificationCenter.default.post(name: .kwillReadinessDidBecomeReady, object: nil)
		}
	}
	
	@MainActor
	func presentBlocked(requireInstall: Bool = false, requireSigning: Bool = false) {
		let relevant = issues.filter { issue in
			if requireInstall { return issue.kind == .installation }
			if requireSigning { return issue.kind == .signing }
			return true
		}
		let message = relevant.isEmpty
			? issues.map(\.message).joined(separator: "\n")
			: relevant.map(\.message).joined(separator: "\n")
		DispatchQueue.main.async {
			UIAlertController.showAlertWithOk(
				title: .localized("Kwill Isn't Ready"),
				message: message
			)
		}
	}
	
	private func _signingIssue() -> KwillReadinessIssue? {
		let certificates: [CertificatePair]
		do {
			certificates = try Storage.shared.context.fetch(CertificatePair.fetchRequest())
		} catch {
			// If local storage can't be checked yet, never claim Kwill is broken.
			return nil
		}
		let validCertificate = certificates.contains { cert in
			guard
				!cert.revoked,
				let provision = Storage.shared.getProvisionFileDecoded(for: cert),
				provision.ExpirationDate > Date(),
				!provision.isForTV,
				let p12 = Storage.shared.getFile(.certificate, from: cert),
				let expiration = SavedP12.expiration(at: p12, password: cert.password ?? ""),
				expiration > Date()
			else {
				return false
			}
			return true
		}
		if validCertificate { return nil }
		
		let linked = DeveloperAccount.shared.isLinked
		let workingP12 = linked && DeveloperAccount.shared.p12Files.contains { file in
			guard let expiration = SavedP12.expiration(at: file.url, password: file.password) else { return false }
			return expiration > Date()
		}
		if workingP12 { return nil }
		
		return KwillReadinessIssue(
			id: "signing",
			kind: .signing,
			message: linked
				? .localized("Your developer account is linked, but Kwill needs a working .p12 to sign apps.")
				: .localized("Link a developer account with a .p12, or add a certificate and profile."),
			fix: linked ? .developerAccount : .certificates
		)
	}
	
	private func _installationIssue() -> KwillReadinessIssue? {
		let method = UserDefaults.standard.integer(forKey: "Feather.installationMethod")
		let serverMethod = UserDefaults.standard.integer(forKey: "Feather.serverMethod")
		if method == 0 {
			if serverMethod == 0, let status = _localCertificateStatus {
				switch status {
				case .ready(_):
					return nil
				case .missing:
					return KwillReadinessIssue(id: "install", kind: .installation, message: .localized("Fully Local needs its certificate and trust setup finished."), fix: .installation)
				case .expired(_):
					return KwillReadinessIssue(id: "install", kind: .installation, message: .localized("The Fully Local certificate has expired. Replace it in Installation."), fix: .installation)
				case .untrusted:
					return KwillReadinessIssue(id: "install", kind: .installation, message: .localized("The Fully Local certificate isn't trusted yet. Finish the trust steps in Installation."), fix: .installation)
				case .unreadable:
					return KwillReadinessIssue(id: "install", kind: .installation, message: .localized("The Fully Local certificate can't be read. Set it up again in Installation."), fix: .installation)
				}
			}
			return nil
		}
		if method == HeartbeatManager.onDeviceMethod {
			guard OnDevicePairing.isSupported else {
				return KwillReadinessIssue(id: "install", kind: .installation, message: .localized("On-Device needs iOS 27 or later. Choose another method in Installation."), fix: .installation)
			}
			guard FileManager.default.fileExists(atPath: HeartbeatManager.onDevicePairingFile.path) else {
				return KwillReadinessIssue(id: "install", kind: .installation, message: .localized("Pair this iPhone in Installation to use On-Device."), fix: .installation)
			}
			return nil
		}
		if !FileManager.default.fileExists(atPath: HeartbeatManager.pairingFile()) {
			return KwillReadinessIssue(id: "install", kind: .installation, message: .localized("Add a pairing file in Installation for the iDevice method."), fix: .installation)
		}
		return nil
	}
}
