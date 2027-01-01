//
//  TVRemoteView.swift
//  Kwill
//

import SwiftUI
import UIKit

/// A remote for an Apple TV, with a trackpad or arrows
struct TVRemoteView: View {
	@Environment(\.dismiss) private var dismiss
	@Environment(\.scenePhase) private var _scenePhase
	@AppStorage("Kwill.tvRemoteArrows") private var _usesArrows = false
	@StateObject private var _remote: TVRemote
	private let _device: TVDevice
	
	@State private var _code = ""
	@FocusState private var _isCodeFocused: Bool
	
	init(device: TVDevice) {
		_device = device
		__remote = StateObject(wrappedValue: TVRemote(device: device))
	}
	
	var body: some View {
		VStack(spacing: 24) {
			_header
			switch _remote.stage {
			case .connecting:
				_waiting(.localized("Connecting to %@…", arguments: _device.name))
			case .checking:
				_waiting(.localized("Pairing with %@…", arguments: _device.name))
			case .code(let problem):
				_codeEntry(problem)
			case .failed(let message):
				_problem(message)
			case .ready:
				_controls
			}
		}
		.padding(20)
		.frame(maxWidth: 520, maxHeight: .infinity)
		.frame(maxWidth: .infinity)
		.background(Color(uiColor: .systemBackground).ignoresSafeArea())
		.onAppear {
			_remote.connect()
			UIApplication.shared.isIdleTimerDisabled = true
		}
		.onDisappear {
			_remote.disconnect()
			// an install may still be counting on it
			UIApplication.shared.isIdleTimerDisabled = TVManager.shared.isWorking
		}
		.onChange(of: _scenePhase) { phase in
			if phase == .active { _remote.resume() }
		}
	}
	
	// MARK: Parts
	
	private var _header: some View {
		HStack {
			_headerButton("xmark", label: .localized("Close")) { dismiss() }
			Spacer()
			Text(verbatim: _device.name)
				.font(.headline)
				.lineLimit(1)
			Spacer()
			Menu {
				Button(
					_usesArrows ? String.localized("Use Trackpad") : String.localized("Use Arrows"),
					systemImage: _usesArrows ? "hand.draw" : "dpad"
				) {
					_usesArrows.toggle()
				}
				if _remote.stage == .ready {
					Divider()
					Button(String.localized("Wake"), systemImage: "power") { _remote.tap(.wake) }
					Button(String.localized("Sleep"), systemImage: "moon") { _remote.tap(.sleep) }
				}
			} label: {
				_headerIcon("ellipsis")
			}
			.accessibilityLabel(Text(.localized("More")))
		}
	}
	
	private func _headerButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
		Button(action: action) { _headerIcon(icon) }
			.accessibilityLabel(Text(verbatim: label))
	}
	
	private func _headerIcon(_ icon: String) -> some View {
		Image(systemName: icon)
			.font(.body.weight(.semibold))
			.foregroundColor(.primary)
			.frame(width: 44, height: 44)
			.background(Circle().fill(Color(uiColor: .secondarySystemBackground)))
	}
	
	private func _waiting(_ text: String) -> some View {
		VStack(spacing: 16) {
			ProgressView()
			Text(verbatim: text)
				.foregroundColor(.secondary)
		}
		.frame(maxHeight: .infinity)
	}
	
	private func _problem(_ message: String) -> some View {
		VStack(spacing: 16) {
			Image(systemName: "appletv")
				.font(.largeTitle)
				.foregroundColor(.secondary)
			Text(verbatim: message)
				.multilineTextAlignment(.center)
				.textSelection(.enabled)
			Button(String.localized("Try Again")) { _remote.connect() }
				.buttonStyle(.bordered)
		}
		.frame(maxHeight: .infinity)
	}
	
	private func _codeEntry(_ problem: String?) -> some View {
		VStack(spacing: 16) {
			Text(.localized("Enter the code on your TV"))
				.font(.title2.weight(.semibold))
			Text(verbatim: problem ?? .localized("The remote pairs separately from installing. You only do this once."))
				.font(.subheadline)
				.foregroundColor(problem == nil ? .secondary : .red)
			TextField(String.localized("Code"), text: $_code)
				.keyboardType(.numberPad)
				.font(.largeTitle.monospacedDigit())
				.multilineTextAlignment(.center)
				.focused($_isCodeFocused)
				.padding(14)
				.background(
					RoundedRectangle(cornerRadius: 16, style: .continuous)
						.fill(Color(uiColor: .secondarySystemBackground))
				)
				.onChange(of: _code) { code in
					let digits = String(code.filter { $0.isASCII && $0.isNumber }.prefix(8))
					if digits != code { _code = digits }
				}
			Button {
				_remote.enter(_code)
				_code = ""
			} label: {
				Text(.localized("Pair"))
					.fontWeight(.semibold)
					.foregroundColor(KwillTheme.onTint)
					.frame(maxWidth: .infinity)
			}
			.buttonStyle(.borderedProminent)
			.controlSize(.large)
			.disabled(_code.count < 4)
		}
		.multilineTextAlignment(.center)
		.frame(maxHeight: .infinity)
		.onAppear { _isCodeFocused = true }
	}
	
	private var _controls: some View {
		VStack(spacing: 24) {
			if _usesArrows {
				TVArrows { _remote.press($0, isDown: $1) }
			} else {
				TVTrackpad(
					onTouch: { _remote.touch($0, phase: $1) },
					onSelect: { _remote.press(.select, isDown: $0) }
				)
			}
			HStack(spacing: 20) {
				_button(.back, icon: "chevron.backward", label: .localized("Back"))
				_button(.home, icon: "tv", label: .localized("Home"))
				_button(.playPause, icon: "playpause.fill", label: .localized("Play or Pause"))
			}
			HStack(spacing: 20) {
				_button(.volumeDown, icon: "speaker.minus.fill", label: .localized("Volume Down"))
				_button(.volumeUp, icon: "speaker.plus.fill", label: .localized("Volume Up"))
			}
		}
	}
	
	private func _button(_ button: CompanionLink.Button, icon: String, label: String) -> some View {
		TVRemoteButton(icon: icon, label: label) { _remote.press(button, isDown: $0) }
			.frame(height: 64)
	}
}

