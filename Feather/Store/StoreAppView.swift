//
//  StoreAppView.swift
//  Kwill
//

import NimbleExtensions
import NimbleViews
import NukeUI
import SwiftUI

/// An App Store app's own page
struct StoreAppView: View {
	@Environment(\.dismiss) private var dismiss
	@Environment(\.colorScheme) private var _colorScheme
	@ObservedObject private var _updates = StoreUpdates.shared
	@State private var _result: StoreResult
	@State private var _tint: IconTint?
	@State private var _isPicking = false
	@State private var _isShowingHow = false
	@State private var _shownScreenshot: Screenshot?
	
	private struct Screenshot: Identifiable {
		let id: Int
	}
	
	init(result: StoreResult) {
		__result = State(initialValue: result)
	}
	
	private var _app: StoreApp { _result.app }
	
	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 10) {
				_top
				_facts
					.padding(.vertical, 10)
				if !_app.screenshots.isEmpty {
					NBSection(.localized("Screenshots")) { _screenshots }
					Divider()
				}
				if let notes = _app.notes {
					NBSection(.localized("What's New")) {
						AppVersionInfo(version: _app.version, date: _app.updated, description: notes)
					}
					Divider()
				}
				if let details = _app.details {
					NBSection(.localized("Description")) {
						ExpandableText(text: details, lineLimit: 3)
							.frame(maxWidth: .infinity, alignment: .leading)
					}
					Divider()
				}
				NBSection(.localized("Information")) { _information }
			}
			.padding([.horizontal, .bottom])
			.padding(.top, 8)
		}
		.background(alignment: .top) {
			LinearGradient(
				colors: [(_tint ?? .gray).glow(_colorScheme), Color(.systemBackground)],
				startPoint: .top,
				endPoint: .bottom
			)
			.frame(height: 420)
			.opacity(_tint == nil ? 0 : 1)
			.animation(.easeOut(duration: 0.4), value: _tint)
			.ignoresSafeArea()
		}
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			let isWatching = _updates.isWatching(_app.id)
			NBToolbarButton(
				isWatching ? .localized("Stop Watching") : .localized("Watch for Updates"),
				systemImage: isWatching ? "bell.fill" : "bell",
				placement: .topBarTrailing
			) {
				_toggleWatching(isWatching)
			}
		}
		.task {
			_updates.looked(at: _app)
			if let icon = _app.icon {
				_tint = await IconTint.of(icon)
			}
		}
		.task { await _checkHome() }
		.sheet(isPresented: $_isShowingHow) {
			StoreHowToView(app: _app, country: _country)
		}
		.sheet(isPresented: $_isPicking) {
			FileImporterRepresentableView(
				allowedContentTypes: [.ipa, .tipa],
				onDocumentsPicked: { urls in
					if let url = urls.first { _import(url) }
				}
			)
			.ignoresSafeArea()
		}
		.fullScreenCover(item: $_shownScreenshot) { shown in
			ScreenshotPreviewView(screenshotURLs: _app.screenshots, initialIndex: shown.id)
		}
	}
	
	// MARK: What it does
	
	private func _toggleWatching(_ isWatching: Bool) {
		UIImpactFeedbackGenerator(style: .light).impactOccurred()
		if isWatching {
			_updates.stopWatching(_app.id)
		} else {
			_updates.watch(_result)
		}
	}
	
	/// Which button to offer depends on whether this country's store has it.
	private func _checkHome() async {
		guard _result.home == .unknown else { return }
		let home = StoreRegion.home
		guard let found = try? await StoreService.lookup(ids: [_app.id], in: home) else { return }
		if let app = found.first {
			_result.app = app
			_result.home = .yes
			if !_result.regions.contains(home) { _result.regions.insert(home, at: 0) }
		} else {
			_result.home = .no
		}
	}
	
	/// Apps from here are only ever installed the way Apple made them, never signed.
	private func _import(_ url: URL) {
		guard let download = DownloadManager.shared.startArchive(
			from: url,
			id: AppActivityCenter.storePrefix + UUID().uuidString
		) else {
			return
		}
		NotificationCenter.default.post(name: .kwillShowLibrary, object: nil)
		try? DownloadManager.shared.importPackage(url: url, dl: download)
		Task { @MainActor in
			// the file picker has to be gone first
			try? await Task.sleep(nanoseconds: 700_000_000)
			dismiss()
		}
	}
	
	// MARK: Top
	
	private var _top: some View {
		VStack(spacing: 14) {
			StoreIcon(url: _app.icon, size: 128)
				.shadow(color: .black.opacity(0.35), radius: 20, y: 12)
			VStack(spacing: 4) {
				Text(verbatim: _app.name)
					.font(.title.bold())
				Text(verbatim: _app.developer)
					.font(.callout)
					.foregroundColor(Color.primary.opacity(0.7))
			}
			.lineLimit(2)
			.multilineTextAlignment(.center)
			
			if _result.home == .no {
				_elsewhere
			} else {
				_button(_getTitle) { StoreProduct.shared.show(_app) }
			}
		}
		.frame(maxWidth: .infinity)
	}
	
	private var _getTitle: String {
		guard _app.price > 0, let price = _app.priceText else { return .localized("Get") }
		return price
	}
	
	/// One that has it
	private var _country: String {
		_result.regions.first { $0 != StoreRegion.home } ?? StoreRegion.home
	}
	
	private var _elsewhere: some View {
		VStack(spacing: 14) {
			_button(.localized("How to Get This")) { _isShowingHow = true }
			Text(verbatim: .localized("It's not in the %@ App Store.", arguments: StoreRegion.name(StoreRegion.home)))
				.font(.footnote)
				.foregroundColor(Color.primary.opacity(0.7))
				.multilineTextAlignment(.center)
			HStack(spacing: 24) {
				if let page = _app.page {
					Button(String.localized("Open in App Store")) { UIApplication.shared.open(page) }
				}
				// Kwill Lite keeps apps inside itself, and a locked one can't run in there
				if !LiteHost.isActive {
					Button(String.localized("I Have the IPA")) { _isPicking = true }
				}
			}
			.font(.subheadline.weight(.medium))
			.buttonStyle(.borderless)
		}
	}
	
	private func _button(_ title: String, action: @escaping () -> Void) -> some View {
		Button(action: action) {
			Text(verbatim: title)
				.font(.headline)
				.foregroundColor(Color(.systemBackground))
				.frame(width: 200, height: 50)
				.background(Capsule().fill(Color.primary))
		}
		.buttonStyle(.borderless)
	}
	
	// MARK: Details
	
	private var _facts: some View {
		HStack(spacing: 10) {
			_fact(.localized("Version"), _app.version)
			if let size = _app.size {
				_fact(.localized("Size"), size.formattedByteCount)
			}
			_fact(
				_app.isSupported ? .localized("Will It Work?") : .localized("Needed"),
				_app.isSupported ? .localized("Yes") : "iOS \(_app.minimumOS ?? "")"
			)
		}
	}
	
	private func _fact(_ title: String, _ value: String) -> some View {
		VStack(spacing: 2) {
			Text(verbatim: value)
				.font(.headline)
			Text(verbatim: title)
				.font(.footnote)
				.foregroundColor(.secondary)
		}
		.lineLimit(1)
		.minimumScaleFactor(0.6)
		.padding(.vertical, 12)
		.padding(.horizontal, 6)
		.frame(maxWidth: .infinity)
		.background(
			RoundedRectangle(cornerRadius: 18, style: .continuous)
				.fill(Color(.secondarySystemBackground))
		)
		.accessibilityElement(children: .combine)
	}
	
	private var _screenshots: some View {
		ScrollView(.horizontal, showsIndicators: false) {
			HStack(spacing: 12) {
				ForEach(_app.screenshots.indices, id: \.self) { index in
					LazyImage(url: _app.screenshots[index]) { state in
						if let image = state.image {
							image
								.resizable()
								.aspectRatio(contentMode: .fit)
								.frame(maxHeight: 400)
								.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
								.onTapGesture { _shownScreenshot = Screenshot(id: index) }
						} else {
							RoundedRectangle(cornerRadius: 16, style: .continuous)
								.fill(Color(.secondarySystemBackground))
								.frame(width: 185, height: 400)
						}
					}
				}
			}
			.padding(.horizontal)
		}
		.padding(.horizontal, -16)
	}
	
	private var _information: some View {
		VStack(spacing: 12) {
			_info(.localized("Developer"), _app.developer)
			if !_app.seller.isEmpty, _app.seller != _app.developer {
				_info(.localized("Seller"), _app.seller)
			}
			if let category = _app.category {
				_info(.localized("Category"), category)
			}
			if let updated = _app.updated {
				_info(.localized("Updated"), updated.formatted(date: .abbreviated, time: .omitted))
			}
			if let minimum = _app.minimumOS {
				_info(.localized("Needs"), "iOS \(minimum)")
			}
			_info(.localized("Found In"), _result.regions.map { StoreRegion.name($0) }.joined(separator: ", "))
			_info(.localized("Identifier"), _app.bundleID)
				.copyableText(_app.bundleID)
		}
	}
	
	@ViewBuilder
	private func _info(_ title: String, _ value: String) -> some View {
		VStack(spacing: 12) {
			LabeledContent(title, value: value)
			Divider()
		}
	}
}
