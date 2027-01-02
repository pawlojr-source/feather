//
//  LiteRootView.swift
//  Kwill
//

import NimbleExtensions
import SwiftUI

/// Kwill Lite's tabs, and what has to happen whenever it opens
struct LiteRootView: View {
	@ObservedObject private var _setup = SetupState.shared
	@State private var _tab = UserDefaults.standard.string(forKey: TabEnum.startKey) ?? TabEnum.library.rawValue
	
	var body: some View {
		TabView(selection: $_tab) {
			LiteLibraryView()
				.tabItem { Label(.localized("Library"), systemImage: "square.grid.2x2") }
				.tag(TabEnum.library.rawValue)
			SourcesView()
				.tabItem { Label(.localized("Sources"), systemImage: "globe.desk") }
				.tag(TabEnum.sources.rawValue)
			StoreView()
				.tabItem { Label(.localized("Store"), systemImage: "bag") }
				.tag(TabEnum.store.rawValue)
			LiteSettingsView()
				.tabItem { Label(.localized("Settings"), systemImage: "gearshape.2") }
				.tag(TabEnum.settings.rawValue)
		}
		.onAppear {
			LiteHost.didStart()
			LiteHost.importCertificate()
			LiteApps.shared.refresh()
			_reportInstall()
			_setup.startIfNew()
		}
		.onReceive(NotificationCenter.default.publisher(for: .kwillShowLibrary)) { _ in
			_tab = TabEnum.library.rawValue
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
