//
//  TabbarController.swift
//  feather
//
//  Created by samara on 5/17/24.
//  Copyright (c) 2024 Samara M (khcrysalis)
//

import CoreData
import NimbleExtensions
import SwiftUI
import NukeUI

@available(iOS 18, *)
struct ExtendedTabbarView: View {
	@Environment(\.horizontalSizeClass) var horizontalSizeClass
	@AppStorage("Feather.tabCustomization") var customization = TabViewCustomization()
	@StateObject var viewModel = SourcesViewModel.shared
	@AppStorage(PinnedSources.key) private var _pins = PinnedSources()
	
	@State private var _isAddingPresenting = false
	@State private var _selection = TabEnum.start.rawValue
	
	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)],
		animation: .snappy
	) private var _sources: FetchedResults<AltSource>
		
	var body: some View {
		TabView(selection: $_selection) {
			ForEach(TabEnum.defaultTabs, id: \.hashValue) { tab in
				Tab(tab.title, systemImage: tab.icon, value: tab.rawValue) {
					TabEnum.view(for: tab)
				}
			}
			
			ForEach(TabEnum.customizableTabs, id: \.hashValue) { tab in
				Tab(tab.title, systemImage: tab.icon, value: tab.rawValue) {
					TabEnum.view(for: tab)
				}
				.customizationID("tab.\(tab.rawValue)")
				.defaultVisibility(.hidden, for: .tabBar)
				.customizationBehavior(.reorderable, for: .tabBar, .sidebar)
				.hidden(horizontalSizeClass == .compact)
			}
			
			TabSection("Sources") {
				Tab(String.localized("All Sources"), systemImage: "globe.desk", value: "repositories") {
					NavigationStack {
						SourceAppsView(object: _pins.sorted(Array(_sources)), viewModel: viewModel)
					}
				}
				
				ForEach(_pins.sorted(Array(_sources)), id: \.identifier) { source in
					Tab(value: "source.\(source.identifier ?? "")") {
						NavigationStack {
							if source.identifier == GitHubSource.identifier {
								GitHubFoldersView(source: source, viewModel: viewModel)
							} else {
								SourceAppsView(object: [source], viewModel: viewModel)
							}
						}
					} label: {
						_icon(source.name ?? .localized("Unknown"), iconUrl: source.identifier == GitHubSource.identifier ? GitHubSource.iconURL : source.iconURL)
					}
					.swipeActions {
						PinButton(id: source.identifier)
						Button(.localized("Delete"), systemImage: "trash", role: .destructive) {
							Storage.shared.deleteSource(for: source)
						}
					}
				}
			}
			.sectionActions {
				Button(.localized("Add Source"), systemImage: "plus") {
					_isAddingPresenting = true
				}
			}
			.defaultVisibility(.hidden, for: .tabBar)
			.hidden(horizontalSizeClass == .compact)
		}
		.tabViewStyle(.sidebarAdaptable)
		.tabViewCustomization($customization)
		.onReceive(NotificationCenter.default.publisher(for: .kwillShowLibrary)) { _ in
			_selection = TabEnum.library.rawValue
		}
		.sheet(isPresented: $_isAddingPresenting) {
			SourcesAddView()
				.presentationDetents([.medium])
		}
	}
	
	@ViewBuilder
	private func _icon(_ title: String, iconUrl: URL?) -> some View {
		Label {
			Text(title)
		} icon: {
			if let iconURL = iconUrl {
				LazyImage(url: iconURL) { state in
					if let image = state.image {
						image
					} else {
						standardIcon
					}
				}
				.processors([.resize(width: 14), .circle()])
			} else {
				standardIcon
			}
		}
	}

	
	var standardIcon: some View {
		Image(systemName: "app.dashed")
	}
}

