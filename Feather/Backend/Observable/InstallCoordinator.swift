//
//  InstallCoordinator.swift
//  Quill
//

import SwiftUI
import Combine
import CoreData
import IDeviceSwift
import NimbleExtensions
import NimbleViews
import OSLog

/// Runs an install for the progress card: package the app, hand it to iOS and
/// watch iOS finish it. One install at a time, on the activity center's turn,
/// so a second app waits where it can be seen. Decisions still ask with an
/// alert; everything else the card says in plain words. If anything fails or
/// goes quiet for too long, the card says what happened, with Try Again and
/// the install log to share.
@MainActor
final class InstallCoordinator: ObservableObject {
	static let shared = InstallCoordinator()
	
	/// The webview the Semi Local method needs, presented at the app root
	@Published var webviewURL: URL?
	
	private var _attempt: _Attempt?
	
	private init() {}
	
	/// One install in flight: its view model, its server and its timers.
	private final class _Attempt {
		let viewModel: InstallerStatusViewModel
		let installer: ServerInstaller?
		var cancellables: [AnyCancellable] = []
		var watchdog: Task<Void, Never>?
		var poll: Task<Void, Never>?
		
		init(viewModel: InstallerStatusViewModel, installer: ServerInstaller?) {
			self.viewModel = viewModel
			self.installer = installer
		}
	}
	
	/// The app's details, taken before the install starts so a delete along the
	/// way can't pull the ground out from under it.
	private struct _AppSnapshot {
		let uuid: String?
		let identifier: String?
		let version: String?
	}
	
	private var _installationMethod: Int {
		UserDefaults.standard.integer(forKey: "Feather.installationMethod")
	}
	
	private var _serverMethod: Int {
		UserDefaults.standard.integer(forKey: "Feather.serverMethod")
	}
	
	// MARK: Starting
	
	/// Install tapped in the Library.
	func startInstall(_ app: AppInfoPresentable) {
		guard let uuid = app.uuid, let name = app.name else { return }
		let center = AppActivityCenter.shared
		if let existing = center.activity(forAppUUID: uuid), existing.stage == .installing {
			// already on it
			return
		}
		let activity = center.registerInstall(appUUID: uuid, name: name, linkedApp: app)
		install(app, activity: activity, ownsTurn: false)
	}
	
	/// An install that carries on an activity the card already follows, such as
	/// Autopilot after signing. `ownsTurn` passes the sign-and-install turn on.
	func install(_ app: AppInfoPresentable, activity: AppActivity, ownsTurn: Bool) {
		if ownsTurn {
			_install(app: app, activity: activity)
			return
		}
		Task { @MainActor in
			await AppActivityCenter.shared.acquireSignTurn(activity.id)
			self._install(app: app, activity: activity)
		}
	}
	
	// MARK: Before the install
	
	private func _install(app: AppInfoPresentable, activity: AppActivity) {
		let center = AppActivityCenter.shared
		center.installing(activity.id)
		
		guard app.identifier != Bundle.main.bundleIdentifier! || _installationMethod == 1 else {
			UIAlertController.showAlertWithOk(
				title: .localized("Install"),
				message: .localized("You cannot update '%@' with itself, please use an alternative tool to update it.", arguments: Bundle.main.name)
			)
			center.remove(activity.id)
			return
		}
		
		guard QuillReadiness.snapshotInstallReady else {
			center.needsYou(activity.id, message: .localized("Quill needs installation set up before it can continue."))
			center.releaseSignTurn(activity.id)
			QuillReadiness.shared.presentBlocked(requireInstall: true)
			return
		}
		
		#if !targetEnvironment(macCatalyst)
		BackgroundAudioManager.shared.start()
		#endif
		
		let appURL = Storage.shared.getAppDirectory(for: app)
		let usesFullyLocal = _installationMethod == 0 && _serverMethod == 0
		Task { @MainActor in
			let (problems, needsSetup) = await Task.detached {
				InstallCheck.problems(appURL: appURL, usesFullyLocal: usesFullyLocal)
			}.value
			
			guard !problems.isEmpty else {
				self._package(app: app, activity: activity)
				return
			}
			self._needsDecision(app: app, activity: activity, problems: problems, needsSetup: needsSetup)
		}
	}
	
