//
//  InstallationView.swift
//  Feather
//
//  Created by samara on 3.06.2025.
//

import SwiftUI
import NimbleViews
import IDeviceSwift

// MARK: - View
struct InstallationView: View {
	@AppStorage("Feather.installationMethod") private var _installationMethod: Int = 0
	@State private var _showMethodChangedAlert = false
	@ObservedObject private var _compatibility = CompatibilityNotices.shared

	private let _installationMethods: [String] = [
		.localized("Server"),
		.localized("iDevice")
	]
	
	/// Changing it halfway would confuse an install that's already going
	private var _method: Binding<Int> {
		Binding(
			get: { _installationMethod },
			set: { newValue in
				guard newValue != _installationMethod else { return }
				WorkGuard.whenIdle {
					_installationMethod = newValue
				}
			}
		)
	}
	
	private func _useServer() {
		WorkGuard.whenIdle {
			_installationMethod = 0
		}
	}
	
	private var _vpnNote: String {
		KwillVPN.isAvailable
			? .localized("Kwill turns its own VPN on while it installs. It only connects your iPhone to itself.")
			: .localized("It needs a local VPN while it installs. Tap the info button below to learn more.")
	}
	
	private var _explanation: String {
		switch _installationMethod {
		case 0:
			.localized("Recommended. Kwill hands apps to iOS from this iPhone, and iOS asks before each install. No VPN needed.")
		case HeartbeatManager.onDeviceMethod:
			String.localized("Installs apps with no pop-ups.") + " " + _vpnNote
		default:
			String.localized("Installs apps with no pop-ups, using a pairing file made on a computer.") + " " + _vpnNote
		}
	}
	
	// MARK: Body
	var body: some View {
		NBList(.localized("Installation")) {
			ForEach(_compatibility.notices) { notice in
				Section {
					Label {
						VStack(alignment: .leading, spacing: 2) {
							Text(verbatim: notice.title)
								.font(.subheadline.weight(.semibold))
							Text(verbatim: notice.message)
								.font(.footnote)
								.foregroundColor(.secondary)
						}
					} icon: {
						Image(systemName: "info.circle.fill")
							.foregroundColor(.accentColor)
					}
				}
			}
			Section {
				Picker(.localized("Installation Type"), systemImage: "arrow.down.app", selection: _method) {
					ForEach(_installationMethods.indices, id: \.description) { index in
						Text(_installationMethods[index]).tag(index)
					}
					if OnDevicePairing.isSupported || _installationMethod == HeartbeatManager.onDeviceMethod {
						Text(.localized("On-Device")).tag(HeartbeatManager.onDeviceMethod)
					}
				}
			} footer: {
				Text(verbatim: _explanation)
			}
			
			if _installationMethod == 0 {
				ServerView()
			} else if _installationMethod == 1 {
				TunnelView(onUseServer: { _useServer() })
			} else {
				OnDeviceView(onUseServer: { _useServer() })
			}
			Section {
				NavigationLink(destination: InstallLogsView()) {
					Label(.localized("Install Logs"), systemImage: "doc.text.magnifyingglass")
				}
			}
		}
		.onChange(of: _installationMethod) { newValue in
			KwillReadiness.shared.refresh()
			guard newValue == 1 else { return }
			_showMethodChangedAlert = true
		}
		.alert(.localized("Advanced Installation Method"), isPresented: $_showMethodChangedAlert) {
			Button(.localized("Use Server Instead")) {
				_installationMethod = 0
			}
			Button(.localized("Keep iDevice"), role: .cancel) {}
		} message: {
			Text(.localized("iDevice needs a pairing file made on a computer. Server and On-Device don't, so they're easier for most people."))
		}
		.animation(.default, value: _installationMethod)
	}
}

