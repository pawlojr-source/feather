//
//  GitHubFoldersView.swift
//  Kwill
//

import AltSourceKit
import NimbleViews
import NukeUI
import SwiftUI

/// A folder for each GitHub project, kept together by developer.
struct GitHubFoldersView: View {
	@Environment(\.dismiss) private var dismiss
	
	let source: AltSource
	@ObservedObject var viewModel: SourcesViewModel
	
	@State private var _projects = GitHubSource.projects
	@State private var _isAdding = false
	@State private var _searchText = ""
	
	private struct Developer: Identifiable {
		let name: String
		let projects: [GitHubSource.Project]
		var id: String { name.lowercased() }
	}
	
	private var _developers: [Developer] {
		let shown = _projects.filter { _searchText.isEmpty || $0.id.localizedCaseInsensitiveContains(_searchText) }
		return Dictionary(grouping: shown) { $0.owner.lowercased() }
			.values
			.map { group in
				Developer(
					name: group[0].owner,
					projects: group.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
				)
			}
			.sorted { $0.id < $1.id }
	}
	
	// MARK: Body
	var body: some View {
		List {
			ForEach(_developers) { developer in
				Section {
					ForEach(developer.projects) { project in
						_folder(project)
					}
				} header: {
					HStack(spacing: 8) {
						LazyImage(url: developer.projects.first?.avatarURL) { state in
							if let image = state.image {
								image.resizable().scaledToFill()
							} else {
								Color(.tertiarySystemFill)
							}
						}
						.frame(width: 22, height: 22)
						.clipShape(Circle())
						Text(verbatim: developer.name)
							.textCase(nil)
					}
				}
			}
		}
		.navigationTitle(Text(verbatim: "GitHub"))
		.searchable(text: $_searchText, placement: .platform())
		.toolbar {
			NBToolbarButton(
				systemImage: "plus",
				style: .icon,
				placement: .topBarTrailing
			) {
				_isAdding = true
			}
		}
		.refreshable {
			await SourceLink.refreshProjects(in: source)
		}
		.sheet(isPresented: $_isAdding) {
			SourcesAddView()
		}
		.onReceive(viewModel.$sources) { _ in
			_projects = GitHubSource.projects
		}
	}
	
	private func _folder(_ project: GitHubSource.Project) -> some View {
		let apps = viewModel.sources[source]?.apps.filter { project.owns($0) } ?? []
		return NavigationLink {
			SourceAppsView(object: [source], viewModel: viewModel, project: project)
		} label: {
			FRIconCellView(
				title: project.name,
				subtitle: _subtitle(apps),
				iconUrl: apps.first?.iconURL ?? project.avatarURL
			)
		}
		.swipeActions {
			_deleteButton(project)
		}
		.contextMenu {
			Button(.localized("Open on GitHub"), systemImage: "safari") {
				UIApplication.open(project.link)
			}
			Button(.localized("Copy"), systemImage: "doc.on.clipboard") {
				UIPasteboard.general.string = project.link
			}
			Divider()
			_deleteButton(project)
		}
	}
	
	private func _subtitle(_ apps: [ASRepository.App]) -> String {
		switch apps.count {
		case 0:
			return viewModel.sources[source] == nil ? .localized("Loading") : .localized("Couldn't check this project")
		case 1:
			return apps[0].currentVersion ?? .localized("1 app")
		default:
			return .localized("%@ apps", arguments: "\(apps.count)")
		}
	}
	
	private func _deleteButton(_ project: GitHubSource.Project) -> some View {
		Button(.localized("Delete"), systemImage: "trash", role: .destructive) {
			_delete(project)
		}
	}
	
	private func _delete(_ project: GitHubSource.Project) {
		_projects.removeAll { $0.id == project.id }
		GitHubSource.projects = _projects
		if _projects.isEmpty {
			dismiss()
			Storage.shared.deleteSource(for: source)
		} else {
			viewModel.sources[source]?.apps.removeAll { project.owns($0) }
		}
	}
}
