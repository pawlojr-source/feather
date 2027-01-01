//
//  ProgressCardView.swift
//  Kwill
//

import SwiftUI
import NukeUI
import NimbleExtensions

/// One small card that follows an app from the moment it starts downloading or
/// importing until it's signed and installed, no matter how the work started.
/// Hiding it never stops anything; the pill brings it back with one tap.
struct ProgressCardView: View {
	@ObservedObject private var _center = AppActivityCenter.shared
	
	var body: some View {
		ZStack(alignment: .bottom) {
			if let front = _center.frontActivity {
				if _center.isCardHidden {
					ProgressPillView(activity: front)
						.id(ObjectIdentifier(front))
						.transition(.move(edge: .bottom).combined(with: .opacity))
				} else {
					ProgressCardBody(activity: front)
						.id(ObjectIdentifier(front))
						.transition(.move(edge: .bottom).combined(with: .opacity))
				}
			}
		}
		.animation(.spring(), value: _center.frontActivity?.id)
		.animation(.spring(), value: _center.isCardHidden)
	}
}

// MARK: - Card

/// The card itself. Observes the activity so every step shows as it happens.
private struct ProgressCardBody: View {
	@ObservedObject var activity: AppActivity
	@ObservedObject private var _center = AppActivityCenter.shared
	@State private var _isExpanded = false
	
	var body: some View {
		VStack(alignment: .leading, spacing: 8) {
			if _isCompact {
				_compactRow
			} else {
				_details
			}
			
			_queueLine
		}
		.padding(14)
		.frame(maxWidth: 380, alignment: .leading)
		.background(
			RoundedRectangle(cornerRadius: 22, style: .continuous)
				.fill(.regularMaterial)
				.shadow(color: .black.opacity(0.18), radius: 14, y: 5)
		)
		.overlay(
			RoundedRectangle(cornerRadius: 22, style: .continuous)
				.strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
		)
		.simultaneousGesture(
			DragGesture(minimumDistance: 24)
				.onEnded { drag in
					guard
						drag.translation.height > 30,
						drag.translation.height > abs(drag.translation.width)
					else {
						return
					}
					// finished cards go away; anything else only gets smaller
					if case .done = activity.stage {
						_center.clear(activity)
					} else {
						_center.hideCard()
					}
				}
		)
	}
	
	// MARK: Updates
	
	/// Updates stay small until something needs saying, or the card is tapped.
	private var _isCompact: Bool {
		guard activity.isUpdate, !activity.updatesKwill, !_isExpanded else { return false }
		switch activity.stage {
		case .failed, .needsYou: return false
		default: return true
		}
	}
	
	private var _compactRow: some View {
		HStack(spacing: 12) {
			ActivityIconView(activity: activity, size: 40)
			
			VStack(alignment: .leading, spacing: 2) {
				Text(verbatim: activity.name)
					.font(.subheadline.weight(.semibold))
					.lineLimit(1)
				Text(verbatim: _compactStatus)
					.font(.footnote)
					.foregroundColor(.secondary)
			}
			
			Spacer(minLength: 8)
			
			if case .done = activity.stage {
				if let onOpen = activity.onOpen {
					Button {
						onOpen()
						_center.clear(activity)
					} label: {
						Text(.localized("Open"))
							.font(.footnote.weight(.semibold))
							.foregroundColor(KwillTheme.onTint)
					}
					.buttonStyle(.borderedProminent)
					.buttonBorderShape(.capsule)
					.controlSize(.small)
				} else {
					Image(systemName: "checkmark.circle.fill")
						.font(.title2)
						.foregroundColor(.green)
				}
			} else {
				UpdateRing(activity: activity)
			}
		}
		.contentShape(Rectangle())
		.onTapGesture {
			withAnimation { _isExpanded = true }
		}
		.accessibilityAction(named: Text(.localized("Show Details"))) {
			_isExpanded = true
		}
	}
	
	private var _compactStatus: String {
		switch activity.stage {
		case .waiting: .localized("Waiting its turn")
		case .done(let note): note
		default: .localized("Updating…")
		}
	}
	
