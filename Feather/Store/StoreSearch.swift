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
	/// Stores that didn't answer, and why
	@Published private(set) var missing: [String] = []
	@Published private(set) var missingReason: String?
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
		missing = []
		missingReason = nil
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
		missing = []
		missingReason = nil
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
				let answer = try await Self._find(wanted, in: region)
				guard !Task.isCancelled, let self else { return }
				self.results = answer.results
				self.missing = answer.missing
				self.missingReason = answer.problem
				self.isSearching = false
				if answer.missing.isEmpty { self._kept[key] = answer.results }
			} catch {
				guard !Task.isCancelled, let self else { return }
				self.problem = error.localizedDescription
				self.isSearching = false
			}
		}
	}
	
	private struct Answer: Sendable {
		var results: [StoreResult]
		/// Stores that didn't answer
		var missing: [String]
		var problem: String?
	}
	
	nonisolated private static func _find(_ term: String, in region: String) async throws -> Answer {
		let home = StoreRegion.home
		let regions = region == StoreRegion.all ? StoreRegion.major : [region]
		let words = _words(term)
		
		var answer = try await _ask(term, regions: regions, home: home)
		// Apple can miss an app when every word of a long name is there, so this tries
		// again with the start of it
		if words.count > 2, !answer.results.contains(where: { _score($0.app, words) < _partMatch }) {
			let start = words.prefix(2).joined(separator: " ")
			if let more = try? await _ask(start, regions: regions.filter { !answer.missing.contains($0) }, home: home) {
				let known = Set(answer.results.map(\.id))
				answer.results += more.results.filter { !known.contains($0.id) }
			}
		}
		
		// Apple mixes in popular apps that have nothing to do with the search
		let scored = answer.results.enumerated().map { (result: $0.element, rank: $0.offset, score: _score($0.element.app, words)) }
		let hasMatch = scored.contains { $0.score < _partMatch }
		answer.results = scored
			.filter { !hasMatch || $0.score < _noMatch }
			.sorted { ($0.score, $0.rank) < ($1.score, $1.rank) }
			.prefix(50)
			.map { $0.result }
		
		// not showing up in a search doesn't mean a store doesn't have it
		let unsure = answer.results.filter { $0.home == .unknown }.map(\.id)
		if !unsure.isEmpty {
			if let atHome = try? await StoreService.lookup(ids: unsure, in: home) {
				let known = Dictionary(atHome.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
				for index in answer.results.indices where answer.results[index].home == .unknown {
					if let app = known[answer.results[index].id] {
						answer.results[index].app = app
						answer.results[index].home = .yes
						if !answer.results[index].regions.contains(home) {
							answer.results[index].regions.insert(home, at: 0)
						}
					} else {
						answer.results[index].home = .no
					}
				}
			} else if !answer.missing.contains(home) {
				answer.missing.append(home)
			}
		}
		return answer
	}
	
	// MARK: Asking
	
	/// Three stores at a time, because Apple turns away a burst of requests.
	nonisolated private static func _ask(_ term: String, regions: [String], home: String) async throws -> Answer {
		var answers: [String: Result<[StoreApp], Error>] = [:]
		for start in stride(from: 0, to: regions.count, by: 3) {
			try Task.checkCancellation()
			let some = Array(regions[start..<min(start + 3, regions.count)])
			await withTaskGroup(of: (String, Result<[StoreApp], Error>).self) { group in
				for code in some {
					group.addTask { (code, await _try(term, in: code)) }
				}
				for await (code, answer) in group { answers[code] = answer }
			}
		}
		
		var missing: [String] = []
		var failure: Error?
		var found: [Int: (result: StoreResult, rank: Int, order: Int)] = [:]
		for (order, code) in regions.enumerated() {
			switch answers[code] {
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
				missing.append(code)
				failure = failure ?? error
			case nil:
				missing.append(code)
			}
		}
		// some of the stores are better than none
		if found.isEmpty, let failure { throw failure }
		let results = found.values
			.sorted { ($0.rank, $0.order, $0.result.id) < ($1.rank, $1.order, $1.result.id) }
			.map { $0.result }
		return Answer(results: results, missing: missing, problem: failure?.localizedDescription)
	}
	
	/// Once more after a moment, and a longer one if Apple asked to slow down.
	nonisolated private static func _try(_ term: String, in region: String) async -> Result<[StoreApp], Error> {
		do {
			return .success(try await StoreService.search(term, in: region))
		} catch {
			var wait: UInt64 = 1_000_000_000
			if case StoreService.Failure.busy = error { wait = 4_000_000_000 }
			do {
				try await Task.sleep(nanoseconds: wait)
				return .success(try await StoreService.search(term, in: region))
			} catch {
				return .failure(error)
			}
		}
	}
	
	// MARK: Ranking
	
	private nonisolated static let _partMatch = 10
	private nonisolated static let _noMatch = 100
	
	nonisolated private static func _words(_ text: String) -> [String] {
		text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
			.components(separatedBy: CharacterSet.alphanumerics.inverted)
			.filter { !$0.isEmpty }
	}
	
	/// How well an app's name fits what was typed. Lower is better.
	nonisolated private static func _score(_ app: StoreApp, _ words: [String]) -> Int {
		guard !words.isEmpty else { return 0 }
		let name = _words(app.name)
		let wanted = words.joined(separator: " ")
		let whole = name.joined(separator: " ")
		if whole == wanted { return 0 }
		if whole.hasPrefix(wanted) { return 1 }
		if whole.contains(wanted) { return 2 }
		let others = name + _words(app.developer) + _words(app.seller)
		let missing = Set(words).filter { word in !others.contains { $0.hasPrefix(word) } }.count
		if missing == 0 { return 3 }
		return missing == Set(words).count ? _noMatch : _partMatch + missing
	}
}
