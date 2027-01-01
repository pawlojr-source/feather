//
//  TVPairView.swift
//  Kwill
//

import IDeviceSwift
import NimbleViews
import SwiftUI

/// Finds an Apple TV on the network and pairs with it, using the code it shows.
struct TVPairView: View {
	@Environment(\.dismiss) private var dismiss
	@StateObject private var _finder = TVFinder(type: AppleTVConnection.pairingServiceType)
	@StateObject private var _pairing = TVPairing()
	
	@State private var _code = ""
	@FocusState private var _isCodeFocused: Bool
	
	var body: some View {
		NBNavigationView(.localized("Pair an Apple TV"), displayMode: .inline) {
			Form {
				switch _pairing.stage {
				case .choosing:
					_steps
					_choices
				case .connecting(let name):
					_waiting(.localized("Connecting to %@…", arguments: name))
				case .code(let name):
					_codeField(name)
				case .checking(let name):
					_waiting(.localized("Pairing with %@…", arguments: name))
				case .failed(let message):
					_problem(message)
				}
			}
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(String.localized("Cancel")) { dismiss() }
				}
			}
		}
		.onAppear { _finder.start() }
		.onDisappear {
			_finder.stop()
			_pairing.cancel()
		}
	}
	
	private var _steps: some View {
		Section {
			_step(1, .localized("Put your Apple TV on the same Wi-Fi as this device."))
			_step(2, .localized("On the TV, open Settings > Remotes and Devices > Remote App and Devices."))
			_step(3, .localized("Leave that page open, then tap your Apple TV below."))
		}
	}
	
	private func _step(_ number: Int, _ text: String) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: 12) {
			Text(verbatim: "\(number)")
				.font(.headline)
				.foregroundColor(.accentColor)
				.frame(width: 20)
			Text(verbatim: text)
				.font(.subheadline)
		}
	}
	
	private var _choices: some View {
		Section {
			if let problem = _finder.problem {
				Text(verbatim: problem)
					.font(.footnote)
					.foregroundColor(.secondary)
				Button(String.localized("Try Again")) {
					_finder.stop()
					_finder.start()
				}
			} else {
				ForEach(_finder.found) { service in
					Button {
						_pair(with: service)
					} label: {
						Label {
							Text(verbatim: service.name)
								.foregroundColor(.primary)
						} icon: {
							Image(systemName: "appletv")
						}
					}
				}
				HStack {
					Text(.localized("Looking for Apple TVs…"))
						.foregroundColor(.secondary)
					Spacer()
					ProgressView()
				}
			}
		}
	}
	
	private func _codeField(_ name: String) -> some View {
		Section {
			TextField(String.localized("6-digit code"), text: $_code)
				.keyboardType(.numberPad)
				.font(.title2.monospacedDigit())
				.multilineTextAlignment(.center)
				.focused($_isCodeFocused)
				.onAppear { _isCodeFocused = true }
				.onChange(of: _code) { code in
					let digits = String(code.filter { $0.isASCII && $0.isNumber }.prefix(6))
					if digits != code {
						_code = digits
					}
					if digits.count == 6 {
						_pairing.enter(digits)
					}
				}
		} footer: {
			Text(verbatim: .localized("Enter the code on %@.", arguments: name))
		}
	}
	
	private func _waiting(_ text: String) -> some View {
		Section {
			HStack {
				Text(verbatim: text)
				Spacer()
				ProgressView()
			}
		}
	}
	
	private func _problem(_ message: String) -> some View {
		Section {
			Text(verbatim: message)
				.font(.subheadline)
				.textSelection(.enabled)
			Button(String.localized("Try Again")) {
				_pairing.cancel()
			}
		}
	}
	
	private func _pair(with service: TVFinder.Service) {
		_code = ""
		Task { @MainActor in
			if await _pairing.pair(with: service) != nil {
				dismiss()
			}
		}
	}
}
