//
//  LibraryAppIconView.swift
//  Feather
//
//  Created by samara on 11.04.2025.
//

import SwiftUI
import NimbleExtensions
import NimbleViews

// MARK: - View
struct LibraryCellView: View {
	@Environment(\.horizontalSizeClass) private var horizontalSizeClass
	@Environment(\.editMode) private var editMode
	@ObservedObject private var updateManager = UpdateManager.shared
	@ObservedObject private var installTracker = InstalledAppTracker.shared
	@ObservedObject private var _updater = AppUpdater.shared
	@ObservedObject private var _activityCenter = AppActivityCenter.shared
	@ObservedObject private var _wifi = WiFiStatus.shared
	@ObservedObject private var _storeUpdates = StoreUpdates.shared
	
	var certInfo: Date.ExpirationInfo? {
		Storage.shared.getCertificate(from: app)?.expiration?.expirationInfo()
	}
	
	var certRevoked: Bool {
		Storage.shared.getCertificate(from: app)?.revoked == true
	}
	
	/// Only show the time left when it's about to run out
	private var _certNeedsAttention: Bool {
		guard let expiration = Storage.shared.getCertificate(from: app)?.expiration else { return false }
		return certRevoked || expiration.timeIntervalSinceNow < 7 * 86400
	}
	
	var app: AppInfoPresentable
	@Binding var selectedInfoAppPresenting: AnyApp?
	@Binding var selectedSigningAppPresenting: AnyApp?
	@Binding var exportingApp: AnyApp?
	@Binding var selectedAppUUIDs: Set<String>
	var isGrid = false
	/// The large card at the top of the Library
	var isHero = false
	
	@Environment(\.colorScheme) private var _colorScheme
	@State private var _tint: IconTint?
	@State private var _isChoosingVersion = false
	@State private var _isPickingUpdate = false
	@State private var _shownListing: StoreResult?
	
	// MARK: Selections
	private var _isSelected: Bool {
		guard let uuid = app.uuid else { return false }
		return selectedAppUUIDs.contains(uuid)
	}
	
	/// The work Kwill is doing on this app right now, if any
	private var _activity: AppActivity? {
		guard let uuid = app.uuid else { return nil }
		guard let activity = _activityCenter.activity(forAppUUID: uuid), !activity.isSettled else {
			// its next version may be on the way in
			return _updater.incomingActivity(for: uuid)
		}
		return activity
	}
	
	/// Work that's under way, which takes the button's place
	private var _workInProgress: AppActivity? {
		guard let activity = _activity, activity.isWorking else { return nil }
		return activity
	}
	
	/// Work that ended well a moment ago
	private var _finished: AppActivity? {
		guard
			_workInProgress == nil,
			let uuid = app.uuid,
			let activity = _activityCenter.activity(forAppUUID: uuid),
			activity.showsCheck
		else {
			return nil
		}
		return activity
	}
	
	private func _toggleSelection() {
		guard let uuid = app.uuid else { return }
		if selectedAppUUIDs.contains(uuid) {
			selectedAppUUIDs.remove(uuid)
		} else if AppProtection.covers(app) {
			AppProtection.explain(app)
		} else {
			selectedAppUUIDs.insert(uuid)
		}
	}
	
	// MARK: Body
	var body: some View {
		Group {
			if isHero {
				_hero
			} else if isGrid {
				_tile
			} else {
				_row
			}
		}
		.sheet(isPresented: $_isChoosingVersion) {
			AppVersionsView(app: app)
		}
		.sheet(item: $_shownListing) { listing in
			NBNavigationView("", displayMode: .inline) {
				StoreAppView(result: listing)
					.toolbar {
						NBToolbarButton(.localized("Close"), systemImage: "xmark", placement: .topBarLeading) {
							_shownListing = nil
						}
					}
			}
		}
		.sheet(isPresented: $_isPickingUpdate) {
			FileImporterRepresentableView(
				allowedContentTypes: [.ipa, .tipa],
				onDocumentsPicked: { urls in
					if let url = urls.first {
						_updater.update(app, from: url)
					}
				}
			)
			.ignoresSafeArea()
		}
	}
	
