//
//  NotificationToggles.swift
//  Kwill
//

import NimbleExtensions
import SwiftUI

/// Warns before certificates run out. Turns itself back off if iOS doesn't allow notifications.
struct ExpiryReminderToggle: View {
	@AppStorage(ExpiryReminders.enabledKey) private var _isOn = false
	
	var body: some View {
		Toggle(isOn: $_isOn) {
			Label(.localized("Expiry Reminders"), systemImage: "bell")
		}
		.onChange(of: _isOn) { isOn in
			Task { @MainActor in
				if isOn, !(await ExpiryReminders.requestPermission()) {
					_isOn = false
					UIAlertController.showAlertWithOk(
						title: .localized("Notifications Are Off"),
						message: .localized("Allow notifications for Kwill in the Settings app, then turn this on again.")
					)
					return
				}
				ExpiryReminders.refresh()
			}
		}
	}
}

/// Says when apps have updates, even while Kwill is closed.
struct UpdateNotificationToggle: View {
	@AppStorage(UpdateNotifier.enabledKey) private var _isOn = false
	
	var body: some View {
		Toggle(isOn: $_isOn) {
			Label(.localized("Update Notifications"), systemImage: "bell.badge")
		}
		.onChange(of: _isOn) { isOn in
			Task { @MainActor in
				if isOn, !(await UpdateNotifier.turnOn()) {
					_isOn = false
					return
				}
				UpdateNotifier.schedule()
			}
		}
	}
}

/// Compares apps that came from no source with the App Store.
struct StoreCheckToggle: View {
	@AppStorage(StoreUpdates.enabledKey) private var _isOn = true
	
	var body: some View {
		Toggle(isOn: $_isOn) {
			Label(.localized("Check the App Store"), systemImage: "bag.fill")
				.tileLabel(.cyan)
		}
		.onChange(of: _isOn) { isOn in
			guard isOn else { return }
			Task { await StoreUpdates.shared.check() }
		}
	}
}
