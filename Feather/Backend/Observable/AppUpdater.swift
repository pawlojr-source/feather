//
//  AppUpdater.swift
//  Kwill
//

import Combine
import CoreData
import SwiftUI
import UIKit

/// Downloads an update, signs it the way the app was signed last time and hands it to
/// the Library to install. Anything it can't settle by itself goes to the signing screen.
@MainActor
final class AppUpdater: ObservableObject {
	static let shared = AppUpdater()
	
	enum Step: Equatable {
		case sign(String)
	}
	
	private static let _kwillPrefix = "KwillUpdate_"
	
	private struct Job {
		let uuid: String
		let identifier: String?
		let isSigned: Bool
		let name: String
		/// The activity whose card follows this job
		let activityID: String
		/// Just imported, rather than an update to an app that was already here
		var isNew = false
		/// Kwill itself, which has rules of its own
		var isKwill = false
		/// Starts over after signing went wrong, for jobs without an imported app
		var retry: (() -> Void)?
	}
	
	/// Apps being updated right now, by the UUID of the version they had
	@Published private(set) var busy: Set<String> = []
	/// Screens the Library should show next
	@Published private(set) var steps: [Step] = []
	
	private var _downloads: [String: Job] = [:]
	private var _awaitingSigning: [String: Job] = [:]
	private var _observer: AnyCancellable?
	
	/// Old versions to remove once the new one is installed, as [new: old]
	private static let _replacedKey = "Kwill.replacedApps"
	private var _replaced: [String: String] {
		get { UserDefaults.standard.dictionary(forKey: Self._replacedKey) as? [String: String] ?? [:] }
		set { UserDefaults.standard.set(newValue, forKey: Self._replacedKey) }
	}
	
	private init() {
		_observer = InstalledAppTracker.shared.$revision
			.receive(on: DispatchQueue.main)
			.sink { _ in
				Task { @MainActor in
					AppUpdater.shared._removeReplaced()
				}
			}
	}
	
	// MARK: Updating
	
	func start(_ update: AppUpdate, for app: AppInfoPresentable) {
		guard let uuid = app.uuid, !busy.contains(uuid), KwillReadiness.snapshotReady else {
			if !KwillReadiness.snapshotReady { KwillReadiness.shared.presentBlocked() }
			return
		}
		
		guard let download = DownloadManager.shared.startDownload(
			from: update.downloadURL,
			id: "FeatherManualDownload_Update_\(uuid)",
			sourceProvenance: update.sourceProvenance
		) else { return }
		busy.insert(uuid)
		
		// the card follows this app from download to install
		let activity = AppActivityCenter.shared.registerDownload(download)
		AppActivityCenter.shared.attach(
			id: download.id,
			appUUID: uuid,
			name: app.name ?? update.appName,
			linkedApp: app
		)
		// the app may be deleted while a failure is showing; don't hold on to it
		activity.retry = { [weak self] in
			self?._restart(update: update, oldUUID: uuid)
		}
		
		_downloads[download.id] = Job(
			uuid: uuid,
			identifier: app.identifier,
			isSigned: app.isSigned,
			name: app.name ?? update.appName,
			activityID: download.id
		)
	}
	
	/// Called for every download. A cancelled one has neither a UUID nor a message.
	func downloadEnded(id: String, importedUUID: String?, message: String?) {
		guard let job = _downloads.removeValue(forKey: id) else {
			if let importedUUID {
				_signIfAutomatic(importedUUID, activityID: id)
			}
			return
		}
		
		guard let importedUUID, let imported = Storage.shared.getImported(importedUUID) else {
			busy.remove(job.uuid)
			if let message {
				// the card says what happened; keep whatever way out it already had
				let center = AppActivityCenter.shared
				let retry = center.activity(for: job.activityID)?.retry
				center.failed(job.activityID, message: message, retry: retry)
			}
			return
		}
		if job.isKwill {
			_confirmKwill(imported, uuid: importedUUID, for: job, activity: _activity(for: job))
			return
		}
		_sign(imported, uuid: importedUUID, for: job, activity: _activity(for: job))
	}
	
	// MARK: Kwill itself
	
