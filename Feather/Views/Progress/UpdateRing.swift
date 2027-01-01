//
//  UpdateRing.swift
//  Kwill
//

import SwiftUI

/// One ring for a whole update, with a stop button inside while it can be stopped.
struct UpdateRing: View {
	@ObservedObject var activity: AppActivity
	var size: CGFloat = 28
	
	var body: some View {
		if let stop = activity.stop {
			Button(action: stop) {
				_ring(canStop: true)
			}
			.buttonStyle(.borderless)
			.accessibilityLabel(Text(.localized("Stop Updating")))
		} else {
			_ring(canStop: false)
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(Text(.localized("Updating")))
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
