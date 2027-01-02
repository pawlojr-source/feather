//
//  AppProtection.swift
//  Kwill
//

import IDeviceSwift
import NimbleExtensions
import UIKit

/// Keeps apps that are on the device from being removed from the Library. Without its
/// copy, Kwill couldn't update, renew or reinstall the app anymore.
@MainActor
enum AppProtection {
	nonisolated static let key = "Kwill.protectInstalled"
	
	private static var _isOn: Bool {
		UserDefaults.standard.object(forKey: key) as? Bool ?? true
	}
	
	static func covers(_ app: AppInfoPresentable) -> Bool {
		if KwillUpdate.isRunning(app.uuid) { return true }
		// an installed App Store copy doesn't need anything from Kwill
		if AppStoreCopy.isLocked(app) { return false }
		// a Kwill that was only imported isn't the one that's running
		guard _isOn, app.isSigned || app.identifier != KwillUpdate.ownID else { return false }
		let tracker = InstalledAppTracker.shared
		if app.isSigned { return tracker.isInstalled(uuid: app.uuid) }
		// an unsigned copy only counts when it's the only one
		return tracker.relation(bundleID: app.identifier, version: app.version) == .same
			&& !Storage.shared.getAllSigned().contains {
				$0.identifier?.lowercased() == app.identifier?.lowercased() && tracker.isInstalled(uuid: $0.uuid)
			}
	}
	
	/// Says why an app can't be removed, and offers to delete it from the device if Kwill can.
	static func explain(_ app: AppInfoPresentable) {
		let name = app.name ?? .localized("This App")
		let device = UIDevice.current.model
		var actions: [UIAlertAction] = []
		if canDeleteFromDevice(app) {
			actions.append(UIAlertAction(title: deleteTitle, style: .destructive) { _ in
				Task { @MainActor in deleteFromDevice(app) }
			})
		}
		actions.append(UIAlertAction(title: .localized("OK"), style: .cancel))
		UIAlertController.showAlert(
			title: .localized("%@ Is on Your %@", arguments: name, device),
			message: .localized("Delete it from your Home Screen first. It then moves to Signed, where you can remove it from Kwill too."),
			style: .alert,
			actions: actions
		)
	}
	
	// MARK: Deleting from the device
	
	static var deleteTitle: String {
		.localized("Delete from %@", arguments: UIDevice.current.model)
	}
	
	/// Only the methods that connect to the device can take apps off it.
	static func canDeleteFromDevice(_ app: AppInfoPresentable) -> Bool {
		app.identifier != nil
			&& app.identifier != KwillUpdate.ownID
			&& UserDefaults.standard.integer(forKey: "Feather.installationMethod") != 0
			&& KwillReadiness.snapshotInstallReady
	}
	
	static func deleteFromDevice(_ app: AppInfoPresentable) {
		let name = app.name ?? .localized("This App")
		UIAlertController.confirmDelete(
			title: .localized("Delete %@ from Your %@?", arguments: name, UIDevice.current.model),
			message: .localized("This also erases the app's data, and it can't be undone. Kwill keeps its copy, so you can install the app again.")
		) {
			guard let identifier = app.identifier else { return }
			WorkGuard.whenIdle {
				_delete(identifier, name: name)
			}
		}
	}
	
	private static func _delete(_ identifier: String, name: String) {
		let notice = UIAlertController(title: .localized("Deleting %@…", arguments: name), message: nil, preferredStyle: .alert)
		UIApplication.topViewController()?.present(notice, animated: true)
		Task { @MainActor in
			// an alert that's still appearing can't be dismissed
			try? await Task.sleep(nanoseconds: 600_000_000)
			var problem: String?
			do {
				try await _connect()
				try await InstallationAppProxy.deleteApp(for: identifier)
				InstalledAppTracker.shared.forgetAsIs(identifier)
			} catch {
				problem = error.localizedDescription
			}
			KwillVPN.shared.turnOffWhenIdle()
			InstalledAppTracker.shared.refresh()
			notice.dismiss(animated: true) {
				guard let problem else { return }
				UIAlertController.showAlertWithOk(
					title: .localized("Couldn't Delete %@", arguments: name),
					message: problem + "\n\n" + String.localized("You can still delete it from your Home Screen.")
				)
			}
		}
	}
	
	private static func _connect() async throws {
		func isReachable() async -> Bool {
			await Task.detached { HeartbeatManager.shared.isTunnelReachable() }.value
		}
		if await isReachable() { return }
		guard WiFiStatus.shared.isConnected, KwillVPN.isAvailable else {
			throw DeviceConnectionError.vpnUnreachable
		}
		try await KwillVPN.shared.connect()
		for _ in 0..<12 {
			if await isReachable() { return }
			try await Task.sleep(nanoseconds: 500_000_000)
		}
		throw DeviceConnectionError.vpnUnreachable
	}
}
