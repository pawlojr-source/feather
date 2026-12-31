//
//  NBVariableBlurView.swift
//  NimbleKit
//

import SwiftUI

/// Blurs what's behind it at the top, fading to nothing at the bottom.
public struct NBVariableBlurView: View {
	public init() {}
	
	public var body: some View {
		Rectangle()
			.fill(.ultraThinMaterial)
			.mask(
				LinearGradient(
					stops: [
						.init(color: .black, location: 0),
						.init(color: .black.opacity(0.8), location: 0.5),
						.init(color: .clear, location: 1)
					],
					startPoint: .top,
					endPoint: .bottom
				)
			)
	}
}
