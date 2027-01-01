//
//  SourceAppsView.swift
//  Feather
//
//  Created by samara on 1.05.2025.
//

import SwiftUI
import AltSourceKit
import NimbleViews
import UIKit

// MARK: - Extension: View (Enil)
extension SourceAppsView {
	enum SortOption: String, CaseIterable {
		case `default` = "default"
		case name
		case date
		
		var displayName: String {
			switch self {
			case .default:  .localized("Default")
			case .name: 	.localized("Name")
			case .date: 	.localized("Date")
			}
		}
	}
}

// MARK: - View
struct SourceAppsView: View {
	@Environment(\.dismiss) private var dismiss
	
	@AppStorage("Feather.sortOptionRawValue") private var _sortOptionRawValue: String = SortOption.default.rawValue
	@AppStorage("Feather.sortAscending") private var _sortAscending: Bool = true
	
	@State private var _sortOption: SortOption = .default
	@State private var _selectedRoute: SourceAppRoute?
	
	@State var isLoading = true
	@State var hasLoadedOnce = false
	@State private var _searchText = ""
	@State private var _isSearching = false

	private var _navigationTitle: String {
		if let developer {
			developer
		} else if object.count == 1 {
			object[0].name ?? .localized("Unknown")
		} else {
			.localized("%lld Sources", arguments: object.count)
		}
	}
	
	var object: [AltSource]
	@ObservedObject var viewModel: SourcesViewModel
	/// Shows only the apps of this developer on GitHub
	var developer: String? = nil
	@State private var _sourceContexts: [SourceRepositoryContext]?
	
	// only for a developer's apps
	@State private var _projects: [GitHubSource.Project] = []
	/// Projects that are followed but came back without an app
	@State private var _missing: [GitHubSource.Project] = []
	@State private var _isEditing = false
	@State private var _selected: Set<String> = []
	@State private var _isAddingProjects = false
	
	private var _emptyMessage: String {
		if developer != nil {
			return .localized("GitHub couldn't be checked for this developer. Go back and pull down to try again.")
		}
		return object.count == 1
			? .localized("This source couldn't be loaded. Check your internet connection, then go back and pull down to try again.")
			: .localized("Your sources couldn't be loaded. Check your internet connection, then go back and pull down to try again.")
	}
	
	// MARK: Body
	var body: some View {
		ZStack {
			if
				let _sourceContexts,
				!_sourceContexts.isEmpty
			{
				_list(_sourceContexts)
			} else if !isLoading {
				Text(verbatim: _emptyMessage)
					.multilineTextAlignment(.center)
					.foregroundColor(.secondary)
					.padding(40)
			} else {
				ProgressView()
			}
		}
		.safeAreaInset(edge: .top, spacing: 0) {
			if !_missing.isEmpty, !_isEditing {
				_missingNote
			}
		}
		.navigationTitle(_navigationTitle)
		.navigationBarTitleDisplayMode(.inline)
		.toolbarTitleMenu {
			if
				let _sourceContexts,
				_sourceContexts.count == 1
			{
				if let url = _sourceContexts[0].repository.website {
					Button(.localized("Visit Website"), systemImage: "globe") {
						UIApplication.open(url)
					}
				}
				
				if let url = _sourceContexts[0].repository.patreonURL {
					Button(.localized("Visit Patreon"), systemImage: "dollarsign.circle") {
						UIApplication.open(url)
					}
				}
			}
			
			Divider()
			
			Button(.localized("Copy"), systemImage: "doc.on.doc") {
				guard !object.isEmpty else {
					UIAlertController.showAlertWithOk(
						title: .localized("Error"),
						message: .localized("No sources to copy")
					)
					return
				}
				let links = developer == nil ? object.compactMap { $0.sourceURL?.absoluteString } : _projects.map(\.link)
				UIPasteboard.general.string = links.joined(separator: "\n")
				UIAlertController.showAlertWithOk(
					title: .localized("Success"),
					message: .localized("Sources copied to clipboard")
				)
			}
		}
		.toolbar { _toolbarContent }
		.sheet(isPresented: $_isAddingProjects) {
			if let developer {
				GitHubPickerView(developer: developer) {}
			}
		}
		.onChange(of: _isEditing) { _ in
			_selected = []
		}
		// so nothing gets deleted that can't be seen
		.onChange(of: _searchText) { _ in
			_selected = []
		}
		.onReceive(viewModel.$sources.dropFirst()) { _ in
			// projects are added and removed without loading the other sources again
			if developer != nil {
				_load()
			}
		}
		.onAppear {
			if !hasLoadedOnce, viewModel.isFinished {
				_load()
				hasLoadedOnce = true
			}
			_sortOption = SortOption(rawValue: _sortOptionRawValue) ?? .default
		}
		.onChange(of: viewModel.isFinished) { isFinished in
			guard isFinished else { return }
			_load()
		}
		.onChange(of: _sortOption) { newValue in
			_sortOptionRawValue = newValue.rawValue
		}
		.navigationDestinationIfAvailable(item: $_selectedRoute) { route in
			SourceAppsDetailView(
				sourceURL: route.sourceURL,
				source: route.source,
				app: route.app
			)
		}
	}
	