	private var _hero: some View {
		let update = updateManager.update(for: app)
		
		return VStack(alignment: .leading, spacing: 18) {
			HStack(spacing: 16) {
				FRAppIconView(app: app, size: 76)
				VStack(alignment: .leading, spacing: 3) {
					Text(.localized("Update Ready"))
						.font(.footnote.weight(.semibold))
						.foregroundColor(.secondary)
					Text(verbatim: app.name ?? .localized("Unknown"))
						.font(.title2.bold())
						.lineLimit(1)
					Text(verbatim: [app.version, update?.remoteVersion].compactMap { $0 }.joined(separator: " → "))
						.font(.subheadline)
						.foregroundColor(.secondary)
						.lineLimit(1)
				}
				Spacer(minLength: 0)
			}
			Group {
				if let activity = _workInProgress {
					HeroProgressView(activity: activity)
				} else {
					Button {
						_primaryAction()
					} label: {
						Text(.localized("Update"))
							.font(.headline)
							.foregroundColor(KwillTheme.onTint)
							.frame(maxWidth: .infinity, maxHeight: .infinity)
							.background(Capsule().fill(Color.accentColor))
							.opacity(_wifi.blocksInstalls ? 0.35 : 1)
					}
					.buttonStyle(.borderless)
					.disabled(_isUpdating || _wifi.blocksInstalls)
				}
			}
			.frame(height: 48)
		}
		.padding(20)
		.background(
			RoundedRectangle(cornerRadius: 28, style: .continuous)
				.fill((_tint ?? .gray).card(_colorScheme))
		)
		.animation(.default, value: _tint)
		.contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
		.contextMenu { _menu }
		.task(id: app.uuid) {
			_tint = await IconTint.of(app)
		}
	}
	
	@ViewBuilder
	private var _menu: some View {
		_contextActions(for: app)
		Divider()
		_contextActionsExtra(for: app)
		Divider()
		_actions(for: app, isMenu: true)
	}
	
	private var _tile: some View {
		let isEditing = editMode?.wrappedValue == .active
		
		return VStack(spacing: 6) {
			_appIcon(for: app)
				.overlay(alignment: .topLeading) {
					if isEditing {
						Image(systemName: _isSelected ? "checkmark.circle.fill" : "circle")
							.foregroundColor(.accentColor)
							.background(Circle().fill(Color(.systemBackground)))
							.offset(x: -5, y: -5)
					} else if app.isSigned, _certNeedsAttention {
						Image(systemName: "exclamationmark.circle.fill")
							.foregroundStyle(.white, .orange)
							.offset(x: -5, y: -5)
					}
				}
				.opacity(_workInProgress == nil && _finished == nil ? 1 : 0.35)
				.overlay {
					if let activity = _workInProgress {
						UpdateRing(activity: activity)
					} else if _finished != nil {
						DoneCheck()
					}
				}
			if let activity = _workInProgress {
				TileStepView(activity: activity)
			} else {
				Text(verbatim: app.name ?? .localized("Unknown"))
					.font(.caption)
					.lineLimit(1)
			}
		}
		.frame(maxWidth: .infinity)
		.contentShape(Rectangle())
		.onTapGesture {
			isEditing ? _toggleSelection() : _primaryAction()
		}
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(isEditing && _isSelected ? [.isButton, .isSelected] : .isButton)
		.contextMenu {
			if !isEditing {
				_menu
			}
		}
	}
	
	/// The same word as on the button
	private var _primaryTitle: String {
		if updateManager.update(for: app) != nil { return .localized("Update") }
		guard app.isSigned else { return _importedTitle }
		return installTracker.isInstalled(uuid: app.uuid) && !_certNeedsAttention ? .localized("Open") : .localized("Install")
	}
	
	private var _primaryIcon: String {
		let title = _primaryTitle
		if title == .localized("Open") { return "arrow.up.forward.app" }
		return title == .localized("Sign") ? "signature" : "square.and.arrow.down"
	}
	
