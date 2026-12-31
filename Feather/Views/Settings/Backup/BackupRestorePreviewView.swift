//
//  BackupRestorePreviewView.swift
//  Quill
//

import Foundation
import SwiftUI
import NimbleViews

struct BackupRestorePreviewView: View {
	@Environment(\.dismiss) private var dismiss
	let url: URL
	
	@State private var _password = ""
	@State private var _manifest: BackupManifest?
	@State private var _isWorking = false
	@State private var _progress: Double = 0
	@State private var _alertTitle = ""
	@State private var _alertMessage = ""
	@State private var _isAlertPresenting = false
	@State private var _didRestore = false
	@State private var _showPasswordPrompt = false
	@State private var _didAskPassword = false
	
	var body: some View {
		Form {
			if let manifest = _manifest {
				_preview(manifest)
			} else {
				Section {
					Text(.localized("Enter the password to see what's inside."))
						.foregroundColor(.secondary)
					Button(.localized("Enter Password"), systemImage: "lock.open") {
						_showPasswordPrompt = true
					}
				}
			}
		}
		.disabled(_isWorking)
		.overlay {
			if _isWorking {
				BackupProgressOverlay(title: .localized("Restoring"), progress: _progress)
			}
		}
		.alert(_alertTitle, isPresented: $_isAlertPresenting) {
			if _didRestore {
				Button(.localized("OK")) {
					dismiss()
				}
			} else {
				Button(.localized("OK"), role: .cancel) {}
			}
		} message: {
			Text(verbatim: _alertMessage)
		}
		.interactiveDismissDisabled(_isWorking)
		.onAppear {
			guard _manifest == nil, !_didAskPassword else { return }
			_didAskPassword = true
			_showPasswordPrompt = true
		}
		.sheet(isPresented: $_showPasswordPrompt) {
			BackupPasswordPrompt(
				title: .localized("Enter Password"),
				needsConfirmation: false,
				check: { password in
					await _checkPassword(password)
				},
				onSuccess: { password in
					_password = password
				}
			)
		}
	}
	
	@ViewBuilder
	private func _preview(_ manifest: BackupManifest) -> some View {
		BackupPageSection(
			title: .localized("Contents"),
			footer: .localized("Settings are also restored. Existing apps, sources, certificates and signing choices stay.")
		) {
			BackupInfoRow(
				title: .localized("Date"),
				value: manifest.createdAt.formatted(date: .abbreviated, time: .shortened)
			)
			LabeledContent(.localized("Apps")) {
				if manifest.includesApps {
					Text(verbatim: "\(manifest.apps.count) · \(ByteCountFormatter.string(fromByteCount: Int64(clamping: manifest.appsSize), countStyle: .file))")
				} else {
					Text(.localized("Not Included"))
				}
			}
			BackupInfoRow(title: .localized("Sources"), value: "\(manifest.sourceSummaryCount)")
			BackupInfoRow(title: .localized("Certificates"), value: "\(manifest.certificates.count)")
			BackupInfoRow(
				title: .localized("Developer Account"),
				value: manifest.includesDeveloperAccountKey ? .localized("Included") : .localized("Not Included")
			)
		}
		
		BackupPageSection(title: "") {
			BackupActionButton(
				title: .localized("Restore"),
				systemImage: "square.and.arrow.down",
				isDisabled: _isWorking,
				action: _restore
			)
		}
	}
	
	private func _checkPassword(_ password: String) async -> String? {
		do {
			_manifest = try await BackupService.inspect(url: url, password: password)
			return nil
		} catch let error as BackupError {
			if case .wrongPasswordOrDamaged = error {
				return .localized("Incorrect password")
			}
			return error.localizedDescription
		} catch {
			return error.localizedDescription
		}
	}
	
	private func _restore() {
		let password = _password
		_isWorking = true
		_progress = 0
		Task { @MainActor in
			do {
				let result = try await BackupService.restore(url: url, password: password) { value in
					Task { @MainActor in
						_progress = value
					}
				}
				_isWorking = false
				_didRestore = true
				_show(title: .localized("Restore Complete"), message: _summary(result))
			} catch {
				_isWorking = false
				_show(title: .localized("Couldn't Restore"), message: error.localizedDescription)
			}
		}
	}
	
	private func _summary(_ result: BackupRestoreResult) -> String {
		var restored: [String] = []
		var existing: [String] = []
		func count(_ value: Int, _ singular: String, _ plural: String) -> String {
			"\(value) \(value == 1 ? singular : plural)"
		}
		if result.apps > 0 { restored.append(count(result.apps, "app", "apps")) }
		if result.sources > 0 { restored.append(count(result.sources, "source", "sources")) }
		if result.certificates > 0 { restored.append(count(result.certificates, "certificate", "certificates")) }
		if result.developerAccountKey { restored.append(.localized("Developer Account key")) }
		if result.signingMemories > 0 { restored.append(count(result.signingMemories, "signing choice", "signing choices")) }
		if result.settingsChanged { restored.append(.localized("settings")) }
		if result.existingApps > 0 { existing.append(count(result.existingApps, "app", "apps")) }
		if result.existingSources > 0 { existing.append(count(result.existingSources, "source", "sources")) }
		if result.existingCertificates > 0 { existing.append(count(result.existingCertificates, "certificate", "certificates")) }
		if result.existingDeveloperAccountKey { existing.append(.localized("Developer Account key")) }
		if restored.isEmpty {
			return .localized("Everything was already in Quill.")
		}
		var message = String.localized("Restored %@.", arguments: restored.joined(separator: ", "))
		if !existing.isEmpty {
			message += " " + String.localized("Already in Quill: %@.", arguments: existing.joined(separator: ", "))
		}
		if result.appsNeedingSign > 0 {
			message += " " + String.localized("Apps that need to be signed again before installation: %@.", arguments: "\(result.appsNeedingSign)")
		}
		return message
	}
	
	private func _show(title: String, message: String) {
		_alertTitle = title
		_alertMessage = message
		_isAlertPresenting = true
	}
}
