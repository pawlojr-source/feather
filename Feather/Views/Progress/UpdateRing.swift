//
//  UpdateRing.swift
//  Kwill
//

import SwiftUI

/// One ring for everything that happens to an app, from download to install, with a
/// stop button inside while it can be stopped.
struct UpdateRing: View {
	@ObservedObject var activity: AppActivity
	var size: CGFloat = 28
	
	var body: some View {
		if let stop = activity.stop {
			Button(action: stop) {
				_ring(canStop: true)
			}
			.buttonStyle(.borderless)
			.accessibilityLabel(Text(.localized("Stop")))
		} else {
			_ring(canStop: false)
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(Text(verbatim: activity.statusText))
		}
	}
	
	private func _ring(canStop: Bool) -> some View {
		TimelineView(.periodic(from: .now, by: 0.5)) { context in
			let progress = activity.overallProgress(at: context.date)
			ZStack {
				Circle()
					.stroke(Color.secondary.opacity(0.25), lineWidth: size * 0.09)
				Circle()
					.trim(from: 0, to: max(0.02, progress))
					.stroke(Color.accentColor, style: StrokeStyle(lineWidth: size * 0.09, lineCap: .round))
					.rotationEffect(.degrees(-90))
					.animation(.linear(duration: 0.5), value: progress)
				if canStop {
					RoundedRectangle(cornerRadius: size * 0.07, style: .continuous)
						.fill(Color.accentColor)
						.frame(width: size * 0.3, height: size * 0.3)
				}
			}
			.accessibilityValue(Text(verbatim: "\(Int(progress * 100))%"))
		}
		.frame(width: size, height: size)
		.contentShape(Circle())
	}
}

/// Pops in when an app is finished
struct DoneCheck: View {
	@Environment(\.accessibilityReduceMotion) private var _reduceMotion
	var size: CGFloat = 28
	@State private var _isShown = false
	
	var body: some View {
		Image(systemName: "checkmark.circle.fill")
			.resizable()
			.frame(width: size, height: size)
			.foregroundColor(.accentColor)
			.scaleEffect(_isShown || _reduceMotion ? 1 : 0.3)
			.opacity(_isShown ? 1 : 0)
			.onAppear {
				withAnimation(_reduceMotion ? .default : .spring(response: 0.35, dampingFraction: 0.5)) {
					_isShown = true
				}
			}
			.accessibilityLabel(Text(.localized("Done")))
	}
}

/// An app that's still on its way into the Library. Like on the Home Screen, it's already
/// where it belongs, and its icon lights up once it's there.
struct IncomingRowView: View {
	@ObservedObject var activity: AppActivity
	
	var body: some View {
		HStack(spacing: 18) {
			IncomingIconView(activity: activity)
			VStack(alignment: .leading, spacing: 2) {
				Text(verbatim: activity.name)
					.font(.headline)
					.foregroundColor(.primary)
					.lineLimit(1)
				Text(verbatim: activity.arrivalText)
					.font(.subheadline)
					.monospacedDigit()
					.foregroundColor(.secondary)
					.lineLimit(1)
			}
			.padding(.vertical, 2)
			.frame(maxWidth: .infinity, alignment: .leading)
		}
	}
}

/// The same in the grid
struct IncomingTileView: View {
	@ObservedObject var activity: AppActivity
	
	var body: some View {
		VStack(spacing: 6) {
			IncomingIconView(activity: activity)
			Text(verbatim: activity.name)
				.font(.caption)
				.lineLimit(1)
		}
		.frame(maxWidth: .infinity)
	}
}

private struct IncomingIconView: View {
	@ObservedObject var activity: AppActivity
	
	var body: some View {
		ActivityIconView(activity: activity, size: 57)
			.opacity(0.35)
			.overlay { UpdateRing(activity: activity) }
	}
}

/// An app's name with the step it's at, in place of its version
struct ActivityTitleView: View {
	@ObservedObject var activity: AppActivity
	let title: String
	
	var body: some View {
		VStack(alignment: .leading, spacing: 2) {
			Text(verbatim: title)
				.font(.headline)
				.foregroundColor(.primary)
				.lineLimit(1)
			Text(verbatim: activity.statusText)
				.font(.subheadline)
				.monospacedDigit()
				.foregroundColor(.secondary)
				.lineLimit(2)
		}
		.padding(.vertical, 2)
		.frame(maxWidth: .infinity, alignment: .leading)
	}
}
