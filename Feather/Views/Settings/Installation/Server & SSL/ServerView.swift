//
//  ServerView.swift
//  Feather
//
//  Created by samara on 6.05.2025.
//

import SwiftUI
import NimbleJSON
import NimbleViews

// MARK: - View
struct ServerView: View {
	@AppStorage("Kwill.usesWiFiAddress") private var _usesWiFiAddress: Bool = false
	@AppStorage("Feather.serverMethod") private var _serverMethod: Int = 0
	private let _serverMethods: [String] = [.localized("Fully Local"), .localized("Semi Local")]
	
	private var _method: Binding<Int> {
		Binding(
			get: { _serverMethod },
			set: { newValue in
				guard newValue != _serverMethod else { return }
				WorkGuard.whenIdle {
					_serverMethod = newValue
				}
			}
		)
	}
	
	// MARK: Body
	var body: some View {
		Group {
			Section {
				Picker(.localized("Server Type"), systemImage: "server.rack", selection: _method) {
					ForEach(_serverMethods.indices, id: \.description) { index in
						Text(_serverMethods[index]).tag(index)
					}
				}
				if _serverMethod == 1 {
					Toggle(.localized("Use Wi-Fi Address"), systemImage: "lifepreserver", isOn: $_usesWiFiAddress)
				}
			} footer: {
				if _serverMethod == 1 {
					Text(.localized("Semi Local gets help from a website, api.palera.in, which sees the name, ID and version of each app you install. The app itself stays on your device.\n\nOnly turn on Use Wi-Fi Address if installs won't start. It needs Wi-Fi."))
				}
			}
			
			if _serverMethod == 0 {
				LocalCertificateView()
			}
		}
		.onChange(of: _serverMethod) { _ in
			KwillReadiness.shared.refresh()
		}
	}
}
