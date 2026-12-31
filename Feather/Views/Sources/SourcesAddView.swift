//
//  SourcesAddView.swift
//  Feather
//
//  Created by samara on 1.05.2025.
//

import SwiftUI
import NimbleViews
import AltSourceKit

// MARK: - View
struct SourcesAddView: View {
	@Environment(\.dismiss) var dismiss

	@State private var _filteredRecommendedSourcesData: [(url: URL, data: ASRepository)] = []
	private func _refreshFilteredRecommendedSourcesData() {
		let filtered = recommendedSourcesData
			.filter { (url, data) in
				let id = data.id ?? url.absoluteString
				return !Storage.shared.sourceExists(id)
			}
			.sorted { lhs, rhs in
				let lhsName = lhs.data.name ?? ""
				let rhsName = rhs.data.name ?? ""
				return lhsName.localizedCaseInsensitiveCompare(rhsName) == .orderedAscending
			}
		_filteredRecommendedSourcesData = filtered
	}
	
	@State var recommendedSourcesData: [(url: URL, data: ASRepository)] = []
	let recommendedSources: [URL] = [
		"https://raw.githubusercontent.com/Aidoku/Aidoku/altstore/apps.json",
		"https://github.com/chachillie/Flycast-iOS/raw/main/flycast-ios.json",
		"https://xitrix.github.io/iTorrent/AltStore.json",
		"https://altstore.oatmealdome.me/",
		"https://raw.githubusercontent.com/LiveContainer/LiveContainer/refs/heads/main/apps.json",
		"https://pokemmo.com/altstore",
		"https://provenance-emu.com/apps.json",
		"https://community-apps.sidestore.io/sidecommunity.json",
		"https://alt.getutm.app",
		"https://raw.githubusercontent.com/paigely/Navic/refs/heads/master/app-repo.json",
		"https://stikdebug.xyz/index.json",
		"https://apps.manicemu.site/altstore",
		"https://alt.crystall1ne.dev"
	].compactMap { URL(string: $0) }
	
	@State private var _isImporting = false
	@State private var _sourceURL = ""
	@State private var _developer: GitHubDeveloper?
	
	// MARK: Body
	var body: some View {
		NBNavigationView(.localized("Add Source"), displayMode: .inline) {
			Form {
				NBSection(.localized("Source URL")) {
					TextField(.localized("Enter Source URL"), text: $_sourceURL)
						.keyboardType(.URL)
						.textInputAutocapitalization(.never)
				} footer: {
					Text(verbatim: .localized("Paste an AltStore source or a link to a GitHub project that offers an .ipa. Or type a developer's GitHub name to pick from their projects."))
					Text(LocalizedStringKey("[\(String.localized("Learn how to make your own source"))](https://faq.altstore.io/developers/make-a-source)"))
				}
				
				Section {
					Button(.localized("Import from Clipboard"), systemImage: "square.and.arrow.down") {
						_importFromClipboard()
					}
					.disabled(_isImporting)
					
					Button(.localized("Copy All Sources"), systemImage: "doc.on.doc") {
						let sources = Storage.shared.getSources()
						guard !sources.isEmpty else {
							UIAlertController.showAlertWithOk(
								title: .localized("Error"),
								message: .localized("No sources to export")
							)
							return
						}
						UIPasteboard.general.string = sources.flatMap { source -> [String] in
							source.identifier == GitHubSource.identifier
								? GitHubSource.projects.map(\.link)
								: source.sourceURL.map { [$0.absoluteString] } ?? []
						}.joined(separator: "\n")
						UIAlertController.showAlertWithOk(
							title: .localized("Success"),
							message: .localized("Sources copied to clipboard")
						) {
							dismiss()
						}
					}
				} footer: {
					Text(.localized("Supports importing from KravaSign/MapleSign and ESign."))
				}
				
				if !_filteredRecommendedSourcesData.isEmpty {
					NBSection(.localized("Featured")) {
						ForEach(_filteredRecommendedSourcesData, id: \.url) { (url, source) in
							HStack(spacing: 2) {
								FRIconCellView(
									title: source.name ?? .localized("Unknown"),
									subtitle: url.absoluteString,
									iconUrl: source.currentIconURL
								)
								Button {
									Storage.shared.addSource(url, repository: source) { _ in
										_refreshFilteredRecommendedSourcesData()
									}
								} label: {
									NBButton(.localized("Add"), systemImage: "arrow.down", style: .text)
								}
							}
						}
					}
				}
			}
			.toolbar {
				NBToolbarButton(role: .cancel)
				
				if !_isImporting {
					NBToolbarButton(
						.localized("Save"),
						style: .text,
						placement: .confirmationAction,
						isDisabled: _sourceURL.isEmpty
					) {
						if let name = GitHubSource.developer(from: _sourceURL) {
							_developer = GitHubDeveloper(name: name)
							return
						}
						_isImporting = true
						FR.handleSource(_sourceURL, failure: { _isImporting = false }) {
							dismiss()
						}
					}
				} else {
					ToolbarItem(placement: .confirmationAction) {
						ProgressView()
					}
				}
			}
			.sheet(item: $_developer) { developer in
				GitHubPickerView(developer: developer.name) {
					dismiss()
				}
			}
			.animation(.default, value: _filteredRecommendedSourcesData.map { $0.data.id ?? "" })
			.task {
				await _fetchRecommendedRepositories()
			}
		}
	}
	
	@MainActor
	private func _fetchRecommendedRepositories() async {
		recommendedSourcesData = await RepositoryFetcher.fetchAll(recommendedSources).map { (url: $0.key, data: $0.value) }
		_refreshFilteredRecommendedSourcesData()
	}
	
	private func _importFromClipboard() {
		let urls = UIPasteboard.general.string
			.map { ASDeobfuscator(with: $0).decode().compactMap { URL(string: $0) } } ?? []
		guard !urls.isEmpty else {
			UIAlertController.showAlertWithOk(
				title: .localized("Nothing to Import"),
				message: .localized("Copy a list of sources first, then come back and tap Import.")
			)
			return
		}
		
		_isImporting = true
		Task { @MainActor in
			// github.com/someone/something is a project, anything longer leads to a file
			let project: (URL) -> GitHubSource.Project? = { url in
				url.pathComponents.count == 3 ? GitHubSource.project(from: url.absoluteString) : nil
			}
			let projects = Array(Set(urls.compactMap(project)))
			if !projects.isEmpty {
				_ = try? await SourceLink.add(projects, onCheck: { _ in })
			}
			let added = projects.filter { project in GitHubSource.projects.contains { $0.id == project.id } }.count
			
			let links = Set(urls.filter { project($0) == nil })
			let found = await RepositoryFetcher.fetchAll(Array(links))
			_isImporting = false
			guard !found.isEmpty || added > 0 else {
				UIAlertController.showAlertWithOk(
					title: .localized("Couldn't Import"),
					message: .localized("None of those sources could be loaded. Check the links and your internet connection.")
				)
				return
			}
			Storage.shared.addSources(repos: found) { _ in }
			let missing = links.count - found.count + projects.count - added
			guard missing > 0 else {
				dismiss()
				return
			}
			UIAlertController.showAlertWithOk(
				title: .localized("Some Sources Were Left Out"),
				message: .localized("%@ of them couldn't be loaded. The rest were added.", arguments: "\(missing)")
			) {
				dismiss()
			}
		}
	}
}
