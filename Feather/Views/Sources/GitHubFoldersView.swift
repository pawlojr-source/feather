//
//  GitHubFoldersView.swift
//  Kwill
//

import AltSourceKit
import NimbleViews
import SwiftUI

struct GitHubDeveloper: Identifiable {
	let name: String
	var projects: [GitHubSource.Project] = []
	
	var id: String { name.lowercased() }
	var pinID: String { PinnedSources.developerID(name) }
	var link: String { "https://github.com/\(name)" }
	var avatarURL: URL { URL(string: "\(link).png") ?? GitHubSource.iconURL }
	
	static func countText(_ count: Int) -> String {
		count == 1 ? .localized("1 source") : .localized("%@ sources", arguments: "\(count)")
	}
}

// MARK: - Developers
/// A folder for each developer, with all of their apps inside.
struct GitHubFoldersView: View {
	@Environment(\.dismiss) private var dismiss
	
	let source: AltSource
	@ObservedObject var viewModel: SourcesViewModel
	
	@AppStorage(PinnedSources.key) private var _pins = PinnedSources()
	@State private var _projects = GitHubSource.projects
	@State private var _isAdding = false
	@State private var _isEditing = false
	@State private var _selected: Set<String> = []
	@State private var _searchText = ""
	@State private var _isSearching = false
	
	private var _developers: [GitHubDeveloper] {
		let shown = _projects.filter { _searchText.isEmpty || $0.id.localizedCaseInsensitiveContains(_searchText) }
		let developers = Dictionary(grouping: shown) { $0.owner.lowercased() }
			.values
			.map { GitHubDeveloper(name: $0[0].owner, projects: $0) }
		return _pins.sorted(developers, id: { $0.pinID }, name: { $0.name })
	}
	
	// MARK: Body
	var body: some View {
		List {
			ForEach(_developers) { developer in
				if _isEditing {
					SelectableRow(title: developer.name, isSelected: _selected.contains(developer.id)) {
						_selected.toggle(developer.id)
					} content: {
						_label(developer)
					}
				} else {
					NavigationLink {
						SourceAppsView(object: [source], viewModel: viewModel, developer: developer.name)
					} label: {
						_label(developer)
					}
					.swipeActions(edge: .leading, allowsFullSwipe: true) {
						PinButton(id: developer.pinID)
							.tint(.orange)
					}
					.swipeActions {
						_deleteButton(developer)
					}
					.contextMenu {
						PinButton(id: developer.pinID)
						Button(.localized("Open on GitHub"), systemImage: "safari") {
							UIApplication.open(developer.link)
						}
						Divider()
						_deleteButton(developer)
					}
				}
			}
		}
		.navigationTitle(Text(verbatim: "GitHub"))
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			if _isSearching {
				SearchToolbar(text: $_searchText, isSearching: $_isSearching)
			} else if _isEditing {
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
				SearchButton(isSearching: $_isSearching)
				NBToolbarButton(
					.localized("Add Projects"),
					systemImage: "plus",
					style: .icon,
					placement: .topBarTrailing
				) {
					_isAdding = true
				}
			}
			if !_isSearching {
				ToolbarItem(placement: .topBarTrailing) {
					EditToggle(isEditing: $_isEditing)
				}
			}
		}
		.refreshable {
			await SourceLink.refreshProjects(in: source)
		}
		.sheet(isPresented: $_isAdding) {
			SourcesAddView()
		}
		.onAppear {
			_projects = GitHubSource.projects
			_closeIfEmpty()
		}
		.onChange(of: _isEditing) { _ in
			_selected = []
		}
		// so nothing gets deleted that can't be seen
		.onChange(of: _searchText) { _ in
			_selected = []
		}
		.onReceive(viewModel.$sources) { _ in
			_projects = GitHubSource.projects
		}
	}
	
	private func _label(_ developer: GitHubDeveloper) -> some View {
		HStack {
			FRIconCellView(
				title: developer.name,
				subtitle: developer.projects.count == 1
					? developer.projects[0].name
					: GitHubDeveloper.countText(developer.projects.count),
				iconUrl: developer.avatarURL,
				isCircle: true
			)
			PinMarker(isPinned: _pins.contains(developer.pinID))
		}
	}
	
	private func _deleteButton(_ developer: GitHubDeveloper) -> some View {
		Button(.localized("Delete"), systemImage: "trash", role: .destructive) {
			_delete([developer.id])
		}
	}
	
	private func _confirmDelete() {
		let picked = _selected
		UIAlertController.confirmDelete(
			title: picked.count == 1
				? .localized("Delete This Developer?")
				: .localized("Delete %@ Developers?", arguments: "\(picked.count)"),
			message: .localized("Everything you added from them goes too. Apps you've already imported stay in your Library, but won't get updates from here.")
		) {
			_isEditing = false
			_delete(picked)
		}
	}
	
	private func _delete(_ developers: Set<String>) {
		// a search may be hiding some of their projects
		let removed = GitHubSource.projects.filter { developers.contains($0.owner.lowercased()) }
		viewModel.removeProjects(removed, from: source)
		_projects = GitHubSource.projects
		_closeIfEmpty()
	}
	
	private func _closeIfEmpty() {
		guard _projects.isEmpty else { return }
		dismiss()
		Storage.shared.deleteSource(for: source)
	}
}
