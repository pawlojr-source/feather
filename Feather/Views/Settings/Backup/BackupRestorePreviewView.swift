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
					Text(.localized("Restoring"))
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
				Text(verbatim: "\(manifest.sources.count)")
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
				_show(
					title: .localized("Restore Complete"),
					message: String.localized(
						"Restored %@ certificates, %@ sources and %@ apps. Skipped %@ items that were already present.",
						arguments: "\(result.certificates)", "\(result.sources)", "\(result.apps)", "\(result.skipped)"
					)
				)
			} catch {
				_isWorking = false
				_show(title: .localized("Couldn't Restore"), message: error.localizedDescription)
			}
		}
	}
	
	private func _show(title: String, message: String) {
		_alertTitle = title
		_alertMessage = message
		_isAlertPresenting = true
	}
}
