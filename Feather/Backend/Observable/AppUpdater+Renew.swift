//
//  AppUpdater+Renew.swift
//  Kwill
//

import UIKit

/// Signs installed apps again with a certificate that lasts longer, and installs them
/// over themselves. Their data stays, because nothing about the app changes.
extension AppUpdater {
	/// Close enough to the end to ask Apple for a new profile
	private static let _soon: TimeInterval = 30 * 86400
	
	private struct Candidate {
		let uuid: String
		let name: String
		let identifier: String
		let team: [String]
		let expiration: Date
		let needsDevelopment: Bool
	}
	
	// MARK: Asking
	
	func renewAll() {
		let candidates = _candidates()
		guard !candidates.isEmpty else {
			UIAlertController.showAlertWithOk(
				title: .localized("Nothing to Renew"),
				message: .localized("Apps you sign and install with Kwill can be renewed here.")
			)
			return
		}
		
		let ready = candidates.filter { _longerCertificate(for: $0) != nil }
		// only a developer account can make new profiles
		let ending = !DeveloperAccount.shared.isLinked ? [] : candidates.filter { candidate in
			candidate.expiration.timeIntervalSinceNow < Self._soon && !ready.contains { $0.uuid == candidate.uuid }
		}
		
		guard !(ready + ending).isEmpty else {
			_offerAnyway(candidates)
			return
		}
		
		var message: String = .localized("Kwill signs and installs these again, one at a time. Your data stays. Keep Kwill open until it's done.")
		message += "\n\n" + (ready + ending).map(\.name).joined(separator: ", ")
		if !ending.isEmpty {
			message += "\n\n" + String.localized("Kwill will also make new profiles on your developer account where they're needed.")
		}
		UIAlertController.showAlert(
			title: .localized("Renew Apps?"),
			message: message,
			style: .alert,
			actions: [
				UIAlertAction(title: .localized("Renew"), style: .default) { _ in
					Task { @MainActor in
						await AppUpdater.shared._renew(ready + ending, needingProfiles: ending)
					}
				},
				UIAlertAction(title: .localized("Cancel"), style: .cancel)
			]
		)
	}
	
	private func _offerAnyway(_ candidates: [Candidate]) {
		guard let first = candidates.min(by: { $0.expiration < $1.expiration }) else { return }
		UIAlertController.showAlert(
			title: .localized("Nothing Newer to Renew With"),
			message: .localized(
				"The first app to run out is %@, on %@. You don't have a certificate that lasts longer.",
				arguments: first.name, first.expiration.formatted(date: .long, time: .omitted)
			),
			style: .alert,
			actions: [
				UIAlertAction(title: .localized("Renew Anyway"), style: .default) { _ in
					Task { @MainActor in
						await AppUpdater.shared._renew(candidates, needingProfiles: [])
					}
				},
				UIAlertAction(title: .localized("OK"), style: .cancel)
			]
		)
	}
	
	// MARK: Finding
	
	/// Installed apps, with what they're really signed with rather than what the
	/// certificate they came from says today
	private func _candidates() -> [Candidate] {
		Storage.shared.getAllSigned().compactMap { app in
			guard
				let uuid = app.uuid, !busy.contains(uuid),
				InstalledAppTracker.shared.isInstalled(uuid: uuid),
				let identifier = app.identifier
			else {
				return nil
			}
			return _candidate(app, uuid: uuid, identifier: identifier)
		}
	}
	
	private func _candidate(_ app: Signed, uuid: String, identifier: String) -> Candidate? {
		guard
			let url = Storage.shared.getAppDirectory(for: app)?.appendingPathComponent("embedded.mobileprovision"),
			FileManager.default.fileExists(atPath: url.path),
			let profile = CertificateReader(url).decoded
		else {
			return nil
		}
		return Candidate(
			uuid: uuid,
			name: app.name ?? identifier,
			identifier: identifier,
			team: profile.TeamIdentifier,
			expiration: profile.ExpirationDate,
			needsDevelopment: AppCheck.needsDevelopment(app)
		)
	}
	
