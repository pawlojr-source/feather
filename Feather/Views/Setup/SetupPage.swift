//
//  SetupPage.swift
//  Kwill
//

import SwiftUI

/// The look every setup step shares: one question, what's needed for it, and one way forward.
struct SetupPage<Content: View>: View {
	let systemImage: String
	let title: String
	let message: String
	let next: String
	/// Shown instead of `next` while the step isn't finished. Without it, the step can't be skipped.
	var skip: String?
	var isFinished = true
	let onNext: () -> Void
	@ViewBuilder let content: () -> Content
	
	var body: some View {
		ScrollView {
			VStack(spacing: 28) {
				VStack(spacing: 12) {
					Image(systemName: systemImage)
						.font(.system(size: 52, weight: .medium))
						.foregroundColor(.accentColor)
						.frame(height: 72)
						.accessibilityHidden(true)
					Text(verbatim: title)
						.font(.title.bold())
						.accessibilityAddTraits(.isHeader)
					Text(verbatim: message)
						.font(.body)
						.foregroundColor(.secondary)
				}
				.multilineTextAlignment(.center)
				
				VStack(spacing: 12) {
					content()
				}
			}
			.padding(.horizontal, 24)
			.padding(.vertical, 20)
			.frame(maxWidth: 520)
			.frame(maxWidth: .infinity)
		}
		.safeAreaInset(edge: .bottom) {
			_forward
				.controlSize(.large)
				.frame(maxWidth: 520)
				.padding(.horizontal, 24)
				.padding(.vertical, 12)
				.frame(maxWidth: .infinity)
				.background(.bar)
		}
	}
	
	@ViewBuilder
	private var _forward: some View {
		if isFinished {
			Button(action: onNext) {
				Text(verbatim: next)
					.fontWeight(.semibold)
					.foregroundColor(KwillTheme.onTint)
					.frame(maxWidth: .infinity)
			}
			.buttonStyle(.borderedProminent)
		} else if let skip {
			Button(action: onNext) {
				Text(verbatim: skip)
					.frame(maxWidth: .infinity)
			}
			.buttonStyle(.bordered)
		}
	}
}

/// Back, how far along setup is, and a way out
struct SetupHeader: View {
	let step: Int
	let count: Int
	let onBack: () -> Void
	let onClose: () -> Void
	
	var body: some View {
		HStack {
			_button("chevron.left", label: .localized("Back"), action: onBack)
				.opacity(step == 0 ? 0 : 1)
				.disabled(step == 0)
			Spacer()
			HStack(spacing: 6) {
				ForEach(0..<count, id: \.self) { index in
					Capsule()
						.fill(index <= step ? Color.accentColor : Color.secondary.opacity(0.25))
						.frame(width: index == step ? 20 : 8, height: 8)
				}
			}
			.accessibilityElement(children: .ignore)
			.accessibilityLabel(Text(verbatim: .localized("Step %@ of %@", arguments: "\(step + 1)", "\(count)")))
			Spacer()
			_button("xmark", label: .localized("Close"), action: onClose)
		}
		.padding(.horizontal, 8)
	}
	
	private func _button(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
		Button(action: action) {
			Image(systemName: systemImage)
				.font(.body.weight(.semibold))
				.frame(width: 44, height: 44)
		}
		.accessibilityLabel(Text(verbatim: label))
	}
}

/// Something to tap during setup
struct SetupButton: View {
	let title: String
	let detail: String
	let systemImage: String
	/// Set when it's one of several to choose from
	var isSelected: Bool?
	let action: () -> Void
	
	var body: some View {
		Button(action: action) {
			HStack(spacing: 14) {
				Image(systemName: systemImage)
					.font(.title2)
					.foregroundColor(.accentColor)
					.frame(width: 32)
				VStack(alignment: .leading, spacing: 2) {
					Text(verbatim: title)
						.font(.headline)
						.foregroundColor(.primary)
					Text(verbatim: detail)
						.font(.subheadline)
						.foregroundColor(.secondary)
				}
				.multilineTextAlignment(.leading)
				Spacer(minLength: 0)
				Image(systemName: _trailingImage)
					.foregroundColor(isSelected == true ? .accentColor : .secondary)
			}
			.setupCard()
		}
		.buttonStyle(.plain)
		.accessibilityAddTraits(isSelected == true ? .isSelected : [])
	}
	
	private var _trailingImage: String {
		guard let isSelected else { return "chevron.right" }
		return isSelected ? "checkmark.circle.fill" : "circle"
	}
}

/// Whether a step is done, and what's missing if it isn't
struct SetupStatus: View {
	let isDone: Bool
	let text: String
	
	var body: some View {
		HStack(spacing: 14) {
			Image(systemName: isDone ? "checkmark.circle.fill" : "circle.dashed")
				.font(.title2)
				.foregroundColor(isDone ? .green : .orange)
				.frame(width: 32)
			Text(verbatim: text)
				.font(.subheadline)
			Spacer(minLength: 0)
		}
		.setupCard()
		.accessibilityElement(children: .combine)
	}
}

extension View {
	func setupCard() -> some View {
		padding(16)
			.frame(maxWidth: .infinity)
			.background(
				RoundedRectangle(cornerRadius: 18, style: .continuous)
					.fill(Color(uiColor: .secondarySystemBackground))
			)
			.contentShape(Rectangle())
	}
}
