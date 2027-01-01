//
//  SearchToolbar.swift
//  Kwill
//

import NimbleViews
import SwiftUI

/// The button that opens search. It sits with the other floating buttons, so a search
/// field only takes up room while it's in use.
struct SearchButton: ToolbarContent {
	@Binding var isSearching: Bool
	
	var body: some ToolbarContent {
		NBToolbarButton(
			.localized("Search"),
			systemImage: "magnifyingglass",
			style: .icon,
			placement: .topBarTrailing
		) {
			withAnimation { isSearching = true }
		}
	}
}

/// Takes the place of a screen's buttons while searching
struct SearchToolbar: ToolbarContent {
	@Binding var text: String
	@Binding var isSearching: Bool
	
	var body: some ToolbarContent {
		ToolbarItem(placement: .principal) {
			SearchField(text: $text)
		}
		NBToolbarButton(
			.localized("Close"),
			systemImage: "xmark",
			style: .icon,
			placement: .topBarTrailing
		) {
			withAnimation {
				text = ""
				isSearching = false
			}
		}
	}
}

private struct SearchField: View {
	@Binding var text: String
	@FocusState private var _isFocused: Bool
	
	var body: some View {
		_surface(
			HStack(spacing: 8) {
				Image(systemName: "magnifyingglass")
					.foregroundColor(.secondary)
					.accessibilityHidden(true)
				TextField(String.localized("Search"), text: $text)
					.focused($_isFocused)
					.submitLabel(.search)
					.autocorrectionDisabled()
					.textInputAutocapitalization(.never)
			}
			.padding(.horizontal, 14)
			.frame(height: 44)
		)
		// a toolbar squeezes it to what's left between the buttons
		.frame(minWidth: 120, idealWidth: 290, maxWidth: 480)
		.task {
			// the toolbar has to finish moving before the keyboard can come up
			try? await Task.sleep(nanoseconds: 150_000_000)
			_isFocused = true
		}
	}
	
	@ViewBuilder
	private func _surface(_ content: some View) -> some View {
		if #available(iOS 26.0, *) {
			content.glassEffect()
		} else {
			content.background(Capsule().fill(Color(.tertiarySystemFill)))
		}
	}
}
