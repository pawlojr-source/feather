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
	@AppStorage("Feather.ipFix") private var _ipFix: Bool = false
	@AppStorage("Feather.serverMethod") private var _serverMethod: Int = 0
	@State private var _isTesting = false
	private let _serverMethods: [String] = [.localized("Fully Local"), .localized("Semi Local")]
	
	// MARK: Body
	var body: some View {
		Group {
			Section {
				Picker(.localized("Server Type"), systemImage: "server.rack", selection: $_serverMethod) {
					ForEach(_serverMethods.indices, id: \.description) { index in
						Text(_serverMethods[index]).tag(index)
					}
				}
				Toggle(.localized("Only use localhost address"), systemImage: "lifepreserver", isOn: $_ipFix)
					.disabled(_serverMethod != 1)
			}
			
			if _serverMethod == 0 {
				Section {
					Button(.localized("Test Connection"), systemImage: "checkmark.shield") {
						_testConnection()
					}
					.disabled(_isTesting)
				} footer: {
					Text(.localized("Checks that the Fully Local server starts and that iOS trusts its certificate."))
				}
			}
		}
	}
	
	private func _testConnection() {
		_isTesting = true
		Task { @MainActor in
			let result = await LocalHTTPSCheck.run()
			_isTesting = false
			UIAlertController.showAlertWithOk(
				title: .localized("Test Connection"),
				message: result
			)
		}
	}
}
