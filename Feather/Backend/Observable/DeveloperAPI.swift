//
//  DeveloperAPI.swift
//  Quill
//

import CryptoKit
import Foundation

/// The parts of Apple's App Store Connect API that make certificates and profiles.
/// It only ever reads and adds. Nothing here can change or delete what's on the account.
struct DeveloperAPI {
	struct Credentials: Codable {
		let keyID: String
		let issuerID: String
		/// The contents of the .p8 file
		let privateKey: String
	}
	
	struct Resource {
		let id: String
		let attributes: [String: Any]
		
		func string(_ name: String) -> String? {
			attributes[name] as? String
		}
	}
	
	enum Failure: LocalizedError {
		case badKey
		case refused(String)
		case unreadable
		
		var errorDescription: String? {
			switch self {
			case .badKey:
				.localized("That file isn't an App Store Connect key.")
			case .refused(let reason):
				reason
			case .unreadable:
				.localized("Apple sent an answer Quill couldn't read.")
			}
		}
	}
	
	let credentials: Credentials
	
	private static let _host = "api.appstoreconnect.apple.com"
	private static let _session = URLSession(configuration: .ephemeral)
	
	// MARK: Requests
	
	func list(_ path: String, _ query: [String: String] = [:]) async throws -> [Resource] {
		var components = URLComponents()
		components.scheme = "https"
		components.host = Self._host
		components.path = "/v1/\(path)"
		components.queryItems = query.merging(["limit": "200"]) { $1 }
			.sorted { $0.key < $1.key }
			.map { URLQueryItem(name: $0.key, value: $0.value) }
		
		var resources: [Resource] = []
		var next = components.url
		while let url = next {
			let answer = try await _send(URLRequest(url: url))
			guard let items = answer["data"] as? [[String: Any]] else { throw Failure.unreadable }
			resources += items.compactMap(Self._resource)
			
			// the key is sent along, so only ever follow links back to Apple
			next = ((answer["links"] as? [String: Any])?["next"] as? String)
				.flatMap { URL(string: $0) }
				.flatMap { $0.scheme == "https" && $0.host == Self._host ? $0 : nil }
		}
		return resources
	}
	
	func create(
		_ type: String,
		attributes: [String: Any],
		relationships: [String: Any] = [:]
	) async throws -> Resource {
		var data: [String: Any] = ["type": type, "attributes": attributes]
		if !relationships.isEmpty {
			data["relationships"] = relationships
		}
		
		var request = URLRequest(url: URL(string: "https://\(Self._host)/v1/\(type)")!)
		request.httpMethod = "POST"
		request.setValue("application/json", forHTTPHeaderField: "Content-Type")
		request.httpBody = try JSONSerialization.data(withJSONObject: ["data": data])
		
		let answer = try await _send(request)
		guard
			let item = answer["data"] as? [String: Any],
			let resource = Self._resource(item)
		else {
			throw Failure.unreadable
		}
		return resource
	}
	
	private static func _resource(_ item: [String: Any]) -> Resource? {
		guard let id = item["id"] as? String else { return nil }
		return Resource(id: id, attributes: item["attributes"] as? [String: Any] ?? [:])
	}
	
	private func _send(_ original: URLRequest) async throws -> [String: Any] {
		var request = original
		request.setValue("Bearer \(try _token())", forHTTPHeaderField: "Authorization")
		request.setValue("application/json", forHTTPHeaderField: "Accept")
		
		let (data, response) = try await Self._session.data(for: request)
		let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
		let status = (response as? HTTPURLResponse)?.statusCode ?? 0
		
		guard (200..<300).contains(status) else {
			let details = (answer?["errors"] as? [[String: Any]])?
				.compactMap { $0["detail"] as? String ?? $0["title"] as? String }
				.joined(separator: "\n\n") ?? ""
			
			switch status {
			case 401:
				throw Failure.refused(.localized("Apple didn't accept the key. Check the Key ID and Issuer ID, and that the key hasn't been revoked."))
			case 403:
				throw Failure.refused(String.localized("Apple says this key isn't allowed to do that. It has to be a team key with Admin access, and the account may have an agreement to accept.") + "\n\n" + details)
			default:
				throw Failure.refused(details.isEmpty ? "\(String.localized("Apple answered with error")) \(status)." : details)
			}
		}
		guard let answer else { throw Failure.unreadable }
		return answer
	}
	
	// MARK: Token
	
	/// Proves who's asking. Good for ten minutes, and the private key itself is never sent.
	private func _token() throws -> String {
		guard let key = try? P256.Signing.PrivateKey(pemRepresentation: credentials.privateKey) else {
			throw Failure.badKey
		}
		
		let now = Int(Date().timeIntervalSince1970)
		let header: [String: Any] = ["alg": "ES256", "kid": credentials.keyID, "typ": "JWT"]
		let payload: [String: Any] = [
			"iss": credentials.issuerID,
			"iat": now,
			"exp": now + 600,
			"aud": "appstoreconnect-v1"
		]
		
		let body = try [header, payload]
			.map { Self._encode(try JSONSerialization.data(withJSONObject: $0)) }
			.joined(separator: ".")
		let signature = try key.signature(for: Data(body.utf8))
		return "\(body).\(Self._encode(signature.rawRepresentation))"
	}
	
	private static func _encode(_ data: Data) -> String {
		data.base64EncodedString()
			.replacingOccurrences(of: "+", with: "-")
			.replacingOccurrences(of: "/", with: "_")
			.replacingOccurrences(of: "=", with: "")
	}
}
