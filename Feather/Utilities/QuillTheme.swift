//
//  QuillTheme.swift
//  Quill
//

import SwiftUI
import UIKit

extension Notification.Name {
	static let quillThemeDidChange = Notification.Name("Quill.themeDidChange")
}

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
		for window in _windows() {
			window.tintColor = UIColor(Color(hex: currentHex))
		}
	}
	
	@MainActor
	static func applyAppearance() {
		let style = UIUserInterfaceStyle(rawValue: UserDefaults.standard.integer(forKey: "Feather.userInterfaceStyle")) ?? .unspecified
		let tint = UIColor(Color(hex: currentHex))
		for window in _windows() {
			window.overrideUserInterfaceStyle = style
			window.tintColor = tint
		}
		NotificationCenter.default.post(name: .quillThemeDidChange, object: nil)
	}
	
	@MainActor
	private static func _windows() -> [UIWindow] {
		UIApplication.shared.connectedScenes
			.compactMap { $0 as? UIWindowScene }
			.flatMap(\.windows)
	}
	
	@MainActor
	static func iconChanged() {
		applyToWindow()
	}
}
