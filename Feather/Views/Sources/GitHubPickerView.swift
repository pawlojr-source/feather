//
//  GitHubPickerView.swift
//  Kwill
//

import NimbleViews
import SwiftUI

/// Everything a developer has on GitHub, to pick which projects to add.
struct GitHubPickerView: View {
	@Environment(\.dismiss) private var dismiss
	
	let developer: String
	/// Runs after something was added
	let onAdded: () -> Void
	
	@State private var _repos: [GitHubSource.Repo]?
	@State private var _problem: String?
	@State private var _picked: Set<String> = []
	@State private var _searchText = ""
	/// The one being checked, while adding
	@State private var _checking: Int?
	
	private let _added = Set(GitHubSource.projects.map(\.id))
	
	private var _shown: [GitHubSource.Repo] {
		(_repos ?? []).filter {
			_searchText.isEmpty
				|| $0.project.name.localizedCaseInsensitiveContains(_searchText)
				|| $0.about.localizedCaseInsensitiveContains(_searchText)
		}
	}
	
	// MARK: Body
	var body: some View {
		NBNavigationView(developer, displayMode: .inline) {
			List {
				if let _checking {
					HStack(spacing: 12) {
						ProgressView()
						Text(verbatim: .localized("Checking %@ of %@", arguments: "\(_checking)", "\(_picked.count)"))
					}
				}
				if let _problem {
					Section {
						Text(verbatim: _problem)
						Button(.localized("Try Again")) {
							Task { await _load() }
						}
					}
				} else if _repos == nil {
					ProgressView()
						.frame(maxWidth: .infinity)
				} else if _repos?.isEmpty == true {
					Text(.localized("Nothing public here."))
						.foregroundColor(.secondary)
				}
				let likely = _shown.filter(\.isLikelyApp)
				let others = _shown.filter { !$0.isLikelyApp }
				_section(.localized("Likely Apps"), likely, isLast: others.isEmpty)
				_section(.localized("Everything Else"), others, isLast: true)
			}
			.searchable(text: $_searchText, placement: .platform())
			.disabled(_checking != nil)
			.interactiveDismissDisabled(_checking != nil)
			.toolbar {
				if _checking == nil {
					NBToolbarButton(role: .cancel)
				}
				NBToolbarButton(
					_picked.isEmpty ? .localized("Add") : .localized("Add %@", arguments: "\(_picked.count)"),
					style: .text,
					placement: .confirmationAction,
					isDisabled: _picked.isEmpty || _checking != nil
				) {
					_add()
				}
			}
			.task {
				await _load()
			}
		}
	}
	
	@ViewBuilder
	private func _section(_ title: String, _ repos: [GitHubSource.Repo], isLast: Bool) -> some View {
		if !repos.isEmpty {
			Section {
				ForEach(repos) { repo in
					_row(repo)
				}
			} header: {
				Text(verbatim: title)
			} footer: {
				if isLast {
					Text(.localized("Kwill checks the ones you pick for an .ipa and skips any without one."))
				}
			}
		}
	}
	
	private func _row(_ repo: GitHubSource.Repo) -> some View {
		let isAdded = _added.contains(repo.id)
		let isPicked = _picked.contains(repo.id)
		return Button {
			if isPicked {
				_picked.remove(repo.id)
			} else {
				_picked.insert(repo.id)
			}
		} label: {
			HStack(spacing: 12) {
				VStack(alignment: .leading, spacing: 2) {
					Text(verbatim: repo.project.name)
						.foregroundColor(.primary)
					if !repo.about.isEmpty {
						Text(verbatim: repo.about)
							.font(.footnote)
							.foregroundColor(.secondary)
							.lineLimit(2)
					}
					if repo.isFork {
						Text(.localized("Copied from another developer"))
							.font(.caption)
							.foregroundColor(.secondary)
					}
				}
				Spacer()
				if isAdded {
					Text(.localized("Added"))
						.font(.footnote)
						.foregroundColor(.secondary)
				} else {
					Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
						.foregroundColor(isPicked ? .accentColor : .secondary)
				}
			}
			.contentShape(Rectangle())
		}
		.disabled(isAdded)
		.accessibilityAddTraits(isPicked ? .isSelected : [])
	}
	
	// MARK: Doing it
	
	private func _load() async {
		guard _repos == nil else { return }
		_problem = nil
		do {
			_repos = try await GitHubSource.shared.repos(of: developer)
		} catch is CancellationError {
			return
		} catch {
			_problem = error.localizedDescription
		}
	}
	
	private func _add() {
		let projects = (_repos ?? []).filter { _picked.contains($0.id) }.map(\.project)
		_checking = 1
		Task { @MainActor in
			defer { _checking = nil }
			do {
				let result = try await SourceLink.add(projects) { _checking = $0 }
				_finish(result)
			} catch {
				UIAlertController.showAlertWithOk(title: .localized("Error"), message: error.localizedDescription, copyable: true)
			}
		}
	}
	
	private func _finish(_ result: SourceLink.Added) {
		var notes: [String] = []
		if !result.withoutApp.isEmpty {
			notes.append(.localized("No .ipa in: %@.", arguments: result.withoutApp.joined(separator: ", ")))
		}
		if let problem = result.problem {
			notes.append(problem.localizedDescription)
		}
		let hasAdded = !result.projects.isEmpty
		guard !notes.isEmpty else {
			_close()
			return
		}
		_picked = []
		UIAlertController.showAlertWithOk(
			title: hasAdded
				? .localized("Added %@", arguments: result.projects.map(\.name).joined(separator: ", "))
				: .localized("Nothing Added"),
			message: notes.joined(separator: "\n\n")
		) {
			if hasAdded { _close() }
		}
	}
	
	private func _close() {
		dismiss()
		onAdded()
	}
}
