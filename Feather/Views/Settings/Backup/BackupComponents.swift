//
//  BackupComponents.swift
//  Kwill
//

import SwiftUI

struct BackupPageSection<Content: View>: View {
	let title: String
	var footer: String?
	@ViewBuilder let content: () -> Content
	
	var body: some View {
		Section {
			content()
		} header: {
			Text(title)
		} footer: {
			if let footer {
				Text(footer)
			}
		}
	}
}

struct BackupInfoRow: View {
	let title: String
	let value: String
	
	var body: some View {
		LabeledContent(title) {
			Text(verbatim: value)
		}
	}
}

struct BackupActionButton: View {
	let title: String
	let systemImage: String
	let isDisabled: Bool
	let action: () -> Void
	
	var body: some View {
		Button(title, systemImage: systemImage, action: action)
			.disabledAppearance(isDisabled)
			.disabled(isDisabled)
	}
}

struct BackupProgressOverlay: View {
	let title: String
	let progress: Double
	
	var body: some View {
		VStack(spacing: 12) {
			ProgressView(value: progress)
				.frame(width: 200)
			Text(verbatim: title)
				.font(.footnote)
		}
		.padding()
		.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
	}
}

private struct DisabledAppearanceModifier: ViewModifier {
	let isDisabled: Bool
	
	func body(content: Content) -> some View {
		content.opacity(isDisabled ? 0.45 : 1)
	}
}

extension View {
	func disabledAppearance(_ isDisabled: Bool) -> some View {
		modifier(DisabledAppearanceModifier(isDisabled: isDisabled))
	}
}