	/// What the button on the right does in the list, and a swipe to the right
	private func _primaryAction() {
		if _isUpdating { return }
		if let update = updateManager.update(for: app) {
			guard _canInstall() else { return }
			_updater.start(update, for: app)
		} else if !app.isSigned {
			_importedAction()
		} else if installTracker.isInstalled(uuid: app.uuid), !_certNeedsAttention, let id = app.identifier {
			installTracker.open(identifier: id, uuid: app.uuid)
		} else {
			guard _canInstall() else { return }
			InstallCoordinator.shared.startInstall(app)
		}
	}
	
	/// Buttons are off without Wi-Fi, but a tap on an icon needs an answer.
	private func _canInstall() -> Bool {
		guard _wifi.blocksInstalls else { return true }
		UIAlertController.showAlertWithOk(
			title: .localized("Connect to Wi-Fi to Install"),
			message: .localized("%@ installs need Wi-Fi. You can still sign apps, or change the install method in Settings.", arguments: _wifi.methodName)
		)
		return false
	}
	
	/// How it relates to what's installed
	private var _relation: InstalledAppTracker.VersionRelation {
		AppStoreCopy.isLocked(app)
			? installTracker.asIsRelation(bundleID: app.identifier, version: app.version)
			: installTracker.relation(bundleID: app.identifier, version: app.version)
	}
	
	/// App Store copies go in as they are. There's no signing them.
	private func _appStoreAction() {
		switch _relation {
		case .same:
			if let id = app.identifier { installTracker.open(identifier: id, uuid: app.uuid) }
		case .older:
			guard _canInstall() else { return }
			UIAlertController.showAlert(
				title: .localized("This Is Older Than What You Have"),
				message: .localized("Going back can cause problems with the app's data."),
				style: .alert,
				actions: [
					UIAlertAction(title: .localized("Continue"), style: .default) { _ in
						Task { @MainActor in AppStoreCopy.install(app) }
					},
					UIAlertAction(title: .localized("Cancel"), style: .cancel)
				]
			)
		default:
			guard _canInstall() else { return }
			AppStoreCopy.install(app)
		}
	}
	
	private func _importedAction() {
		if AppStoreCopy.isLocked(app) {
			_appStoreAction()
			return
		}
		if let activity = _activity, activity.isSigning {
			// Autopilot is already on it; opening the signing screen would sign twice
			UIAlertController.showAlertWithOk(
				title: .localized("Already Signing This App"),
				message: .localized("Kwill is signing this app right now.")
			)
			return
		}
		let relation = installTracker.relation(bundleID: app.identifier, version: app.version)
		let isReady = ReadyToInstall.check(app)
		if isReady, relation == .notInstalled || relation == .unknown {
			// it came signed, and iOS asks before replacing anything
			guard _canInstall() else { return }
			InstallCoordinator.shared.startInstall(app)
			return
		}
		switch relation {
		case .same:
			if let id = app.identifier { UIApplication.openApp(with: id) }
		case .newer:
			// the button already says Update, so there's nothing left to ask
			guard _canInstall() else { return }
			if !_updater.installOver(app) {
				selectedSigningAppPresenting = AnyApp(base: app)
			}
		case .older:
			let alert = UIAlertController(title: .localized("This Is Older Than What You Have"), message: .localized("Going back can cause problems with the app's data."), preferredStyle: .alert)
			alert.addAction(UIAlertAction(title: .localized("Continue"), style: .default) { _ in
				if _updater.installOver(app) { return }
				if isReady {
					guard _canInstall() else { return }
					InstallCoordinator.shared.startInstall(app)
				} else {
					selectedSigningAppPresenting = AnyApp(base: app)
				}
			})
			alert.addAction(UIAlertAction(title: .localized("Cancel"), style: .cancel))
			UIApplication.topViewController()?.present(alert, animated: true)
		case .unknown:
			alertForUnknown()
		case .notInstalled:
			selectedSigningAppPresenting = AnyApp(base: app)
		}
	}
	