// MARK: - Buttons

/// Tells the TV when it's pressed and when it's let go, so holding it works like on a real remote
private struct TVRemoteButton: View {
	let icon: String
	let label: String
	let onPress: (Bool) -> Void
	
	// goes back by itself, even if iOS interrupts the touch
	@GestureState private var _isPressed = false
	
	var body: some View {
		Image(systemName: icon)
			.font(.title2)
			.foregroundColor(.primary)
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.background(
				Capsule().fill(Color(uiColor: _isPressed ? .tertiarySystemFill : .secondarySystemBackground))
			)
			.contentShape(Capsule())
			.scaleEffect(_isPressed ? 0.95 : 1)
			.animation(.easeOut(duration: 0.12), value: _isPressed)
			.gesture(
				DragGesture(minimumDistance: 0).updating($_isPressed) { _, state, _ in state = true }
			)
			.onChange(of: _isPressed) { isPressed in
				if isPressed { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
				onPress(isPressed)
			}
			.accessibilityElement(children: .ignore)
			.accessibilityLabel(Text(verbatim: label))
			.accessibilityAddTraits(.isButton)
			.accessibilityAction {
				onPress(true)
				onPress(false)
			}
	}
}

private struct TVArrows: View {
	let onPress: (CompanionLink.Button, Bool) -> Void
	
	var body: some View {
		VStack(spacing: 14) {
			_button(.up, icon: "chevron.up", label: .localized("Up"))
			HStack(spacing: 14) {
				_button(.left, icon: "chevron.left", label: .localized("Left"))
				_button(.select, icon: "circle.fill", label: .localized("Select"))
				_button(.right, icon: "chevron.right", label: .localized("Right"))
			}
			_button(.down, icon: "chevron.down", label: .localized("Down"))
		}
		.frame(maxHeight: .infinity)
	}
	
	private func _button(_ button: CompanionLink.Button, icon: String, label: String) -> some View {
		TVRemoteButton(icon: icon, label: label) { onPress(button, $0) }
			.frame(maxWidth: 110, maxHeight: 90)
	}
}

// MARK: - Trackpad

/// Swipes move, a tap selects, and holding still is a long press.
private struct TVTrackpad: View {
	let onTouch: (CGPoint, CompanionLink.TouchPhase) -> Void
	let onSelect: (Bool) -> Void
	
	private enum Kind {
		case undecided
		case moving
		case holding
	}
	
	@GestureState private var _isTouching = false
	@State private var _kind: Kind?
	@State private var _last = CGPoint.zero
	@State private var _lastSent = Date.distantPast
	@State private var _hold: Task<Void, Never>?
	
	var body: some View {
		GeometryReader { geometry in
			RoundedRectangle(cornerRadius: 32, style: .continuous)
				.fill(Color(uiColor: _isTouching ? .tertiarySystemFill : .secondarySystemBackground))
				.overlay {
					Text(.localized("Swipe to move, tap to select"))
						.font(.footnote)
						.foregroundColor(.secondary)
						.opacity(_isTouching ? 0 : 1)
				}
				.contentShape(Rectangle())
				.gesture(
					DragGesture(minimumDistance: 0)
						.updating($_isTouching) { _, state, _ in state = true }
						.onChanged { _changed($0, in: geometry.size) }
				)
		}
		.onChange(of: _isTouching) { isTouching in
			if !isTouching { _ended() }
		}
		.onDisappear { _ended() }
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(Text(.localized("Trackpad")))
		.accessibilityAction {
			onSelect(true)
			onSelect(false)
		}
	}
	
	private func _changed(_ value: DragGesture.Value, in size: CGSize) {
		guard size.width > 0, size.height > 0 else { return }
		func point(_ location: CGPoint) -> CGPoint {
			CGPoint(x: location.x / size.width, y: location.y / size.height)
		}
		if _kind == nil {
			_kind = .undecided
			_hold = Task { @MainActor in
				try? await Task.sleep(nanoseconds: 500_000_000)
				guard !Task.isCancelled, _kind == .undecided else { return }
				_kind = .holding
				UIImpactFeedbackGenerator(style: .medium).impactOccurred()
				onSelect(true)
			}
		}
		_last = point(value.location)
		
		switch _kind {
		case .undecided where hypot(value.translation.width, value.translation.height) > 10:
			_hold?.cancel()
			_kind = .moving
			onTouch(point(value.startLocation), .began)
		case .moving where Date().timeIntervalSince(_lastSent) >= 0.016:
			_lastSent = Date()
			onTouch(_last, .moved)
		default:
			break
		}
	}
	
	private func _ended() {
		_hold?.cancel()
		_hold = nil
		switch _kind {
		case .moving:
			onTouch(_last, .ended)
		case .holding:
			onSelect(false)
		case .undecided:
			UIImpactFeedbackGenerator(style: .light).impactOccurred()
			onSelect(true)
			onSelect(false)
		case nil:
			break
		}
		_kind = nil
	}
}
