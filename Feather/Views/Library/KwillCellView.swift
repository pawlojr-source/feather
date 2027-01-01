//
//  KwillCellView.swift
//  Kwill
//

import NimbleExtensions
import NimbleViews
import SwiftUI
import UniformTypeIdentifiers

/// Kwill's own place in the Library. It reads the running app, so it's listed however
/// Kwill was installed, and it can't be removed.
struct KwillCellView: View {
	@Environment(\.horizontalSizeClass) private var _horizontalSizeClass
	@Environment(\.editMode) private var _editMode
	@ObservedObject private var _releases = KwillReleases.shared
	@ObservedObject private var _center = AppActivityCenter.shared
	@ObservedObject private var _wifi = WiFiStatus.shared
	
	var isGrid = false
	
	@State private var _isPicking = false
	
	private enum Offer {
		case update(KwillReleases.Release)
		case renew(Date)
	}
	
	/// Nothing to tap unless there's something to do
	private var _offer: Offer? {
		if let release = _releases.newer { return .update(release) }
		guard let end = KwillUpdate.expiration, end.timeIntervalSinceNow < 7 * 86400 else { return nil }
		return .renew(end)
	}
	
	private var _activity: AppActivity? {
		_center.activities.first { $0.isKwill && $0.isWorking }
	}
	
	private var _isEditing: Bool {
		_editMode?.wrappedValue == .active
	}
	
	var body: some View {
		Group {
			if isGrid {
				_tile
			} else {
				_row
			}
		}
		.contextMenu {
			if !_isEditing {
				_menu
			}
		}
		.sheet(isPresented: $_isPicking) {
			FileImporterRepresentableView(
				allowedContentTypes: [.ipa, .zip],
				onDocumentsPicked: { urls in
					if let url = urls.first {
						_open(url)
					}
				}
			)
			.ignoresSafeArea()
		}
	}
	
	private var _tile: some View {
		VStack(spacing: 6) {
			FRAppIconView(size: 57)
				.opacity(_activity == nil ? 1 : 0.35)
				.overlay {
					if let activity = _activity {
						UpdateRing(activity: activity)
					}
				}
				.overlay(alignment: .topTrailing) {
					if _offer != nil, _activity == nil {
						Image(systemName: "arrow.down.circle.fill")
							.font(.system(size: 18, weight: .semibold))
							.symbolRenderingMode(.palette)
							.foregroundStyle(.white, Color.accentColor)
							.offset(x: 5, y: -5)
							.accessibilityLabel(Text(verbatim: _offerTitle))
					}
				}
			Text(Bundle.main.name)
				.font(.caption)
				.lineLimit(1)
		}
		.frame(maxWidth: .infinity)
		.contentShape(Rectangle())
		.onTapGesture {
			if !_isEditing {
				_acceptOffer()
			}
		}
		.accessibilityElement(children: .combine)
	}
	
	private var _row: some View {
		let isRegular = _horizontalSizeClass != .compact
		
		return HStack(spacing: 18) {
			FRAppIconView(size: 57)
			if let activity = _activity {
				ActivityTitleView(activity: activity, title: Bundle.main.name)
			} else {
				NBTitleWithSubtitleView(
					title: Bundle.main.name,
					subtitle: Bundle.main.version,
					linelimit: 0
				)
			}
			if !_isEditing {
				_button
			}
		}
		.padding(isRegular ? 12 : 0)
		.background(
			isRegular
				? RoundedRectangle(cornerRadius: 18, style: .continuous)
				.fill(Color(.quaternarySystemFill))
				: nil
		)
		.contentShape(Rectangle())
		.swipeActions(edge: .leading, allowsFullSwipe: true) {
			if !_isEditing, _offer != nil, _activity == nil, !_wifi.blocksInstalls {
				Button(_offerTitle, systemImage: "square.and.arrow.down") {
					_acceptOffer()
				}
				.tint(.accentColor)
			}
		}
	}
	
	@ViewBuilder
	private var _button: some View {
		if let activity = _activity {
			UpdateRing(activity: activity)
		} else if let offer = _offer {
			Button {
				_acceptOffer()
			} label: {
				switch offer {
				case .update:
					FRExpirationPillView(title: _offerTitle, revoked: false, expiration: nil)
				case .renew(let end):
					FRExpirationPillView(title: _offerTitle, revoked: false, expiration: end.expirationInfo())
				}
			}
			.buttonStyle(.borderless)
			.disabled(_wifi.blocksInstalls)
		}
	}
	
	@ViewBuilder
	private var _menu: some View {
		if let release = _releases.newer {
			Button(String.localized("Update to %@", arguments: release.version), systemImage: "arrow.down.circle") {
				AppUpdater.shared.updateKwill(to: release)
			}
			.disabled(_activity != nil || _wifi.blocksInstalls)
		}
		Button(String.localized("Update from File"), systemImage: "doc.badge.arrow.up") {
			if AppUpdater.shared.canUpdateKwill() {
				_isPicking = true
			}
		}
		.disabled(_activity != nil || _wifi.blocksInstalls)
		Button(String.localized("Renew"), systemImage: "arrow.clockwise") {
			AppUpdater.shared.renewKwill()
		}
		.disabled(_activity != nil || _wifi.blocksInstalls)
		Divider()
		Button(String.localized("Back Up"), systemImage: "externaldrive") {
			Task { @MainActor in
				// lets the menu close first
				try? await Task.sleep(nanoseconds: 350_000_000)
				AppUpdater.shared.backUp()
			}
		}
	}
	
	private var _offerTitle: String {
		switch _offer {
		case .renew: .localized("Renew")
		default: .localized("Update")
		}
	}
	
	private func _acceptOffer() {
		guard _activity == nil, let offer = _offer else { return }
		switch offer {
		case .update(let release): AppUpdater.shared.updateKwill(to: release)
		case .renew: AppUpdater.shared.renewKwill()
		}
	}
	
	private func _open(_ url: URL) {
		Task { @MainActor in
			do {
				let app = try await Task.detached { try KwillUpdate.app(in: url) }.value
				AppUpdater.shared.updateKwill(from: app)
			} catch {
				UIAlertController.showAlertWithOk(
					title: .localized("Couldn't Open the File"),
					message: error.localizedDescription
				)
			}
		}
	}
}