	/// iOS would refuse this app; let the person decide.
	private func _needsDecision(
		app: AppInfoPresentable,
		activity: AppActivity,
		problems: [String],
		needsSetup: Bool
	) {
		var message = problems.joined(separator: "\n\n")
		if needsSetup {
			message += "\n\n" + .localized("Finish setting up Fully Local first: Settings, Installation, Server & SSL.")
		}
		UIAlertController.showAlert(
			title: .localized("This Might Not Install"),
			message: message,
			style: .alert,
			actions: [
				UIAlertAction(title: .localized("Install Anyway"), style: .default) { _ in
					Task { @MainActor in
						self._package(app: app, activity: activity)
					}
				},
				UIAlertAction(title: .localized("Not Now"), style: .cancel) { _ in
					Task { @MainActor in
						AppActivityCenter.shared.remove(activity.id)
						#if !targetEnvironment(macCatalyst)
						BackgroundAudioManager.shared.stop()
						#endif
					}
				}
			]
		)
	}
	
	// MARK: The install itself
	
	/// A deleted app can't be installed; reading one that's gone would crash.
	private func _isAlive(_ app: AppInfoPresentable) -> Bool {
		guard let object = app as? NSManagedObject else { return true }
		return !object.isDeleted && object.managedObjectContext != nil
	}
	
	private func _package(app: AppInfoPresentable, activity: AppActivity) {
		guard _isAlive(app) else {
			_fail(
				activity,
				appUUID: activity.appUUID ?? "",
				message: .localized("This app is no longer in the Library, so it can't be installed.")
			)
			return
		}
		
		let appUUID = app.uuid ?? ""
		let snapshot = _AppSnapshot(uuid: app.uuid, identifier: app.identifier, version: app.version)
		let isIdevice = _installationMethod == 1
		let viewModel = InstallerStatusViewModel(isIdevice: isIdevice)
		
		let installer: ServerInstaller?
		if isIdevice {
			installer = nil
		} else {
			do {
				installer = try ServerInstaller(app: app, viewModel: viewModel)
			} catch {
				_fail(
					activity,
					appUUID: appUUID,
					message: .localized("Quill couldn't start the server it needs to install. %@", arguments: String(describing: error))
				)
				return
			}
		}
		
		let attempt = _Attempt(viewModel: viewModel, installer: installer)
		_attempt = attempt
		
		// tell the card what each step of the install is called
		attempt.cancellables = [
			viewModel.$status
				.receive(on: DispatchQueue.main)
				.sink { [weak self] status in
					guard let self, let current = self._attempt, current.viewModel === viewModel else { return }
					self._statusChanged(status, snapshot: snapshot, activity: activity, attempt: current)
				},
			viewModel.$packageProgress
				.receive(on: DispatchQueue.main)
				.sink { [weak self] progress in
					guard let self else { return }
					self._packageProgress(progress, activity: activity)
				},
			viewModel.$installProgress
				.receive(on: DispatchQueue.main)
				.sink { [weak self] progress in
					guard let self else { return }
					self._installProgress(progress, activity: activity)
				}
		]
		
		Task { @MainActor in
			do {
				let handler = ArchiveHandler(app: app, viewModel: viewModel)
				try await handler.move()
				let packageUrl = try await handler.archive(compressed: false)
				
				if isIdevice {
					let proxy = await InstallationProxy(viewModel: viewModel)
					try await proxy.install(
						at: packageUrl,
						suspend: snapshot.identifier == Bundle.main.bundleIdentifier!
					)
					return
				}
				
				installer?.packageUrl = packageUrl
				viewModel.status = .ready
			} catch {
				HeartbeatManager.shared.start(true)
				self._fail(
					activity,
					appUUID: appUUID,
					message: .localized("Quill couldn't package the app for installing. %@", arguments: String(describing: error))
				)
			}
		}
	}
	
	// MARK: What the steps are called
	
