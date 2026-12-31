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
	var link: String { "https://github.com/\(name)" }
	var avatarURL: URL { URL(string: "\(link).png") ?? GitHubSource.iconURL }
}

// MARK: - Developers
/// A folder for each developer, with their projects inside.
struct GitHubFoldersView: View {
	@Environment(\.dismiss) private var dismiss
	
	let source: AltSource
	@ObservedObject var viewModel: SourcesViewModel
	
	@State private var _projects = GitHubSource.projects
	@State private var _isAdding = false
	@State private var _searchText = ""
	
	private var _developers: [GitHubDeveloper] {
		let shown = _projects.filter { _searchText.isEmpty || $0.id.localizedCaseInsensitiveContains(_searchText) }
		return Dictionary(grouping: shown) { $0.owner.lowercased() }
			.values
			.map { GitHubDeveloper(name: $0[0].owner, projects: $0) }
			.sorted { $0.id < $1.id }
	}
	
	// MARK: Body
	var body: some View {
		List {
			ForEach(_developers) { developer in
				NavigationLink {
					GitHubDeveloperView(developer: developer.name, source: source, viewModel: viewModel)
				} label: {
					FRIconCellView(
						title: developer.name,
						subtitle: developer.projects.count == 1
							? developer.projects[0].name
							: .localized("%@ projects", arguments: "\(developer.projects.count)"),
						iconUrl: developer.avatarURL,
						isCircle: true
					)
				}
				.swipeActions {
					_deleteButton(developer)
				}
				.contextMenu {
					Button(.localized("Open on GitHub"), systemImage: "safari") {
						UIApplication.open(developer.link)
					}
					Divider()
					_deleteButton(developer)
				}
			}
		}
		.navigationTitle(Text(verbatim: "GitHub"))
		.searchable(text: $_searchText, placement: .platform())
		.toolbar {
			NBToolbarButton(
				.localized("Add Projects"),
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
		.onAppear {
			_projects = GitHubSource.projects
			_closeIfEmpty()
		}
		.onReceive(viewModel.$sources) { _ in
			_projects = GitHubSource.projects
		}
	}
	
	private func _deleteButton(_ developer: GitHubDeveloper) -> some View {
		Button(.localized("Delete"), systemImage: "trash", role: .destructive) {
			// a search may be hiding some of them
			GitHubSource.projects.removeAll { $0.owner.lowercased() == developer.id }
			let removed = _projects.filter { $0.owner.lowercased() == developer.id }
			_projects = GitHubSource.projects
			viewModel.sources[source]?.apps.removeAll { app in removed.contains { $0.owns(app) } }
			_closeIfEmpty()
		}
	}
	
	private func _closeIfEmpty() {
		guard _projects.isEmpty else { return }
		dismiss()
		Storage.shared.deleteSource(for: source)
	}
}

// MARK: - One developer
/// The projects added from one developer.
struct GitHubDeveloperView: View {
	@Environment(\.dismiss) private var dismiss
	
	let developer: String
	let source: AltSource
	@ObservedObject var viewModel: SourcesViewModel
	
	@State private var _projects: [GitHubSource.Project] = []
	@State private var _isPicking = false
	
	// MARK: Body
	var body: some View {
		List {
			Section {
				ForEach(_projects) { project in
					_folder(project)
				}
			}
			Section {
				Button(.localized("Add More Projects"), systemImage: "plus") {
					_isPicking = true
				}
			}
		}
		.navigationTitle(Text(verbatim: developer))
		.refreshable {
			await SourceLink.refreshProjects(in: source)
		}
		.sheet(isPresented: $_isPicking) {
			GitHubPickerView(developer: developer) {}
		}
		.onAppear(perform: _load)
		.onReceive(viewModel.$sources) { _ in
			_load()
		}
	}
	
	private func _load() {
		_projects = GitHubSource.projects
			.filter { $0.owner.lowercased() == developer.lowercased() }
			.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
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
			GitHubSource.projects.removeAll { $0.id == project.id }
			viewModel.sources[source]?.apps.removeAll { project.owns($0) }
			_load()
			// the list of developers removes the source when this was the last one
			if _projects.isEmpty {
				dismiss()
			}
		}
	}
}
