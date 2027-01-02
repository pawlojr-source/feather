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
		
	private var _signingIssue: KwillReadinessIssue? {
		_readiness.issues.first(where: { $0.kind == .signing })
	}
	
	@ViewBuilder
	private func _iconRow(title: String, systemImage: String, color: Color, fix: KwillReadinessIssue.Fix) -> some View {
		let broken = _readiness.issues.contains(where: { $0.fix == fix })
		Label {
			Text(verbatim: title)
		} icon: {
			Image(systemName: broken ? "exclamationmark.triangle.fill" : systemImage)
		}
		.tileLabel(broken ? .red : color)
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
		.tileLabel(.indigo)
	}

	// MARK: Body
	var body: some View {
		NBNavigationView(.localized("Settings"), displayMode: .inline) {
			Form {
				NBSection(.localized("Features")) {
					NavigationLink(destination: InstallationView()) {
						_iconRow(
							title: .localized("Installation"),
							systemImage: "arrow.down",
							color: .blue,
							fix: .installation
						)
					}
					NavigationLink(destination: CertificatesView()) {
						_iconRow(
							title: .localized("Certificates"),
							systemImage: "checkmark.seal.fill",
							color: .green,
							fix: .certificates
						)
					}
					NavigationLink(destination: DeveloperAccountView()) {
						_iconRow(
							title: String.localized("Developer Account"),
							systemImage: "person.badge.key.fill",
							color: .teal,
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
						Label(.localized("Protect Installed Apps"), systemImage: "lock.shield.fill")
							.tileLabel(.blue)
					}
					UpdateNotificationToggle()
						.tileLabel(.red)
					StoreCheckToggle()
				} footer: {
					Text(.localized("Protected apps can't be deleted from Kwill while they're installed. iOS decides when Kwill looks for updates, about once a day, and not if you swipe Kwill closed. Checking the App Store sends Apple the IDs of apps that have no source."))
				}
				
				NBSection(.localized("Misc")) {
					NavigationLink(destination: AppearanceView()) {
						Label(.localized("Appearance"), systemImage: "paintbrush.fill")
							.tileLabel(.pink)
					}
					NavigationLink(destination: BackupRestoreView()) {
						Label(.localized("Backup & Restore"), systemImage: "externaldrive.fill")
							.tileLabel(.gray)
					}
					Button {
						SetupState.shared.start()
					} label: {
						Label(.localized("Run Setup"), systemImage: "sparkles")
							.tileLabel(.orange)
					}
					NavigationLink(destination: ResetView()) {
						Label(.localized("Reset"), systemImage: "trash.fill")
							.tileLabel(.red)
					}
				}
				
				NBSection(.localized("About")) {
					NavigationLink(destination: AboutView()) {
						Label {
							Text(verbatim: .localized("About %@", arguments: Bundle.main.name))
						} icon: {
							Image("Glyph")
								.resizable()
								.scaledToFit()
								.frame(width: 20, height: 20)
						}
						.tileLabel(Color(.darkGray))
					}
				}
				
				_attribution()
			}
		}
	}
}

// MARK: - View extension
extension SettingsView {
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
