//
//  SelectableRow.swift
//  Kwill
//

import NimbleExtensions
import SwiftUI

/// A row with a circle beside it, for picking several things while editing.
struct SelectableRow<Content: View>: View {
	let title: String
	let isSelected: Bool
	let onToggle: () -> Void
	@ViewBuilder let content: Content
	
	var body: some View {
		Button(action: onToggle) {
			HStack(spacing: 14) {
				Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
					.foregroundColor(isSelected ? .accentColor : .secondary)
					.font(.title2)
				content
					// the row itself is the only thing to tap while editing
					.allowsHitTesting(false)
				Spacer(minLength: 0)
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(Text(verbatim: title))
		.accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
	}
}

/// Edit, or Done once it's on. Looks the same on every page that has it.
struct EditToggle: View {
	@Binding var isEditing: Bool
	
	var body: some View {
		Button(isEditing ? String.localized("Done") : String.localized("Edit")) {
			withAnimation {
				isEditing.toggle()
			}
		}
		.fontWeight(isEditing ? .semibold : .regular)
	}
}

extension Set {
	/// Takes it out if it's there, and adds it if it isn't.
	mutating func toggle(_ member: Element) {
		if remove(member) == nil {
			insert(member)
		}
	}
}

extension UIAlertController {
	static func confirmDelete(title: String, message: String, action: @escaping @MainActor () -> Void) {
		showAlertWithCancel(
			title: title,
			message: message,
			actions: [
				UIAlertAction(title: .localized("Delete"), style: .destructive) { _ in
					Task { @MainActor in action() }
				}
			]
		)
	}
}
