//
//  GitHubSource.swift
//  Kwill
//

import AltSourceKit
import Foundation
import NimbleJSON
import UIKit

/// Turns GitHub projects into one source, by writing an app list from their releases.
actor GitHubSource {
	static let shared = GitHubSource()
	
	static let identifier = "quill.github"
	static let scheme = "quill-github"
	static let url = URL(string: "\(scheme)://projects")!
	
	struct Project: Codable, Hashable, Identifiable {
		let owner: String
		let name: String
		/// The file to use when a release has several
		var asset: String?
		
		var id: String { "\(owner)/\(name)".lowercased() }
		var link: String { "https://github.com/\(owner)/\(name)" }
	}
	
	enum Failure: LocalizedError {
		case notFound
		case limited
		case noApp
		case unreachable(Int)
		
		var errorDescription: String? {
			switch self {
			case .notFound: .localized("GitHub has no public project at that link.")
			case .limited: .localized("GitHub allows about 60 checks an hour. Try again later.")
			case .noApp: .localized("That project doesn't have an .ipa.")
			case .unreachable(let code): .localized("GitHub answered with error %@.", arguments: "\(code)")
			}
		}
	}
	
	// MARK: Projects
	
	private static let _key = "Quill.githubProjects"
	
	static var projects: [Project] {
		get {
			UserDefaults.standard.data(forKey: _key)
				.flatMap { try? JSONDecoder().decode([Project].self, from: $0) } ?? []
		}
		set {
			UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: _key)
		}
	}
	
	/// Reads the project out of any link to it
	static func project(from link: String) -> Project? {
		guard
			let url = URL(string: link),
			let host = url.host?.lowercased(), host == "github.com" || host == "www.github.com"
		else {
			return nil
		}
		let parts = url.pathComponents.filter { $0 != "/" }
		guard parts.count >= 2 else { return nil }
		let name = parts[1].hasSuffix(".git") ? String(parts[1].dropLast(4)) : parts[1]
		return Project(owner: parts[0], name: name)
	}
	
	// MARK: App list
	
	private var _cache: [String: (date: Date, app: [String: Any])] = [:]
	
	func invalidateCache() {
		_cache.removeAll()
	}
	
	func appList() async throws -> Data {
		var apps: [[String: Any]] = []
		var failure: Error = Failure.noApp
		
		for project in Self.projects {
			if let kept = _cache[project.id], kept.date.timeIntervalSinceNow > -600 {
				apps.append(kept.app)
				continue
			}
			do {
				let app = try await _app(for: project)
				_cache[project.id] = (Date(), app)
				apps.append(app)
			} catch {
				failure = error
				// an older answer beats the app going missing
				if let kept = _cache[project.id] {
					apps.append(kept.app)
				}
			}
		}
		guard !apps.isEmpty else { throw failure }
		
		return try JSONSerialization.data(withJSONObject: [
			"name": "GitHub",
			"identifier": Self.identifier,
			"iconURL": "https://github.githubassets.com/images/modules/logos_page/GitHub-Mark.png",
			"apps": apps
		] as [String: Any])
	}
	
	/// The files to choose from in the newest release that has any
	func choices(for project: Project) async throws -> [String] {
		let releases = try await _releases(of: project)
		for release in releases {
			let names = Self._files(in: release).compactMap { $0["name"] as? String }
			if !names.isEmpty { return names }
		}
		// throws if there's nothing in the project's files either
		_ = try await _app(for: project)
		return []
	}
	
	func latestDownload(for project: Project) async throws -> URL {
		let app = try await _app(for: project)
		guard
			let link = (app["versions"] as? [[String: Any]])?.first?["downloadURL"] as? String,
			let url = URL(string: link)
		else {
			throw Failure.noApp
		}
		return url
	}
	
	private func _app(for project: Project) async throws -> [String: Any] {
		var versions = try await _releases(of: project).compactMap { release -> [String: Any]? in
			let files = Self._files(in: release)
			let wanted = project.asset.map(Self._letters)
			guard
				let file = files.first(where: { Self._letters($0["name"] as? String ?? "") == wanted }) ?? files.first,
				let link = file["browser_download_url"] as? String,
				let tag = release["tag_name"] as? String
			else {
				return nil
			}
			return [
				"version": tag.first?.lowercased() == "v" && tag.count > 1 ? String(tag.dropFirst()) : tag,
				"date": String((release["published_at"] as? String ?? "2000-01-01").prefix(10)),
				"localizedDescription": release["body"] as? String ?? "",
				"downloadURL": link,
				"size": file["size"] as? Int ?? 0
			]
		}
		if versions.isEmpty {
			versions = [try await _fileInProject(project)]
		}
		
		return [
			"name": project.name,
			"bundleIdentifier": "github.\(project.id.replacingOccurrences(of: "/", with: "."))",
			"developerName": project.owner,
			"subtitle": "\(project.owner)/\(project.name)",
			"localizedDescription": project.link,
			"iconURL": "https://github.com/\(project.owner).png",
			"versions": versions
		]
	}
	
	/// Newest first. Test releases only count if there's nothing else.
	private func _releases(of project: Project) async throws -> [[String: Any]] {
		let all = (try await _get("repos/\(project.owner)/\(project.name)/releases?per_page=15") as? [[String: Any]] ?? [])
			.filter { $0["draft"] as? Bool != true && !Self._files(in: $0).isEmpty }
		let finished = all.filter { $0["prerelease"] as? Bool != true }
		return finished.isEmpty ? all : finished
	}
	
	private func _fileInProject(_ project: Project) async throws -> [String: Any] {
		let path = "repos/\(project.owner)/\(project.name)"
		guard
			let details = try await _get(path) as? [String: Any],
			let branch = details["default_branch"] as? String,
			let tree = try await _get("\(path)/git/trees/\(branch)?recursive=1") as? [String: Any],
			let file = (tree["tree"] as? [[String: Any]])?.first(where: { Self._isApp($0["path"] as? String) }),
			let filePath = (file["path"] as? String)?.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
		else {
			throw Failure.noApp
		}
		return [
			"version": String((file["sha"] as? String ?? "1").prefix(7)),
			"date": String((details["pushed_at"] as? String ?? "2000-01-01").prefix(10)),
			"localizedDescription": "",
			"downloadURL": "https://raw.githubusercontent.com/\(project.owner)/\(project.name)/\(branch)/\(filePath)",
			"size": file["size"] as? Int ?? 0
		]
	}
	
	private func _get(_ path: String) async throws -> Any {
		guard let url = URL(string: "https://api.github.com/\(path)") else { throw Failure.notFound }
		var request = URLRequest(url: url)
		request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
		let (data, response) = try await URLSession.shared.data(for: request)
		switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
		case 200..<300: return try JSONSerialization.jsonObject(with: data)
		case 404, 451: throw Failure.notFound
		case 403, 429: throw Failure.limited
		case let code: throw Failure.unreachable(code)
		}
	}
	
	private static func _files(in release: [String: Any]) -> [[String: Any]] {
		(release["assets"] as? [[String: Any]] ?? []).filter { _isApp($0["name"] as? String) }
	}
	
	private static func _isApp(_ name: String?) -> Bool {
		guard let name = name?.lowercased(), name.hasSuffix(".ipa") || name.hasSuffix(".tipa") else { return false }
		return !["tvos", "macos", "watchos", "visionos", "simulator"].contains { name.contains($0) }
	}
	
	/// The name without its version numbers, to find the same file in the next release
	private static func _letters(_ name: String) -> String {
		name.lowercased().filter(\.isLetter)
	}
}

