//
//  SourcesViewModel.swift
//  Feather
//
//  Created by samara on 30.04.2025.
//

import AltSourceKit
import Foundation
import SwiftUI

// MARK: - Class
@MainActor
final class SourcesViewModel: ObservableObject {
	static let shared = SourcesViewModel()
	
	@Published private(set) var isFinished = true
	@Published var sources: [AltSource: ASRepository] = [:]
	
	/// Asked for while another round was going, such as when a source was just added
	private var _next: (sources: [AltSource], refresh: Bool)?
	
	func fetchSources(_ sources: FetchedResults<AltSource>, refresh: Bool = false) async {
		let wanted = Array(sources)
		guard isFinished else {
			_next = (wanted, refresh || _next?.refresh == true)
			return
		}
		// nothing new to load
		if !refresh, wanted.allSatisfy({ self.sources[$0] != nil }) { return }
		
		isFinished = false
		await _fetch(wanted, refresh: refresh)
		while let next = _next {
			_next = nil
			await _fetch(next.sources, refresh: next.refresh)
		}
		isFinished = true
	}
	
	/// Stops following GitHub projects. Whoever shows the source removes it once none are left.
	func removeProjects(_ projects: [GitHubSource.Project], from source: AltSource) {
		let ids = Set(projects.map(\.id))
		GitHubSource.projects.removeAll { ids.contains($0.id) }
		PinnedSources.forgetDevelopers(besides: GitHubSource.projects)
		sources[source]?.apps.removeAll { app in projects.contains { $0.owns(app) } }
	}
	
	private func _fetch(_ wanted: [AltSource], refresh: Bool, batchSize: Int = 4) async {
		// what's already here stays until something newer arrives, so a refresh with no
		// internet doesn't empty the list
		let current = Set(wanted)
		sources = sources.filter { current.contains($0.key) }
		
		let missing = wanted
			.filter { refresh || sources[$0] == nil }
			.compactMap { source in source.sourceURL.map { (source: source, url: $0) } }
		
		for start in stride(from: 0, to: missing.count, by: batchSize) {
			let batch = missing[start..<min(start + batchSize, missing.count)]
			let found = await RepositoryFetcher.fetchAll(batch.map { $0.url })
			for item in batch where !item.source.isDeleted {
				if let repository = found[item.url] {
					sources[item.source] = repository
				}
			}
		}
	}
}
