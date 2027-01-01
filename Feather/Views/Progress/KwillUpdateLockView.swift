//
//  KwillUpdateLockView.swift
//  Kwill
//

import SwiftUI

/// Covers everything while Kwill replaces itself, because anything started now would be
/// cut off when it closes. It makes way when the update needs an answer or goes wrong.
struct KwillUpdateLockView: View {
	@ObservedObject private var _center = AppActivityCenter.shared
	
	var body: some View {
		ZStack {
			ForEach(_center.activities.filter { $0.updatesKwill }, id: \.id) { activity in
				KwillUpdateLockBody(activity: activity)
			}
		}
	}
}

private struct KwillUpdateLockBody: View {
	@ObservedObject var activity: AppActivity
	@State private var _isTakingLong = false
	@State private var _isDismissed = false
	
	var body: some View {
		if activity.isWorking, !_isDismissed {
			ZStack {
				Color(.systemBackground)
					.ignoresSafeArea()
				
				VStack(spacing: 16) {
					FRAppIconView(size: 87)
					Text(.localized("Updating Kwill"))
						.font(.title2.weight(.semibold))
					UpdateRing(activity: activity, size: 44)
					Text(verbatim: activity.progressNote ?? activity.stepWord)
						.font(.subheadline)
						.foregroundColor(.secondary)
					Text(.localized("Leave Kwill open. It closes by itself when iOS is ready to replace it."))
						.font(.footnote)
						.foregroundColor(.secondary)
					if _isTakingLong {
						Button(.localized("Use Kwill Anyway")) {
							_isDismissed = true
						}
						.padding(.top, 8)
					}
				}
				.multilineTextAlignment(.center)
				.padding(32)
			}
			.accessibilityAddTraits(.isModal)
			.transition(.opacity)
			.task {
				// nobody should be stuck here if something hangs
				try? await Task.sleep(nanoseconds: 120_000_000_000)
				guard !Task.isCancelled else { return }
				_isTakingLong = true
			}
		}
	}
}