// MARK: - Loading
/// Answers requests for the GitHub source, so everything else can treat it like any other.
final class GitHubSourceProtocol: URLProtocol {
	override class func canInit(with request: URLRequest) -> Bool {
		request.url?.scheme == GitHubSource.scheme
	}
	
	override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
	
	override func startLoading() {
		Task {
			do {
				let data = try await GitHubSource.shared.appList()
				let response = URLResponse(
					url: GitHubSource.url,
					mimeType: "application/json",
					expectedContentLength: data.count,
					textEncodingName: "utf-8"
				)
				client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
				client?.urlProtocol(self, didLoad: data)
				client?.urlProtocolDidFinishLoading(self)
			} catch {
				client?.urlProtocol(self, didFailWithError: error)
			}
		}
	}
	
	override func stopLoading() {}
}

// MARK: - Adding
/// Works out what a pasted link is and adds it.
@MainActor
enum SourceLink {
	static func normalized(_ text: String) -> String {
		var link = text.trimmingCharacters(in: .whitespacesAndNewlines)
		if !link.contains("://") {
			link = "https://\(link)"
		}
		// a page showing a list file, rather than the file
		if link.contains("://github.com/"), link.contains("/blob/"), link.lowercased().hasSuffix(".json") {
			link = link.replacingOccurrences(of: "/blob/", with: "/raw/")
		}
		return link
	}
	
