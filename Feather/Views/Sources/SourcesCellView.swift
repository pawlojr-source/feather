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
	
	private var _projectCount: String {
		let count = GitHubSource.projects.count
		return count == 1 ? .localized("1 project") : .localized("%@ projects", arguments: "\(count)")
	}
	
	// MARK: Body
	var body: some View {
		let isRegular = horizontalSizeClass != .compact
		let isGitHub = source.identifier == GitHubSource.identifier
		
		FRIconCellView(
			title: source.name ?? .localized("Unknown"),
			subtitle: isGitHub ? _projectCount : source.sourceURL?.absoluteString ?? "",
			iconUrl: isGitHub ? GitHubSource.iconURL : source.iconURL
		)
		.padding(isRegular ? 12 : 0)
		.background(
			isRegular
				? RoundedRectangle(cornerRadius: 18, style: .continuous)
				.fill(Color(.quaternarySystemFill))
				: nil
		)
		.swipeActions {
			_actions(for: source)
			_contextActions(for: source)
		}
		.contextMenu {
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