	/// Imports a new Kwill, asks, signs it like this one and installs it over itself.
	func updateKwill(from url: URL) {
		guard !AppActivityCenter.shared.activities.contains(where: { $0.id.hasPrefix(Self._kwillPrefix) && !$0.isSettled }) else {
			UIAlertController.showAlertWithOk(
				title: .localized("Already Updating"),
				message: .localized("Finish or cancel the update you started first.")
			)
			return
		}
		guard !WorkGuard.isAnythingRunning() else {
			WorkGuard.explainUpdateWaits()
			return
		}
		let manager = DownloadManager.shared
		guard let download = manager.startArchive(from: url, id: "\(Self._kwillPrefix)\(UUID().uuidString)") else { return }
		_downloads[download.id] = Job(
			uuid: download.id,
			identifier: KwillUpdate.ownID,
			isSigned: true,
			name: Bundle.main.name,
			activityID: download.id,
			isNew: true,
			isKwill: true
		)
		try? manager.handlePachageFile(url: url, dl: download)
	}
	
	private func _confirmKwill(_ imported: Imported, uuid: String, for job: Job, activity: AppActivity) {
		let center = AppActivityCenter.shared
		func discard() {
			// the card goes first, because it points at the app
			center.remove(activity.id)
			if let imported = Storage.shared.getImported(uuid) {
				Storage.shared.deleteApp(for: imported)
			}
		}
		
		guard let build = KwillUpdate.buildNumber(of: imported) else {
			discard()
			UIAlertController.showAlertWithOk(
				title: .localized("That Isn't Kwill"),
				message: .localized("Pick a Kwill .ipa, or the .zip GitHub gives you. Other apps go in the Library.")
			)
			return
		}
		
		_keepCurrent(activity, imported: imported)
		center.needsYou(activity.id, message: .localized("Kwill is ready to update.")) { [weak self, weak activity] in
			guard let self, let activity, let imported = Storage.shared.getImported(uuid) else { return }
			self._confirmKwill(imported, uuid: uuid, for: job, activity: activity)
		}
		
		var message: String = .localized(
			"From %@ (%@) to %@ (%@).",
			arguments: Bundle.main.version, KwillUpdate.build, imported.version ?? "?", build
		)
		if build == KwillUpdate.build {
			message += " " + String.localized("That's the build you already have.")
		}
		message += "\n\n" + String.localized("Kwill closes while iOS replaces it. Give it a minute, then open it again. Your apps and settings stay.")
		message += "\n\n" + String.localized("Only use a file you built yourself or got from Kwill's GitHub page. It gets everything saved in Kwill, including your certificates.")
		message += "\n\n" + String.localized("Last backup: %@", arguments: BackupHistory.lastText)
		
		let alert = UIAlertController(title: .localized("Update Kwill?"), message: message, preferredStyle: .alert)
		alert.addAction(UIAlertAction(title: .localized("Cancel"), style: .cancel) { _ in discard() })
		alert.addAction(UIAlertAction(title: .localized("Back Up First"), style: .default) { [weak self] _ in
			self?._backUp { isSaved in
				guard let self, let imported = Storage.shared.getImported(uuid) else { return }
				if isSaved {
					self._signKwill(uuid: uuid, for: job, activity: activity)
				} else {
					self._confirmKwill(imported, uuid: uuid, for: job, activity: activity)
				}
			}
		})
		let update = UIAlertAction(title: .localized("Update"), style: .default) { [weak self] _ in
			self?._signKwill(uuid: uuid, for: job, activity: activity)
		}
		alert.addAction(update)
		alert.preferredAction = update
		UIApplication.topViewController()?.present(alert, animated: true)
	}
	
	/// Shows the backup screen and says whether a backup was saved.
	private func _backUp(then next: @escaping @MainActor (Bool) -> Void) {
		let host = UIHostingController(rootView: AnyView(EmptyView()))
		host.rootView = AnyView(BackupStepView { [weak host] isSaved in
			host?.presentingViewController?.dismiss(animated: true) {
				next(isSaved)
			}
		})
		// only its own buttons close it, so there's always an answer
		host.isModalInPresentation = true
		UIApplication.topViewController()?.present(host, animated: true)
	}
	
