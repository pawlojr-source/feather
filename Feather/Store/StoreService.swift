//
//  StoreService.swift
//  Kwill
//

import Foundation

/// An app as Apple's public search describes it
struct StoreApp: Identifiable, Hashable, Decodable, Sendable {
	let id: Int
	let bundleID: String
	let name: String
	/// The name people know
	let developer: String
	/// The company behind it, which can be called something else
	let seller: String
	let version: String
	let updated: Date?
	let minimumOS: String?
	let size: Int64?
	let icon: URL?
	let screenshots: [URL]
	let notes: String?
	let details: String?
	let price: Double
	let priceText: String?
	let category: String?
	let page: URL?
	
	private enum CodingKeys: String, CodingKey {
		case trackId, bundleId, trackName, sellerName, artistName, version, currentVersionReleaseDate
		case minimumOsVersion, fileSizeBytes, artworkUrl512, artworkUrl100, screenshotUrls, ipadScreenshotUrls
		case releaseNotes, description, price, formattedPrice, primaryGenreName, trackViewUrl
	}
	
	init(from decoder: Decoder) throws {
		let values = try decoder.container(keyedBy: CodingKeys.self)
		func text(_ key: CodingKeys) -> String? {
			guard let value = (try? values.decodeIfPresent(String.self, forKey: key)) ?? nil else { return nil }
			return value.isEmpty ? nil : value
		}
		func links(_ key: CodingKeys) -> [URL] {
			((try? values.decodeIfPresent([String].self, forKey: key)) ?? nil)?.compactMap { URL(string: $0) } ?? []
		}
		// without these there's nothing to show
		id = try values.decode(Int.self, forKey: .trackId)
		bundleID = try values.decode(String.self, forKey: .bundleId)
		name = try values.decode(String.self, forKey: .trackName)
		version = try values.decode(String.self, forKey: .version)
		
		developer = text(.artistName) ?? text(.sellerName) ?? ""
		seller = text(.sellerName) ?? ""
		updated = text(.currentVersionReleaseDate).flatMap { ISO8601DateFormatter().date(from: $0) }
		minimumOS = text(.minimumOsVersion)
		size = text(.fileSizeBytes).flatMap { Int64($0) }
		icon = (text(.artworkUrl512) ?? text(.artworkUrl100)).flatMap { URL(string: $0) }
		let phone = links(.screenshotUrls)
		screenshots = phone.isEmpty ? links(.ipadScreenshotUrls) : phone
		notes = text(.releaseNotes)
		details = text(.description)
		price = ((try? values.decodeIfPresent(Double.self, forKey: .price)) ?? nil) ?? 0
		priceText = text(.formattedPrice)
		category = text(.primaryGenreName)
		page = text(.trackViewUrl).flatMap { URL(string: $0) }
	}
	
	static func == (lhs: StoreApp, rhs: StoreApp) -> Bool {
		lhs.id == rhs.id && lhs.version == rhs.version
	}
	
	func hash(into hasher: inout Hasher) {
		hasher.combine(id)
	}
	
	/// The size a list needs, which loads much faster than the full one
	var smallIcon: URL? {
		guard let icon else { return nil }
		return URL(string: icon.absoluteString.replacingOccurrences(of: "512x512", with: "180x180")) ?? icon
	}
	
	/// Whether this device's iOS is new enough
	var isSupported: Bool {
		guard let minimumOS else { return true }
		let parts = minimumOS.split(separator: ".").map { Int($0) ?? 0 }
		guard let major = parts.first else { return true }
		return ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(
			majorVersion: major,
			minorVersion: parts.count > 1 ? parts[1] : 0,
			patchVersion: parts.count > 2 ? parts[2] : 0
		))
	}
}

/// The countries that have an App Store of their own
enum StoreRegion {
	static let all = "all"
	
	static let codes = """
		ae af ag ai al am ao ar at au az ba bb be bf bg bh bj bm bn bo br bs bt bw by bz ca cd cg ch ci cl cm cn co cr \
		cv cy cz de dk dm do dz ec ee eg es fi fj fm fr ga gb gd ge gh gm gr gt gw gy hk hn hr hu id ie il in iq is it \
		jm jo jp ke kg kh kn kr kw ky kz la lb lc lk lr lt lu lv ly ma md me mg mk ml mm mn mo mr ms mt mu mv mw mx my \
		mz na ne ng ni nl no np nr nz om pa pe pg ph pk pl pt pw py qa ro rs ru rw sa sb sc se sg si sk sl sn sr st sv \
		sz tc td th tj tm tn to tr tt tw tz ua ug us uy uz vc ve vg vn vu xk ye za zm zw
		"""
		.split(separator: " ")
		.map(String.init)
	
