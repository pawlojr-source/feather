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
	
	static let identifier = "kwill.github"
	static let scheme = "kwill-github"
	static let url = URL(string: "\(scheme)://projects")!
	static let iconURL = URL(string: "https://github.com/github.png")!
	
	struct Project: Codable, Hashable, Identifiable {
		let owner: String
		let name: String
		/// The file that stands for the project when a release has several
		var asset: String?
		
		var id: String { "\(owner)/\(name)".lowercased() }
		var link: String { "https://github.com/\(owner)/\(name)" }
		var avatarURL: URL { URL(string: "https://github.com/\(owner).png") ?? GitHubSource.iconURL }
		
		/// The identifier of its main app. Its other apps add their file's name to it.
		var appID: String { "github.\(id.replacingOccurrences(of: "/", with: "."))" }
		
		func owns(_ app: ASRepository.App) -> Bool {
			guard let id = app.id else { return false }
			return id == appID || id.hasPrefix("\(appID)~")
		}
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
	
	private static let _key = "Kwill.githubProjects"
	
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
	
	private var _cache: [String: (date: Date, apps: [[String: Any]])] = [:]
	
	func invalidateCache() {
		_cache.removeAll()
	}
	
	func appList() async throws -> Data {
		var apps: [[String: Any]] = []
		var failure: Error = Failure.noApp
		
		for project in Self.projects {
			if let kept = _cache[project.id], kept.date.timeIntervalSinceNow > -600 {
				apps += kept.apps
				continue
			}
			do {
				let found = try await _apps(for: project)
				_cache[project.id] = (Date(), found)
				apps += found
			} catch {
				failure = error
				// an older answer beats the apps going missing
				apps += _cache[project.id]?.apps ?? []
			}
		}
		guard !apps.isEmpty else { throw failure }
		
		return try JSONSerialization.data(withJSONObject: [
			"name": "GitHub",
			"identifier": Self.identifier,
			"iconURL": Self.iconURL.absoluteString,
			"apps": apps
		] as [String: Any])
	}
	
	/// The first file in the newest release, which stands for the project from then on
	func mainFile(of project: Project) async throws -> String? {
		if let release = try await _releases(of: project).first {
			return Self._files(in: release).first?["name"] as? String
		}
		// throws if there's nothing in the project's files either
		_ = try await _fileInProject(project)
		return nil
	}
	
	func latestDownload(for project: Project) async throws -> URL {
		guard
			let link = (try await _apps(for: project).first?["versions"] as? [[String: Any]])?.first?["downloadURL"] as? String,
			let url = URL(string: link)
		else {
			throw Failure.noApp
		}
		return url
	}
	
	/// Every app the newest release offers, the project's main one first
	private func _apps(for project: Project) async throws -> [[String: Any]] {
		let releases = try await _releases(of: project)
		let icon = await _icon(for: project) ?? project.avatarURL
		
		func app(_ name: String, id: String, subtitle: String, versions: [[String: Any]]) -> [String: Any] {
			[
				"name": name,
				"bundleIdentifier": id,
				"developerName": project.owner,
				"subtitle": subtitle,
				"localizedDescription": project.link,
				"iconURL": icon.absoluteString,
				"versions": versions
			]
		}
		
		guard let newest = releases.first else {
			let version = try await _fileInProject(project)
			return [app(project.name, id: project.appID, subtitle: "\(project.owner)/\(project.name)", versions: [version])]
		}
		
		let files = Self._keyed(newest)
		let wanted = project.asset.map(Self._letters)
		let main = files.first(where: { $0.key == wanted })?.key ?? files.first?.key
		return (files.filter { $0.key == main } + files.filter { $0.key != main }).map { key, file -> [String: Any] in
			let versions = releases.compactMap { release -> [String: Any]? in
				let others = Self._keyed(release)
				// a release with a single file is the same app, even if the file was renamed
				let match = others.first(where: { $0.key == key }) ?? (key == main && others.count == 1 ? others.first : nil)
				return match.flatMap { Self._version(of: $0.file, in: release) }
			}
			let fileName = file["name"] as? String ?? project.name
			return app(
				files.count == 1 ? project.name : Self._title(of: fileName, in: project),
				id: key == main ? project.appID : "\(project.appID)~\(key)",
				subtitle: files.count == 1 ? "\(project.owner)/\(project.name)" : fileName,
				versions: versions
			)
		}
	}
	
	private static func _version(of file: [String: Any], in release: [String: Any]) -> [String: Any]? {
		guard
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
	
	// MARK: Icons
	
	private static let _iconsKey = "Kwill.githubIcons"
	
	/// The app's own icon, if it's among the project's files. Looking costs one of the few
	/// checks GitHub allows, so the answer is kept for two weeks, even when there's none.
	private func _icon(for project: Project) async -> URL? {
		var kept = UserDefaults.standard.dictionary(forKey: Self._iconsKey) as? [String: [String: String]] ?? [:]
		if
			let entry = kept[project.id],
			let date = entry["date"].flatMap({ Double($0) }),
			Date().timeIntervalSince1970 - date < 14 * 86400
		{
			return entry["url"].flatMap(URL.init(string:))
		}
		guard
			let answer = try? await _get("repos/\(project.owner)/\(project.name)/git/trees/HEAD?recursive=1") as? [String: Any],
			let tree = answer["tree"] as? [[String: Any]]
		else {
			return nil
		}
		
		let best = tree
			.compactMap { file -> (path: String, score: Int)? in
				guard
					let path = file["path"] as? String,
					let size = file["size"] as? Int, size < 3_000_000,
					let score = Self._iconScore(path)
				else {
					return nil
				}
				// bigger files are sharper
				return (path: path, score: score + min(size / 10_000, 90))
			}
			.max { $0.score < $1.score }
		let url = best?.path
			.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
			.map { "https://raw.githubusercontent.com/\(project.owner)/\(project.name)/HEAD/\($0)" }
		
		var entry = ["date": "\(Date().timeIntervalSince1970)"]
		entry["url"] = url
		kept[project.id] = entry
		UserDefaults.standard.set(kept, forKey: Self._iconsKey)
		return url.flatMap(URL.init(string:))
	}
	
	/// How likely a file is to be the app's icon, or nil when it isn't one
	private static func _iconScore(_ path: String) -> Int? {
		let path = path.lowercased()
		guard path.hasSuffix(".png") else { return nil }
		guard !["dark", "tint", "watch", "macos", "android", "test", "example", "pods/"].contains(where: { path.contains($0) }) else { return nil }
		if path.contains("appicon.appiconset/") { return 300 }
		if path.contains(".appiconset/") { return 200 }
		let name = path.split(separator: "/").last ?? ""
		return ["appicon.png", "app-icon.png", "icon.png", "logo.png"].contains(String(name)) ? 100 : nil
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
	
	/// Each file with a name that stays the same from release to release
	private static func _keyed(_ release: [String: Any]) -> [(key: String, file: [String: Any])] {
		var seen: [String: Int] = [:]
		return _files(in: release).map { file in
			let key = _letters(file["name"] as? String ?? "")
			seen[key, default: 0] += 1
			let count = seen[key] ?? 1
			return (count == 1 ? key : "\(key)\(count)", file)
		}
	}
	
	/// "MyApp-1.2.0-unsigned.ipa" becomes "MyApp unsigned"
	private static func _title(of file: String, in project: Project) -> String {
		let title = (file as NSString).deletingPathExtension
			.replacingOccurrences(of: "[-_ ]?v?[0-9]+([._][0-9]+)+", with: "", options: [.regularExpression, .caseInsensitive])
			.replacingOccurrences(of: "[-_ ]+", with: " ", options: .regularExpression)
			.trimmingCharacters(in: .whitespaces)
		return title.isEmpty ? project.name : title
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
		project.asset = try await GitHubSource.shared.mainFile(of: project)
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
	
	/// Asks GitHub again about every project.
	static func refreshProjects(in source: AltSource) async {
		await GitHubSource.shared.invalidateCache()
		if let repository = try? await _fetch(GitHubSource.url) {
			SourcesViewModel.shared.sources[source] = repository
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