	@ViewBuilder
	private var _details: some View {
		HStack(alignment: .top, spacing: 12) {
			ActivityIconView(activity: activity, size: 44)
			
			VStack(alignment: .leading, spacing: 3) {
				Text(verbatim: activity.name)
					.font(.subheadline.weight(.semibold))
					.lineLimit(1)
				
				_stageLine
				
				if !activity.stepsDone.isEmpty {
					_stepsLine
				}
			}
			
			Spacer(minLength: 8)
			
			_trailingControls
		}
		
		if let progress = activity.progress {
			ProgressView(value: progress)
				.progressViewStyle(.linear)
				.tint(.accentColor)
		}
		
		switch activity.stage {
		case .failed(let message):
			_failedSection(message: message)
		case .needsYou(let message):
			Text(verbatim: message)
				.font(.caption)
				.foregroundColor(.secondary)
				.lineLimit(3)
			HStack(spacing: 12) {
				if activity.onContinue != nil {
					Button {
						_center.resume(activity)
					} label: {
						Text(.localized("Continue"))
							.font(.footnote.weight(.semibold))
							.foregroundColor(KwillTheme.onTint)
					}
					.buttonStyle(.borderedProminent)
					.controlSize(.mini)
				}
				if let secondary = activity.secondary {
					Button {
						secondary.action()
					} label: {
						Text(verbatim: secondary.title)
							.font(.footnote.weight(.semibold))
					}
					.buttonStyle(.bordered)
					.controlSize(.mini)
				}
				if activity.needsVPN {
					VPNHelpButton(onUseServer: _serverSwitch)
				}
			}
		case .downloading:
			Button {
				activity.stop?()
			} label: {
				Text(.localized("Cancel"))
					.font(.footnote.weight(.semibold))
			}
			.buttonStyle(.bordered)
			.controlSize(.mini)
		case .waiting, .installing:
			if !activity.isCancelling {
				Button {
					InstallCoordinator.shared.cancel(activity)
				} label: {
					Text(.localized("Cancel"))
						.font(.footnote.weight(.semibold))
				}
				.buttonStyle(.bordered)
				.controlSize(.mini)
			}
		case .done:
			if let onOpen = activity.onOpen {
				Button {
					onOpen()
					_center.clear(activity)
				} label: {
					Text(.localized("Open"))
						.font(.footnote.weight(.semibold))
						.foregroundColor(KwillTheme.onTint)
				}
				.buttonStyle(.borderedProminent)
				.controlSize(.mini)
			}
		default:
			EmptyView()
		}
	}
	
	/// Kwill can't replace itself with Server, so there's no switch for that
	private var _serverSwitch: (() -> Void)? {
		guard !activity.updatesKwill, let uuid = activity.appUUID else { return nil }
		return { InstallCoordinator.shared.switchToServer(uuid: uuid) }
	}
	
	// MARK: Stage line
	
	@ViewBuilder
	private var _stageLine: some View {
		switch activity.stage {
		case .waiting(let position):
			Label {
				Text(verbatim: position <= 1
					? .localized("Waiting its turn")
					: .localized("Waiting — %lld in line", arguments: position + 1))
					.font(.footnote.weight(.medium))
			} icon: {
				Image(systemName: "clock")
					.foregroundColor(.secondary)
			}
			
		case .downloading, .preparing, .signing, .installing:
			HStack(spacing: 6) {
				if activity.progress == nil {
					ProgressView()
						.controlSize(.mini)
				}
				Text(verbatim: activity.stepWord)
					.font(.footnote.weight(.medium))
				if activity.progress == nil {
					// ticks once a second so a long step can show it's still moving
					TimelineView(.periodic(from: .now, by: 1)) { _ in
						Text(verbatim: Self._elapsed(activity))
							.font(.caption2)
							.foregroundColor(.secondary)
					}
				}
			}
			if let note = activity.progressNote {
				Text(verbatim: note)
					.font(.caption2)
					.foregroundColor(.secondary)
					.lineLimit(1)
			}
			
		case .needsYou:
			Label {
				Text(.localized("Needs You"))
					.font(.footnote.weight(.semibold))
			} icon: {
				Image(systemName: "hand.raised.fill")
					.foregroundColor(.orange)
			}
			
		case .done(let note):
			Label {
				Text(verbatim: note)
					.font(.footnote.weight(.semibold))
			} icon: {
				Image(systemName: "checkmark.circle.fill")
					.foregroundColor(.green)
			}
			
		case .failed:
			Label {
				Text(.localized("Something Went Wrong"))
					.font(.footnote.weight(.semibold))
			} icon: {
				Image(systemName: "exclamationmark.circle.fill")
					.foregroundColor(.red)
			}
		}
	}
	
	/// The steps this app has already finished.
	private var _stepsLine: some View {
		HStack(spacing: 10) {
			ForEach(activity.stepsDone, id: \.self) { step in
				HStack(spacing: 3) {
					Image(systemName: "checkmark.circle.fill")
						.font(.caption2)
						.foregroundColor(.green)
					Text(verbatim: ProgressCardBody._stepWord(step))
						.font(.caption2)
						.foregroundColor(.secondary)
				}
			}
		}
		.lineLimit(1)
	}
	
	// MARK: Sections
	
	private func _failedSection(message: String) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			Text(verbatim: message)
				.font(.caption)
				.foregroundColor(.secondary)
				.lineLimit(3)
			
