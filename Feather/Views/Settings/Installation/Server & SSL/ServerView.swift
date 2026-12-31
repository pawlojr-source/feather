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
				if _serverMethod == 1 {
					Toggle(.localized("Only use localhost address"), systemImage: "lifepreserver", isOn: $_ipFix)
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