	private func _statusChanged(
		_ status: InstallerStatusViewModel.InstallerStatus,
		snapshot: _AppSnapshot,
		activity: AppActivity,
		attempt: _Attempt
	) {
		let center = AppActivityCenter.shared
		_watchdog(status, snapshot: snapshot, activity: activity, attempt: attempt)
		
		switch status {
		case .sendingPayload, .installing, .completed:
			InstalledAppTracker.shared.clearFailure(uuid: snapshot.uuid)
		default:
			break
		}
		
		switch status {
		case .none:
			// packaging; the package progress drives the card
			break
			
		case .ready:
			guard let installer = attempt.installer else { return }
			installer.beginLog()
			center.installDetail(activity.id, note: .localized("Handing over to iOS"))
			if _serverMethod == 0, ServerInstaller.getUrl("server", ext: "crt") == nil {
				// Fully Local needs its certificate before iOS will talk to us
				_stall(activity, snapshot: snapshot, installer: installer, offerServerSwitch: true)
				return
			}
			if _serverMethod == 0 {
				UIApplication.shared.open(URL(string: installer.iTunesLink)!)
			} else {
				webviewURL = installer.pageEndpoint
			}
			
		case .sendingManifest:
			center.installDetail(activity.id, note: .localized("Sending app info to iOS"))
			
		case .sendingPayload:
			center.installDetail(activity.id, note: .localized("Sending the app to iOS"))
			if _serverMethod == 1 {
				webviewURL = nil
			}
			
		case .installing:
			center.installDetail(activity.id, note: .localized("iOS is installing"))
			if attempt.poll == nil, let bundleID = snapshot.identifier {
				attempt.poll = _startPolling(bundleID: bundleID, viewModel: attempt.viewModel)
			}
			
		case .completed:
			attempt.poll?.cancel()
			attempt.watchdog?.cancel()
			attempt.installer?.log.installed()
			InstalledAppTracker.shared.rememberInstalled(
				uuid: snapshot.uuid,
				bundleID: snapshot.identifier,
				version: snapshot.version
			)
			InstalledAppTracker.shared.refresh()
			_attempt = nil
			webviewURL = nil
			#if !targetEnvironment(macCatalyst)
			BackgroundAudioManager.shared.stop()
			#endif
			center.releaseSignTurn(activity.id)
			center.done(activity.id, note: .localized("Installed"))
			
		case .broken(let error):
			_fail(activity, appUUID: snapshot.uuid ?? "", message: error.localizedDescription)
		}
	}
	
	private func _packageProgress(_ progress: Double, activity: AppActivity) {
		guard let attempt = _attempt, case .none = attempt.viewModel.status else { return }
		activity.progress = progress
		activity.moved()
	}
	
	private func _installProgress(_ progress: Double, activity: AppActivity) {
		guard let attempt = _attempt, case .installing = attempt.viewModel.status else { return }
		activity.progress = progress
		activity.moved()
	}
	
	// MARK: Keeping an eye on the time
	
	/// Every wait has a way out: if a step that depends on iOS or the network
	/// goes quiet for two minutes, the card says it's stuck.
	private func _watchdog(
		_ status: InstallerStatusViewModel.InstallerStatus,
		snapshot: _AppSnapshot,
		activity: AppActivity,
		attempt: _Attempt
	) {
		attempt.watchdog?.cancel()
		
		let installer = attempt.installer
		let tracksActivity: Bool
		switch status {
		case .sendingPayload:
			tracksActivity = installer != nil
		case .ready, .sendingManifest:
			tracksActivity = false
		case .installing, .completed, .broken, .none:
			return
		}
		
		let started = Date()
		attempt.watchdog = Task { @MainActor in
			while !Task.isCancelled {
				try? await Task.sleep(nanoseconds: 1_000_000_000)
				guard !Task.isCancelled else { return }
				let last = tracksActivity
					? max(started, installer?.lastActivity ?? started)
					: started
				if Date().timeIntervalSince(last) >= 120 {
					guard !activity.isSettled else { return }
					self._stall(activity, snapshot: snapshot, installer: installer, offerServerSwitch: false)
					return
				}
			}
		}
	}
	
	/// The install stopped talking. The card says what the log found.
	private func _stall(
		_ activity: AppActivity,
		snapshot: _AppSnapshot,
		installer: ServerInstaller?,
		offerServerSwitch: Bool
	) {
		let relation = InstalledAppTracker.shared.relation(bundleID: snapshot.identifier, version: snapshot.version)
		let extra: String
		switch relation {
		case .unknown, .older:
			extra = " " + .localized("An older copy may already be installed. It may have been signed differently; iOS won't replace it, so it has to be deleted first, which erases its data.")
		case .same:
			extra = " " + .localized("The app may already be installed.")
		default:
			extra = ""
		}
		
		let verdict = installer?.log.verdict ?? .localized("The install stopped responding.")
		_fail(activity, appUUID: snapshot.uuid ?? "", message: verdict + extra)
		
		if offerServerSwitch {
			let uuid = snapshot.uuid ?? ""
			activity.secondary = (
				title: .localized("Switch to Semi Local"),
				action: { [weak self] in
					UserDefaults.standard.set(1, forKey: "Feather.serverMethod")
					self?._retryInstall(uuid: uuid)
				}
			)
		}
	}
	
