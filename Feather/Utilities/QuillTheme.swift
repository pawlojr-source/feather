//
//  QuillTheme.swift
//  Quill
//

import SwiftUI
import UIKit

enum QuillTheme {
	static let tintKey = "Feather.userTintColor"
	
	static func colorHex(for iconName: String?) -> String {
		switch iconName {
		case "QuillGreen": "#4CD964"
		case "Wing": "#3B82F6"
		case "V0", "V1", "V1Mac", "V2Mac", "Donor": "#FF7A45"
		default: "#FF9500"
		}
	}
	
	static var followsIcon: Bool {
		let saved = UserDefaults.standard.string(forKey: tintKey)
		return saved == nil || saved?.isEmpty == true
	}
	
	static var currentHex: String {
		if let saved = UserDefaults.standard.string(forKey: tintKey), !saved.isEmpty {
			return saved
		}
		return colorHex(for: UIApplication.shared.alternateIconName)
	}
	
	@MainActor
	static func applyToWindow() {
		UIApplication.topViewController()?.view.window?.tintColor = UIColor(Color(hex: currentHex))
	}
	
	@MainActor
	static func iconChanged() {
		applyToWindow()
	}
}