	private func _signKwill(uuid: String, for job: Job, activity: AppActivity) {
		let center = AppActivityCenter.shared
		if let blocker = KwillUpdate.blocker {
			center.failed(activity.id, message: blocker.message) { [weak self] in
				self?._retrySign(uuid: uuid, job: job, didSearch: true)
			}
			return
		}
		guard let imported = Storage.shared.getImported(uuid), let certificate = KwillUpdate.certificate else { return }
		guard !WorkGuard.isAnythingRunning(besides: activity.id) else {
			// the card keeps its Continue for later
			center.needsYou(activity.id, message: .localized("Kwill is ready to update.")) { [weak self, weak activity] in
				guard let self, let activity, let imported = Storage.shared.getImported(uuid) else { return }
				self._confirmKwill(imported, uuid: uuid, for: job, activity: activity)
			}
			WorkGuard.explainUpdateWaits()
			return
		}
		center.lockForUpdate(activity)
		
		_keepCurrent(activity, imported: imported)
		// none of the choices made for other apps should end up in Kwill
		var options = Options.defaultOptions
		if imported.identifier != KwillUpdate.ownID {
			options.appIdentifier = KwillUpdate.ownID
		}
		let baseOptions = options
		
		busy.insert(job.uuid)
		Task { @MainActor in
			guard let appURL = Storage.shared.getAppDirectory(for: imported) else {
				self.busy.remove(job.uuid)
				center.remove(activity.id)
				return
			}
			let parts = await Task.detached { AppPart.all(in: appURL) }.value.map {
				$0.renamed(from: imported.identifier ?? KwillUpdate.ownID, to: KwillUpdate.ownID)
			}
			let extensions = parts.filter { !$0.isMain }
			let isReady = extensions.isEmpty || KwillUpdate.canSign(parts, with: certificate)
			
			@MainActor
			func sign(with certificate: CertificatePair, keepsVPN: Bool) {
				var chosen = baseOptions
				if !keepsVPN {
					chosen.removeFiles += extensions.map(\.path)
				}
				self._signInTurn(imported, uuid: uuid, for: job, activity: activity, options: chosen, certificate: certificate)
			}
			
			guard !isReady else {
				sign(with: certificate, keepsVPN: true)
				return
			}
			guard DeveloperAccount.shared.isLinked else {
				// a VPN without a profile would keep iOS from installing Kwill at all
				sign(with: certificate, keepsVPN: false)
				return
			}
			
			self._askAboutVPN(activity: activity) { wantsVPN in
				guard wantsVPN else {
					sign(with: certificate, keepsVPN: false)
					return
				}
				center.signing(activity.id)
				Task { @MainActor in
					do {
						try await DeveloperAccount.shared.createProfiles(for: parts, signedWith: certificate)
						guard let made = KwillUpdate.certificate, KwillUpdate.canSign(parts, with: made) else {
							throw KwillVPN.Failure.unavailable
						}
						sign(with: made, keepsVPN: true)
					} catch {
						self.busy.remove(job.uuid)
						center.failed(activity.id, message: error.localizedDescription) { [weak self] in
							self?._retrySign(uuid: uuid, job: job, didSearch: true)
						}
					}
				}
			}
		}
	}
	
	private func _askAboutVPN(activity: AppActivity, then answer: @escaping @MainActor (Bool) -> Void) {
		AppActivityCenter.shared.needsYou(
			activity.id,
			message: .localized("Kwill's VPN needs two profiles.")
		) { [weak self, weak activity] in
			guard let activity else { return }
			self?._askAboutVPN(activity: activity, then: answer)
		}
		let alert = UIAlertController(
			title: .localized("Set Up Kwill's VPN?"),
			message: .localized("This version has its own VPN, so installing doesn't need another app. Kwill can make the two profiles it needs on your developer account."),
			preferredStyle: .alert
		)
		alert.addAction(UIAlertAction(title: .localized("Set Up"), style: .default) { _ in answer(true) })
		alert.addAction(UIAlertAction(title: .localized("Update Without It"), style: .default) { _ in answer(false) })
		UIApplication.topViewController()?.present(alert, animated: true)
	}
	
	/// For apps that are ready to sign, with everything already decided
	private func _signInTurn(
		_ app: AppInfoPresentable,
		uuid: String,
		for job: Job,
		activity: AppActivity,
		options: Options,
		certificate: CertificatePair
	) {
		let center = AppActivityCenter.shared
		busy.insert(job.uuid)
		Task { @MainActor in
			guard
				await center.acquireSignTurn(activity.id),
				center.activity(for: activity.id) === activity
			else {
				// removed while it waited
				self.busy.remove(job.uuid)
				return
			}
			guard Storage.shared.getLibraryApp(uuid) != nil else {
				self.busy.remove(job.uuid)
				center.remove(activity.id)
				return
			}
			center.signing(activity.id)
			self._signNow(
				app,
				uuid: uuid,
				for: job,
				activity: activity,
				options: options,
				certificate: certificate,
				icon: nil
			)
		}
	}
	
