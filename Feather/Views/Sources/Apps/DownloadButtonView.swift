//
//  DownloadButtonView.swift
//  Feather
//
//  Created by samsam on 7/25/25.
//

import AltSourceKit
import NimbleExtensions
import NimbleViews
import SwiftUI

/// Get, then a ring that follows the app until it's installed
struct DownloadButtonView: View {
	let sourceURL: URL?
	let source: ASRepository?
	let app: ASRepository.App
	/// The one on the app's own page
	var isLarge = false
	
	@ObservedObject private var _center = AppActivityCenter.shared
	
	private var _activity: AppActivity? {
		guard let activity = _center.activity(for: app.currentUniqueId) else { return nil }
		return activity.isWorking || activity.showsCheck ? activity : nil
	}
	
	var body: some View {
		ZStack {
			if let activity = _activity {
				_ProgressStack(activity: activity, isLarge: isLarge)
					.compatTransition()
			} else {
				Button {
					_get()
				} label: {
					if isLarge {
						Text(.localized("Get"))
							.font(.headline)
							.foregroundColor(Color(.systemBackground))
							.frame(width: 200, height: 50)
							.background(Capsule().fill(Color.primary))
					} else {
						Text(.localized("Get"))
							.lineLimit(1)
							.font(.headline.bold())
							.foregroundStyle(Color.accentColor)
							.padding(.horizontal, 24)
							.padding(.vertical, 6)
							.background(Color(uiColor: .quaternarySystemFill))
							.clipShape(Capsule())
					}
				}
				.buttonStyle(.borderless)
				.compatTransition()
			}
		}
		.frame(minHeight: isLarge ? 64 : nil)
		.animation(.easeInOut(duration: 0.3), value: _activity?.id)
	}
	
	private func _get() {
		guard let url = app.currentDownloadUrl else { return }
		_ = DownloadManager.shared.startDownload(
			from: url,
			id: app.currentUniqueId,
			sourceProvenance: source.flatMap {
				SourceAppProvenance(sourceURL: sourceURL, repository: $0, app: app)
			}
		)
	}
}

private struct _ProgressStack: View {
	@ObservedObject var activity: AppActivity
	let isLarge: Bool
	
	var body: some View {
		VStack(spacing: isLarge ? 8 : 4) {
			if activity.showsCheck {
				DoneCheck(size: isLarge ? 38 : 28)
			} else {
				UpdateRing(activity: activity, size: isLarge ? 38 : 28)
			}
			// a list only has room for the word
			Text(verbatim: isLarge ? activity.statusText : activity.stepWord)
				.font(isLarge ? .subheadline : .caption2)
				.monospacedDigit()
				.foregroundColor(.secondary)
				.lineLimit(1)
				.fixedSize(horizontal: !isLarge, vertical: true)
		}
	}
}
