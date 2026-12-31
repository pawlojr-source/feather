//
//  AppearanceTintColorView.swift
//  Kwill
//
//  Created by samara on 14.06.2025.
//

import SwiftUI

// MARK: - View
struct AppearanceTintColorView: View {
	@State private var _selectedColorHex: String? = UserDefaults.standard.string(forKey: KwillTheme.tintKey)
	private let _tintOptions: [(name: String, hex: String)] = [
		("Violet", 			"#848ef9"),
		("V2", 				"#B496DC"),
		("Berry",   		"#ff7a83"),
		("Cool Blue", 		"#4161F1"),
		("Fuchsia", 		"#FF00FF"),
		("Protokolle", 		"#4CD964"),
		("Aidoku", 			"#FF2D55"),
		("Clock", 			"#FF9500"),
		("Peculiar", 		"#4860e8"),
		("Very Peculiar", 	"#5394F7"),
		("Emily",			"#e18aab")
	]
	// MARK: Body
	var body: some View {
		ScrollView(.horizontal, showsIndicators: false) {
			LazyHGrid(rows: [GridItem(.fixed(100))], spacing: 12) {
				_option(
					name: .localized("Follow App Icon"),
					hex: KwillTheme.colorHex(for: UIApplication.shared.alternateIconName),
					isSelected: _selectedColorHex == nil
				) {
					_selectedColorHex = nil
					UserDefaults.standard.removeObject(forKey: KwillTheme.tintKey)
					KwillTheme.applyToWindow()
				}
				ForEach(_tintOptions, id: \.hex) { option in
					_option(
						name: option.name,
						hex: option.hex,
						isSelected: _selectedColorHex == option.hex
					) {
						_selectedColorHex = option.hex
						UserDefaults.standard.set(option.hex, forKey: KwillTheme.tintKey)
						KwillTheme.applyToWindow()
					}
				}
			}
		}
		.onReceive(NotificationCenter.default.publisher(for: .kwillThemeDidChange)) { _ in
			_selectedColorHex = UserDefaults.standard.string(forKey: KwillTheme.tintKey)
		}
	}
	
	@ViewBuilder
	private func _option(
		name: String,
		hex: String,
		isSelected: Bool,
		action: @escaping () -> Void
	) -> some View {
		let color = Color(hex: hex)
		let cornerRadius = {
			if #available(iOS 26.0, *) {
				28.0
			} else {
				10.5
			}
		}()
		VStack(spacing: 8) {
			Circle()
				.fill(color)
				.frame(width: 30, height: 30)
				.overlay(
					Circle()
						.strokeBorder(Color.black.opacity(0.3), lineWidth: 2)
				)

			Text(name)
				.font(.subheadline)
				.foregroundColor(.secondary)
		}
		.frame(width: 120, height: 100)
		.background(Color(uiColor: .secondarySystemGroupedBackground))
		.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
		.overlay(
			RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
				.strokeBorder(isSelected ? color : .clear, lineWidth: 2)
		)
		.onTapGesture(perform: action)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(Text(name))
		.accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
	}
}
