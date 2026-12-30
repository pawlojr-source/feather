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
	@AppStorage("Quill.testCertificate") private var _testCertificate: Int = 0
	@State private var _isTesting = false
	@State private var _report: LocalHTTPSCheck.Report?
	@State private var _isReportPresenting = false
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
					Picker(.localized("Certificate"), systemImage: "lock.doc", selection: $_testCertificate) {
						Text(verbatim: "A").tag(0)
						Text(verbatim: "B").tag(1)
					}
					Button(.localized("Test Connection"), systemImage: "checkmark.shield") {
						_testConnection()
					}
					.disabled(_isTesting)
					.alert(.localized("Test Connection"), isPresented: $_isReportPresenting, presenting: _report) { report in
						if let address = report.address {
							Button(.localized("Copy Address for Safari")) {
								UIPasteboard.general.string = address
							}
						}
						if let url = report.logURL {
							Button(.localized("Share Log")) {
								UIActivityViewController.show(activityItems: [url])
							}
						}
						Button(.localized("OK"), role: .cancel) {}
					} message: { report in
						Text(verbatim: report.text)
					}
				} footer: {
					Text(.localized("Each certificate needs its own root installed and trusted. A is limited to this device, B has no limits and is only for comparison. Logs are saved in Quill's folder in Files."))
				}
			}
		}
	}
	
	private func _testConnection() {
		_isTesting = true
		Task { @MainActor in
			_report = await LocalHTTPSCheck.run()
			_isTesting = false
			_isReportPresenting = true
		}
	}
}
