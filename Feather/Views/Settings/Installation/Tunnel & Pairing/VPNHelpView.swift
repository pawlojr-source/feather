//
//  VPNHelpView.swift
//  Kwill
//

import NimbleExtensions
import NimbleViews
import SwiftUI

// MARK: - Button
/// The ⓘ beside anything that needs a VPN.
struct VPNHelpButton: View {
	/// Leave this out where Server wouldn't help, such as for updating Kwill itself
	var onUseServer: (() -> Void)?
	
	@State private var _isPresenting = false
	@State private var _wantsServer = false
	
	private var _closeForServer: (() -> Void)? {
		guard onUseServer != nil else { return nil }
		return {
			_wantsServer = true
			_isPresenting = false
		}
	}
	
	var body: some View {
		Button {
			_isPresenting = true
		} label: {
			Image(systemName: "info.circle")
				.foregroundColor(.accentColor)
				.padding(6)
				.contentShape(Rectangle())
		}
		.buttonStyle(.borderless)
		.accessibilityLabel(Text(.localized("About the VPN")))
		.sheet(isPresented: $_isPresenting, onDismiss: {
			// whatever this changes may replace the page the sheet belongs to
			guard _wantsServer else { return }
			_wantsServer = false
			onUseServer?()
		}) {
			VPNHelpView(onUseServer: _closeForServer)
			.presentationDetents([.medium, .large])
		}
	}
}

// MARK: - View
/// Kept short on purpose. The README has the rest.
struct VPNHelpView: View {
	let onUseServer: (() -> Void)?
	
	@State private var _result: LocalVPN.Check?
	@State private var _isChecking = false
	
	// MARK: Body
	var body: some View {
		NBNavigationView(.localized("VPN"), displayMode: .inline) {
			Form {
				if KwillVPN.isAvailable {
					_message(
						.localized("You're All Set"),
						.localized("Kwill turns on its own VPN when it needs it."),
						systemImage: "checkmark.circle.fill",
						color: .green
					)
				} else {
					_message(
						.localized("Kwill Needs a Local VPN"),
						.localized("It lets your device install apps on its own. LocalDevVPN works. Regular VPNs don't."),
						systemImage: "network",
						color: .accentColor
					)
					_options
				}
				
				Section {
					Button(.localized("More Info"), systemImage: "safari") {
						UIApplication.open(LocalVPN.helpURL)
					}
				}
			}
			.toolbar {
				NBToolbarButton(role: .close)
			}
		}
	}
	
	private var _options: some View {
		Section {
			if let onUseServer {
				Button(.localized("Use Server Instead"), systemImage: "arrow.left.arrow.right") {
					onUseServer()
				}
				.fontWeight(.semibold)
			}
			Button {
				_check()
			} label: {
				HStack {
					Label(.localized("Check Connection"), systemImage: "checkmark.shield")
					if _isChecking {
						Spacer()
						ProgressView()
					}
				}
			}
			.disabled(_isChecking)
		} footer: {
			if let _result {
				Text(verbatim: _result.message)
					.foregroundColor(_result == .works ? .green : .orange)
			} else if onUseServer != nil {
				Text(.localized("Server doesn't need a VPN. iOS asks before each install."))
			}
		}
	}
	
	private func _message(_ title: String, _ text: String, systemImage: String, color: Color) -> some View {
		Section {
			Label {
				VStack(alignment: .leading, spacing: 4) {
					Text(verbatim: title)
						.font(.headline)
					Text(verbatim: text)
						.font(.subheadline)
						.foregroundColor(.secondary)
				}
			} icon: {
				Image(systemName: systemImage)
					.foregroundColor(color)
			}
		}
	}
	
	private func _check() {
		_isChecking = true
		_result = nil
		Task { @MainActor in
			_result = await LocalVPN.check()
			_isChecking = false
		}
	}
}
