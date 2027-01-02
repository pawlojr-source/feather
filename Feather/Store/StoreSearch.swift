//
//  StoreSearch.swift
//  Kwill
//

import Foundation

/// Searches one country's App Store, or several at once.
@MainActor
final class StoreSearch: ObservableObject {
	@Published private(set) var results: [StoreResult] = []
	@Published private(set) var isSearching = false
	@Published private(set) var problem: String?
	/// What the results are for
	@Published private(set) var term: String?
	
	private var _task: Task<Void, Never>?
	/// Going back and forth between regions shouldn't use up Apple's limit
	private var _kept: [String: [StoreResult]] = [:]
	
	func clear() {
		_task?.cancel()
		results = []
		term = nil
		problem = nil
		isSearching = false
	}
	
	func search(_ text: String, in region: String) {
		let wanted = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !wanted.isEmpty else {
			clear()
			return
		}
		_task?.cancel()
		term = wanted
		problem = nil
		let key = "\(region)|\(wanted.lowercased())"
		if let kept = _kept[key] {
			results = kept
			isSearching = false
			return
		}
		results = []
		isSearching = true
		_task = Task { [weak self] in
			do {
				let (found, isComplete) = try await Self._find(wanted, in: region)
				guard !Task.isCancelled, let self else { return }
				self.results = found
				self.isSearching = false
				if isComplete { self._kept[key] = found }
			} catch {
				guard !Task.isCancelled, let self else { return }
				self.problem = error.localizedDescription
				self.isSearching = false
			}
		}
	}
	
	nonisolated private static func _find(_ term: String, in region: String) async throws -> (results: [StoreResult], isComplete: Bool) {
		let home = StoreRegion.home
		let regions = region == StoreRegion.all ? StoreRegion.major : [region]
		
		let answers = await withTaskGroup(
			of: (Int, Result<[StoreApp], Error>).self,
			returning: [Int: Result<[StoreApp], Error>].self
		) { group in
			for (index, code) in regions.enumerated() {
				group.addTask {
					do {
						return (index, .success(try await StoreService.search(term, in: code)))
					} catch {
						return (index, .failure(error))
					}
				}
			}
			var all: [Int: Result<[StoreApp], Error>] = [:]
			for await (index, answer) in group { all[index] = answer }
			return all
		}
		
		var isComplete = true
		var failure: Error?
		var found: [Int: (result: StoreResult, rank: Int, order: Int)] = [:]
		for (order, code) in regions.enumerated() {
			switch answers[order] {
			case .success(let apps):
				for (rank, app) in apps.enumerated() {
					if var known = found[app.id] {
						known.result.regions.append(code)
						known.rank = min(known.rank, rank)
						found[app.id] = known
					} else {
						let result = StoreResult(app: app, regions: [code], home: code == home ? .yes : .unknown)
						found[app.id] = (result, rank, order)
					}
				}
			case .failure(let error):
				isComplete = false
				failure = failure ?? error
			case nil:
				isComplete = false
			}
		}
		// some of the stores are better than none
		if found.isEmpty, let failure { throw failure }
		
		// the best matches first, whichever store they're from
		var results = found.values
			.sorted { ($0.rank, $0.order, $0.result.id) < ($1.rank, $1.order, $1.result.id) }
			.map { $0.result }
		
		// not showing up in a search doesn't mean a store doesn't have it
		let unsure = results.filter { $0.home == .unknown }.map(\.id)
		if !unsure.isEmpty {
			if let atHome = try? await StoreService.lookup(ids: unsure, in: home) {
				let known = Dictionary(atHome.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
				for index in results.indices where results[index].home == .unknown {
					if let app = known[results[index].id] {
						results[index].app = app
						results[index].home = .yes
						if !results[index].regions.contains(home) { results[index].regions.insert(home, at: 0) }
					} else {
						results[index].home = .no
					}
				}
			} else {
				isComplete = false
			}
		}
		return (results, isComplete)
	}
}
