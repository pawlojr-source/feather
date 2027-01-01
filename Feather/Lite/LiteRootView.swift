//
//  LiteRootView.swift
//  Kwill
//

import NimbleExtensions
import SwiftUI

/// Kwill Lite's tabs, and what has to happen whenever it opens
struct LiteRootView: View {
	@ObservedObject private var _setup = SetupState.shared
	
	var body: some View {
		TabView {
			LiteLibraryView()
				.tabItem { Label(.localized("Library"), systemImage: "square.grid.2x2") }
			SourcesView()
				.tabItem { Label(.localized("Sources"), systemImage: "globe.desk") }
			LiteSettingsView()
				.tabItem { Label(.localized("Settings"), systemImage: "gearshape.2") }
		}
		.onAppear {
			LiteHost.didStart()
			LiteHost.importCertificate()
			LiteApps.shared.refresh()
			_reportInstall()
			_setup.startIfNew()
		}
		.fullScreenCover(isPresented: $_setup.isPresented) {
			LiteSetupView()
		}
	}
	
	private func _reportInstall() {
		guard let result = LiteHost.takeResult() else { return }
		Task { @MainActor in
			// lets the first screen settle
			try? await Task.sleep(nanoseconds: 700_000_000)
			if let error = result.error {
				UIAlertController.showAlertWithOk(
					title: .localized("Couldn't Install %@", arguments: result.name),
					message: error
				)
			} else {
				UIAlertController.showAlertWithOk(
					title: .localized("%@ Is Installed", arguments: result.name),
					message: .localized("Tap Open in your Library to use it.")
				)
			}
		}
	}
}
