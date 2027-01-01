//
//  PinnedSources.swift
//  Kwill
//

import NimbleExtensions
import SwiftUI

/// The sources and GitHub developers kept at the top of their lists. Kept as text, so
/// every page showing them can watch it with `@AppStorage`.
struct PinnedSources: RawRepresentable, Equatable {
	static let key = "Kwill.pinnedSources"
	private static let _developerPrefix = "github-developer:"
	
	private var _ids: Set<String> = []
	
	init() {}
	
	init(rawValue: String) {
		_ids = Set(rawValue.split(separator: "\n").map(String.init))
	}
	
	var rawValue: String { _ids.sorted().joined(separator: "\n") }
	
	static func developerID(_ name: String) -> String {
		_developerPrefix + name.lowercased()
	}
	
	func contains(_ id: String?) -> Bool {
		id.map { _ids.contains($0) } ?? false
	}
	
	mutating func toggle(_ id: String?) {
		guard let id, !id.isEmpty else { return }
		_ids.toggle(id)
	}
	
	/// Pinned ones first, and each group in alphabetical order
	func sorted<Item>(_ items: [Item], id: (Item) -> String?, name: (Item) -> String) -> [Item] {
		items.sorted { first, second in
			let isFirstPinned = contains(id(first))
			guard isFirstPinned == contains(id(second)) else { return isFirstPinned }
			return name(first).localizedStandardCompare(name(second)) == .orderedAscending
		}
	}
	
	func sorted(_ sources: [AltSource]) -> [AltSource] {
		sorted(sources, id: { $0.identifier }, name: { $0.name ?? "" })
	}
	
	// MARK: Deleted sources
	
	/// Forgets a pin, so the source isn't pinned if it's ever added again.
	static func forget(_ id: String?) {
		_change { pins in
			if let id { pins._ids.remove(id) }
		}
	}
	
	static func forgetDevelopers(besides projects: [GitHubSource.Project] = []) {
		let kept = Set(projects.map { developerID($0.owner) })
		_change { pins in
			pins._ids = pins._ids.filter { !$0.hasPrefix(_developerPrefix) || kept.contains($0) }
		}
	}
	
	private static func _change(_ change: (inout PinnedSources) -> Void) {
		let old = PinnedSources(rawValue: UserDefaults.standard.string(forKey: key) ?? "")
		var new = old
		change(&new)
		if new != old {
			UserDefaults.standard.set(new.rawValue, forKey: key)
		}
	}
}

// MARK: - Button
struct PinButton: View {
	let id: String?
	@AppStorage(PinnedSources.key) private var _pins = PinnedSources()
	
	init(id: String?) {
		self.id = id
	}
	
	var body: some View {
		let isPinned = _pins.contains(id)
		Button(isPinned ? String.localized("Unpin") : String.localized("Pin"), systemImage: isPinned ? "pin.slash" : "pin") {
			withAnimation {
				_pins.toggle(id)
			}
		}
	}
}

// MARK: - Marker
/// Shows that the row is pinned
struct PinMarker: View {
	let isPinned: Bool
	
	var body: some View {
		if isPinned {
			Spacer(minLength: 0)
			Image(systemName: "pin.fill")
				.font(.footnote)
				.foregroundColor(.secondary)
				.accessibilityLabel(Text(.localized("Pinned")))
		}
	}
}
