//
//  SettingsPage.swift
//  Quill
//

import UIKit

/// Pages in the Settings app that are used while trusting the Fully Local certificate.
///
/// Apple doesn't document these links and can change them, so always show the
/// steps in writing next to a button that uses one.
enum SettingsPage: String {
	case profiles = "General&path=ManagedConfigurationList"
	case certificateTrust = "General&path=About/CERT_TRUST_SETTINGS"
	
	@MainActor
	func open() async -> Bool {
		for scheme in ["App-prefs", "prefs"] {
			guard let url = URL(string: "\(scheme):root=\(rawValue)") else { continue }
			if await UIApplication.shared.open(url, options: [:]) {
				return true
			}
		}
		return false
	}
}
