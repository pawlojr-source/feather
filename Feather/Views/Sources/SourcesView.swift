//
//  SourcesView.swift
//  Feather
//
//  Created by samara on 10.04.2025.
//

import CoreData
import AltSourceKit
import SwiftUI
import NimbleViews

// MARK: - View
struct SourcesView: View {
	@Environment(\.horizontalSizeClass) private var horizontalSizeClass
	@StateObject var viewModel = SourcesViewModel.shared
	@State private var _isAddingPresenting = false
	@State private var _addingSourceLoading = false
	@State private var _isEditing = false
	@State private var _selected: Set<AltSource> = []
	@State private var _searchText = ""
	@State private var _isSearching = false
	
	@AppStorage(PinnedSources.key) private var _pins = PinnedSources()
	
	private var _filteredSources: [AltSource] {
		_pins.sorted(Array(_sources)).filter { source in
			_searchText.isEmpty ||
			source.name?.localizedCaseInsensitiveContains(_searchText) == true ||
			(source.identifier == GitHubSource.identifier &&
				GitHubSource.projects.contains { $0.id.localizedCaseInsensitiveContains(_searchText) })
		}
	}
	
	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)],
		animation: .snappy
	) private var _sources: FetchedResults<AltSource>
	
	// MARK: Body
	var body: some View {
		NBNavigationView(.localized("Sources"), displayMode: .inline) {
			NBListAdaptable {
				if !_filteredSources.isEmpty, !_isEditing {
					Section {
						NavigationLink {
							SourceAppsView(object: _pins.sorted(Array(_sources)), viewModel: viewModel)
						} label: {
							let isRegular = horizontalSizeClass != .compact
							HStack(spacing: 18) {
								Image("Repositories").appIconStyle()
								NBTitleWithSubtitleView(
									title: .localized("All Sources"),
									subtitle: .localized("See all apps from your sources")
								)
							}
							.padding(isRegular ? 12 : 0)
							.background(
								isRegular
									? RoundedRectangle(cornerRadius: 18, style: .continuous)
									.fill(Color(.quaternarySystemFill))
									: nil
							)
						}
						.buttonStyle(.plain)
					}
				}
				
				if !_filteredSources.isEmpty {
					NBSection(
						.localized("Your Sources"),
						secondary: _filteredSources.count.description
					) {
						ForEach(_filteredSources) { source in
							_row(source)
						}
					}
				}
			}
			.overlay {
				if _filteredSources.isEmpty {
					if #available(iOS 17, *), !_searchText.isEmpty {
						ContentUnavailableView.search(text: _searchText)
					} else if #available(iOS 17, *) {
						ContentUnavailableView {
							Label(.localized("No Sources"), systemImage: "globe.desk.fill")
						} description: {
							Text(.localized("Get started by adding your first source."))
						} actions: {
							Button {
								_isAddingPresenting = true
							} label: {
								NBButton(.localized("Add Source"), style: .text)
							}
						}
					}
				}
			}
			.toolbar { _toolbarContent }
			.onChange(of: _isEditing) { _ in
				_selected = []
			}
			// so nothing gets deleted that can't be seen
			.onChange(of: _searchText) { _ in
				_selected = []
			}
			.onChange(of: _sources.isEmpty) { isEmpty in
				if isEmpty {
					_isEditing = false
				}
			}
			.refreshable {
				await viewModel.fetchSources(_sources, refresh: true)
			}
			.sheet(isPresented: $_isAddingPresenting) {
				SourcesAddView()
			}
		}
		.task(id: Array(_sources)) {
			await viewModel.fetchSources(_sources)
		}
		.onReceive(NotificationCenter.default.publisher(for: .kwillDidRestoreBackup)) { _ in
			Task { @MainActor in
				await GitHubSource.shared.invalidateCache()
				await viewModel.fetchSources(_sources, refresh: true)
			}
		}
	}
	
	@ToolbarContentBuilder
	private var _toolbarContent: some ToolbarContent {
		if _isSearching {
			SearchToolbar(text: $_searchText, isSearching: $_isSearching)
		} else if _isEditing {
			NBToolbarButton(
				.localized("Done"),
				systemImage: "checkmark",
				placement: .topBarLeading
			) {
				withAnimation { _isEditing = false }
			}
			NBToolbarButton(
				.localized("Delete"),
				systemImage: "trash",
				style: .icon,
				placement: .topBarTrailing,
				isDisabled: _selected.isEmpty
			) {
				_confirmDelete()
			}
		} else {
			if !_sources.isEmpty {
				NBToolbarMenu(
					.localized("Source Options"),
					systemImage: "ellipsis",
					placement: .topBarLeading
				) {
					Button(String.localized("Select"), systemImage: "checkmark.circle") {
						withAnimation { _isEditing = true }
					}
					Button(String.localized("Refresh"), systemImage: "arrow.clockwise") {
						Task { await viewModel.fetchSources(_sources, refresh: true) }
					}
				}
				SearchButton(isSearching: $_isSearching)
			}
			NBToolbarButton(
				.localized("Add Source"),
				systemImage: "plus",
				style: .icon,
				placement: .topBarTrailing,
				isDisabled: _addingSourceLoading
			) {
				_isAddingPresenting = true
			}
		}
	}
	
	@ViewBuilder
	private func _row(_ source: AltSource) -> some View {
		if _isEditing {
			SelectableRow(
				title: source.name ?? .localized("Unknown"),
				isSelected: _selected.contains(source)
			) {
				_selected.toggle(source)
			} content: {
				SourcesCellView(source: source)
			}
		} else {
			NavigationLink {
				if source.identifier == GitHubSource.identifier {
					GitHubFoldersView(source: source, viewModel: viewModel)
				} else {
					SourceAppsView(object: [source], viewModel: viewModel)
				}
			} label: {
				SourcesCellView(source: source)
			}
			.buttonStyle(.plain)
		}
	}
	
	private func _confirmDelete() {
		// one may have been deleted some other way in the meantime
		let picked = _sources.filter { _selected.contains($0) }
		var message = String.localized("Apps you've already imported stay in your Library, but won't get updates from here.")
		if picked.contains(where: { $0.identifier == GitHubSource.identifier }) {
			message = String.localized("This includes every GitHub project you added.") + " " + message
		}
		UIAlertController.confirmDelete(
			title: picked.count == 1
				? .localized("Delete This Source?")
				: .localized("Delete %@ Sources?", arguments: "\(picked.count)"),
			message: message
		) {
			_isEditing = false
			for source in picked where !source.isDeleted {
				Storage.shared.deleteSource(for: source)
			}
		}
	}
}