	private func alertForUnknown() {
		let alert = UIAlertController(title: .localized("App May Already Be Installed"), message: .localized("Kwill can't tell which version is installed. It may have been signed differently; iOS won't replace it automatically, so it has to be deleted first, which erases its data. Continue to sign it?"), preferredStyle: .alert)
		alert.addAction(UIAlertAction(title: .localized("Continue"), style: .default) { _ in selectedSigningAppPresenting = AnyApp(base: app) })
		alert.addAction(UIAlertAction(title: .localized("Cancel"), style: .cancel))
		UIApplication.topViewController()?.present(alert, animated: true)
	}

	@ViewBuilder
	private var _row: some View {
		let isRegular = horizontalSizeClass != .compact
		let isEditing = editMode?.wrappedValue == .active
		
		HStack(spacing: 18) {
			if isEditing {
				Button {
					_toggleSelection()
				} label: {
					Image(systemName: _isSelected ? "checkmark.circle.fill" : "circle")
						.foregroundColor(_isSelected ? .accentColor : .secondary)
						.font(.title2)
				}
				.buttonStyle(.borderless)
				.accessibilityLabel(Text(verbatim: app.name ?? .localized("Unknown")))
				.accessibilityAddTraits(_isSelected ? .isSelected : [])
			}
			
			_appIcon(for: app)
			
			if let activity = _workInProgress ?? _finished {
				ActivityTitleView(activity: activity, title: app.name ?? .localized("Unknown"))
			} else {
				NBTitleWithSubtitleView(
					title: app.name ?? .localized("Unknown"),
					subtitle: _desc,
					linelimit: 0
				)
			}
			
			if !isEditing {
				_buttonActions(for: app)
			}
		}
		.padding(isRegular ? 12 : 0)
		.background(
			isRegular
				? RoundedRectangle(cornerRadius: 18, style: .continuous)
				.fill(_isSelected && isEditing ? Color.accentColor.opacity(0.1) : Color(.quaternarySystemFill))
				: nil
		)
		.contentShape(Rectangle())
		.onTapGesture {
			if isEditing {
				_toggleSelection()
			}
		}
		.swipeActions(edge: .leading, allowsFullSwipe: true) {
			if !isEditing, !_isUpdating, !_isBeingInstalled {
				Button(_primaryTitle, systemImage: _primaryIcon) {
					_primaryAction()
				}
				.tint(.accentColor)
			}
		}
		.swipeActions {
			if !isEditing {
				_actions(for: app, isMenu: false)
			}
		}
		.contextMenu {
			if !isEditing {
				_menu
			}
		}
	}
	
	private var _desc: String {
		var version = app.version ?? String.localized("Unknown")
		if let newer = _storeUpdates.newer(than: app) {
			version += " · " + String.localized("%@ is out", arguments: newer.app.version)
		}
		if AppStoreCopy.isLocked(app) {
			return version + " · " + String.localized("App Store Copy")
		}
		// Installed lists these too, but there's no signed copy to renew or reinstall from
		guard
			!app.isSigned,
			installTracker.relation(bundleID: app.identifier, version: app.version) == .same
		else {
			return version
		}
		return version + " · " + String.localized("Unsigned Copy")
	}
}


// MARK: - Extension: View
extension LibraryCellView {
	/// Work that stopped because of a problem or a question
	private var _badgeActivity: AppActivity? {
		guard let uuid = app.uuid, let activity = _activityCenter.activity(forAppUUID: uuid) else { return nil }
		switch activity.stage {
		case .failed, .needsYou: return activity
		default: return nil
		}
	}
	
	private func _appIcon(for app: AppInfoPresentable) -> some View {
		FRAppIconView(app: app, size: 57)
			.overlay(alignment: .topTrailing) {
				if let activity = _badgeActivity {
					ActivityBadgeView(activity: activity)
				} else if updateManager.update(for: app) != nil, _workInProgress == nil {
					Image(systemName: "arrow.down.circle.fill")
						.font(.system(size: 18, weight: .semibold))
						.symbolRenderingMode(.palette)
						.foregroundStyle(.white, Color.accentColor)
						.background(
							Circle()
								.fill(Color(.systemBackground))
								.frame(width: 20, height: 20)
						)
						.offset(x: 5, y: -5)
						.accessibilityLabel(.localized("Update Available"))
				}
			}
	}
	
