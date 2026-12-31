//
//  SettingsPage.swift
//  Kwill
//

import UIKit

/// Pages in the Settings app that are used while trusting the Fully Local certificate.
///
/// iOS sends other apps to the wrong page, but lets a shortcut open the right one, so
/// these go through a shortcut that opens whatever link it's given. The links aren't
/// documented and can change, so always show the steps in writing as well.
enum SettingsPage: String {
	case profiles = "prefs:root=General&path=ManagedConfigurationList"
	case certificateTrust = "prefs:root=General&path=About/CERT_TRUST_SETTINGS"
	
	/// Adds the "Install Signing Profile" shortcut
	static let shortcutURL = URL(string: "https://www.icloud.com/shortcuts/53af1500a5114602b70d1f376a70c528")!
	
	/// Runs the shortcut, which opens the link it's given
	@MainActor
	static func runShortcut(opening link: String) async -> Bool {
		guard
			let text = link.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
			let url = URL(string: "shortcuts://run-shortcut?name=Install%20Signing%20Profile&input=text&text=\(text)")
		else {
			return false
		}
		return await UIApplication.shared.open(url, options: [:])
	}
	
	@MainActor
	func open() async -> Bool {
		await Self.runShortcut(opening: rawValue)
	}
}
