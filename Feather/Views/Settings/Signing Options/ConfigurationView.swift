//
//  SigningOptionsView.swift
//  Feather
//
//  Created by samara on 15.04.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
struct ConfigurationView: View {
	@StateObject private var _optionsManager = OptionsManager.shared
	
	// MARK: Body
	var body: some View {
		NBList(.localized("Signing Options")) {
			SigningOptionsView(options: $_optionsManager.options)
			
			NBSection(.localized("Rules")) {
				NavigationLink(destination: ConfigurationDictView(
					title: .localized("Display Names"),
					dataDict: $_optionsManager.options.displayNames
				)) {
					Label(.localized("Display Names"), systemImage: "character.cursor.ibeam")
				}
				NavigationLink(destination: ConfigurationDictView(
					title: .localized("Identifiers"),
					dataDict: $_optionsManager.options.identifiers
				)) {
					Label(.localized("Identifiers"), systemImage: "person.text.rectangle")
				}
			} footer: {
				Text(verbatim: .localized("Swaps an app's name or identifier for another whenever it's signed."))
			}
		}
		.onChange(of: _optionsManager.options) { _ in
			_optionsManager.saveOptions()
		}
	}
}
