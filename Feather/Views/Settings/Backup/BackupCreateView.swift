//
//  BackupCreateView.swift
//  Kwill
//

import CoreData
import Foundation
import SwiftUI
import UIKit
import NimbleViews

struct BackupCreateView: View {
	/// For a backup that's a step in something else, which goes on once it's saved
	var onSaved: (() -> Void)? = nil
	var onCancel: (() -> Void)? = nil
	
	@State private var _includeApps = false
	@State private var _includeDeveloperAccountKey = false
	@State private var _isWorking = false
	@State private var _progress: Double = 0
	@State private var _appsSize: UInt64?
	@State private var _isCheckingSize = false
	@State private var _appsCount = 0
	@State private var _sourcesCount = 0
	@State private var _certificatesCount = 0
	@State private var _isSettingPassword = false
	@State private var _createdURL: URL?
	
	var body: some View {
		Form {
			BackupPageSection(
				title: .localized("Contents"),
				footer: .localized("Apps and the Developer Account key are optional. The password is only used for this backup.")
			) {
				BackupInfoRow(
					title: .localized("Date"),
					value: Date().formatted(date: .abbreviated, time: .shortened)
				)
				Toggle(isOn: $_includeApps) {
					VStack(alignment: .leading, spacing: 2) {
						Text(.localized("Apps"))
						if _includeApps {
							if let size = _appsSize {
								Text(verbatim: "\(_appsCount) · \(ByteCountFormatter.string(fromByteCount: Int64(clamping: size), countStyle: .file))")
									.font(.footnote)
									.foregroundColor(.secondary)
							} else if _isCheckingSize {
								Text(.localized("Calculating Size"))
									.font(.footnote)
									.foregroundColor(.secondary)
							}
						} else {
							Text(verbatim: "\(_appsCount)")
								.font(.footnote)
								.foregroundColor(.secondary)
						}
					}
				}
				BackupInfoRow(title: .localized("Sources"), value: "\(_sourcesCount)")
				BackupInfoRow(title: .localized("Certificates"), value: "\(_certificatesCount)")
				Toggle(.localized("Developer Account"), isOn: $_includeDeveloperAccountKey)
			}
			
			BackupPageSection(title: "") {
				BackupActionButton(
					title: .localized("Create Backup"),
					systemImage: "lock.doc",
					isDisabled: _isWorking,
					action: {
						_isSettingPassword = true
					}
				)
			}
		}
		.navigationTitle(.localized("Back Up"))
		.toolbar {
			if let onCancel {
				// leaving now would bring up the share sheet somewhere else
				NBToolbarButton(
					.localized("Cancel"),
					style: .text,
					placement: .cancellationAction,
					isDisabled: _isWorking
				) {
					onCancel()
				}
			}
		}
		.disabled(_isWorking)
		.overlay {
			if _isWorking {
				BackupProgressOverlay(title: .localized("Creating Backup"), progress: _progress)
			}
		}
		.interactiveDismissDisabled(_isWorking)
		.sheet(isPresented: $_isSettingPassword) {
			BackupPasswordPrompt(
				title: .localized("Set Password"),
				needsConfirmation: true,
				check: nil,
				onSuccess: { password in
					_performCreate(password: password)
				}
			)
		}
		.task {
			await _loadCounts()
			guard _appsSize == nil, !_isCheckingSize else { return }
			_isCheckingSize = true
			_appsSize = await BackupService.appsSize()
			_isCheckingSize = false
		}
		.onDisappear {
			_discardCreatedBackup()
		}
	}
	
	@MainActor
	private func _loadCounts() async {
		_certificatesCount = Storage.shared.getAllCertificates().count
		_sourcesCount = Storage.shared.getSources().filter { $0.identifier != GitHubSource.identifier }.count + GitHubSource.projects.count
		let request: NSFetchRequest<Imported> = Imported.fetchRequest()
		let imported = (try? Storage.shared.context.fetch(request)) ?? []
		_appsCount = Storage.shared.getAllSigned().count + imported.count
	}
	
	private func _discardCreatedBackup() {
		guard let url = _createdURL else { return }
		try? FileManager.default.removeItem(at: url)
		_createdURL = nil
	}
	
	private func _performCreate(password: String) {
		_discardCreatedBackup()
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
					_discardCreatedBackup()
					BackupHistory.saved()
					if let onSaved {
						onSaved()
						return
					}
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
					alert.addAction(UIAlertAction(title: String.localized("Close"), style: .cancel) { _ in
						_discardCreatedBackup()
					})
					UIApplication.topViewController()?.present(alert, animated: true)
				}
			}
		}
		presenter.present(controller, animated: true)
	}
}

/// Backing up on the way to something else.
struct BackupStepView: View {
	/// Whether a backup was saved
	let onEnd: (Bool) -> Void
	
	var body: some View {
		NBNavigationView(.localized("Back Up"), displayMode: .inline) {
			BackupCreateView(
				onSaved: { onEnd(true) },
				onCancel: { onEnd(false) }
			)
		}
	}
}