	/// Signs an app from the Library once more and installs it in place of itself.
	func signAgain(
		_ app: Signed,
		uuid: String,
		identifier: String,
		name: String,
		activity: AppActivity,
		options: Options,
		certificate: CertificatePair,
		retry: @escaping () -> Void
	) {
		let job = Job(
			uuid: uuid,
			identifier: identifier,
			isSigned: true,
			name: name,
			activityID: activity.id,
			retry: retry
		)
		busy.insert(uuid)
		Task { @MainActor in
			if let appURL = Storage.shared.getAppDirectory(for: app) {
				let parts = await Task.detached { AppPart.all(in: appURL) }.value
				let missing = ExtensionSigning.match(parts, signedWith: certificate).missing
				guard missing.isEmpty else {
					self.busy.remove(uuid)
					AppActivityCenter.shared.failed(
						activity.id,
						message: .localized(
							"Part of this app needs a profile of its own: %@. Press and hold it in the Library and choose Re-sign.",
							arguments: missing.map(\.name).joined(separator: ", ")
						),
						retry: retry
					)
					return
				}
			}
			self._signInTurn(app, uuid: uuid, for: job, activity: activity, options: options, certificate: certificate)
		}
	}
	
	/// Try Again for an update whose download went wrong. The app may have been
	/// deleted while the card was showing what happened.
	private func _restart(update: AppUpdate, oldUUID: String) {
		guard let app = Storage.shared.getLibraryApp(oldUUID) else {
			UIAlertController.showAlertWithOk(
				title: .localized("App Deleted"),
				message: .localized("This app is no longer in the Library, so the update can't be retried.")
			)
			return
		}
		start(update, for: app)
	}
	
	/// The activity a job's card lives on, found again after a wait.
	private func _activity(for job: Job, linkedApp: AppInfoPresentable? = nil) -> AppActivity {
		AppActivityCenter.shared.registerSign(
			id: job.activityID,
			name: job.name,
			appUUID: job.uuid,
			linkedApp: linkedApp
		)
	}
	
	// MARK: Autopilot
	
	private func _signIfAutomatic(_ uuid: String, activityID: String? = nil) {
		let center = AppActivityCenter.shared
		let activity: AppActivity? = {
			if let activityID, let found = center.activity(for: activityID) {
				return found
			}
			return center.activity(forAppUUID: uuid)
		}()
		
		if let existing = duplicate(of: uuid) {
			_askAboutDuplicate(uuid, existingUUID: existing, activity: activity)
		} else {
			_continueImport(uuid, activity: activity)
		}
	}
	
	/// The copy the Library already had of a new import: same app, same version.
	/// - Returns: Its UUID, or nil when there's nothing to ask about
	func duplicate(of importedUUID: String) -> String? {
		guard
			let imported = Storage.shared.getImported(importedUUID),
			let identifier = imported.identifier, !identifier.isEmpty,
			let version = imported.version, !version.isEmpty
		else {
			return nil
		}
		// the signed copy may have been given another identifier
		let identifiers = [identifier, OptionsManager.shared.options.identifiers[identifier]].compactMap { $0 }
		func matches(_ app: AppInfoPresentable) -> Bool {
			guard let uuid = app.uuid, uuid != importedUUID, !busy.contains(uuid) else { return false }
			return app.version == version && identifiers.contains(app.identifier ?? "")
		}
		
		let signed = Storage.shared.getAllSigned().filter { matches($0) }
		if let best = signed.first(where: { InstalledAppTracker.shared.isInstalled(uuid: $0.uuid) }) ?? signed.first {
			return best.uuid
		}
		return Storage.shared.getAllImported().first(where: { matches($0) })?.uuid
	}
	
	/// Two files can have the same version and still differ, so this is the user's call.
	/// The card keeps the question, in case the alert can't be shown.
	private func _askAboutDuplicate(_ uuid: String, existingUUID: String, activity: AppActivity?) {
		guard
			let imported = Storage.shared.getImported(uuid),
			let existing = Storage.shared.getLibraryApp(existingUUID)
		else {
			// one of them is gone, so there's nothing left to choose
			_continueImport(uuid, activity: activity)
			return
		}
		let center = AppActivityCenter.shared
		if let activity {
			_keepCurrent(activity, imported: imported)
			center.needsYou(activity.id, message: .localized("You already have this version. Choose which copy to keep.")) { [weak self, weak activity] in
				self?._askAboutDuplicate(uuid, existingUUID: existingUUID, activity: activity)
			}
		}
		
		let name: String = imported.name ?? String.localized("This App")
		let version: String = imported.version ?? ""
		let alert = UIAlertController(
			title: .localized("%@ %@ Is Already in Your Library", arguments: name, version),
			message: existing.isSigned
				? .localized("Replace signs and installs the new copy in place of the one you have.")
				: .localized("Replace removes the copy you have and keeps the new one."),
			preferredStyle: .alert
		)
		alert.addAction(UIAlertAction(title: .localized("Keep Current"), style: .cancel) { _ in
			// the card goes first, because it points at the app
			activity.map { center.remove($0.id) }
			if let imported = Storage.shared.getImported(uuid) {
				Storage.shared.deleteApp(for: imported)
			}
		})
		alert.addAction(UIAlertAction(title: .localized("Replace"), style: .default) { [weak self] _ in
			self?._replace(existingUUID, with: uuid, activity: activity)
		})
		alert.addAction(UIAlertAction(title: .localized("Keep Both"), style: .default) { _ in
			// signing it would clear the older copy away, so it stays as it is
			activity.map { center.done($0.id, note: .localized("Imported. You have two copies now.")) }
		})
		UIApplication.topViewController()?.present(alert, animated: true)
	}
	