	@ViewBuilder
	private func _actions(for app: AppInfoPresentable, isMenu: Bool) -> some View {
		if !AppProtection.covers(app) {
			// a destructive swipe hides the row even when nothing gets deleted
			Button(.localized("Delete"), systemImage: "trash", role: WorkGuard.isUsing(app.uuid) ? nil : .destructive) {
				guard !WorkGuard.isUsing(app.uuid) else {
					WorkGuard.explainInUse()
					return
				}
				Storage.shared.deleteApp(for: app)
			}
		} else if isMenu, AppProtection.canDeleteFromDevice(app) {
			Button(AppProtection.deleteTitle, systemImage: "trash", role: .destructive) {
				AppProtection.deleteFromDevice(app)
			}
		}
	}
	
	@ViewBuilder
	private func _contextActions(for app: AppInfoPresentable) -> some View {
		Button(.localized("Get Info"), systemImage: "info.circle") {
			selectedInfoAppPresenting = AnyApp(base: app)
		}
	}
	
	@ViewBuilder
	private func _contextActionsExtra(for app: AppInfoPresentable) -> some View {
		if let update = updateManager.update(for: app) {
			Button(.localized("Update"), systemImage: "arrow.down.circle") {
				_updater.start(update, for: app)
			}
			.disabled(_isUpdating || _wifi.blocksInstalls)
		}
		if let newer = _storeUpdates.newer(than: app) {
			Button(.localized("See What's New"), systemImage: "bag") {
				_shownListing = newer
			}
		}
		if Storage.shared.sourceMetadata(for: app)?.sourceRepositoryURL != nil {
			Button(.localized("Versions"), systemImage: "clock.arrow.circlepath") {
				_isChoosingVersion = true
			}
			.disabled(_isUpdating)
		}
		
		if app.isSigned {
			let installed = installTracker.isInstalled(uuid: app.uuid)
			if let id = app.identifier {
				Button(.localized("Open"), systemImage: "app.badge.checkmark") {
					installTracker.open(identifier: id, uuid: app.uuid)
				}
			}
			if installed {
				Button(.localized("Update from File"), systemImage: "doc.badge.arrow.up") {
					_isPickingUpdate = true
				}
				.disabled(_isUpdating || _isBeingInstalled || _wifi.blocksInstalls)
			}
			Button(installed ? .localized("Reinstall") : .localized("Install"), systemImage: "square.and.arrow.down") {
				InstallCoordinator.shared.startInstall(app)
			}
			.disabled(_wifi.blocksInstalls)
			Button(.localized("Re-sign"), systemImage: "signature") {
				selectedSigningAppPresenting = AnyApp(base: app)
			}
			Button(.localized("Export"), systemImage: "square.and.arrow.up") {
				exportingApp = AnyApp(base: app)
			}
		} else if AppStoreCopy.isLocked(app) {
			let isInstalled = _relation == .same
			if isInstalled, let id = app.identifier {
				Button(.localized("Open"), systemImage: "app.badge.checkmark") {
					installTracker.open(identifier: id, uuid: app.uuid)
				}
			}
			Button(isInstalled ? .localized("Reinstall") : .localized("Install"), systemImage: "square.and.arrow.down") {
				AppStoreCopy.install(app)
			}
			.disabled(_wifi.blocksInstalls || _isBeingInstalled)
		} else {
			let relation = installTracker.relation(bundleID: app.identifier, version: app.version)
			if relation == .same, let id = app.identifier {
				Button(.localized("Open"), systemImage: "app.badge.checkmark") {
					UIApplication.openApp(with: id)
				}
				Button(.localized("Reinstall"), systemImage: "arrow.clockwise") {
					selectedSigningAppPresenting = AnyApp(base: app)
				}
			} else if ReadyToInstall.check(app) {
				Button(.localized("Sign"), systemImage: "signature") {
					selectedSigningAppPresenting = AnyApp(base: app)
				}
			} else {
				Button(relation == .newer ? .localized("Update") : .localized("Sign"), systemImage: "signature") {
					_importedAction()
				}
			}
			Button(.localized("Install"), systemImage: "square.and.arrow.down") {
				InstallCoordinator.shared.startInstall(app)
			}
			.disabled(_wifi.blocksInstalls)
		}
	}
	