	/// The country this device is set to
	static var home: String {
		let code = Locale.current.region?.identifier.lowercased() ?? "us"
		return codes.contains(code) ? code : "us"
	}
	
	/// Apple has no worldwide search and limits how often it can be asked, so All Regions
	/// means these. Between them they have almost everything.
	static var major: [String] {
		var seen: Set<String> = []
		return [home, "us", "ph", "gb", "jp", "in"].filter { seen.insert($0).inserted }
	}
	
	static func name(_ code: String) -> String {
		code == all
			? .localized("All Regions")
			: Locale.current.localizedString(forRegionCode: code.uppercased()) ?? code.uppercased()
	}
}

/// Apple's public App Store search. It needs no account, and only hears what's looked for.
enum StoreService {
	enum Failure: LocalizedError {
		case busy
		case unreachable
		/// Apple answered, but not with apps
		case refused(Int)
		
		var errorDescription: String? {
			switch self {
			case .busy: .localized("Apple limits how often apps can search. Wait a minute, then try again.")
			case .unreachable: .localized("Kwill couldn't reach the App Store. Check your internet connection.")
			case .refused(let code): .localized("The App Store gave an error (%@). Try again in a moment.", arguments: "\(code)")
			}
		}
	}
	
	private struct Response: Decodable {
		/// One odd entry shouldn't cost the rest
		struct Entry: Decodable {
			let app: StoreApp?
			init(from decoder: Decoder) throws { app = try? StoreApp(from: decoder) }
		}
		let results: [Entry]
	}
	
	private static let _session: URLSession = {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.timeoutIntervalForRequest = 20
		configuration.httpShouldSetCookies = false
		return URLSession(configuration: configuration)
	}()
	
	static func search(_ term: String, in region: String) async throws -> [StoreApp] {
		try await _load("search", [
			"term": term,
			"media": "software",
			"entity": "software",
			"limit": "25"
		], region: region)
	}
	
	static func lookup(ids: [Int], in region: String) async throws -> [StoreApp] {
		try await _lookup("id", ids.map(String.init), region: region)
	}
	
	static func lookup(bundleIDs: [String], in region: String) async throws -> [StoreApp] {
		try await _lookup("bundleId", bundleIDs, region: region)
	}
	
	private static func _lookup(_ name: String, _ values: [String], region: String) async throws -> [StoreApp] {
		var found: [StoreApp] = []
		for start in stride(from: 0, to: values.count, by: 50) {
			let some = values[start..<min(start + 50, values.count)]
			found += try await _load("lookup", [name: some.joined(separator: ","), "limit": "200"], region: region)
		}
		return found
	}
	
	private static func _load(_ path: String, _ items: [String: String], region: String) async throws -> [StoreApp] {
		var components = URLComponents()
		components.scheme = "https"
		components.host = "itunes.apple.com"
		components.path = "/" + path
		components.queryItems = items.map { URLQueryItem(name: $0.key, value: $0.value) }
			+ [URLQueryItem(name: "country", value: region)]
		// a plus would be read as a space
		components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
		guard let url = components.url else { throw Failure.unreachable }
		
		let data: Data
		let response: URLResponse
		do {
			(data, response) = try await _session.data(from: url)
		} catch {
			try Task.checkCancellation()
			throw Failure.unreachable
		}
		let code = (response as? HTTPURLResponse)?.statusCode ?? 0
		switch code {
		case 200: break
		case 403, 429: throw Failure.busy
		default: throw Failure.refused(code)
		}
		guard let decoded = try? JSONDecoder().decode(Response.self, from: data) else { throw Failure.refused(code) }
		return decoded.results.compactMap(\.app)
	}
}

/// An app and where it was found
struct StoreResult: Identifiable, Hashable, Sendable {
	enum Home: Sendable {
		case yes
		case no
		/// Apple couldn't be asked
		case unknown
	}
	
	var app: StoreApp
	var regions: [String]
	/// Whether the store of this device's country has it
	var home: Home
	
	var id: Int { app.id }
}