	private func _replace(_ existingUUID: String, with uuid: String, activity: AppActivity?) {
		guard
			let imported = Storage.shared.getImported(uuid),
			let existing = Storage.shared.getLibraryApp(existingUUID),
			!busy.contains(existingUUID)
		else {
			_continueImport(uuid, activity: activity)
			return
		}
		guard existing.isSigned else {
			Storage.shared.deleteApp(for: existing)
			_continueImport(uuid, activity: activity)
			return
		}
		
		// the same as an update: the old copy stays until iOS has the new one
		busy.insert(existingUUID)
		let current = activity ?? AppActivityCenter.shared.registerSign(
			id: "KwillSign_\(uuid)",
			name: imported.name ?? .localized("Unknown"),
			appUUID: uuid,
			linkedApp: imported
		)
		_keepCurrent(current, imported: imported)
		_sign(
			imported,
			uuid: uuid,
			for: Job(
				uuid: existingUUID,
				identifier: existing.identifier,
				isSigned: true,
				name: imported.name ?? .localized("Unknown"),
				activityID: current.id
			),
			activity: current
		)
	}
	
	private func _continueImport(_ uuid: String, activity: AppActivity?) {
		let center = AppActivityCenter.shared
		guard
			OptionsManager.shared.options.autopilot_signImported,
			let imported = Storage.shared.getImported(uuid)
		else {
			// not Autopilot's job; the import was the whole story
			activity.map { center.done($0.id, note: .localized("Imported")) }
			return
		}
		let relation = InstalledAppTracker.shared.relation(bundleID: imported.identifier, version: imported.version)
		switch relation {
		case .same:
			// say why nothing was signed
			if let activity {
				var onOpen: (() -> Void)?
				if let identifier = imported.identifier {
					onOpen = {
						InstalledAppTracker.shared.open(identifier: identifier, uuid: nil)
					}
				}
				center.done(
					activity.id,
					note: .localized("Imported. This version is already installed."),
					onOpen: onOpen
				)
			}
			return
		case .older:
			UIAlertController.showAlertWithOk(
				title: .localized("Older Version"),
				message: .localized("This is older than the version already installed. Autopilot left it alone; open it in Library to install it anyway.")
			)
			activity.map { center.done($0.id, note: .localized("Imported")) }
			return
		default:
			break
		}
		if ReadyToInstall.check(imported) {
			// signing it again would only throw away the signature it came with
			activity.map { center.done($0.id, note: .localized("Imported. It's already signed, so you can install it as it is.")) }
			return
		}
		
		busy.insert(uuid)
		let currentActivity = activity ?? center.registerSign(
			id: "KwillSign_\(uuid)",
			name: imported.name ?? .localized("Unknown"),
			appUUID: uuid,
			linkedApp: imported
		)
		_keepCurrent(currentActivity, imported: imported)
		
		_sign(
			imported,
			uuid: uuid,
			for: Job(
				uuid: uuid,
				identifier: imported.identifier,
				isSigned: false,
				name: imported.name ?? .localized("Unknown"),
				activityID: currentActivity.id,
				isNew: true
			),
			activity: currentActivity
		)
	}
	
	/// The card should say the app's real name once it's in the Library.
	private func _keepCurrent(_ activity: AppActivity, imported: Imported) {
		if let name = imported.name, !name.isEmpty {
			activity.name = name
		}
		activity.linkedApp = imported
		activity.appUUID = imported.uuid
	}
	
	/// The usual options, with the user's rules for names and identifiers applied
	private func _defaults(for app: Imported) -> SigningMemory {
		var options = OptionsManager.shared.options
		options.appIdentifier = app.identifier.flatMap { options.identifiers[$0] }
		options.appName = app.name.flatMap { options.displayNames[$0] }
		return SigningMemory(options: options)
	}
	
