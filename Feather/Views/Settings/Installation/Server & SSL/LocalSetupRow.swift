//
//  LocalSetupRow.swift
//  Quill
//

import SwiftUI

// MARK: - View
/// A step in a checklist: done, up next, or waiting for the one before it.
struct LocalSetupRow: View {
	enum State {
		case done
		case current
		case locked
	}
	
	let number: Int
	let title: String
	let state: State
	let isWorking: Bool
	let detail: String
	let action: () -> Void
	
	// MARK: Body
	var body: some View {
		Button(action: action) {
			HStack(alignment: .firstTextBaseline, spacing: 12) {
				Image(systemName: _icon)
					.font(.title3)
					.foregroundColor(_iconColor)
				
				VStack(alignment: .leading, spacing: 4) {
					Text(verbatim: title)
						.fontWeight(state == .current ? .semibold : .regular)
						.foregroundColor(state == .current ? .accentColor : .secondary)
					if state == .current {
						Text(verbatim: detail)
							.font(.footnote)
							.foregroundColor(.secondary)
							.multilineTextAlignment(.leading)
					}
				}
				
				Spacer(minLength: 0)
				
				if isWorking {
					ProgressView()
				} else if state == .done {
					Text(verbatim: .localized("Done"))
						.font(.footnote)
						.foregroundColor(.green)
				}
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.disabled(state != .current || isWorking)
		.accessibilityElement(children: .combine)
	}
	
	private var _icon: String {
		switch state {
		case .done: "checkmark.circle.fill"
		case .current: "\(number).circle.fill"
		case .locked: "\(number).circle"
		}
	}
	
	private var _iconColor: Color {
		switch state {
		case .done: .green
		case .current: .accentColor
		case .locked: .secondary
		}
	}
}
