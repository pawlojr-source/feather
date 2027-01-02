//
//  TabEnum.swift
//  feather
//
//  Created by samara on 22.03.2025.
//

import SwiftUI
import NimbleViews

extension Notification.Name {
	/// Something was opened from outside Kwill, and the Library shows how it's going
	static let kwillShowLibrary = Notification.Name("Kwill.showLibrary")
}

enum TabEnum: String, CaseIterable, Hashable {
	case sources
	case store
	case library
	case tv
	case settings
	case certificates
	
	var title: String {
		switch self {
		case .sources:     	return .localized("Sources")
		case .store: 		return .localized("Store")
		case .library: 		return .localized("Library")
		case .tv:			return .localized("TV")
		case .settings: 	return .localized("Settings")
		case .certificates:	return .localized("Certificates")
		}
	}
	
	var icon: String {
		switch self {
		case .sources: 		return "globe.desk"
		case .store: 		return "bag"
		case .library: 		return "square.grid.2x2"
		case .tv: 			return "appletv"
		case .settings: 	return "gearshape.2"
		case .certificates: return "person.text.rectangle"
		}
	}
	
	@ViewBuilder
	static func view(for tab: TabEnum) -> some View {
		switch tab {
		case .sources: SourcesView()
		case .store: StoreView()
		case .library: LibraryView()
		case .tv: TVView()
		case .settings: SettingsView()
		case .certificates: NBNavigationView(.localized("Certificates")) { CertificatesView() }
		}
	}
	
	static let startKey = "Kwill.startTab"
	
	/// The tab Kwill opens to
	static var start: TabEnum {
		UserDefaults.standard.string(forKey: startKey).flatMap { TabEnum(rawValue: $0) } ?? .library
	}
	
	static var defaultTabs: [TabEnum] {
		// Kwill Lite can't install on an Apple TV
		LiteHost.isActive ? [.sources, .store, .library, .settings] : [.sources, .store, .library, .tv, .settings]
	}
	
	static var customizableTabs: [TabEnum] {
		return [
			.certificates
		]
	}
}
