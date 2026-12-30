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
	// MARK: Body
	var body: some View {
		NBNavigationView(.localized("Settings")) {
			Form {
				NBSection(.localized("Features")) {
					NavigationLink(destination: InstallationView()) {
						Label(.localized("Installation"), systemImage: "arrow.down.circle")
					}
					NavigationLink(destination: CertificatesView()) {
						Label(.localized("Certificates"), systemImage: "checkmark.seal")
					}
					NavigationLink(destination: DeveloperAccountView()) {
						Label(String.localized("Developer Account"), systemImage: "person.badge.key")
					}
					NavigationLink(destination: ConfigurationView()) {
						Label(.localized("Signing Options"), systemImage: "signature")
					}
				}
				
				NBSection(.localized("Misc")) {
					NavigationLink(destination: AppearanceView()) {
						Label(.localized("Appearance"), systemImage: "paintbrush")
					}
					Button(String.localized("Open in Files"), systemImage: "folder") {
						UIApplication.open(URL.documentsDirectory.toSharedDocumentsURL()!)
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
							FRAppIconView(size: 23)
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
	/// Quill is a fork, so say so and link to the original
	private func _attribution() -> some View {
		Section {
			EmptyView()
		} footer: {
			Text("Quill is an independent, modified version of [Feather](https://github.com/claration/Feather) by claration and contributors. It isn't affiliated with or endorsed by the Feather project.\n\nLicensed under [GPL-3.0](https://www.gnu.org/licenses/gpl-3.0.html) · [Source code](https://github.com/pawlojr-source/feather)")
				.multilineTextAlignment(.center)
				.frame(maxWidth: .infinity)
		}
	}
}