	/// iOS only installs over an app from the same team, so other teams don't count.
	private func _certificate(for candidate: Candidate) -> CertificatePair? {
		let certificates = Storage.shared.getAllCertificates().filter {
			Storage.shared.getProvisionFileDecoded(for: $0)?.TeamIdentifier == candidate.team
		}
		return ProfileMatcher.bestIndex(
			in: certificates,
			for: candidate.identifier,
			onlyDevelopment: candidate.needsDevelopment
		).map { certificates[$0] }
	}
	
	private func _longerCertificate(for candidate: Candidate) -> CertificatePair? {
		guard
			let certificate = _certificate(for: candidate),
			let end = Storage.shared.getProvisionFileDecoded(for: certificate)?.ExpirationDate,
			end > candidate.expiration.addingTimeInterval(86400)
		else {
			return nil
		}
		return certificate
	}
	
	// MARK: Renewing
	
	private func _renew(_ candidates: [Candidate], needingProfiles ending: [Candidate]) async {
		var problem: String?
		if DeveloperAccount.shared.isLinked {
			// one new profile can cover several apps, so look again before each
			for candidate in ending where _longerCertificate(for: candidate) == nil {
				guard let old = _profileToRenew(for: candidate) else { continue }
				do {
					try await DeveloperAccount.shared.renew(old)
				} catch {
					// the others may still work
					problem = error.localizedDescription
				}
			}
		}
		
		// installing Kwill closes it, so it goes last
		let kwill = Bundle.main.bundleIdentifier
		let ordered = candidates.filter { $0.identifier != kwill } + candidates.filter { $0.identifier == kwill }
		let endingIDs = Set(ending.map(\.uuid))
		var skipped: [String] = []
		for candidate in ordered {
			let isLonger = _longerCertificate(for: candidate) != nil
			if endingIDs.contains(candidate.uuid), !isLonger {
				skipped.append(candidate.name)
				continue
			}
			if candidate.identifier == kwill, UserDefaults.standard.integer(forKey: "Feather.installationMethod") == 0 {
				skipped.append(candidate.name)
				continue
			}
			renew(candidate.uuid)
		}
		
		if !skipped.isEmpty {
			var message: String = .localized(
				"%@ couldn't be renewed. Each app needs a certificate from the same team that lasts longer, and Kwill itself needs On-Device or iDevice installing.",
				arguments: skipped.joined(separator: ", ")
			)
			if let problem {
				message += "\n\n" + problem
			}
			UIAlertController.showAlertWithOk(title: .localized("Some Apps Were Skipped"), message: message)
		}
	}
	
	private func _profileToRenew(for candidate: Candidate) -> CertificatePair? {
		// the one in use now, or else one that already ran out
		_certificate(for: candidate) ?? Storage.shared.getAllCertificates().first {
			guard !$0.revoked, let profile = Storage.shared.getProvisionFileDecoded(for: $0) else { return false }
			return profile.TeamIdentifier == candidate.team
				&& profile.covers(candidate.identifier) == true
				&& (!candidate.needsDevelopment || profile.isDevelopment)
		}
	}
	
	/// Signs one installed app again and installs it over itself.
	func renew(_ uuid: String) {
		guard !busy.contains(uuid) else { return }
		let center = AppActivityCenter.shared
		guard
			let app = Storage.shared.getSigned(uuid),
			let identifier = app.identifier,
			let candidate = _candidate(app, uuid: uuid, identifier: identifier)
		else {
			UIAlertController.showAlertWithOk(
				title: .localized("App Deleted"),
				message: .localized("This app is no longer in the Library, so it can't be renewed.")
			)
			return
		}
		
		let activity = center.registerSign(
			id: "KwillRenew_\(uuid)",
			name: candidate.name,
			appUUID: uuid,
			linkedApp: app
		)
		let retry: () -> Void = { AppUpdater.shared.renew(uuid) }
		guard let certificate = _certificate(for: candidate) else {
			center.failed(
				activity.id,
				message: .localized("None of your certificates cover this app, or they've expired."),
				retry: retry
			)
			return
		}
		
		// its changes are already part of it; only custom entitlements have to be given again
		var options = Options.defaultOptions
		options.appEntitlementsFile = SigningMemory.load(for: identifier, signed: true)?.options.appEntitlementsFile
		
		signAgain(
			app,
			uuid: uuid,
			identifier: identifier,
			name: candidate.name,
			activity: activity,
			options: options,
			certificate: certificate,
			retry: retry
		)
	}
}