	private func _sign(
		_ imported: Imported,
		uuid: String,
		for job: Job,
		activity: AppActivity,
		didSearch: Bool = false
	) {
		guard
			let memory = SigningMemory.load(for: job.identifier, signed: job.isSigned)
				?? (job.isNew ? _defaults(for: imported) : nil),
			memory.options.signingOption == .default
		else {
			_askToSign(uuid, for: job, activity: activity)
			return
		}
		
		var options = memory.options
		if options.signingOption == .default, !KwillReadiness.snapshotSigningReady {
			busy.remove(job.uuid)
			AppActivityCenter.shared.needsYou(
				activity.id,
				message: .localized("Kwill needs signing set up before it can continue.")
			) { [weak self] in
				self?._retrySign(uuid: uuid, job: job, didSearch: false)
			}
			KwillReadiness.shared.presentBlocked(requireSigning: true)
			return
		}
		if options.signingOption == .onlyModify, !KwillReadiness.snapshotInstallReady {
			busy.remove(job.uuid)
			AppActivityCenter.shared.needsYou(
				activity.id,
				message: .localized("Kwill needs installation set up before it can continue.")
			) { [weak self] in
				self?._retrySign(uuid: uuid, job: job, didSearch: false)
			}
			KwillReadiness.shared.presentBlocked(requireInstall: true)
			return
		}
		if job.isSigned, (options.appIdentifier ?? imported.identifier) != job.identifier {
			// has to match, or iOS installs a second app
			options.appIdentifier = job.identifier
		}
		
		guard
			let identifier = options.appIdentifier ?? imported.identifier,
			let certificate = _certificate(for: identifier, remembered: memory.certificateUUID)
		else {
			if
				!didSearch,
				DeveloperAccount.shared.isLinked,
				let identifier = options.appIdentifier ?? imported.identifier
			{
				// there may be a profile for it on the developer account
				Task { @MainActor in
					_ = try? await DeveloperAccount.shared.addExistingProfile(for: identifier)
					self._sign(imported, uuid: uuid, for: job, activity: activity, didSearch: true)
				}
				return
			}
			
			_askToSign(
				uuid,
				for: job,
				activity: activity,
				message: .localized("None of your certificates cover this app, or they've expired. Pick one to finish signing it.")
			)
			return
		}
		
		// one app signs at a time; the card shows whose turn it is
		Task { @MainActor in
			if let appURL = Storage.shared.getAppDirectory(for: imported) {
				let removed = Set(options.removeFiles)
				let original = imported.identifier ?? identifier
				let parts = await Task.detached { AppPart.all(in: appURL) }.value
					.filter { !removed.contains($0.path) }
					.map { $0.renamed(from: original, to: identifier) }
				let missing = ExtensionSigning.match(parts, signedWith: certificate).missing
				guard missing.isEmpty else {
					self._askToSign(
						uuid,
						for: job,
						activity: activity,
						message: .localized(
							"Part of this app needs a profile of its own: %@. Open Library to set it up.",
							arguments: missing.map(\.name).joined(separator: ", ")
						)
					)
					return
				}
			}
			guard
				await AppActivityCenter.shared.acquireSignTurn(activity.id),
				AppActivityCenter.shared.activity(for: activity.id) === activity
			else {
				// removed while it waited
				self.busy.remove(job.uuid)
				return
			}
			guard Storage.shared.getImported(uuid) != nil else {
				// deleted from the Library while it waited
				self.busy.remove(job.uuid)
				AppActivityCenter.shared.remove(activity.id)
				return
			}
			AppActivityCenter.shared.signing(activity.id)
			self._signNow(
				imported,
				uuid: uuid,
				for: job,
				activity: activity,
				options: options,
				certificate: certificate,
				icon: memory.icon
			)
		}
	}
	
	private func _signNow(
		_ app: AppInfoPresentable,
		uuid: String,
		for job: Job,
		activity: AppActivity,
		options: Options,
		certificate: CertificatePair,
		icon: UIImage?
	) {
		var signedUUID: String?
		FR.signPackageFile(
			app,
			using: options,
			icon: icon,
			certificate: certificate,
			didSign: { signedUUID = $0 }
		) { error in
			let newUUID = signedUUID
			let message = error?.localizedDescription
			Task { @MainActor in
				guard message == nil, let newUUID else {
					self.busy.remove(job.uuid)
					AppActivityCenter.shared.releaseSignTurn(activity.id)
					AppActivityCenter.shared.failed(
						activity.id,
						message: message ?? String.localized("Signing failed.")
					) { [weak self] in
						if let retry = job.retry {
							retry()
						} else {
							self?._retrySign(uuid: uuid, job: job, didSearch: true)
						}
					}
					return
				}
				AppActivityCenter.shared.signFinished(activity.id)
				// the turn passes to the install, or is let go inside _finish
				self._finish(
					job,
					importedUUID: uuid,
					signedUUID: newUUID,
					activity: activity,
					ownsTurn: true
				)
			}
		}
	}
	
