//
//  FRInstallStatusPillView.swift
//  Kwill
//

import SwiftUI

// MARK: - View
struct FRInstallStatusPillView: View {
	@Environment(\.isEnabled) private var _isEnabled
	
	let installed: Bool
	
	var body: some View {
		Text(installed ? String.localized("Open") : String.localized("Install"))
			.lineLimit(1)
			.font(.headline.bold())
			.foregroundStyle(.white)
			.padding(.horizontal, 12)
			.padding(.vertical, 6)
			.background((installed ? Color.green : Color.gray).opacity(0.85))
			.clipShape(Capsule())
			// custom labels don't fade by themselves when their button is off
			.opacity(_isEnabled ? 1 : 0.35)
			.animation(.default, value: _isEnabled)
	}
}
