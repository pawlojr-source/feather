//
//  LiteApps.swift
//  Kwill
//

import UIKit

/// An app that lives inside Kwill Lite
struct LiteApp: Identifiable, Equatable {
	/// Its folder in LiveContainer, which is also how it's opened
	let folder: String
	let name: String
	let version: String
	let identifier: String
	let url: URL
	
	var id: String { folder }
}

@MainActor
final class LiteApps: ObservableObject {
	static let shared = LiteApps()
	
	@Published private(set) var apps: [LiteApp] = []
	
	private init() {}
	
	func refresh() {
		guard let folder = LiteHost.documents?.appendingPathComponent("Applications", isDirectory: true) else { return }
		let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
		apps = found
			.filter { $0.pathExtension == "app" }
			.compactMap { Self._app(at: $0) }
			.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
	}
	
	func installed(_ identifier: String?) -> LiteApp? {
		guard let identifier else { return nil }
		return apps.first { $0.identifier.caseInsensitiveCompare(identifier) == .orderedSame }
	}
	
	private static func _app(at url: URL) -> LiteApp? {
		guard let info = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist")) else { return nil }
		// LiveContainer can give an app its own identifier and keeps the real one here
		let details = NSDictionary(contentsOf: url.appendingPathComponent("LCAppInfo.plist"))
		let name = info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String
		return LiteApp(
			folder: url.lastPathComponent,
			name: name ?? url.deletingPathExtension().lastPathComponent,
			version: info["CFBundleShortVersionString"] as? String ?? "",
			identifier: details?["LCOrignalBundleIdentifier"] as? String ?? info["CFBundleIdentifier"] as? String ?? "",
			url: url
		)
	}
	
	/// Removes an app and everything it saved.
	func delete(_ app: LiteApp) throws {
		let manager = FileManager.default
		let details = NSDictionary(contentsOf: app.url.appendingPathComponent("LCAppInfo.plist"))
		let containers = (details?["LCContainers"] as? [[String: Any]] ?? []).compactMap { $0["folderName"] as? String }
		try manager.removeItem(at: app.url)
		if let data = LiteHost.documents?.appendingPathComponent("Data/Application", isDirectory: true) {
			// an empty name would be the folder every app's data is in
			for name in containers where !name.isEmpty && !name.contains("/") && name != "." && name != ".." {
				try? manager.removeItem(at: data.appendingPathComponent(name, isDirectory: true))
			}
		}
		refresh()
	}
	
	nonisolated static func icon(at url: URL) -> UIImage? {
		guard let info = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist")) else { return nil }
		let icons = info["CFBundleIcons"] as? [String: Any]
		let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
		let names = primary?["CFBundleIconFiles"] as? [String] ?? info["CFBundleIconFiles"] as? [String] ?? []
		for name in names.reversed() {
			for suffix in ["@3x.png", "@2x.png", ".png", ""] {
				if let image = UIImage(contentsOfFile: url.appendingPathComponent(name + suffix).path) { return image }
			}
		}
		return nil
	}
}
