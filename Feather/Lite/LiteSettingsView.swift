//
//  LiteSettingsView.swift
//  Kwill
//

import NimbleViews
import SwiftUI

struct LiteSettingsView: View {
	private static let _source = URL(string: "https://github.com/pawlojr-source/kwill")
	
	private var _expiration: String {
		LiteHost.expiration?.formatted(date: .abbreviated, time: .shortened) ?? .localized("Unknown")
	}
	
	var body: some View {
		NBNavigationView(.localized("Settings"), displayMode: .inline) {
			Form {
				Section {
					BackupInfoRow(title: .localized("Opens Until"), value: _expiration)
					Button {
						LiteHost.open(.sideStore)
					} label: {
						Label(.localized("Renew in SideStore"), systemImage: "arrow.clockwise")
							.tileLabel(.green)
					}
					NavigationLink(destination: LiteSignInHelpView()) {
						Label(.localized("Sign-In Help"), systemImage: "person.crop.circle.badge.questionmark.fill")
							.tileLabel(.teal)
					}
					NavigationLink {
						ScrollView {
							LiteRenewSteps().padding()
						}
						.navigationTitle(String.localized("WireGuard"))
					} label: {
						Label(.localized("Set Up WireGuard"), systemImage: "checkmark.shield.fill")
							.tileLabel(.blue)
					}
				} footer: {
					Text(.localized("Turn on WireGuard or LocalDevVPN first, then refresh Kwill Lite in SideStore. Close Kwill Lite and open it again to come back."))
				}
				
				Section {
					StoreCheckToggle()
				} footer: {
					Text(.localized("Says when the App Store has a newer version of an app. This sends Apple the IDs of apps that have no source."))
				}
				
				Section {
					NavigationLink(destination: AppearanceView()) {
						Label(.localized("Appearance"), systemImage: "paintbrush.fill")
							.tileLabel(.pink)
					}
					Button {
						SetupState.shared.start()
					} label: {
						Label(.localized("Run Setup"), systemImage: "sparkles")
							.tileLabel(.orange)
					}
					Button {
						LiteHost.open(.liveContainer)
					} label: {
						Label(.localized("Open LiveContainer"), systemImage: "shippingbox.fill")
							.tileLabel(.indigo)
					}
				} footer: {
					Text(.localized("LiveContainer has settings for apps that don't work right."))
				}
				
				Section {
					BackupInfoRow(title: .localized("Version"), value: LiteHost.version)
					if let url = Self._source {
						Link(destination: url) {
							Label(.localized("Source Code"), systemImage: "safari.fill")
								.tileLabel(.gray)
						}
					}
				} footer: {
					Text(.localized("Apps in Kwill Lite can read each other's files, so only install apps you trust. Built on LiveContainer and SideStore, and not affiliated with either. Licensed under AGPL-3.0."))
				}
			}
		}
	}
}
