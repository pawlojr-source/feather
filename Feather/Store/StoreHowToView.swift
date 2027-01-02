//
//  StoreHowToView.swift
//  Kwill
//

import NimbleExtensions
import NimbleViews
import SwiftUI

/// How to get an app that only other countries have, straight from Apple
struct StoreHowToView: View {
	let app: StoreApp
	/// A country that has it
	let country: String
	
	private static let _accountPage = URL(string: "https://account.apple.com")
	
	private var _steps: [String] {
		let name = StoreRegion.name(country)
		return [
			.localized("Make a new Apple Account with an email that doesn't have one yet. Choose %@ as its country.", arguments: name),
			.localized("In Settings, tap your name, then Media & Purchases, then Sign Out. Don't use the Sign Out at the very bottom."),
			.localized("Sign in to the App Store with the new account. If it offers iCloud too, say no."),
			.localized("Get any small free app first. If Apple asks for a payment method, choose None."),
			.localized("Come back here, tap Open in App Store, then Get."),
			.localized("Sign back in to your usual account. The app stays.")
		]
	}
	
	var body: some View {
		NBNavigationView(.localized("How to Get This"), displayMode: .inline) {
			ScrollView {
				VStack(spacing: 16) {
					StoreIcon(url: app.icon, size: 80)
					Text(.localized("You get the real app from Apple, and its updates."))
						.font(.subheadline)
						.foregroundColor(.secondary)
						.multilineTextAlignment(.center)
					LiteSteps(steps: _steps)
					if let page = app.page {
						SetupButton(
							title: .localized("Open in App Store"),
							detail: .localized("For step 5, in %@.", arguments: StoreRegion.name(country)),
							systemImage: "bag"
						) {
							UIApplication.shared.open(page)
						}
					}
					if let account = Self._accountPage {
						SetupButton(
							title: .localized("Make an Apple Account"),
							detail: .localized("For step 1, on Apple's website."),
							systemImage: "person.crop.circle.badge.plus"
						) {
							UIApplication.shared.open(account)
						}
					}
					Text(.localized("Apple may ask for an address there, and its terms expect you to be in that country. None isn't always offered. Updates can ask for the new account's password, so keep it."))
						.font(.footnote)
						.foregroundColor(.secondary)
				}
				.padding()
			}
			.toolbar { NBToolbarButton(role: .close) }
		}
	}
}