	/// Try Again after a signing failure, or Continue once setup is done. The app
	/// may have been deleted while the card was showing what happened.
	private func _retrySign(uuid: String, job: Job, didSearch: Bool) {
		guard let imported = Storage.shared.getImported(uuid) else {
			let activity = AppActivityCenter.shared.registerSign(
				id: job.activityID,
				name: job.name,
				appUUID: job.uuid,
				linkedApp: nil
			)
			AppActivityCenter.shared.failed(
				activity.id,
				message: .localized("This app is no longer in the Library, so it can't be signed.")
			)
			return
		}
		
		let activity = _activity(for: job, linkedApp: imported)
		if job.isKwill {
			_signKwill(uuid: uuid, for: job, activity: activity)
			return
		}
		busy.insert(job.uuid)
		_sign(imported, uuid: uuid, for: job, activity: activity, didSearch: didSearch)
	}
	
	private func _certificate(for identifier: String, remembered: String?) -> CertificatePair? {
		let certificates = Storage.shared.getAllCertificates()
		if
			let remembered,
			let match = certificates.first(where: { $0.uuid == remembered }),
			ProfileMatcher.problem(with: match, for: identifier) == nil
		{
			return match
		}
		return ProfileMatcher.bestIndex(
			in: certificates,
			for: identifier
		).map { certificates[$0] }
	}
	
	// MARK: Signing by hand
	
	private func _askToSign(
		_ uuid: String,
		for job: Job,
		activity: AppActivity,
		message: String? = nil
	) {
		busy.remove(job.uuid)
		_awaitingSigning[uuid] = job
		AppActivityCenter.shared.needsYou(
			activity.id,
			message: message ?? .localized("Open Library to pick how to sign this app.")
		) { [weak self] in
			guard let self else { return }
			guard Storage.shared.getImported(uuid) != nil else {
				self._awaitingSigning[uuid] = nil
				AppActivityCenter.shared.failed(
					activity.id,
					message: .localized("This app is no longer in the Library, so it can't be signed.")
				)
				return
			}
			self._askToSign(uuid, for: job, activity: activity, message: message)
		}
		if !steps.contains(.sign(uuid)) {
			steps.append(.sign(uuid))
		}
	}
	
	/// Finishes an update that was signed on the signing screen.
	/// - Returns: Whether the app was part of an update
	func didSignByHand(importedUUID: String?, signedUUID: String?) -> Bool {
		guard
			let importedUUID,
			let signedUUID,
			let job = _awaitingSigning.removeValue(forKey: importedUUID)
		else {
			// signed by hand after all, so its card has nothing left to ask
			let center = AppActivityCenter.shared
			if
				let importedUUID,
				let activity = center.activity(forAppUUID: importedUUID),
				case .needsYou = activity.stage
			{
				center.clear(activity)
			}
			return false
		}
		let activity = _activity(for: job)
		// the sign turn was let go when the signing screen took over
		_finish(job, importedUUID: importedUUID, signedUUID: signedUUID, activity: activity, ownsTurn: false)
		return true
	}
	
	// MARK: Finishing
	
	private func _finish(
		_ job: Job,
		importedUUID: String,
		signedUUID: String,
		activity: AppActivity,
		ownsTurn: Bool
	) {
		busy.remove(job.uuid)
		UpdateManager.shared.clear(job.uuid)
		
		// from here the card belongs to the signed app, so its Library row shows the work
		if let signed = Storage.shared.getSigned(signedUUID) {
			AppActivityCenter.shared.attach(
				id: activity.id,
				appUUID: signedUUID,
				name: signed.name,
				linkedApp: signed
			)
		}
		if let imported = Storage.shared.getImported(importedUUID) {
			OriginalArchive.retire(imported)
		}
		if !job.isNew {
			_replaced[signedUUID] = job.uuid
		}
		AppActivityCenter.shared.signFinished(activity.id)
		
		let wantsInstall = !job.isNew || job.isKwill || OptionsManager.shared.options.post_installAppAfterSigned
		if !wantsInstall {
			if ownsTurn {
				AppActivityCenter.shared.releaseSignTurn(activity.id)
			}
			AppActivityCenter.shared.done(activity.id, note: .localized("Signed"))
			dropReplacedVersions()
			return
		}
		
		guard KwillReadiness.snapshotInstallReady else {
			if ownsTurn {
				AppActivityCenter.shared.releaseSignTurn(activity.id)
			}
			AppActivityCenter.shared.needsYou(
				activity.id,
				message: .localized("Kwill needs installation set up before it can continue.")
			) {
				InstallCoordinator.shared.retryInstall(uuid: signedUUID)
			}
			KwillReadiness.shared.presentBlocked(requireInstall: true)
			dropReplacedVersions()
			return
		}
		guard let signed = Storage.shared.getSigned(signedUUID) else {
			// it vanished before the install could start
			if ownsTurn {
				AppActivityCenter.shared.releaseSignTurn(activity.id)
			}
			AppActivityCenter.shared.done(activity.id, note: .localized("Signed"))
			dropReplacedVersions()
			return
		}
		
		// the card follows it into installing; the sign turn passes straight on
		InstallCoordinator.shared.install(signed, activity: activity, ownsTurn: ownsTurn)
		dropReplacedVersions()
	}
	
