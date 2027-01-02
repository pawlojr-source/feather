//
//  StoreView.swift
//  Kwill
//

import NimbleExtensions
import NimbleViews
import NukeUI
import SwiftUI

/// Finds apps in the App Store, in any country.
struct StoreView: View {
	@StateObject private var _search = StoreSearch()
	@ObservedObject private var _updates = StoreUpdates.shared
	@AppStorage("Kwill.storeRegion") private var _region = ""
	@State private var _text = ""
	@State private var _isPickingRegion = false
	
	/// Empty means this device's own country, which can change
	private var _current: String {
		_region.isEmpty ? StoreRegion.home : _region
	}
	
	var body: some View {
		NBNavigationView(.localized("Store"), displayMode: .inline) {
			List {
				Section {
					_regions
						.listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
						.listRowBackground(Color.clear)
						.listRowSeparator(.hidden)
				}
				if _search.term == nil {
					_overview
				} else {
					_found
				}
			}
			.listStyle(.plain)
			.searchable(
				text: $_text,
				placement: .navigationBarDrawer(displayMode: .always),
				prompt: Text(.localized("Find an App"))
			)
			.autocorrectionDisabled()
			.onSubmit(of: .search) {
				_search.search(_text, in: _current)
			}
			.onChange(of: _text) { text in
				if text.isEmpty { _search.clear() }
			}
			.onChange(of: _region) { _ in
				if let term = _search.term { _search.search(term, in: _current) }
			}
			.scrollDismissesKeyboard(.immediately)
			.refreshable {
				// its own task, because redrawing the list would cancel this one
				await Task { await _updates.check() }.value
			}
			.task { await _updates.checkIfDue() }
			.sheet(isPresented: $_isPickingRegion) {
				StoreRegionView(selection: $_region)
			}
		}
	}
	
	// MARK: Regions
	
	private var _regions: some View {
		let home = StoreRegion.home
		let isOther = _current != home && _current != StoreRegion.all
		return ScrollView(.horizontal, showsIndicators: false) {
			HStack(spacing: 8) {
				_chip(StoreRegion.name(home), isOn: _current == home) { _region = "" }
				_chip(StoreRegion.name(StoreRegion.all), isOn: _current == StoreRegion.all) { _region = StoreRegion.all }
				_chip(
					isOther ? StoreRegion.name(_current) : .localized("Other…"),
					isOn: isOther
				) { _isPickingRegion = true }
			}
			.padding(.horizontal)
		}
	}
	
	private func _chip(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
		Button(action: action) {
			Text(verbatim: title)
				.font(.subheadline.weight(.semibold))
				.foregroundColor(isOn ? KwillTheme.onTint : .primary)
				.padding(.horizontal, 16)
				.frame(height: 36)
				.background(Capsule().fill(isOn ? Color.accentColor : Color(.secondarySystemFill)))
		}
		.buttonStyle(.borderless)
		.accessibilityAddTraits(isOn ? .isSelected : [])
	}
	
	// MARK: Results
	
	@ViewBuilder
	private var _found: some View {
		if _search.isSearching {
			HStack {
				Spacer()
				ProgressView()
				Spacer()
			}
			.padding(.vertical, 24)
			.listRowSeparator(.hidden)
		} else if let problem = _search.problem {
			VStack(spacing: 12) {
				Text(verbatim: problem)
					.foregroundColor(.secondary)
					.multilineTextAlignment(.center)
				Button(String.localized("Try Again")) {
					_search.search(_search.term ?? _text, in: _current)
				}
				.buttonStyle(.borderless)
			}
			.frame(maxWidth: .infinity)
			.padding(.vertical, 24)
			.listRowSeparator(.hidden)
		} else if _search.results.isEmpty {
			VStack(spacing: 12) {
				Text(.localized("No Results"))
					.foregroundColor(.secondary)
				if _current != StoreRegion.all {
					Button(String.localized("Search All Regions")) { _region = StoreRegion.all }
						.buttonStyle(.borderless)
				}
			}
			.frame(maxWidth: .infinity)
			.padding(.vertical, 24)
			.listRowSeparator(.hidden)
		} else {
			if !_search.missing.isEmpty {
				_missing
			}
			ForEach(_search.results) { result in
				NavigationLink(destination: StoreAppView(result: result)) {
					StoreRow(icon: result.app.smallIcon, name: result.app.name, seller: result.app.developer, note: _place(result))
				}
			}
		}
	}
	
	/// An app that's only in one of these would be missing without a word
	private var _missing: some View {
		VStack(alignment: .leading, spacing: 6) {
			Text(verbatim: .localized("No answer from %@", arguments: _search.missing.map { StoreRegion.name($0) }.joined(separator: ", ")))
				.font(.subheadline.weight(.semibold))
			if let reason = _search.missingReason {
				Text(verbatim: reason)
					.font(.footnote)
					.foregroundColor(.secondary)
			}
			Button(String.localized("Try Again")) {
				_search.search(_search.term ?? _text, in: _current)
			}
			.font(.subheadline)
			.buttonStyle(.borderless)
		}
		.padding(.vertical, 4)
	}
	
	/// Only worth saying when it can't be had from here
	private func _place(_ result: StoreResult) -> String? {
		switch result.home {
		case .yes, .unknown: nil
		case .no: .localized("Not in the %@ store", arguments: StoreRegion.name(StoreRegion.home))
		}
	}
	
