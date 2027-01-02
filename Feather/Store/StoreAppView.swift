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
	@Environment(\.colorScheme) private var _colorScheme
	@State private var _tint: IconTint?
	@State private var _shownScreenshot: Screenshot?
	
	private struct Screenshot: Identifiable {
		let id: Int
	}
	
	let result: StoreResult
	
	init(result: StoreResult) {
		self.result = result
	}
	
	private var _app: StoreApp { result.app }
	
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
		.task {
			if let icon = _app.icon {
				_tint = await IconTint.of(icon)
			}
		}
		.fullScreenCover(item: $_shownScreenshot) { shown in
			ScreenshotPreviewView(screenshotURLs: _app.screenshots, initialIndex: shown.id)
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
			
			_button
		}
		.frame(maxWidth: .infinity)
	}
	
	/// Apple does the installing and updating from there.
	private var _button: some View {
		Button {
			StoreProduct.shared.show(result)
		} label: {
			Text(.localized("View in App Store"))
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

private struct StoreIcon: View {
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
