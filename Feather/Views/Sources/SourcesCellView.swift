//
//  SourcesCellView.swift
//  Feather
//
//  Created by samara on 1.05.2025.
//

import SwiftUI
import NimbleViews
import NukeUI

// MARK: - View
struct SourcesCellView: View {
	@Environment(\.horizontalSizeClass) private var horizontalSizeClass
	
	var source: AltSource
	
	// watched, so the count follows along when projects are added or removed
	@AppStorage(GitHubSource.projectsKey) private var _githubProjects: Data?
	@AppStorage(PinnedSources.key) private var _pins = PinnedSources()
	
	init(source: AltSource) {
		self.source = source
	}
	
	private var _githubCount: String {
		GitHubDeveloper.countText(GitHubSource.decoded(_githubProjects).count)
	}
	
	// MARK: Body
	var body: some View {
		let isRegular = horizontalSizeClass != .compact
		let isGitHub = source.identifier == GitHubSource.identifier
		
		HStack {
			FRIconCellView(
				title: source.name ?? .localized("Unknown"),
				subtitle: isGitHub ? _githubCount : source.sourceURL?.absoluteString ?? "",
				iconUrl: isGitHub ? GitHubSource.iconURL : source.iconURL
			)
			PinMarker(isPinned: _pins.contains(source.identifier))
		}
		.padding(isRegular ? 12 : 0)
		.background(
			isRegular
				? RoundedRectangle(cornerRadius: 18, style: .continuous)
				.fill(Color(.quaternarySystemFill))
				: nil
		)
		.swipeActions(edge: .leading, allowsFullSwipe: true) {
			PinButton(id: source.identifier)
				.tint(.orange)
		}
		.swipeActions {
			_actions(for: source)
			_contextActions(for: source)
		}
		.contextMenu {
			PinButton(id: source.identifier)
			_contextActions(for: source)
			Divider()
			_actions(for: source)
		}
	}
}

// MARK: - Extension: View
extension SourcesCellView {
	@ViewBuilder
	private func _actions(for source: AltSource) -> some View {
		Button(.localized("Delete"), systemImage: "trash", role: .destructive) {
			Storage.shared.deleteSource(for: source)
		}
	}
	
	@ViewBuilder
	private func _contextActions(for source: AltSource) -> some View {
		Button(.localized("Copy"), systemImage: "doc.on.clipboard") {
			UIPasteboard.general.string = source.identifier == GitHubSource.identifier
				? GitHubSource.projects.map(\.link).joined(separator: "\n")
				: source.sourceURL?.absoluteString
		}
	}
}
