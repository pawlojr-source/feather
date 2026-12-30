//
//  FRInstallStatusPillView.swift
//  Quill
//

import SwiftUI

// MARK: - View
struct FRInstallStatusPillView: View {
	let installed: Bool
	
	var body: some View {
		Text(installed ? String.localized("Installed") : String.localized("Not Installed"))
			.lineLimit(1)
			.font(.headline.bold())
			.foregroundStyle(.white)
			.padding(.horizontal, 12)
			.padding(.vertical, 6)
			.background((installed ? Color.green : Color.gray).opacity(0.85))
			.clipShape(Capsule())
	}
}
