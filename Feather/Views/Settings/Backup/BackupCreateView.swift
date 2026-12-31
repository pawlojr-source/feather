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
	@State private var _isSettingPassword = false
	@State private var _includeApps = false
	@State private var _includeDeveloperAccountKey = false
	@State private var _isWorking = false
	@State private var _progress: Double = 0
	@State private var _appsSize: UInt64?
	@State private var _isCheckingSize = false
	@State private var _createdURL: URL?
	
	private var _isPasswordUsable: Bool {
		_password.count >= BackupCrypto.minimumPasswordLength
	}
	
	var body: some View {
		Form {
			BackupPageSection(
				title: .localized("Password"),
				footer: .localized("The password encrypts the backup. Quill can't recover it if you forget it.")
			) {
				Button(_password.isEmpty ? .localized("Set Password") : .localized("Change Password")) {
					_isSettingPassword = true
				}
				if _isPasswordUsable {
					Label(.localized("Password Set"), systemImage: "checkmark.circle.fill")
						.foregroundColor(.green)
				}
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
			
			BackupPageSection(title: "") {
				BackupActionButton(
					title: .localized("Create Backup"),
					systemImage: "lock.doc",
					isDisabled: _isWorking || !_isPasswordUsable,
					action: _create
				)
			}
		}
		.navigationTitle(.localized("Back Up"))
		.disabled(_isWorking)
		.overlay {
			if _isWorking {
				BackupProgressOverlay(title: .localized("Creating Backup"), progress: _progress)
			}
		}
		.interactiveDismissDisabled(_isWorking)
		.sheet(isPresented: $_isSettingPassword) {
			BackupPasswordPrompt(title: .localized("Set Password"), needsConfirmation: true) { password in
				_password = password
			}
		}
		.task {
			guard _appsSize == nil, !_isCheckingSize else { return }
			_isCheckingSize = true
			_appsSize = await BackupService.appsSize()
			_isCheckingSize = false
		}
	}
		
	private func _presentShare(_ url: URL) {
		guard let presenter = UIApplication.topViewController() else { return }
		let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
		if let popover = controller.popoverPresentationController {
			popover.sourceView = presenter.view
			popover.sourceRect = CGRect(
				x: presenter.view.bounds.midX,
				y: presenter.view.bounds.midY,
				width: 0,
				height: 0
			)
			popover.permittedArrowDirections = []
		}
		controller.completionWithItemsHandler = { _, completed, _, _ in
			DispatchQueue.main.async {
				if completed {
					_createdURL = nil
					let alert = UIAlertController(
						title: String.localized("Backup Saved"),
						message: String.localized("The encrypted backup was saved or shared."),
						preferredStyle: .alert
					)
					alert.addAction(UIAlertAction(title: String.localized("OK"), style: .default))
					UIApplication.topViewController()?.present(alert, animated: true)
				} else {
					let alert = UIAlertController(
						title: String.localized("Backup Not Saved"),
						message: String.localized("The share sheet was closed without saving the backup."),
						preferredStyle: .alert
					)
					alert.addAction(UIAlertAction(title: String.localized("Try Again"), style: .default) { _ in
						if let url = _createdURL {
							_presentShare(url)
						}
					})
					alert.addAction(UIAlertAction(title: String.localized("Close"), style: .cancel))
					UIApplication.topViewController()?.present(alert, animated: true)
				}
			}
		}
		presenter.present(controller, animated: true)
	}

	private func _create() {
		guard _isPasswordUsable else { return }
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
				_createdURL = url
				_presentShare(url)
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
