//
//  CompatibilityNotices.swift
//  Kwill
//

import Foundation
import IDeviceSwift
import UIKit

/// Things to know about this iOS version, kept in `compatibility.json` in Kwill's own
/// repository, so a problem Apple causes can be explained without a new build.
///
/// The file can only show text and steer people away from an install method. It can't
/// change settings, open links or run anything, so it's safe to read without a signature.
@MainActor
final class CompatibilityNotices: ObservableObject {
	enum Method: String, Codable {
		case fullyLocal
		case semiLocal
		case iDevice
		case onDevice
		
		/// The method chosen in Settings
		static var current: Method {
			switch UserDefaults.standard.integer(forKey: "Feather.installationMethod") {
			case 0: UserDefaults.standard.integer(forKey: "Feather.serverMethod") == 0 ? .fullyLocal : .semiLocal
			case HeartbeatManager.onDeviceMethod: .onDevice
			default: .iDevice
			}
		}
	}
	
	struct Notice: Codable, Identifiable, Equatable {
		let id: String
		let title: String
		let message: String
		/// The iOS versions it's about, both included. Missing means no limit.
		var minimumIOS: String?
		var maximumIOS: String?
		/// The last Kwill version it's about
		var maximumKwill: String?
		/// The install method that has the problem. Unknown ones are ignored.
		var method: String?
		
		var affected: Method? { method.flatMap(Method.init(rawValue:)) }
	}
	
	private struct File: Codable {
		let notices: [Notice]
	}
	
	static let shared = CompatibilityNotices()
	
	/// What applies to this iPhone and this version of Kwill
	@Published private(set) var notices: [Notice] = []
	
	private static let _url = URL(string: "https://raw.githubusercontent.com/pawlojr-source/kwill/main/compatibility.json")!
	private static let _cacheKey = "Kwill.compatibility"
	private static let _checkedKey = "Kwill.compatibilityChecked"
	private static let _seenKey = "Kwill.compatibilitySeen"
	private static let _interval: TimeInterval = 6 * 3600
	
	private var _isChecking = false
	
	private init() {
		if let data = UserDefaults.standard.data(forKey: Self._cacheKey) {
			// iOS or Kwill may have been updated since, so this looks at it again
			notices = Self._relevant(in: data) ?? []
		}
	}
	
	/// The methods it's better not to suggest right now
	var unavailableMethods: Set<Method> {
		Set(notices.compactMap(\.affected))
	}
	
	func notice(for method: Method) -> Notice? {
		notices.first { $0.affected == method }
	}
	
	// MARK: Checking
	
	/// Looks for news a few times a day at most. Without a connection the last answer stays.
	/// - Parameter isUrgent: Something just went wrong or iOS was updated, so don't wait for hours
	func refresh(isUrgent: Bool = false) async {
		let checked = UserDefaults.standard.object(forKey: Self._checkedKey) as? Date ?? .distantPast
		let interval = isUrgent ? 120 : Self._interval
		guard !_isChecking, abs(checked.timeIntervalSinceNow) > interval else { return }
		_isChecking = true
		defer { _isChecking = false }
		
		var request = URLRequest(url: Self._url, cachePolicy: .reloadIgnoringLocalCacheData)
		request.timeoutInterval = 15
		guard
			let (data, response) = try? await URLSession.shared.data(for: request),
			(response as? HTTPURLResponse)?.statusCode == 200,
			data.count < 64 * 1024,
			let relevant = Self._relevant(in: data)
		else {
			return
		}
		UserDefaults.standard.set(data, forKey: Self._cacheKey)
		UserDefaults.standard.set(Date(), forKey: Self._checkedKey)
		notices = relevant
		_showNew()
	}
	
	/// Speaks up once per notice, and only if it's about the method in use.
	private func _showNew() {
		var seen = UserDefaults.standard.stringArray(forKey: Self._seenKey) ?? []
		guard
			let notice = notices.first(where: {
				!seen.contains($0.id) && ($0.affected == nil || $0.affected == Method.current)
			}),
			UIApplication.shared.applicationState == .active
		else {
			return
		}
		seen.append(notice.id)
		UserDefaults.standard.set(seen, forKey: Self._seenKey)
		UIAlertController.showAlertWithOk(title: notice.title, message: notice.message)
	}
	
	// MARK: Reading
	
	private static func _relevant(in data: Data) -> [Notice]? {
		guard let file = try? JSONDecoder().decode(File.self, from: data) else { return nil }
		let system = UIDevice.current.systemVersion
		let kwill = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
		return file.notices.filter { notice in
			if let minimum = notice.minimumIOS, _isOlder(system, than: minimum) { return false }
			if let maximum = notice.maximumIOS, _isOlder(maximum, than: system) { return false }
			if let maximum = notice.maximumKwill, _isOlder(maximum, than: kwill) { return false }
			return true
		}
	}
	
	private static func _isOlder(_ version: String, than other: String) -> Bool {
		version.compare(other, options: .numeric) == .orderedAscending
	}
}
