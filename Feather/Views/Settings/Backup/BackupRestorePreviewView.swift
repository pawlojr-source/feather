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
	@State private var _workingText = ""
	@State private var _alertTitle = ""
	@State private var _alertMessage = ""
	@State private var _isAlertPresenting = false
	@State private var _didRestore = false
	
	var body: some View {
		Form {
			if let manifest = _manifest {
				_preview(manifest)
			} else {
				Section {
					SecureField(.localized("Password"), text: $_password)
						.textContentType(.password)
					Button(.localized("Open Backup"), systemImage: "lock.open") {
						_inspect()
					}
					.disabled(_password.isEmpty || _isWorking)
				} header: {
					Text(.localized("Password"))
				} footer: {
					Text(.localized("Enter the password you used when making this backup."))
				}
			}
		}
		.disabled(_isWorking)
		.overlay {
			if _isWorking {
				VStack(spacing: 12) {
					ProgressView(value: _progress)
						.frame(width: 200)
					Text(verbatim: _workingText)
						.font(.footnote)
				}
				.padding()
				.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
	}
	
	@ViewBuilder
	private func _preview(_ manifest: BackupManifest) -> some View {
		Section {
			LabeledContent(.localized("Version")) {
				Text(verbatim: "\(manifest.formatVersion)")
			}
			LabeledContent(.localized("Made")) {
				Text(manifest.createdAt.formatted(date: .abbreviated, time: .shortened))
			}
			LabeledContent(.localized("Certificates")) {
				Text(verbatim: "\(manifest.certificates.count)")
			}
			LabeledContent(.localized("Sources")) {
				Text(verbatim: "\(manifest.sourceSummaryCount)")
			}
			LabeledContent(.localized("Settings")) {
				Text(verbatim: "\(manifest.settings.values.count)")
			}
			LabeledContent(.localized("Signing Choices")) {
				Text(verbatim: "\(manifest.signingMemoryKeys.count)")
			}
			LabeledContent(.localized("Apps")) {
				if manifest.includesApps {
					Text(verbatim: "\(manifest.apps.count) · \(ByteCountFormatter.string(fromByteCount: Int64(clamping: manifest.appsSize), countStyle: .file))")
				} else {
					Text(.localized("Not Included"))
				}
			}
			LabeledContent(.localized("Developer Account Key")) {
				Text(manifest.includesDeveloperAccountKey
					? .localized("Included")
					: .localized("Not Included"))
			}
		} header: {
			Text(.localized("Contents"))
		} footer: {
			Text(.localized("Apps, certificates, sources and remembered signing choices already on this device are kept. Your GitHub projects and saved name and bundle ID rules are added to what's already here, without overwriting existing entries. Other settings from this backup replace the current ones; settings this backup doesn't include stay as they are."))
		}
		
		Section {
			Button(.localized("Restore"), systemImage: "square.and.arrow.down") {
				_restore()
			}
			.disabled(_isWorking)
		}
	}
	
	private func _inspect() {
		let password = _password
		_isWorking = true
		_workingText = .localized("Opening")
		Task { @MainActor in
			do {
				_manifest = try await BackupService.inspect(url: url, password: password)
				_isWorking = false
			} catch {
				_isWorking = false
				_show(title: .localized("Couldn't Open Backup"), message: error.localizedDescription)
			}
		}
	}
	
	private func _restore() {
		let password = _password
		_isWorking = true
		_workingText = .localized("Restoring")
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