			HStack(spacing: 12) {
				if activity.retry != nil {
					Button {
						_center.retry(activity)
					} label: {
						Text(.localized("Try Again"))
							.font(.footnote.weight(.semibold))
							.foregroundColor(KwillTheme.onTint)
					}
					.buttonStyle(.borderedProminent)
					.controlSize(.mini)
				}
				
				if let secondary = activity.secondary {
					Button {
						secondary.action()
					} label: {
						Text(verbatim: secondary.title)
							.font(.footnote.weight(.semibold))
					}
					.buttonStyle(.bordered)
					.controlSize(.mini)
				}
				
				Button {
					var items: [Any] = []
					if let url = activity.log.fileURL(appName: activity.name) {
						items.append(url)
					}
					items.append(contentsOf: activity.logExtras)
					if !items.isEmpty {
						UIActivityViewController.show(activityItems: items)
					}
				} label: {
					Text(.localized("Share Log"))
						.font(.footnote.weight(.semibold))
				}
				.buttonStyle(.bordered)
				.controlSize(.mini)
				
				Spacer(minLength: 0)
			}
		}
	}
	
	/// The other apps this one is queued behind or ahead of.
	@ViewBuilder
	private var _queueLine: some View {
		let rest = _center.activities.filter { $0.id != activity.id }
		if !rest.isEmpty {
			Button {
				_center.showNext(after: activity)
			} label: {
				Text(verbatim: rest.count == 1
					? .localized("1 more")
					: .localized("%lld more", arguments: rest.count))
					.font(.caption.weight(.medium))
					.foregroundColor(.secondary)
					.frame(maxWidth: .infinity, alignment: .trailing)
			}
			.buttonStyle(.plain)
		}
	}
	
	// MARK: Controls
	
	@ViewBuilder
	private var _trailingControls: some View {
		switch activity.stage {
		case .failed, .needsYou:
			VStack(spacing: 8) {
				_circleButton(icon: "xmark", label: .localized("Clear")) {
					_center.clear(activity)
				}
				_circleButton(icon: "chevron.down", label: .localized("Hide")) {
					_center.hideCard()
				}
			}
		default:
			_circleButton(icon: "chevron.down", label: .localized("Hide")) {
				_center.hideCard()
			}
		}
	}
	
	private func _circleButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
		Button(action: action) {
			Image(systemName: icon)
				.font(.system(size: 10, weight: .bold))
				.foregroundColor(.secondary)
				.frame(width: 26, height: 26)
				.background(Circle().fill(Color.primary.opacity(0.08)))
		}
		.buttonStyle(.plain)
		.accessibilityLabel(label)
	}
	
	// MARK: Helpers
	
	private static func _stepWord(_ step: String) -> String {
		switch step {
		case AppActivity.downloadStep: .localized("Downloaded")
		case AppActivity.prepareStep: .localized("Prepared")
		case AppActivity.signStep: .localized("Signed")
		default: step
		}
	}
	
	private static let _elapsedFormatter: DateComponentsFormatter = {
		let formatter = DateComponentsFormatter()
		formatter.allowedUnits = [.hour, .minute, .second]
		formatter.unitsStyle = .abbreviated
		formatter.collapsesLargestUnit = true
		return formatter
	}()
	
	/// How long the current step has been going, for steps that don't have a
	/// number to show. Still moving means still working.
	private static func _elapsed(_ activity: AppActivity) -> String {
		let interval = max(0, Date().timeIntervalSince(activity.stageStartedAt))
		return _elapsedFormatter.string(from: interval) ?? ""
	}
}

// MARK: - Hidden pill

/// What remains when the card is hidden: one tap brings it back. Never cancels.
private struct ProgressPillView: View {
	@ObservedObject var activity: AppActivity
	@ObservedObject private var _center = AppActivityCenter.shared
	
	var body: some View {
		Button {
			_center.showCard()
		} label: {
			HStack(spacing: 8) {
				ActivityIconView(activity: activity, size: 26)
				
				if let progress = activity.progress {
					ProgressView(value: progress)
						.progressViewStyle(.linear)
						.frame(width: 56)
				} else {
					Image(systemName: activity.symbolName)
						.font(.footnote)
						.foregroundColor(.secondary)
				}
				
				let rest = _center.activities.filter { $0.id != activity.id }
				if !rest.isEmpty {
					Text(verbatim: rest.count == 1
						? .localized("1 more")
						: .localized("%lld more", arguments: rest.count))
						.font(.caption2)
						.foregroundColor(.secondary)
				}
			}
			.padding(.horizontal, 12)
			.padding(.vertical, 8)
			.background(
				Capsule()
					.fill(.regularMaterial)
					.shadow(color: .black.opacity(0.15), radius: 8, y: 3)
			)
			.overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
		}
		.buttonStyle(.plain)
		.accessibilityLabel(.localized("Show Progress"))
	}
}

// MARK: - Icon

/// The app's icon, wherever it happens to live right now: the source's copy
/// while it downloads, the Library's copy once it's there.
struct ActivityIconView: View {
	@ObservedObject var activity: AppActivity
	let size: CGFloat
	
	var body: some View {
		if let iconURL = activity.iconURL, activity.linkedApp == nil {
			LazyImage(url: iconURL) { state in
				if let image = state.image {
					image.appIconStyle(size: size, isCircle: false)
				} else {
					Image("App_Unknown").appIconStyle(size: size)
				}
			}
		} else if let linkedApp = activity.linkedApp {
			FRAppIconView(app: linkedApp, size: size)
		} else {
			Image("App_Unknown").appIconStyle(size: size)
		}
	}
}
