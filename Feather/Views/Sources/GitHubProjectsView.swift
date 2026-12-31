//
//  GitHubProjectsView.swift
//  Quill
//

import SwiftUI
import NimbleViews

// MARK: - View
struct GitHubProjectsView: View {
	@State private var _projects = GitHubSource.projects
	
	// MARK: Body
	var body: some View {
		NBList(.localized("GitHub Projects")) {
			ForEach(_projects) { project in
				NBTitleWithSubtitleView(title: project.name, subtitle: project.asset ?? project.owner)
			}
			.onDelete { offsets in
				_projects.remove(atOffsets: offsets)
				GitHubSource.projects = _projects
				
				if _projects.isEmpty, let source = Storage.shared.getSources().first(where: { $0.identifier == GitHubSource.identifier }) {
					Storage.shared.deleteSource(for: source)
				}
			}
		}
		.toolbar {
			EditButton()
		}
	}
}