	static func add(_ text: String) async throws {
		let link = normalized(text)
		if !link.lowercased().hasSuffix(".json"), let project = GitHubSource.project(from: link) {
			try await _add(project)
			return
		}
		
		guard let url = URL(string: link) else { throw NBFetchService.NBFetchServiceError.invalidURL }
		var links = [url]
		if url.pathExtension.isEmpty {
			links += ["apps.json", "repo.json", "altstore.json", "app-repo.json", "source.json"].map {
				url.appendingPathComponent($0)
			}
		}
		
		for candidate in links {
			guard let repository = try? await _fetch(candidate) else { continue }
			let id = repository.id ?? candidate.absoluteString
			guard !Storage.shared.sourceExists(id) else { throw Failure.duplicate }
			Storage.shared.addSource(candidate, repository: repository, id: id) { _ in }
			return
		}
		throw Failure.noList
	}
	
	enum Failure: LocalizedError {
		case noList
		case duplicate
		
		var errorDescription: String? {
			switch self {
			case .noList: .localized("There's no app list at that link.")
			case .duplicate: .localized("Repository already added.")
			}
		}
	}
	
	private static func _add(_ found: GitHubSource.Project) async throws {
		guard !GitHubSource.projects.contains(where: { $0.id == found.id }) else { throw Failure.duplicate }
		
		var project = found
		let files = try await GitHubSource.shared.choices(for: project)
		if files.count > 1 {
			guard let file = await _choose(from: files) else { throw CancellationError() }
			project.asset = file
		}
		GitHubSource.projects.append(project)
		
		do {
			let repository = try await _fetch(GitHubSource.url)
			if let source = Storage.shared.getSources().first(where: { $0.identifier == GitHubSource.identifier }) {
				SourcesViewModel.shared.sources[source] = repository
			} else {
				Storage.shared.addSource(GitHubSource.url, repository: repository, id: GitHubSource.identifier) { _ in }
			}
		} catch {
			GitHubSource.projects.removeAll { $0.id == project.id }
			throw error
		}
	}
	
	private static func _choose(from files: [String]) async -> String? {
		await withCheckedContinuation { continuation in
			var actions = files.prefix(8).map { file in
				UIAlertAction(title: file, style: .default) { _ in continuation.resume(returning: file) }
			}
			actions.append(UIAlertAction(title: .localized("Cancel"), style: .cancel) { _ in
				continuation.resume(returning: nil)
			})
			UIAlertController.showAlert(
				title: String.localized("Which File?"),
				message: String.localized("This project offers several. Kwill uses the same one for updates."),
				actions: actions
			)
		}
	}
	
	private static func _fetch(_ url: URL) async throws -> ASRepository {
		try await withCheckedThrowingContinuation { continuation in
			NBFetchService().fetch(from: url) { (result: Result<ASRepository, Error>) in
				continuation.resume(with: result)
			}
		}
	}
}