	/// Only one version of an app can be installed, so an older one that isn't is just clutter.
	func dropReplacedVersions() {
		var newest: Set<String> = []
		for app in Storage.shared.getAllSigned() {
			guard let identifier = app.identifier else { continue }
			if newest.insert(identifier).inserted { continue }
			if !InstalledAppTracker.shared.isInstalled(uuid: app.uuid) {
				Storage.shared.deleteApp(for: app)
			}
		}
	}
	
	/// The old version stays until iOS has the new one.
	/// Kwill can't clean up after its own update, because iOS closes it for that. Once it
	/// opens again, only the copy that's running belongs in the Library.
	func removeOldKwillCopies() {
		let ownID = KwillUpdate.ownID
		let copies = Storage.shared.getAllSigned().filter { $0.identifier == ownID }
		guard let current = copies.first(where: { InstalledAppTracker.shared.isInstalled(uuid: $0.uuid) }) else { return }
		
		// a newer one that isn't installed yet stays
		for copy in copies where copy.uuid != current.uuid && !isInUse(copy.uuid) {
			let isOlder = (copy.date ?? .distantPast) < (current.date ?? .distantPast)
			if isOlder || KwillUpdate.buildNumber(of: copy) == KwillUpdate.build {
				Storage.shared.deleteApp(for: copy)
			}
		}
		for copy in Storage.shared.getAllImported() where copy.identifier == ownID && !isInUse(copy.uuid) {
			if KwillUpdate.buildNumber(of: copy) == KwillUpdate.build {
				Storage.shared.deleteApp(for: copy)
			}
		}
	}
	
	func isInUse(_ uuid: String?) -> Bool {
		guard let uuid else { return true }
		return busy.contains(uuid) || AppActivityCenter.shared.activity(forAppUUID: uuid) != nil
	}
	
	private func _removeReplaced() {
		for (new, old) in _replaced where InstalledAppTracker.shared.isInstalled(uuid: new) {
			_replaced[new] = nil
			if let app = Storage.shared.getSigned(old) {
				Storage.shared.deleteApp(for: app)
			} else if let app = Storage.shared.getImported(old) {
				Storage.shared.deleteApp(for: app)
			}
		}
		dropReplacedVersions()
	}
	
	func takeStep() -> Step? {
		steps.isEmpty ? nil : steps.removeFirst()
	}
}

// MARK: - Storage extension
extension Storage {
	func getSigned(_ uuid: String) -> Signed? {
		let request: NSFetchRequest<Signed> = Signed.fetchRequest()
		request.predicate = NSPredicate(format: "uuid == %@", uuid)
		request.fetchLimit = 1
		return try? context.fetch(request).first
	}
	
	/// The app with this UUID, signed or not
	func getLibraryApp(_ uuid: String) -> AppInfoPresentable? {
		if let signed = getSigned(uuid) {
			return signed
		}
		return getImported(uuid)
	}
	
	/// Newest first
	func getAllSigned() -> [Signed] {
		let request: NSFetchRequest<Signed> = Signed.fetchRequest()
		request.sortDescriptors = [NSSortDescriptor(keyPath: \Signed.date, ascending: false)]
		return (try? context.fetch(request)) ?? []
	}
	
	/// Newest first
	func getAllImported() -> [Imported] {
		let request: NSFetchRequest<Imported> = Imported.fetchRequest()
		request.sortDescriptors = [NSSortDescriptor(keyPath: \Imported.date, ascending: false)]
		return (try? context.fetch(request)) ?? []
	}
	
	func getImported(_ uuid: String) -> Imported? {
		let request: NSFetchRequest<Imported> = Imported.fetchRequest()
		request.predicate = NSPredicate(format: "uuid == %@", uuid)
		request.fetchLimit = 1
		return try? context.fetch(request).first
	}
}