	// MARK: Without a search
	
	private struct Newer: Identifiable {
		let version: String
		let listing: StoreResult
		var id: Int { listing.id }
	}
	
	private var _newer: [Newer] {
		guard !_updates.listings.isEmpty else { return [] }
		return _updates.library.compactMap { app in
			_updates.newer(than: app.version, of: app.identifier).map { Newer(version: app.version, listing: $0) }
		}
	}
	
	@ViewBuilder
	private var _overview: some View {
		let newer = _newer
		if !newer.isEmpty {
			Section(String.localized("Newer Than Yours")) {
				ForEach(newer) { item in
					NavigationLink(destination: StoreAppView(result: item.listing)) {
						StoreRow(
							icon: item.listing.app.smallIcon,
							name: item.listing.app.name,
							seller: "\(item.version) → \(item.listing.app.version)",
							note: nil
						)
					}
				}
			}
		}
		if !_updates.watched.isEmpty {
			Section(String.localized("Watching")) {
				ForEach(_updates.watched) { app in
					NavigationLink(destination: StoreWatchedView(app: app)) {
						StoreRow(
							icon: app.icon,
							name: app.name,
							seller: app.latest,
							note: app.isNew ? .localized("New Version") : nil
						)
					}
					.swipeActions {
						Button(String.localized("Stop Watching"), systemImage: "bell.slash", role: .destructive) {
							_updates.stopWatching(app.id)
						}
					}
				}
			}
		}
		if newer.isEmpty, _updates.watched.isEmpty {
			VStack(spacing: 8) {
				Image(systemName: "bag")
					.font(.largeTitle)
					.foregroundColor(.accentColor)
				Text(.localized("Find Any App"))
					.font(.headline)
				Text(.localized("Search your App Store, or the ones in other countries."))
					.font(.subheadline)
					.foregroundColor(.secondary)
			}
			.multilineTextAlignment(.center)
			.frame(maxWidth: .infinity)
			.padding(.vertical, 60)
			.listRowSeparator(.hidden)
		}
	}
}

private struct StoreRow: View {
	let icon: URL?
	let name: String
	let seller: String
	let note: String?
	
	var body: some View {
		HStack(spacing: 14) {
			StoreIcon(url: icon, size: 57)
			VStack(alignment: .leading, spacing: 2) {
				Text(verbatim: name)
					.font(.headline)
					.lineLimit(2)
				Text(verbatim: seller)
					.font(.subheadline)
					.foregroundColor(.secondary)
					.lineLimit(1)
				if let note {
					Text(verbatim: note)
						.font(.footnote.weight(.medium))
						.foregroundColor(.accentColor)
				}
			}
		}
		.padding(.vertical, 4)
		.accessibilityElement(children: .combine)
	}
}

struct StoreIcon: View {
	let url: URL?
	let size: CGFloat
	
	var body: some View {
		LazyImage(url: url) { state in
			if let image = state.image {
				image.appIconStyle(size: size, isCircle: false)
			} else {
				Image("App_Unknown").appIconStyle(size: size, isCircle: false)
			}
		}
		.frame(width: size, height: size)
	}
}

/// Every country with an App Store
private struct StoreRegionView: View {
	@Environment(\.dismiss) private var dismiss
	@Binding var selection: String
	@State private var _text = ""
	
	private struct Region: Identifiable {
		let id: String
		let name: String
	}
	
	private static let _all: [Region] = StoreRegion.codes
		.map { Region(id: $0, name: StoreRegion.name($0)) }
		.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
	
	var body: some View {
		NBNavigationView(.localized("Country"), displayMode: .inline) {
			List(Self._all.filter { _text.isEmpty || $0.name.localizedCaseInsensitiveContains(_text) }) { region in
				Button {
					selection = region.id == StoreRegion.home ? "" : region.id
					dismiss()
				} label: {
					HStack {
						Text(verbatim: region.name)
							.foregroundColor(.primary)
						Spacer()
						if region.id == (selection.isEmpty ? StoreRegion.home : selection) {
							Image(systemName: "checkmark")
						}
					}
				}
			}
			.searchable(text: $_text, placement: .navigationBarDrawer(displayMode: .always))
			.toolbar { NBToolbarButton(role: .close) }
		}
	}
}

/// Looks a watched app up again before showing its page.
private struct StoreWatchedView: View {
	let app: StoreUpdates.Watched
	@State private var _result: StoreResult?
	@State private var _problem: String?
	
	var body: some View {
		ZStack {
			if let _result {
				StoreAppView(result: _result)
			} else if let _problem {
				Text(verbatim: _problem)
					.foregroundColor(.secondary)
					.multilineTextAlignment(.center)
					.padding()
			} else {
				ProgressView()
			}
		}
		.task {
			guard _result == nil else { return }
			do {
				guard let found = try await StoreService.lookup(ids: [app.id], in: app.region).first else {
					_problem = .localized("The App Store doesn't have this app anymore.")
					return
				}
				_result = StoreResult(
					app: found,
					regions: [app.region],
					home: app.region == StoreRegion.home ? .yes : .unknown
				)
			} catch {
				guard !Task.isCancelled else { return }
				_problem = error.localizedDescription
			}
		}
	}
}
