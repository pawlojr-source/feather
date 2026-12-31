//
//  AppUpdater.swift
//  Quill
//

import Combine
import CoreData
import UIKit

/// Downloads an update, signs it the way the app was signed last time and hands it to
/// the Library to install. Anything it can't settle by itself goes to the signing screen.
@MainActor
final class AppUpdater: ObservableObject {
	static let shared = AppUpdater()
	
	enum Step: Equatable {
		case sign(String)
		case install(String)
	}
	
	private struct Job {
		let uuid: String
		let identifier: String?
		let isSigned: Bool
		let name: String
		/// Just imported, rather than an update to an app that was already here
		var isNew = false
	}
	
	/// Apps being updated right now, by the UUID of the version they had
	@Published private(set) var busy: Set<String> = []
	/// Screens the Library should show next
	@Published private(set) var steps: [Step] = []
	
	private var _downloads: [String: Job] = [:]
	private var _awaitingSigning: [String: Job] = [:]
	private var _observer: AnyCancellable?
	
	/// Old versions to remove once the new one is installed, as [new: old]
	private static let _replacedKey = "Quill.replacedApps"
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
		guard let uuid = app.uuid, !busy.contains(uuid), QuillReadiness.snapshotReady else {
			if !QuillReadiness.snapshotReady { QuillReadiness.shared.presentBlocked() }
			return
		}
		
		guard let download = DownloadManager.shared.startDownload(
			from: update.downloadURL,
			id: "FeatherManualDownload_Update_\(uuid)",
			sourceProvenance: update.sourceProvenance
		) else { return }
		busy.insert(uuid)
		_downloads[download.id] = Job(
			uuid: uuid,
			identifier: app.identifier,
			isSigned: app.isSigned,
			name: app.name ?? update.appName
		)
	}
	
	/// Called for every download. A cancelled one has neither a UUID nor a message.
	func downloadEnded(id: String, importedUUID: String?, message: String?) {
		guard let job = _downloads.removeValue(forKey: id) else {
			if let importedUUID {
				_signIfAutomatic(importedUUID)
			}
			return
		}
		
		guard let importedUUID, let imported = Storage.shared.getImported(importedUUID) else {
			busy.remove(job.uuid)
			if let message {
				_alert(job, message)
			}
			return
		}
		_sign(imported, uuid: importedUUID, for: job)
	}
	
	// MARK: Autopilot
	
	private func _signIfAutomatic(_ uuid: String) {
		guard
			OptionsManager.shared.options.autopilot_signImported,
			let imported = Storage.shared.getImported(uuid)
		else {
			return
		}
		let relation = InstalledAppTracker.shared.relation(bundleID: imported.identifier, version: imported.version)
		if relation == .same {
			return
		}
		if relation == .older {
			UIAlertController.showAlertWithOk(
				title: .localized("Older Version"),
				message: .localized("This is older than the version already installed. Autopilot left it alone; open it in Library to install it anyway.")
			)
			return
		}
		busy.insert(uuid)
		_sign(imported, uuid: uuid, for: Job(
			uuid: uuid,
			identifier: imported.identifier,
			isSigned: false,
			name: imported.name ?? .localized("Unknown"),
			isNew: true
		))
	}
	
	/// The usual options, with the user's rules for names and identifiers applied
	private func _defaults(for app: Imported) -> SigningMemory {
		var options = OptionsManager.shared.options
		options.appIdentifier = app.identifier.flatMap { options.identifiers[$0] }
		options.appName = app.name.flatMap { options.displayNames[$0] }
		return SigningMemory(options: options)
	}
	
	private func _sign(_ imported: Imported, uuid: String, for job: Job, didSearch: Bool = false) {
		guard
			let memory = SigningMemory.load(for: job.identifier, signed: job.isSigned)
				?? (job.isNew ? _defaults(for: imported) : nil),
			memory.options.signingOption == .default
		else {
			_askToSign(uuid, for: job)
			return
		}
		
		var options = memory.options
		if options.signingOption == .default, !QuillReadiness.snapshotSigningReady {
			busy.remove(job.uuid)
			QuillReadiness.shared.presentBlocked(requireSigning: true)
			return
		}
		if options.signingOption == .onlyModify, !QuillReadiness.snapshotInstallReady {
			busy.remove(job.uuid)
			QuillReadiness.shared.presentBlocked(requireInstall: true)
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
					self._sign(imported, uuid: uuid, for: job, didSearch: true)
				}
				return
			}
			
			_alert(job, .localized("None of your certificates cover this app, or they've expired. Pick one to finish signing it."))
			_askToSign(uuid, for: job)
			return
		}
		
		var signedUUID: String?
		FR.signPackageFile(
			imported,
			using: options,
			icon: memory.icon,
			certificate: certificate,
			didSign: { signedUUID = $0 }
		) { error in
			let newUUID = signedUUID
			let message = error?.localizedDescription
			Task { @MainActor in
				guard message == nil, let newUUID else {
					self.busy.remove(job.uuid)
					self._alert(job, message ?? String.localized("Signing failed."))
					return
				}
				self._finish(job, importedUUID: uuid, signedUUID: newUUID)
			}
		}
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
	
	private func _askToSign(_ uuid: String, for job: Job) {
		busy.remove(job.uuid)
		_awaitingSigning[uuid] = job
		steps.append(.sign(uuid))
	}
	
	/// Finishes an update that was signed on the signing screen.
	/// - Returns: Whether the app was part of an update
	func didSignByHand(importedUUID: String?, signedUUID: String?) -> Bool {
		guard
			let importedUUID,
			let signedUUID,
			let job = _awaitingSigning.removeValue(forKey: importedUUID)
		else {
			return false
		}
		_finish(job, importedUUID: importedUUID, signedUUID: signedUUID)
		return true
	}
	
	// MARK: Finishing
	
	private func _finish(_ job: Job, importedUUID: String, signedUUID: String) {
		busy.remove(job.uuid)
		UpdateManager.shared.clear(job.uuid)
		
		if let imported = Storage.shared.getImported(importedUUID) {
			OriginalArchive.retire(imported)
		}
		if !job.isNew {
			_replaced[signedUUID] = job.uuid
		}
		if !job.isNew || OptionsManager.shared.options.post_installAppAfterSigned {
			if QuillReadiness.snapshotInstallReady {
				steps.append(.install(signedUUID))
			} else {
				QuillReadiness.shared.presentBlocked(requireInstall: true)
			}
		}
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
	
	private func _alert(_ job: Job, _ message: String) {
		UIAlertController.showAlertWithOk(
			title: .localized(job.isNew ? "Couldn't Sign %@" : "Couldn't Update %@", arguments: job.name),
			message: message
		)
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
	
	/// Newest first
	func getAllSigned() -> [Signed] {
		let request: NSFetchRequest<Signed> = Signed.fetchRequest()
		request.sortDescriptors = [NSSortDescriptor(keyPath: \Signed.date, ascending: false)]
		return (try? context.fetch(request)) ?? []
	}
	
	func getImported(_ uuid: String) -> Imported? {
		let request: NSFetchRequest<Imported> = Imported.fetchRequest()
		request.predicate = NSPredicate(format: "uuid == %@", uuid)
		request.fetchLimit = 1
		return try? context.fetch(request).first
	}
}
