//
//  FRExpirationPillView.swift
//  Feather
//
//  Created by samara on 7.05.2025.
//

import CoreData
import NimbleExtensions
import SwiftUI

// MARK: - View
struct FRExpirationPillView: View {
	@Environment(\.isEnabled) private var _isEnabled
	
	let title: String
	let revoked: Bool
	let expiration: Date.ExpirationInfo?
	
	var body: some View {
		let textLabel = revoked
			? .localized("Revoked")
			: expiration?.formatted ?? title
		
		let textForeground = (expiration == nil)
			? Color.accentColor
			: .white
		
		let textBackground = revoked
			? .red
			: expiration?.color.opacity(0.85) ?? Color(uiColor: .quaternarySystemFill)
		
		Text(textLabel)
			.lineLimit(0)
			.font(.headline.bold())
			.foregroundStyle(textForeground)
			.padding(.horizontal, 12)
			.padding(.vertical, 6)
			.background(textBackground)
			.clipShape(Capsule())
			// custom labels don't fade by themselves when their button is off
			.opacity(_isEnabled ? 1 : 0.35)
			.animation(.default, value: _isEnabled)
	}
}

