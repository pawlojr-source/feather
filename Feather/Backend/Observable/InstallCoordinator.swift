//
//  InstallCoordinator.swift
//  Kwill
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
	@MainActor
	private final class _Attempt {
		let activity: AppActivity
		let viewModel: InstallerStatusViewModel
		let installer: ServerInstaller?
		var cancellables: [AnyCancellable] = []
		var watchdog: Task<Void, Never>?
		var poll: Task<Void, Never>?
		/// The last time this install got anywhere
		var lastMovement = Date()
		/// Packaging is over; what follows depends on iOS or the network
		var isPackaged = false
		/// The person cancelled while packaging, which has to finish first
		var isCancelled = false
		/// The person was told that packaging is taking a while
		var saidSlow = false
		/// Ready for iOS, but Kwill isn't on screen to ask
		var isWaitingForReturn = false
		/// iOS reported some progress of its own
		var hasStartedInstalling = false
		/// The packed copy, which is no use to anyone once this is over
		var package: URL?
		
		init(activity: AppActivity, viewModel: InstallerStatusViewModel, installer: ServerInstaller?) {
			self.activity = activity
			self.viewModel = viewModel
			self.installer = installer
		}
		
		deinit {
			guard let package else { return }
			try? FileManager.default.removeItem(at: package.deletingLastPathComponent())
		}
	}
	
	/// The app's details, taken before the install starts so a delete along the
	/// way can't pull the ground out from under it.
	private struct _AppSnapshot {
		let uuid: String?
		let identifier: String?
		let version: String?
		/// Installed from the file it came as
		let isAsIs: Bool
	}
	
	/// Whether an install is under way that needs Kwill kept awake
	var isInstalling: Bool { _attempt != nil }
	
	private var _installationMethod: Int {
		UserDefaults.standard.integer(forKey: "Feather.installationMethod")
	}
	
	/// The iDevice and On-Device methods, which talk to iOS directly
	private var _isDirect: Bool {
		_installationMethod != 0
	}
	
	private var _serverMethod: Int {
		UserDefaults.standard.integer(forKey: "Feather.serverMethod")
	}
	
	// MARK: Starting
	
	/// Install tapped in the Library.
	func startInstall(_ app: AppInfoPresentable) {
		guard let uuid = app.uuid, let name = app.name else { return }
		let center = AppActivityCenter.shared
		if let existing = center.activity(forAppUUID: uuid), !existing.isSettled {
			// already on it, unless it's the one waiting for the person
			guard case .needsYou = existing.stage else { return }
		}
		if app.identifier == Bundle.main.bundleIdentifier, WorkGuard.isAnythingRunning() {
			WorkGuard.explainUpdateWaits()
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
			guard await AppActivityCenter.shared.acquireSignTurn(activity.id) else { return }
			self._install(app: app, activity: activity)
		}
	}
	
	// MARK: Before the install
	
	private func _install(app: AppInfoPresentable, activity: AppActivity) {
		let center = AppActivityCenter.shared
		// cancelled just as its turn came
		guard _isCurrent(activity) else { return }
		guard _isAlive(app) else {
			// deleted from the Library while it waited
			center.remove(activity.id)
			return
		}
		center.installing(activity.id)
		if app.identifier == Bundle.main.bundleIdentifier, _isDirect {
			center.lockForUpdate(activity)
		}
		
		guard app.identifier != Bundle.main.bundleIdentifier! || _isDirect else {
			UIAlertController.showAlertWithOk(
				title: .localized("Install"),
				message: .localized("You cannot update '%@' with itself, please use an alternative tool to update it.", arguments: Bundle.main.name)
			)
			center.remove(activity.id)
			return
		}
		
		let isAsIs = AppStoreCopy.isLocked(app)
		guard !isAsIs || _isDirect else {
			center.remove(activity.id)
			// says which method it needs
			AppStoreCopy.install(app)
			return
		}
		
		guard KwillReadiness.snapshotInstallReady else {
			let uuid = app.uuid ?? ""
			center.needsYou(
				activity.id,
				message: .localized("Kwill needs installation set up before it can continue.")
			) { [weak self] in
				self?.retryInstall(uuid: uuid)
			}
			center.releaseSignTurn(activity.id)
			KwillReadiness.shared.presentBlocked(requireInstall: true)
			return
		}
		
		#if !targetEnvironment(macCatalyst)
		BackgroundAudioManager.shared.start()
		#endif
		
		let appURL = Storage.shared.getAppDirectory(for: app)
		let usesFullyLocal = !_isDirect && _serverMethod == 0
		let isDirect = _isDirect
		Task { @MainActor in
			if isDirect {
				let (isReachable, problem) = await self._connect(for: activity)
				guard self._isCurrent(activity) else { return }
				guard isReachable else {
					self._needsVPN(uuid: app.uuid ?? "", activity: activity, problem: problem)
					return
				}
			}
			let (problems, needsSetup) = await Task.detached {
				InstallCheck.problems(appURL: appURL, usesFullyLocal: usesFullyLocal, isAppStoreCopy: isAsIs)
			}.value
			
			// cancelled during the check
			guard self._isCurrent(activity) else { return }
			guard !problems.isEmpty else {
				self._package(app: app, activity: activity)
				return
			}
			self._needsDecision(app: app, activity: activity, problems: problems, needsSetup: needsSetup)
		}
	}
	
	/// Uses whichever local VPN is already on, or turns on Kwill's own.
	private func _connect(for activity: AppActivity) async -> (isReachable: Bool, problem: String?) {
		func isReachable() async -> Bool {
			await Task.detached { HeartbeatManager.shared.isTunnelReachable() }.value
		}
		
		if await isReachable() { return (true, nil) }
		guard WiFiStatus.shared.isConnected else {
			return (false, .localized("Connect to Wi-Fi and Kwill will continue."))
		}
		guard KwillVPN.isAvailable else { return (false, nil) }
		AppActivityCenter.shared.installDetail(activity.id, note: .localized("Turning on Kwill's VPN"))
		do {
			try await KwillVPN.shared.connect()
		} catch {
			return (false, error.localizedDescription)
		}
		// the route can take a moment after the VPN says it's connected
		let giveUp = Date().addingTimeInterval(8)
		var reason: String?
		repeat {
			reason = await Task.detached { HeartbeatManager.shared.tunnelProblem() }.value
			if reason == nil { return (true, nil) }
			try? await Task.sleep(nanoseconds: 500_000_000)
		} while Date() < giveUp && !Task.isCancelled
		
		let isOnWiFi = ServerInstaller.isOnWiFi
		activity.log.note("The VPN connected, but nothing answered (\(reason ?? "?")). Wi-Fi: \(isOnWiFi ? "on" : "off")")
		return (false, isOnWiFi
			? .localized("Kwill's VPN is on, but this iPhone didn't answer. Turn Wi-Fi off and on, then tap Continue.")
			: .localized("You're not on Wi-Fi, and iOS usually needs it for this kind of install. Connect to Wi-Fi, then tap Continue."))
	}
	
	/// Better to ask before packaging than to fail after it.
	private func _needsVPN(uuid: String, activity: AppActivity, problem: String?) {
		#if !targetEnvironment(macCatalyst)
		BackgroundAudioManager.shared.stop()
		#endif
		let center = AppActivityCenter.shared
		center.needsYou(
			activity.id,
			message: problem ?? (LocalVPN.isAnyOn
				? .localized("The VPN that's on isn't a local VPN. Turn on LocalDevVPN and Kwill will continue.")
				: .localized("Turn on your local VPN and Kwill will continue."))
		) { [weak self] in
			self?.retryInstall(uuid: uuid)
		}
		center.releaseSignTurn(activity.id)
		
		// another VPN is only the answer when Kwill has none of its own
		if !KwillVPN.isAvailable {
			activity.needsVPN = true
			if LocalVPN.hasApp {
				activity.secondary = (title: .localized("Turn On VPN"), action: { LocalVPN.openApp() })
			} else if !activity.updatesKwill {
				activity.secondary = (
					title: .localized("Use Server Instead"),
					action: { [weak self] in self?.switchToServer(uuid: uuid) }
				)
			}
		}
		
		// picks up by itself once the VPN is on; Continue still works in the meantime
		Task { @MainActor in
			let wasOffWiFi = !WiFiStatus.shared.isConnected
			let giveUp = Date().addingTimeInterval(600)
			while Date() < giveUp {
				try? await Task.sleep(nanoseconds: 2_000_000_000)
				guard self._isCurrent(activity), case .needsYou = activity.stage else { return }
				guard UIApplication.shared.applicationState == .active else { continue }
				if wasOffWiFi, WiFiStatus.shared.isConnected, KwillVPN.isAvailable {
					// Wi-Fi was all that was missing; Kwill turns its VPN on itself
					center.resume(activity)
					return
				}
				if await Task.detached(operation: { HeartbeatManager.shared.isTunnelReachable() }).value {
					center.resume(activity)
					return
				}
			}
		}
	}
	
	/// iOS would refuse this app; let the person decide.
	private func _needsDecision(
		app: AppInfoPresentable,
		activity: AppActivity,
		problems: [String],
		needsSetup: Bool
	) {
		var actions: [UIAlertAction] = []
		if needsSetup {
			let uuid = app.uuid ?? ""
			actions.append(UIAlertAction(title: .localized("Finish Setup"), style: .default) { _ in
				Task { @MainActor in
					self._finishSetup(uuid: uuid, activity: activity)
				}
			})
		}
		UIAlertController.showAlert(
			title: .localized("This Might Not Install"),
			message: problems.joined(separator: "\n\n"),
			style: .alert,
			actions: actions + [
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
	
	/// Opens the Installation settings. The app lets the next one go ahead, and
	/// Continue on its card starts the install again.
	private func _finishSetup(uuid: String, activity: AppActivity) {
		guard _isCurrent(activity) else { return }
		#if !targetEnvironment(macCatalyst)
		BackgroundAudioManager.shared.stop()
		#endif
		let center = AppActivityCenter.shared
		center.needsYou(
			activity.id,
			message: .localized("Finish setting up installation, then tap Continue.")
		) { [weak self] in
			self?.retryInstall(uuid: uuid)
		}
		center.releaseSignTurn(activity.id)
		
		let setup = NBNavigationView(.localized("Installation"), displayMode: .inline) {
			InstallationView()
				.toolbar {
					NBToolbarButton(role: .close)
				}
		}
		UIApplication.topViewController()?.present(UIHostingController(rootView: setup), animated: true)
	}
	
	// MARK: Cancelling
	
	/// False once the card was cancelled or cleared
	private func _isCurrent(_ activity: AppActivity) -> Bool {
		AppActivityCenter.shared.activity(for: activity.id) === activity
	}
	
	/// The stop button on the ring. iOS never says when its own install prompt was
	/// cancelled, so this is how the person lets the next app go ahead.
	func cancel(_ activity: AppActivity) {
		guard _isCurrent(activity) else { return }
		switch activity.stage {
		case .waiting:
			// nothing has started; whatever is installing now isn't affected
			AppActivityCenter.shared.remove(activity.id)
		case .installing:
			if let attempt = _attempt, attempt.activity !== activity {
				// another app has the turn; this one hadn't started yet
				AppActivityCenter.shared.remove(activity.id)
				return
			}
			if let attempt = _attempt, !attempt.isPackaged {
				// packaging can't be interrupted, so it keeps its turn until it's over
				attempt.isCancelled = true
				activity.isCancelling = true
				activity.progress = nil
				activity.progressNote = .localized("Cancelling")
				activity.log.note("Cancelled; waiting for packaging to stop")
				return
			}
			_endCancelled(activity)
		default:
			break
		}
	}
	
	private func _endCancelled(_ activity: AppActivity) {
		var mayStillFinish = false
		switch _attempt?.viewModel.status {
		case .sendingPayload, .installing: mayStillFinish = true
		default: break
		}
		let name = activity.name
		
		_attempt?.installer?.log.note("Cancelled in Kwill")
		_attempt?.poll?.cancel()
		_attempt?.watchdog?.cancel()
		_attempt = nil
		webviewURL = nil
		KwillVPN.shared.turnOffWhenIdle()
		#if !targetEnvironment(macCatalyst)
		BackgroundAudioManager.shared.stop()
		#endif
		InstalledAppTracker.shared.refresh()
		// also passes the turn to the next app
		AppActivityCenter.shared.remove(activity.id)
		
		if mayStillFinish {
			UIAlertController.showAlertWithOk(
				title: .localized("Stopped Waiting"),
				message: .localized("iOS already has %@ and may still finish installing it. Check your Home Screen.", arguments: name)
			)
		}
	}
	
	// MARK: The install itself
	
	/// A deleted app can't be installed; reading one that's gone would crash.
	private func _isAlive(_ app: AppInfoPresentable) -> Bool {
		guard let object = app as? NSManagedObject else { return true }
		return !object.isDeleted && object.managedObjectContext != nil
	}
	
	private func _package(app: AppInfoPresentable, activity: AppActivity) {
		guard _isCurrent(activity) else { return }
		guard _isAlive(app) else {
			_fail(
				activity,
				attempt: nil,
				appUUID: activity.appUUID ?? "",
				message: .localized("This app is no longer in the Library, so it can't be installed.")
			)
			return
		}
		
		let appUUID = app.uuid ?? ""
		let isAsIs = AppStoreCopy.isLocked(app)
		let original = isAsIs ? AppStoreCopy.original(of: app) : nil
		guard !isAsIs || original != nil else {
			_fail(
				activity,
				attempt: nil,
				appUUID: appUUID,
				message: .localized("Kwill needs the original file to install an App Store copy. Import it again.")
			)
			return
		}
		let snapshot = _AppSnapshot(uuid: app.uuid, identifier: app.identifier, version: app.version, isAsIs: isAsIs)
		let isIdevice = _isDirect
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
					attempt: nil,
					appUUID: appUUID,
					message: .localized("Kwill couldn't start the server it needs to install. %@", arguments: Self._describe(error))
				)
				return
			}
		}
		
		let attempt = _Attempt(activity: activity, viewModel: viewModel, installer: installer)
		_attempt = attempt
		
		// say what each step of the install is called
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
					guard let self, let current = self._attempt, current.viewModel === viewModel else { return }
					self._packageProgress(progress, activity: activity, attempt: current)
				},
			viewModel.$uploadProgress
				.receive(on: DispatchQueue.main)
				.sink { [weak self] progress in
					guard let self, let current = self._attempt, current.viewModel === viewModel else { return }
					self._uploadProgress(progress, activity: activity, attempt: current)
				},
			viewModel.$installProgress
				.receive(on: DispatchQueue.main)
				.sink { [weak self] progress in
					guard let self, let current = self._attempt, current.viewModel === viewModel else { return }
					self._installProgress(progress, activity: activity, attempt: current)
				}
		]
		_watch(attempt, snapshot: snapshot, activity: activity)
		
		Task { @MainActor in
			do {
				let packageUrl: URL
				if let original {
					// the Library's own file, so the attempt mustn't clean it up
					packageUrl = original
				} else {
					let handler = ArchiveHandler(app: app, viewModel: viewModel)
					packageUrl = try await handler.archive(compressed: false)
					attempt.package = packageUrl
				}
				attempt.isPackaged = true
				attempt.lastMovement = Date()
				if attempt.isCancelled {
					self._endCancelled(activity)
					return
				}
				
				if isIdevice {
					let proxy = InstallationProxy(viewModel: viewModel)
					try await proxy.install(at: packageUrl)
					return
				}
				
				installer?.packageUrl = packageUrl
				viewModel.status = .ready
			} catch {
				// a late error must not disturb whatever is installing by now
				guard self._attempt === attempt else { return }
				if attempt.isCancelled {
					self._endCancelled(activity)
					return
				}
				HeartbeatManager.shared.start(true)
				self._fail(
					activity,
					attempt: attempt,
					appUUID: appUUID,
					message: attempt.isPackaged
						? .localized("Kwill couldn't install the app. %@", arguments: Self._describeInstall(error))
						: .localized("Kwill couldn't package the app for installing. %@", arguments: Self._describe(error))
				)
			}
		}
	}
	
	/// Most of the time a connection that stops working does so after an update of iOS.
	private static func _describeInstall(_ error: Error) -> String {
		switch error as? DeviceConnectionError {
		case .refused, .pairingUnreadable:
			guard SystemChange.brokeInstalls else { return _describe(error) }
			return .localized("This worked before iOS was updated, and updates can undo the pairing. Pair again in Settings, Installation.")
		default:
			return _describe(error)
		}
	}
	
	private static func _describe(_ error: Error) -> String {
		if let description = (error as? LocalizedError)?.errorDescription { return description }
		// iOS explains its own errors in words; the others only have a name
		return type(of: error) is NSError.Type ? error.localizedDescription : String(describing: error)
	}
	
	// MARK: What the steps are called
	
	private func _statusChanged(
		_ status: InstallerStatusViewModel.InstallerStatus,
		snapshot: _AppSnapshot,
		activity: AppActivity,
		attempt: _Attempt
	) {
		let center = AppActivityCenter.shared
		attempt.lastMovement = Date()
		if case .none = status {
			// packaging; the package progress drives the card
			return
		}
		// the last step's bar says nothing about this one
		activity.progress = nil
		
		switch status {
		case .sendingPayload, .installing, .completed:
			InstalledAppTracker.shared.clearFailure(uuid: snapshot.uuid)
		default:
			break
		}
		
		switch status {
		case .none:
			break
			
		case .ready:
			guard let installer = attempt.installer else { return }
			installer.beginLog()
			center.installDetail(activity.id, note: .localized("Handing over to iOS"))
			if _serverMethod == 0, ServerInstaller.getUrl("server", ext: "crt") == nil {
				// Fully Local needs its certificate before iOS will talk to us
				_stall(activity, snapshot: snapshot, attempt: attempt, offerServerSwitch: true)
				return
			}
			_handOver(installer, activity: activity, attempt: attempt)
			
		case .sendingManifest:
			center.installDetail(activity.id, note: .localized("Sending app info to iOS"))
			
		case .sendingPayload:
			center.installDetail(activity.id, note: .localized("Sending the app to iOS"))
			if _serverMethod == 1 {
				webviewURL = nil
			}
			
		case .installing:
			center.installDetail(activity.id, note: .localized("iOS is installing"))
			if snapshot.identifier == Bundle.main.bundleIdentifier {
				KwillUpdate.willInstall(uuid: snapshot.uuid)
				_closeForUpdate(activity: activity, attempt: attempt)
			}
			// the direct methods hear from iOS themselves
			if attempt.installer != nil, attempt.poll == nil, let bundleID = snapshot.identifier {
				attempt.poll = _startPolling(bundleID: bundleID, viewModel: attempt.viewModel) { [weak attempt] in
					attempt?.lastMovement = Date()
					attempt?.hasStartedInstalling = true
				}
			}
			
		case .completed:
			attempt.poll?.cancel()
			attempt.watchdog?.cancel()
			attempt.installer?.log.installed()
			if attempt.installer == nil { SystemChange.installWorked() }
			if snapshot.isAsIs {
				InstalledAppTracker.shared.rememberAsIs(uuid: snapshot.uuid, bundleID: snapshot.identifier)
			} else {
				InstalledAppTracker.shared.forgetAsIs(snapshot.identifier)
			}
			InstalledAppTracker.shared.rememberInstalled(
				uuid: snapshot.uuid,
				bundleID: snapshot.identifier,
				version: snapshot.version
			)
			InstalledAppTracker.shared.refresh()
			_attempt = nil
			webviewURL = nil
			KwillVPN.shared.turnOffWhenIdle()
			#if !targetEnvironment(macCatalyst)
			BackgroundAudioManager.shared.stop()
			#endif
			center.releaseSignTurn(activity.id)
			UINotificationFeedbackGenerator().notificationOccurred(.success)
			center.done(activity.id, note: activity.isUpdate ? .localized("Updated") : .localized("Installed"))
			
		case .broken(let error):
			_fail(activity, attempt: attempt, appUUID: snapshot.uuid ?? "", message: error.localizedDescription)
		}
	}
	
	/// iOS doesn't replace an app while it's running, so Kwill closes itself once iOS has
	/// everything it needs. The Home Screen shows the update from there.
	private func _closeForUpdate(activity: AppActivity, attempt: _Attempt) {
		AppActivityCenter.shared.installDetail(
			activity.id,
			note: .localized("Kwill closes to finish. Watch its icon, then open it again.")
		)
		
		Task { @MainActor [weak self, weak attempt] in
			// covers these seconds if the person already left
			let task = UIApplication.shared.beginBackgroundTask(withName: "Kwill Update", expirationHandler: nil)
			defer { UIApplication.shared.endBackgroundTask(task) }
			
			// long enough for the request to reach iOS; any sooner could cut it off
			try? await Task.sleep(nanoseconds: 5_000_000_000)
			// it failed or was cancelled in the meantime
			guard
				let self, let attempt, self._attempt === attempt, !attempt.isCancelled,
				case .installing = attempt.viewModel.status
			else {
				KwillUpdate.didNotInstall()
				return
			}
			
			Storage.shared.saveContext()
			// iOS has the whole app by now and finishes without the connection. Letting go
			// of the attempt keeps the lost connection from being reported as a failure.
			self._attempt = nil
			await KwillVPN.shared.disconnect()
			// goes to the Home Screen first, so it doesn't look like a crash
			UIApplication.shared.suspend()
			try? await Task.sleep(nanoseconds: 2_000_000_000)
		}
	}
	
	/// iOS only listens to the app on screen, so this waits for the person to
	/// come back if they left Kwill or locked the phone.
	private func _handOver(_ installer: ServerInstaller, activity: AppActivity, attempt: _Attempt) {
		guard UIApplication.shared.applicationState == .active else {
			attempt.isWaitingForReturn = true
			installer.log.note("Waiting for Kwill to be on screen")
			AppActivityCenter.shared.installDetail(activity.id, note: .localized("Continues when you're back in Kwill"))
			NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
				.first()
				.receive(on: DispatchQueue.main)
				.sink { [weak self, weak attempt] _ in
					guard let self, let attempt, self._attempt === attempt else { return }
					attempt.isWaitingForReturn = false
					attempt.lastMovement = Date()
					AppActivityCenter.shared.installDetail(activity.id, note: .localized("Handing over to iOS"))
					self._handOver(installer, activity: activity, attempt: attempt)
				}
				.store(in: &attempt.cancellables)
			return
		}
		
		if _serverMethod == 0 {
			UIApplication.open(installer.iTunesLink)
		} else {
			webviewURL = installer.pageEndpoint
		}
	}
	
	/// The person closed Semi Local's page. That's fine once iOS has asked for the app,
	/// but before that nothing else is going to happen.
	func pageClosed() {
		// Kwill closes it too, when it's done with it
		guard webviewURL != nil else { return }
		webviewURL = nil
		guard let attempt = _attempt, case .ready = attempt.viewModel.status else { return }
		attempt.installer?.log.note("Install page closed")
		
		Task { @MainActor [weak self, weak attempt] in
			// iOS may have been asked just before it closed
			try? await Task.sleep(nanoseconds: 5_000_000_000)
			guard
				let self, let attempt, self._attempt === attempt,
				case .ready = attempt.viewModel.status
			else {
				return
			}
			let activity = attempt.activity
			self._fail(
				activity,
				attempt: attempt,
				appUUID: activity.appUUID ?? "",
				message: .localized("The install page was closed before iOS started. Try again to open it.")
			)
		}
	}
	
	private func _packageProgress(_ progress: Double, activity: AppActivity, attempt: _Attempt) {
		guard case .none = attempt.viewModel.status, !attempt.isCancelled else { return }
		_moved(to: progress, activity: activity, attempt: attempt)
		if attempt.saidSlow, Date().timeIntervalSince(attempt.lastMovement) < 1 {
			attempt.saidSlow = false
			activity.progressNote = .localized("Packaging the app")
		}
	}
	
	/// Only the iDevice method reports this
	private func _uploadProgress(_ progress: Double, activity: AppActivity, attempt: _Attempt) {
		guard case .sendingPayload = attempt.viewModel.status else { return }
		_moved(to: progress, activity: activity, attempt: attempt)
	}
	
	private func _installProgress(_ progress: Double, activity: AppActivity, attempt: _Attempt) {
		guard case .installing = attempt.viewModel.status else { return }
		if progress > 0 {
			attempt.hasStartedInstalling = true
		}
		_moved(to: progress, activity: activity, attempt: attempt)
	}
	
	/// Hearing the same number again isn't progress.
	private func _moved(to progress: Double, activity: AppActivity, attempt: _Attempt) {
		guard progress > 0, activity.progress != progress else { return }
		activity.progress = progress
		activity.moved()
		attempt.lastMovement = Date()
	}
	
	// MARK: Keeping an eye on the time
	
	/// Two minutes without any movement means something is wrong. Packaging is
	/// the exception: it happens on this device and can be slow with a big app,
	/// so it's only mentioned, and it keeps its turn until it's really over.
	/// Everything after that fails, so the next app gets its turn.
	private func _watch(_ attempt: _Attempt, snapshot: _AppSnapshot, activity: AppActivity) {
		attempt.watchdog = Task { @MainActor [weak self, weak attempt] in
			var lastTick = Date()
			while !Task.isCancelled {
				try? await Task.sleep(nanoseconds: 1_000_000_000)
				guard !Task.isCancelled, let self, let attempt, self._attempt === attempt else { return }
				
				// iOS paused Kwill for a while; that time says nothing about the install
				if Date().timeIntervalSince(lastTick) > 10 {
					attempt.lastMovement = Date()
				}
				lastTick = Date()
				if attempt.isWaitingForReturn { continue }
				
				var last = attempt.lastMovement
				if case .sendingPayload = attempt.viewModel.status, let installer = attempt.installer {
					last = max(last, installer.lastActivity)
				}
				guard Date().timeIntervalSince(last) >= 120 else { continue }
				
				if !attempt.isPackaged {
					if !attempt.saidSlow, !attempt.isCancelled {
						attempt.saidSlow = true
						activity.progressNote = .localized("Taking longer than usual")
						activity.log.note("Packaging is taking longer than usual")
					}
					continue
				}
				self._stall(activity, snapshot: snapshot, attempt: attempt, offerServerSwitch: false)
				return
			}
		}
	}
	
	/// The install stopped talking. The card says what the log found.
	private func _stall(
		_ activity: AppActivity,
		snapshot: _AppSnapshot,
		attempt: _Attempt,
		offerServerSwitch: Bool
	) {
		if case .installing = attempt.viewModel.status {
			_fail(
				activity,
				attempt: attempt,
				appUUID: snapshot.uuid ?? "",
				message: snapshot.identifier == Bundle.main.bundleIdentifier
					? .localized("iOS didn't start the update. Try again, then swipe Kwill closed about five seconds after it says it's installing.")
					: attempt.hasStartedInstalling
					? .localized("iOS started installing, then stopped making progress. Check your Home Screen before trying again.")
					: .localized("iOS didn't start installing. An older copy may already be installed. It may have been signed differently; iOS won't replace it, so it has to be deleted first, which erases its data.")
			)
			return
		}
		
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
		
		let verdict = attempt.installer?.log.verdict ?? .localized("The install stopped responding.")
		_fail(activity, attempt: attempt, appUUID: snapshot.uuid ?? "", message: verdict + extra)
		
		if offerServerSwitch, activity.secondary == nil {
			let uuid = snapshot.uuid ?? ""
			activity.secondary = (
				title: .localized("Switch to Semi Local"),
				action: { [weak self] in
					UserDefaults.standard.set(1, forKey: "Feather.serverMethod")
					self?.retryInstall(uuid: uuid)
				}
			)
		}
	}
	
	/// Watches iOS finish the install, and says whenever iOS gets any further.
	private func _startPolling(
		bundleID: String,
		viewModel: InstallerStatusViewModel,
		onMovement: @escaping @MainActor @Sendable () -> Void
	) -> Task<Void, Never> {
		Task.detached(priority: .background) {
			var hasStarted = false
			var lastProgress = 0.0
			
			while !Task.isCancelled {
				let rawProgress = await UIApplication.installProgress(for: bundleID) ?? 0.0
				
				if rawProgress > 0 {
					hasStarted = true
				}
				if abs(rawProgress - lastProgress) > 0.0001 {
					lastProgress = rawProgress
					await onMovement()
				}
				
				let progress = hasStarted
					? min(1.0, max(0.0, (rawProgress - 0.6) / 0.3))
					: 0.0
				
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
				
				try? await Task.sleep(nanoseconds: 100_000_000)
			}
		}
	}
	
	// MARK: Endings
	
	/// Another method that's ready to use, for when the chosen one lets the person down
	private func _alternative() -> (title: String, method: Int, server: Int?)? {
		let blocked = CompatibilityNotices.shared.unavailableMethods
		if _isDirect {
			if KwillReadiness.shared.isFullyLocalReady, !blocked.contains(.fullyLocal) {
				return (.localized("Switch to Fully Local"), 0, 0)
			}
			return blocked.contains(.semiLocal) ? nil : (.localized("Switch to Semi Local"), 0, 1)
		}
		if OnDevicePairing.isSupported, OnDevicePairing.shared.isPaired, !blocked.contains(.onDevice) {
			return (.localized("Switch to On-Device"), HeartbeatManager.onDeviceMethod, nil)
		}
		if
			FileManager.default.fileExists(atPath: HeartbeatManager.importedPairingFile()),
			!blocked.contains(.iDevice)
		{
			return (.localized("Switch to iDevice"), 1, nil)
		}
		if _serverMethod == 0, !blocked.contains(.semiLocal) {
			return (.localized("Switch to Semi Local"), 0, 1)
		}
		return nil
	}
	
	private func _fail(_ activity: AppActivity, attempt: _Attempt?, appUUID: String, message: String) {
		if let attempt, attempt !== _attempt {
			// this install was already given up on; another may be running by now
			return
		}
		// the install log, when the install got far enough to make one
		if let url = _attempt?.installer?.log.fileURL {
			activity.logExtras = [url]
		}
		_attempt?.poll?.cancel()
		_attempt?.watchdog?.cancel()
		_attempt = nil
		webviewURL = nil
		KwillVPN.shared.turnOffWhenIdle()
		#if !targetEnvironment(macCatalyst)
		BackgroundAudioManager.shared.stop()
		#endif
		
		var message = message
		if let notice = CompatibilityNotices.shared.notice(for: .current) {
			message = notice.message + "\n\n" + message
		} else {
			// it may be known already, and then this says so
			Task { await CompatibilityNotices.shared.refresh(isUrgent: true) }
		}
		AppActivityCenter.shared.releaseSignTurn(activity.id)
		AppActivityCenter.shared.failed(activity.id, message: message) { [weak self] in
			self?.retryInstall(uuid: appUUID)
		}
		
		// only once the app itself was fine; another method can't fix packaging
		if attempt?.isPackaged == true, let other = _alternative() {
			activity.secondary = (
				title: other.title,
				action: { [weak self] in
					UserDefaults.standard.set(other.method, forKey: "Feather.installationMethod")
					if let server = other.server {
						UserDefaults.standard.set(server, forKey: "Feather.serverMethod")
					}
					KwillReadiness.shared.refresh()
					self?.retryInstall(uuid: appUUID)
				}
			)
		}
	}
	
	/// Installs the same app with Server, which needs no VPN. Semi Local works without any
	/// setup, so it fills in when Fully Local isn't ready.
	func switchToServer(uuid: String) {
		guard !KwillReadiness.shared.isFullyLocalReady else {
			_useServer(0, uuid: uuid)
			return
		}
		UIAlertController.showAlertWithCancel(
			title: .localized("Use Semi Local?"),
			message: .localized("It works without any setup. A website, api.palera.in, sees the name, ID and version of each app you install, but not the app itself. You can switch to Fully Local in Settings."),
			actions: [
				UIAlertAction(title: .localized("Use Semi Local"), style: .default) { [weak self] _ in
					Task { @MainActor in self?._useServer(1, uuid: uuid) }
				}
			]
		)
	}
	
	private func _useServer(_ type: Int, uuid: String) {
		UserDefaults.standard.set(0, forKey: "Feather.installationMethod")
		UserDefaults.standard.set(type, forKey: "Feather.serverMethod")
		retryInstall(uuid: uuid)
	}
	
	/// Try Again after an install went wrong, or Continue once setup is done. The
	/// app may have been deleted while the card was showing what happened.
	func retryInstall(uuid: String) {
		let center = AppActivityCenter.shared
		guard
			let app = Storage.shared.getLibraryApp(uuid),
			let name = app.name
		else {
			let activity = center.registerInstall(appUUID: uuid, name: .localized("Unknown"), linkedApp: nil)
			center.failed(activity.id, message: .localized("This app is no longer in the Library, so it can't be installed."))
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
					SafariRepresentableView(url: url) {
						_coordinator.pageClosed()
					}
					.ignoresSafeArea()
				}
			}
	}
	
	private var _isPresenting: Binding<Bool> {
		Binding(
			get: { _coordinator.webviewURL != nil },
			set: { showing in
				if !showing {
					_coordinator.pageClosed()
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
