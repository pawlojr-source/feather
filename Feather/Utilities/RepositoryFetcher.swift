//
//  RepositoryFetcher.swift
//  Kwill
//

import AltSourceKit
import Foundation
import NimbleJSON
import OSLog

/// Downloads the app lists behind sources.
enum RepositoryFetcher {
	private static let _service = NBFetchService()
	
	/// The app list at a link, or nil when it can't be reached or read.
	static func fetch(_ url: URL) async -> ASRepository? {
		await withCheckedContinuation { continuation in
			_service.fetch(from: url) { (result: Result<ASRepository, Error>) in
				switch result {
				case .success(let repository):
					continuation.resume(returning: repository)
				case .failure(let error):
					Logger.misc.error("Couldn't load \(url): \(error.localizedDescription)")
					continuation.resume(returning: nil)
				}
			}
		}
	}
	
	/// Several at once. The ones that fail are left out.
	static func fetchAll(_ urls: [URL]) async -> [URL: ASRepository] {
		await withTaskGroup(of: (URL, ASRepository?).self, returning: [URL: ASRepository].self) { group in
			for url in Set(urls) {
				group.addTask { (url, await RepositoryFetcher.fetch(url)) }
			}
			var found: [URL: ASRepository] = [:]
			for await (url, repository) in group {
				if let repository {
					found[url] = repository
				}
			}
			return found
		}
	}
}
