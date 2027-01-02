//
//  UpdateNotifier.swift
//  Kwill
//

import BackgroundTasks
import Foundation
import NimbleExtensions
import OSLog
import UIKit
import UserNotifications

/// Looks for app updates while Kwill is closed and sends a notification about new ones.
/// iOS picks the moment, usually about once a day, and skips it if Kwill was swiped away.
@MainActor
enum UpdateNotifier {
	nonisolated static let enabledKey = "Kwill.updateNotifications"
	private nonisolated static let _taskID = "com.kewp.kwill.updates"
	private static let _toldKey = "Kwill.toldUpdates"
	
	private static var _isOn: Bool {
		UserDefaults.standard.bool(forKey: enabledKey)
	}
	
	/// Has to run before Kwill finishes launching.
	nonisolated static func register() {
		BGTaskScheduler.shared.register(forTaskWithIdentifier: _taskID, using: .main) { task in
			Task { @MainActor in _run(task) }
		}
	}
	
	/// Asks iOS for the next look. Asking again replaces the last request.
	static func schedule() {
		guard !LiteHost.isActive else { return }
		guard _isOn else {
			BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: _taskID)
			return
		}
		let request = BGAppRefreshTaskRequest(identifier: _taskID)
		request.earliestBeginDate = Date(timeIntervalSinceNow: 6 * 3600)
		do {
			try BGTaskScheduler.shared.submit(request)
		} catch {
			Logger.misc.error("Couldn't plan the next update check: \(error.localizedDescription)")
		}
	}
	
	/// Turns notifications on, or says what's in the way.
	static func turnOn() async -> Bool {
		guard await ExpiryReminders.requestPermission() else {
			_explain(.localized("Notifications Are Off"), .localized("Allow notifications for Kwill in the Settings app, then try again."))
			return false
		}
		guard UIApplication.shared.backgroundRefreshStatus == .available else {
			_explain(.localized("Background App Refresh Is Off"), .localized("Kwill needs it to look for updates while it's closed. Turn it on in the Settings app, under General."))
			return false
		}
		return true
	}
	
	private static func _explain(_ title: String, _ message: String) {
		UIAlertController.showAlertWithOk(title: title, message: message)
	}
	
	// MARK: Looking
	
	private static func _run(_ task: BGTask) {
		schedule()
		let work = Task { @MainActor in
			await _look()
			// iOS ran out of patience, and was already told
			guard !Task.isCancelled else { return }
			task.setTaskCompleted(success: true)
		}
		task.expirationHandler = {
			work.cancel()
			task.setTaskCompleted(success: false)
		}
	}
	
	private static func _look() async {
		guard _isOn else { return }
		let storage = Storage.shared
		await UpdateManager.shared.checkForUpdates(
			sources: storage.getSources(),
			localApps: storage.getAllSigned().map { $0 as AppInfoPresentable } + storage.getAllImported().map { $0 as AppInfoPresentable }
		)
		await KwillReleases.shared.check()
		await StoreUpdates.shared.check()
		guard !Task.isCancelled else { return }
		
		var found: [String: String] = [:]
		for update in UpdateManager.shared.updates.values {
			found["\(update.bundleIdentifier)|\(update.remoteVersion)"] = "\(update.appName) \(update.remoteVersion)"
		}
		if let release = KwillReleases.shared.newer {
			found["kwill|\(release.version)"] = "\(Bundle.main.name) \(release.version)"
		}
		
		let store = StoreUpdates.shared.news
		found.merge(store) { current, _ in current }
		
		// each version is only worth one notification
		let told = UserDefaults.standard.stringArray(forKey: _toldKey) ?? []
		let new = found.filter { !told.contains($0.key) }
		guard !new.isEmpty else { return }
		
		let names = new.values.sorted()
		let content = UNMutableNotificationContent()
		content.title = names.count == 1
			? .localized("%@ Is Available", arguments: names[0])
			: .localized("%@ Updates Available", arguments: "\(names.count)")
		let isFromStore = new.keys.allSatisfy { store[$0] != nil }
		content.body = names.count == 1
			? (isFromStore ? .localized("The App Store has a new version.") : .localized("Open Kwill to update it."))
			: names.joined(separator: ", ")
		content.sound = .default
		do {
			try await UNUserNotificationCenter.current().add(
				UNNotificationRequest(identifier: "kwill.updates", content: content, trigger: nil)
			)
			UserDefaults.standard.set(Array((told + new.keys).suffix(200)), forKey: _toldKey)
		} catch {
			Logger.misc.error("Couldn't send the update notification: \(error.localizedDescription)")
		}
	}
}