	@ViewBuilder
	private func _buttonActions(for app: AppInfoPresentable) -> some View {
		Group {
			if let activity = _workInProgress {
				UpdateRing(activity: activity)
			} else if _finished != nil {
				DoneCheck()
			} else if let update = updateManager.update(for: app) {
				Button {
					_updater.start(update, for: app)
				} label: {
					FRExpirationPillView(
						title: .localized("Update"),
						revoked: false,
						expiration: nil
					)
				}
				.disabled(_isUpdating || _wifi.blocksInstalls)
			} else if app.isSigned {
				let isInstalled = installTracker.isInstalled(uuid: app.uuid)
				
				Button {
					if isInstalled, !_certNeedsAttention, let id = app.identifier {
						installTracker.open(identifier: id, uuid: app.uuid)
					} else {
						InstallCoordinator.shared.startInstall(app)
					}
				} label: {
					if _certNeedsAttention {
						FRExpirationPillView(
							title: .localized("Install"),
							revoked: certRevoked,
							expiration: certInfo
						)
					} else {
						FRInstallStatusPillView(installed: isInstalled)
					}
				}
				// opening an app works anywhere
				.disabled(_isBeingInstalled || (_wifi.blocksInstalls && (!isInstalled || _certNeedsAttention)))
			} else {
				Button {
					_importedAction()
				} label: {
					if _importedTitle == .localized("Open") {
						FRInstallStatusPillView(installed: true)
					} else {
						FRExpirationPillView(
							title: _importedTitle,
							revoked: false,
							expiration: nil
						)
					}
				}
				.disabled(
					(_isBeingInstalled || (_wifi.blocksInstalls && _importedTitle != .localized("Open")))
						&& ReadyToInstall.check(app)
				)
			}
		}
		.buttonStyle(.borderless)
	}
	
	/// The card is already on it, so another tap would do nothing
	private var _isBeingInstalled: Bool {
		guard let activity = _activity else { return false }
		if case .needsYou = activity.stage { return false }
		return true
	}
	
	private var _isUpdating: Bool {
		app.uuid.map { _updater.busy.contains($0) } ?? false
	}
	
	private var _importedTitle: String {
		switch _relation {
		case .same: return .localized("Open")
		case .newer: return .localized("Update")
		case .older, .unknown: return .localized("Install")
		case .notInstalled: return ReadyToInstall.check(app) ? .localized("Install") : .localized("Sign")
		}
	}
}

// MARK: - Work in progress

/// A small badge for work that stopped, so the cell never hides it
private struct ActivityBadgeView: View {
	@ObservedObject var activity: AppActivity
	
	private var _isFailed: Bool {
		if case .failed = activity.stage { return true }
		return false
	}
	
	var body: some View {
		Image(systemName: _isFailed ? "exclamationmark.circle.fill" : "hand.raised.fill")
			.font(.system(size: _isFailed ? 14 : 12, weight: .semibold))
			.symbolRenderingMode(.palette)
			.foregroundStyle(.white, _isFailed ? Color.red : Color.orange)
			.background(Circle().fill(Color(.systemBackground)).frame(width: 20, height: 20))
			.offset(x: 5, y: -5)
			.accessibilityLabel(Text(verbatim: activity.stepWord))
	}
}

/// The step and the ring, where the large card's button was
private struct HeroProgressView: View {
	@ObservedObject var activity: AppActivity
	
	var body: some View {
		HStack(spacing: 12) {
			Text(verbatim: activity.statusText)
				.font(.subheadline.weight(.medium))
				.monospacedDigit()
				.lineLimit(2)
				.frame(maxWidth: .infinity, alignment: .leading)
			UpdateRing(activity: activity, size: 36)
		}
	}
}

/// The step under an icon in the grid
private struct TileStepView: View {
	@ObservedObject var activity: AppActivity
	
	var body: some View {
		Text(verbatim: activity.stepWord)
			.font(.caption)
			.foregroundColor(.secondary)
			.lineLimit(1)
	}
}