	@ToolbarContentBuilder
	private var _toolbarContent: some ToolbarContent {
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
				_delete(_selected, asksFirst: true)
			}
		} else {
			SearchButton(isSearching: $_isSearching)
			if developer != nil {
				NBToolbarButton(
					.localized("Add Projects"),
					systemImage: "plus",
					style: .icon,
					placement: .topBarTrailing
				) {
					_isAddingProjects = true
				}
			}
			NBToolbarMenu(
				.localized("Sort"),
				systemImage: "line.3.horizontal.decrease",
				style: .icon,
				placement: .topBarTrailing
			) {
				_sortActions()
			}
		}
		if developer != nil, !_isSearching, _sourceContexts?.isEmpty == false {
			ToolbarItem(placement: .topBarTrailing) {
				EditToggle(isEditing: $_isEditing)
			}
		}
	}
	
	private var _onDelete: ((ASRepository.App) -> Void)? {
		guard developer != nil else { return nil }
		return { app in _delete([app.id ?? ""], asksFirst: false) }
	}
	
	private func _list(_ contexts: [SourceRepositoryContext]) -> some View {
		SourceAppsTableRepresentableView(
			sourceContexts: contexts,
			searchText: $_searchText,
			sortOption: $_sortOption,
			sortAscending: $_sortAscending,
			isEditing: _isEditing,
			onSelect: { _selectedRoute = $0 },
			onPick: { app, isPicked in
				if isPicked {
					_selected.insert(app.id ?? "")
				} else {
					_selected.remove(app.id ?? "")
				}
			},
			onDelete: _onDelete
		)
		.ignoresSafeArea()
	}
	
	private func _load() {
		isLoading = true
		
		Task {
			let projects = GitHubSource.projects.filter { $0.owner.lowercased() == developer?.lowercased() }
			_projects = projects
			let loadedSources = object.compactMap { source -> SourceRepositoryContext? in
				guard var repository = viewModel.sources[source] else { return nil }
				if developer != nil {
					repository.apps.removeAll { app in !projects.contains { $0.owns(app) } }
					guard !repository.apps.isEmpty else { return nil }
					repository.apps.sort { $0.currentName.localizedStandardCompare($1.currentName) == .orderedAscending }
				}
				return SourceRepositoryContext(sourceURL: source.sourceURL, repository: repository)
			}
			if developer != nil, let source = object.first, let apps = viewModel.sources[source]?.apps {
				_missing = projects.filter { project in !apps.contains { project.owns($0) } }
			}
			// the list forgets what was picked when it changes
			if _sourceContexts != loadedSources {
				_selected = []
			}
			_sourceContexts = loadedSources
			withAnimation(.easeIn(duration: 0.2)) {
				isLoading = false
			}
		}
	}
	
	// MARK: GitHub
	
	/// Without this, a project that can't be checked would be gone with no word about it,
	/// and there'd be no way to remove it.
	private var _missingNote: some View {
		Menu {
			ForEach(_missing) { project in
				Menu(project.name) {
					Button(.localized("Open on GitHub"), systemImage: "safari") {
						UIApplication.open(project.link)
					}
					Button(.localized("Delete"), systemImage: "trash", role: .destructive) {
						_remove([project])
					}
				}
			}
		} label: {
			HStack(spacing: 8) {
				Image(systemName: "exclamationmark.triangle.fill")
					.foregroundColor(.orange)
				Text(verbatim: _missing.count == 1
					? .localized("Couldn't check %@", arguments: _missing[0].name)
					: .localized("Couldn't check %@ sources", arguments: "\(_missing.count)"))
					.lineLimit(1)
				Spacer(minLength: 0)
				Image(systemName: "chevron.down")
					.foregroundColor(.secondary)
			}
			.font(.footnote)
			.foregroundColor(.primary)
			.padding(12)
			.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
			.padding(.horizontal)
			.padding(.vertical, 6)
		}
	}
	
	/// Kwill follows projects, so deleting an app takes the others from its project along.
	private func _delete(_ ids: Set<String>, asksFirst: Bool) {
		guard let source = object.first else { return }
		let apps = viewModel.sources[source]?.apps ?? []
		let projects = _projects.filter { project in
			apps.contains { ids.contains($0.id ?? "") && project.owns($0) }
		}
		guard !projects.isEmpty else { return }
		
		let others = apps.filter { app in
			!ids.contains(app.id ?? "") && projects.contains { $0.owns(app) }
		}.count
		guard asksFirst || others > 0 else {
			_remove(projects)
			return
		}
		
		var message = String.localized("Apps you've already imported stay in your Library, but won't get updates from here.")
		if others > 0 {
			let note = others == 1
				? String.localized("This also removes 1 other app that comes from the same project.")
				: String.localized("This also removes %@ other apps that come from the same projects.", arguments: "\(others)")
			message = note + " " + message
		}
		UIAlertController.confirmDelete(
			title: ids.count == 1 ? .localized("Delete This App?") : .localized("Delete %@ Apps?", arguments: "\(ids.count)"),
			message: message
		) {
			_remove(projects)
		}
	}
	
	private func _remove(_ projects: [GitHubSource.Project]) {
		guard let source = object.first, let developer else { return }
		_isEditing = false
		viewModel.removeProjects(projects, from: source)
		// the list of developers removes the source when this was the last one
		if !GitHubSource.projects.contains(where: { $0.owner.lowercased() == developer.lowercased() }) {
			dismiss()
		}
	}
	
	struct SourceRepositoryContext: Equatable {
		let sourceURL: URL?
		let repository: ASRepository
		
		static func == (lhs: SourceRepositoryContext, rhs: SourceRepositoryContext) -> Bool {
			lhs.sourceURL == rhs.sourceURL &&
			lhs.repository.id == rhs.repository.id &&
			lhs.repository.name == rhs.repository.name &&
			lhs.repository.apps.map { "\($0.currentUniqueId)|\($0.currentVersion ?? "")" } ==
			rhs.repository.apps.map { "\($0.currentUniqueId)|\($0.currentVersion ?? "")" }
		}
	}
	
	struct SourceAppRoute: Identifiable, Hashable {
		let sourceURL: URL?
		let source: ASRepository
		let app: ASRepository.App
		let id: String = UUID().uuidString
	}
}

// MARK: - Extension: View (Sort)
extension SourceAppsView {
	@ViewBuilder
	private func _sortActions() -> some View {
		Section(.localized("Filter by")) {
			ForEach(SortOption.allCases, id: \.displayName) { opt in
				_sortButton(for: opt)
			}
		}
	}
	
	private func _sortButton(for option: SortOption) -> some View {
		Button {
			if _sortOption == option {
				_sortAscending.toggle()
			} else {
				_sortOption = option
				_sortAscending = true
			}
		} label: {
			HStack {
				Text(option.displayName)
				Spacer()
				if _sortOption == option {
					Image(systemName: _sortAscending ? "chevron.up" : "chevron.down")
				}
			}
		}
	}
}

import SwiftUI

extension View {
	@ViewBuilder
	func navigationDestinationIfAvailable<Item: Identifiable & Hashable, Destination: View>(
		item: Binding<Item?>,
		@ViewBuilder destination: @escaping (Item) -> Destination
	) -> some View {
		if #available(iOS 17, *) {
			self.navigationDestination(item: item, destination: destination)
		} else {
			self
		}
	}
}
