//
//  BackupCreateView.swift
//  Quill
//

import Foundation
import SwiftUI
import UIKit
import NimbleViews

struct BackupCreateView: View {
	@Environment(\.dismiss) private var dismiss
	
	@State private var _password = ""
	@State private var _confirmation = ""
	@State private var _includeApps = false
	@State private var _includeDeveloperAccountKey = false
	@State private var _isWorking = false
	@State private var _progress: Double = 0
	@State private var _appsSize: UInt64?
	@State private var _isCheckingSize = false
	
	private var _passwordProblem: String? {
		if _password.count < BackupCrypto.minimumPasswordLength {
			return String.localized("Use at least %@ characters.", arguments: "\(BackupCrypto.minimumPasswordLength)")
		}
		if _password != _confirmation {
			return .localized("The passwords don't match.")
		}
		return nil
	}
	
	var body: some View {
		Form {
			Section {
				SecureField(.localized("Password"), text: $_password)
					.textContentType(.newPassword)
				SecureField(.localized("Confirm Password"), text: $_confirmation)
					.textContentType(.newPassword)
			} header: {
				Text(.localized("Password"))
			} footer: {
				Text(.localized("The password encrypts the backup. Quill can't recover it if you forget it."))
			}
			
			Section {
				Toggle(isOn: $_includeApps) {
					VStack(alignment: .leading, spacing: 2) {
						Text(.localized("Include Apps"))
						if _includeApps {
							if let size = _appsSize {
								Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: size), countStyle: .file))
									.font(.footnote)
									.foregroundColor(.secondary)
							} else if _isCheckingSize {
								Text(.localized("Calculating Size"))
									.font(.footnote)
									.foregroundColor(.secondary)
							}
						}
					}
				}
				Toggle(.localized("Include Developer Account Key"), isOn: $_includeDeveloperAccountKey)
			} header: {
				Text(.localized("Options"))
			} footer: {
				Text(.localized("Apps can make the backup much larger. The Developer Account key is sensitive, so it is left out unless you turn it on."))
			}
			
			Section {
				Button(.localized("Create Backup"), systemImage: "lock.doc") {
					_create()
				}
				.disabled(_isWorking || _passwordProblem != nil)
			} footer: {
				if let problem = _passwordProblem, !_password.isEmpty || !_confirmation.isEmpty {
					Text(verbatim: problem)
				}
			}
		}
		.navigationTitle(.localized("Back Up"))
		.toolbar {
			NBToolbarButton(role: .cancel)
		}
		.disabled(_isWorking)
		.overlay {
			if _isWorking {
				VStack(spacing: 12) {
					ProgressView(value: _progress)
						.frame(width: 200)
					Text(.localized("Creating Backup"))
						.font(.footnote)
				}
				.padding()
				.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
			}
		}
		.interactiveDismissDisabled(_isWorking)
		.task {
			guard _appsSize == nil, !_isCheckingSize else { return }
			_isCheckingSize = true
			_appsSize = await BackupService.appsSize()
			_isCheckingSize = false
		}
	}
	
	private func _create() {
		guard _passwordProblem == nil else { return }
		let password = _password
		let includeApps = _includeApps
		let includeKey = _includeDeveloperAccountKey
		_isWorking = true
		_progress = 0
		
		Task { @MainActor in
			do {
				let url = try await BackupService.create(
					password: password,
					includeApps: includeApps,
					includeDeveloperAccountKey: includeKey
				) { value in
					Task { @MainActor in
						_progress = value
					}
				}
				_isWorking = false
				_password = ""
				_confirmation = ""
				UIActivityViewController.show(activityItems: [url])
			} catch {
				_isWorking = false
				UIAlertController.showAlertWithOk(
					title: String.localized("Couldn't Make the Backup"),
					message: error.localizedDescription,
					copyable: true
				)
			}
		}
	}
}