	/// Watching iOS finish the install, with its own way out if it never starts
	/// or never moves.
	private func _startPolling(bundleID: String, viewModel: InstallerStatusViewModel) -> Task<Void, Never> {
		Task.detached(priority: .background) {
			var hasStarted = false
			var lastProgress = 0.0
			var lastChange = Date()
			
			while !Task.isCancelled {
				let rawProgress = await UIApplication.installProgress(for: bundleID) ?? 0.0
				
				if rawProgress > 0 {
					hasStarted = true
				}
				if abs(rawProgress - lastProgress) > 0.0001 {
					lastProgress = rawProgress
					lastChange = Date()
				}
				if Date().timeIntervalSince(lastChange) > 120, !hasStarted {
					await MainActor.run {
						viewModel.status = .broken(NSError(domain: "QuillInstall", code: 1, userInfo: [NSLocalizedDescriptionKey: String.localized("iOS didn't start installing. An older copy may already be installed. It may have been signed differently; iOS won't replace it, so it has to be deleted first, which erases its data.")]))
					}
					break
				}
				if Date().timeIntervalSince(lastChange) > 120, hasStarted, rawProgress > 0 {
					await MainActor.run {
						viewModel.status = .broken(NSError(domain: "QuillInstall", code: 2, userInfo: [NSLocalizedDescriptionKey: String.localized("Installing stopped making progress.")]))
					}
					break
				}
				
				let progress = await hasStarted
					? min(1.0, max(0.0, (rawProgress - 0.6) / 0.3))
					: 0.0
				
				Logger.misc.info("Install progress for \(bundleID): \(progress)")
				
				await MainActor.run {
					viewModel.installProgress = progress
				}
				
				if hasStarted && rawProgress == 0 {
					await MainActor.run {
						viewModel.installProgress = 1.0
						viewModel.status = .completed(.success(()))
					}
					break
				}
				
				try? await Task.sleep(nanoseconds: 1_000_000) // 1 ms
			}
		}
	}
	
	// MARK: Endings
	
	private func _fail(_ activity: AppActivity, appUUID: String, message: String) {
		// the install log, when the install got far enough to make one
		if let url = _attempt?.installer?.log.fileURL {
			activity.logExtras = [url]
		}
		_attempt?.poll?.cancel()
		_attempt?.watchdog?.cancel()
		_attempt = nil
		webviewURL = nil
		#if !targetEnvironment(macCatalyst)
		BackgroundAudioManager.shared.stop()
		#endif
		
		AppActivityCenter.shared.releaseSignTurn(activity.id)
		AppActivityCenter.shared.failed(activity.id, message: message) { [weak self] in
			self?._retryInstall(uuid: appUUID)
		}
	}
	
	/// Try Again after an install went wrong. The app may have been deleted
	/// while the card was showing what happened.
	func _retryInstall(uuid: String) {
		let center = AppActivityCenter.shared
		guard
			let app: AppInfoPresentable = Storage.shared.getSigned(uuid) ?? Storage.shared.getImported(uuid),
			let name = app.name
		else {
			let activity = center.registerInstall(appUUID: uuid, name: .localized("Unknown"), linkedApp: nil)
			center.failed(activity.id, message: .localized("This app is no longer in the Library, so it can't be installed."))
			center.releaseSignTurn(activity.id)
			return
		}
		
		let activity = center.registerInstall(appUUID: uuid, name: name, linkedApp: app)
		install(app, activity: activity, ownsTurn: false)
	}
}

// MARK: - Webview

/// The Semi Local method needs Safari to ask for the app; presented over
/// whatever is on screen.
struct InstallWebviewModifier: ViewModifier {
	@ObservedObject private var _coordinator = InstallCoordinator.shared
	
	func body(content: Content) -> some View {
		content
			.sheet(isPresented: _isPresenting) {
				if let url = _coordinator.webviewURL {
					SafariRepresentableView(url: url).ignoresSafeArea()
				}
			}
	}
	
	private var _isPresenting: Binding<Bool> {
		Binding(
			get: { _coordinator.webviewURL != nil },
			set: { showing in
				if !showing {
					_coordinator.webviewURL = nil
				}
			}
		)
	}
}

extension View {
	/// Shows the Semi Local install webview whenever the coordinator needs it.
	func installWebview() -> some View {
		modifier(InstallWebviewModifier())
	}
}
