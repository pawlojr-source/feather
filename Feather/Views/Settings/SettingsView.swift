//
//  SettingsView.swift
//  Feather
//
//  Created by samara on 10.04.2025.
//

import SwiftUI
import NimbleViews
import UIKit

// MARK: - View
struct SettingsView: View {
	@ObservedObject private var _readiness = KwillReadiness.shared
	@AppStorage(AppProtection.key) private var _protectsInstalled = true
	@AppStorage(UpdateNotifier.enabledKey) private var _notifiesUpdates = false
		
	private var _signingIssue: KwillReadinessIssue? {
		_readiness.issues.first(where: { $0.kind == .signing })
	}
	
	@ViewBuilder
	private func _iconRow(title: String, systemImage: String, fix: KwillReadinessIssue.Fix) -> some View {
		let broken = _readiness.issues.contains(where: { $0.fix == fix })
		Label {
			Text(verbatim: title)
		} icon: {
			if broken {
				Image(systemName: "exclamationmark.triangle.fill")
					.foregroundColor(.red)
			} else {
				Image(systemName: systemImage)
			}
		}
	}
	
	@ViewBuilder
	private var _signOptionsRow: some View {
		Label {
			VStack(alignment: .leading, spacing: 2) {
				Text(.localized("Signing Options"))
				if let issue = _signingIssue {
					Text(verbatim: issue.message)
						.font(.footnote)
						.foregroundColor(.secondary)
				}
			}
		} icon: {
			Image(systemName: "signature")
		}
	}

	// MARK: Body
	var body: some View {
		NBNavigationView(.localized("Settings")) {
			Form {
				NBSection(.localized("Features")) {
					NavigationLink(destination: InstallationView()) {
						_iconRow(
							title: .localized("Installation"),
							systemImage: "arrow.down.circle",
							fix: .installation
						)
					}
					NavigationLink(destination: CertificatesView()) {
						_iconRow(
							title: .localized("Certificates"),
							systemImage: "checkmark.seal",
							fix: .certificates
						)
					}
					NavigationLink(destination: DeveloperAccountView()) {
						_iconRow(
							title: String.localized("Developer Account"),
							systemImage: "person.badge.key",
							fix: .developerAccount
						)
					}
					NavigationLink(destination: ConfigurationView()) {
						_signOptionsRow
					}
					.disabled(_signingIssue != nil)
					.disabledAppearance(_signingIssue != nil)
				}
				
				NBSection(.localized("Library")) {
					Toggle(isOn: $_protectsInstalled) {
						Label(.localized("Protect Installed Apps"), systemImage: "lock.shield")
					}
					Toggle(isOn: $_notifiesUpdates) {
						Label(.localized("Update Notifications"), systemImage: "bell.badge")
					}
					.onChange(of: _notifiesUpdates) { isOn in
						_setNotifications(isOn)
					}
				} footer: {
					Text(.localized("Protected apps can't be deleted from Kwill while they're installed. iOS decides when Kwill looks for updates, about once a day, and not if you swipe Kwill closed."))
				}
				
				NBSection(.localized("Misc")) {
					NavigationLink(destination: AppearanceView()) {
						Label(.localized("Appearance"), systemImage: "paintbrush")
					}
					NavigationLink(destination: BackupRestoreView()) {
						Label(.localized("Backup & Restore"), systemImage: "externaldrive")
					}
					NavigationLink(destination: ResetView()) {
						Label(.localized("Reset"), systemImage: "trash")
					}
				}
				
				NBSection(.localized("About")) {
					NavigationLink(destination: AboutView()) {
						Label {
							Text(verbatim: .localized("About %@", arguments: Bundle.main.name))
						} icon: {
							// tinted like the symbols around it
							Image("Glyph")
								.resizable()
								.scaledToFit()
								.frame(width: 23, height: 23)
								.foregroundColor(.accentColor)
						}
					}
				}
				
				_attribution()
			}
		}
	}
}

// MARK: - View extension
extension SettingsView {
	private func _setNotifications(_ isOn: Bool) {
		Task { @MainActor in
			if isOn, !(await UpdateNotifier.turnOn()) {
				_notifiesUpdates = false
				return
			}
			UpdateNotifier.schedule()
		}
	}
	
	/// Kwill is a fork, so say so and link to the original
	private func _attribution() -> some View {
		Section {
			EmptyView()
		} footer: {
			Text("Kwill is an independent, modified version of [Feather](https://github.com/claration/Feather) by claration and contributors. It isn't affiliated with or endorsed by the Feather project.\n\nLicensed under [GPL-3.0](https://www.gnu.org/licenses/gpl-3.0.html) · [Source code](https://github.com/pawlojr-source/kwill)")
				.multilineTextAlignment(.center)
				.frame(maxWidth: .infinity)
		}
	}
}
