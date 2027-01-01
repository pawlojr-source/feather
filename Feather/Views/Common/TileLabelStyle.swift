//
//  TileLabelStyle.swift
//  Kwill
//

import SwiftUI

/// A white symbol on a colored tile, like the ones in iOS Settings
struct TileLabelStyle: LabelStyle {
	let color: Color
	
	func makeBody(configuration: Configuration) -> some View {
		HStack(spacing: 14) {
			configuration.icon
				.font(.system(size: 15, weight: .semibold))
				.foregroundColor(.white)
				.frame(width: 30, height: 30)
				.background(
					RoundedRectangle(cornerRadius: 8, style: .continuous)
						.fill(color)
				)
			configuration.title
		}
	}
}

extension View {
	func tileLabel(_ color: Color) -> some View {
		labelStyle(TileLabelStyle(color: color))
	}
}
