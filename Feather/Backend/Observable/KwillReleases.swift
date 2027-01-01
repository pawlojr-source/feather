//
//  KwillReleases.swift
//  Kwill
//

import Foundation

/// Looks for a newer Kwill among the releases on its GitHub page.
@MainActor
final class KwillReleases: ObservableObject {
	static let shared = KwillReleases()
	
	struct Release: Equatable {
		let version: String
		let url: URL
	}
	
	/// Only set when it's newer than the one that's running
	@Published private(set) var newer: Release?
	private var _lastCheck = Date.distantPast
	
	private static let _url = URL(string: "https://api.github.com/repos/pawlojr-source/kwill/releases?per_page=20")
	
	private struct Answer: Decodable {
		struct Asset: Decodable {
			let name: String
			let browser_download_url: URL
		}
		
		let tag_name: String
		let draft: Bool
		let prerelease: Bool
		let assets: [Asset]
	}
	
	private init() {}
	
	/// GitHub only answers so many questions an hour, so this asks now and then.
	func checkOccasionally() async {
		guard _lastCheck.timeIntervalSinceNow < -6 * 3600 else { return }
		await check()
	}
	
	func check() async {
		guard !LiteHost.isActive, let url = Self._url else { return }
		_lastCheck = Date()
		var request = URLRequest(url: url)
		request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
		guard
			let (data, response) = try? await URLSession.shared.data(for: request),
			(response as? HTTPURLResponse)?.statusCode == 200,
			let answers = try? JSONDecoder().decode([Answer].self, from: data)
		else {
			return
		}
		
		for answer in answers where !answer.draft && !answer.prerelease {
			// Kwill Lite is published from the same place, and it's a different app
			guard let asset = answer.assets.first(where: {
				let name = $0.name.lowercased()
				return name.hasPrefix("kwill") && name.hasSuffix(".ipa") && !name.contains("lite")
			}) else { continue }
			let tag = answer.tag_name
			let version = tag.first?.lowercased() == "v" ? String(tag.dropFirst()) : tag
			let isNewer = InstalledAppTracker.compare(version, to: Bundle.main.version) == .newer
			newer = isNewer ? Release(version: version, url: asset.browser_download_url) : nil
			return
		}
		newer = nil
	}
}
