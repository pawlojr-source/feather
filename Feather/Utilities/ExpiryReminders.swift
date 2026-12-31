//
//  ExpiryReminders.swift
//  Kwill
//

import Foundation
import UserNotifications

/// Notifications shown before a certificate runs out. They're scheduled on this
/// device, so they arrive even if Kwill isn't open.
@MainActor
enum ExpiryReminders {
	static let enabledKey = "Quill.expiryReminders"
	private static let _prefix = "quill.expiry."
	
	private struct Item {
		let id: String
		let title: String
		let detail: String
		let end: Date
	}
	
	static func requestPermission() async -> Bool {
		let center = UNUserNotificationCenter.current()
		return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
	}
	
	/// Brings the scheduled reminders in line with the certificates there are now.
	static func refresh() {
		let isEnabled = UserDefaults.standard.bool(forKey: enabledKey)
		let signingItems = isEnabled ? _signingItems() : []
		
		Task { @MainActor in
			var items = signingItems
			if isEnabled {
				let status = await Task.detached { LocalCertificate.status() }.value
				if case .ready(let end) = status {
					items.append(Item(
						id: "local",
						title: .localized("Fully Local certificate"),
						detail: .localized("Replace it in Settings, Installation to keep installing apps."),
						end: end
					))
				}
			}
			await _schedule(items)
		}
	}
	
	private static func _signingItems() -> [Item] {
		var items = Storage.shared.getAllCertificates().compactMap { pair -> Item? in
			guard let uuid = pair.uuid, let end = pair.expiration, !pair.revoked else { return nil }
			let name = pair.nickname
				?? Storage.shared.getProvisionFileDecoded(for: pair)?.Name
				?? String.localized("Certificate")
			return Item(
				id: uuid,
				title: name,
				detail: .localized("Apps signed with it will stop opening. Sign them again with a newer one."),
				end: end
			)
		}
		
		// Kwill is signed too
		if
			let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
			let profile = CertificateReader(url).decoded
		{
			items.append(Item(
				id: "quill",
				title: Bundle.main.name,
				detail: .localized("It will stop opening. Sign and install it again before then."),
				end: profile.ExpirationDate
			))
		}
		return items
	}
	
	private static func _schedule(_ items: [Item]) async {
		let center = UNUserNotificationCenter.current()
		let calendar = Calendar.current
		var requests: [UNNotificationRequest] = []
		
		// iOS keeps at most 64, so the soonest go first
		for item in items.sorted(by: { $0.end < $1.end }).prefix(30) {
			for days in [7, 1] {
				guard
					let day = calendar.date(byAdding: .day, value: -days, to: item.end),
					let date = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: day),
					date > Date()
				else {
					continue
				}
				
				let content = UNMutableNotificationContent()
				content.title = days == 1
					? .localized("%@ expires tomorrow", arguments: item.title)
					: .localized("%@ expires in 7 days", arguments: item.title)
				content.body = item.detail
				content.sound = .default
				
				let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
				requests.append(UNNotificationRequest(
					identifier: "\(_prefix)\(item.id).\(days)",
					content: content,
					trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
				))
			}
		}
		
		let current = Set(requests.map(\.identifier))
		let outdated = await center.pendingNotificationRequests()
			.map(\.identifier)
			.filter { $0.hasPrefix(_prefix) && !current.contains($0) }
		center.removePendingNotificationRequests(withIdentifiers: outdated)
		
		for request in requests {
			try? await center.add(request)
		}
	}
}
