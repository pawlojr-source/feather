//
//  KwillUpdateView.swift
//  Kwill
//

import NimbleViews
import SwiftUI
import UniformTypeIdentifiers

/// Installs a new Kwill over this one.
struct KwillUpdateView: View {
	@State private var _isPicking = false
	@State private var _isOpening = false
	@State private var _blocker: KwillUpdate.Blocker?
	@ObservedObject private var _wifi = WiFiStatus.shared
	
	var body: some View {
		NBList(.localized("Update Kwill")) {
			Section {
				BackupInfoRow(title: .localized("Version"), value: KwillUpdate.fullVersion)
				if let date = KwillUpdate.lastUpdated {
					BackupInfoRow(
						title: .localized("Last Updated"),
						value: date.formatted(date: .abbreviated, time: .shortened)
					)
				}
				BackupInfoRow(title: .localized("Last Backup"), value: BackupHistory.lastText)
			}
			
			if let blocker = _blocker {
				Section {
					Label {
						Text(verbatim: blocker.message)
							.font(.footnote)
					} icon: {
						Image(systemName: "exclamationmark.triangle.fill")
							.foregroundColor(.orange)
					}
					switch blocker {
					case .installation:
						NavigationLink(destination: InstallationView()) {
							Text(.localized("Installation"))
						}
					case .certificate:
						NavigationLink(destination: CertificatesView()) {
							Text(.localized("Certificates"))
						}
					}
				}
			}
			
			Section {
				Button {
					_isPicking = true
				} label: {
					HStack {
						Label(.localized("Update"), systemImage: "arrow.down.app")
						if _isOpening {
							Spacer()
							ProgressView()
						}
					}
				}
				.disabled(_blocker != nil || _isOpening || _wifi.blocksInstalls)
				if !KwillVPN.isAvailable {
					HStack {
						Text(.localized("Turn on your local VPN first."))
							.font(.footnote)
							.foregroundColor(.secondary)
						Spacer()
						VPNHelpButton()
					}
				}
			} footer: {
				Text(.localized("Pick a new Kwill .ipa, or the .zip GitHub gives you. Kwill checks it, offers a backup, then signs and installs it over this one."))
				if _wifi.blocksInstalls {
					Text(.localized("Connect to Wi-Fi to update. iOS needs it for this kind of install."))
				}
			}
		}
		.onAppear {
			_blocker = KwillUpdate.blocker
		}
		.sheet(isPresented: $_isPicking) {
			FileImporterRepresentableView(
				allowedContentTypes: [.ipa, .zip],
				onDocumentsPicked: { urls in
					if let url = urls.first {
						_open(url)
					}
				}
			)
			.ignoresSafeArea()
		}
	}
	
	private func _open(_ url: URL) {
		_isOpening = true
		Task { @MainActor in
			defer { _isOpening = false }
			do {
				let app = try await Task.detached { try KwillUpdate.app(in: url) }.value
				AppUpdater.shared.updateKwill(from: app)
			} catch {
				UIAlertController.showAlertWithOk(
					title: .localized("Couldn't Open the File"),
					message: error.localizedDescription
				)
			}
		}
	}
}
