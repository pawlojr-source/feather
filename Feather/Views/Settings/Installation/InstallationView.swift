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
		.localized("idevice")
	]
	
	private var _explanation: String {
		switch _installationMethod {
		case 0:
			.localized("Recommended. Kwill hands apps to iOS from this iPhone, and iOS asks before each install. No VPN needed.")
		case HeartbeatManager.onDeviceMethod:
			.localized("Installs apps with no pop-ups. Requires a local VPN app, such as LocalDevVPN, turned on while installing. It only connects your iPhone to itself.")
		default:
			.localized("Installs apps with no pop-ups, using a pairing file made on a computer. Requires a local VPN app, such as LocalDevVPN, turned on while installing. It only connects your iPhone to itself.")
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
				Picker(.localized("Installation Type"), systemImage: "arrow.down.app", selection: $_installationMethod) {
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
				TunnelView()
			} else {
				OnDeviceView()
			}
			Section {
				NavigationLink(destination: InstallLogsView()) {
					Label(.localized("Install Logs"), systemImage: "doc.text.magnifyingglass")
				}
			}
		}
		.onChange(of: _installationMethod) { newValue in
			QuillReadiness.shared.refresh()
			guard newValue == 1 else { return }
			_showMethodChangedAlert = true
		}
		.alert(.localized("Advanced Installation Method"), isPresented: $_showMethodChangedAlert) {
			Button(.localized("Switch Back"), role: .destructive) {
				_installationMethod = 0
			}
			Button(.localized("OK"), role: .cancel) {}
		} message: {
			Text(.localized("idevice warning"))
		}


		.animation(.default, value: _installationMethod)
	}
}

