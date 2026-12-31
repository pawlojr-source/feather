//
//  BackgroundAudioManager.swift
//  Feather
//
//  Created by Nagata Asami on 12/10/25.
//

#if !targetEnvironment(macCatalyst)

import AVFoundation
import OSLog

class BackgroundAudioManager {
	static let shared = BackgroundAudioManager()
	private let _engine = AVAudioEngine()
	private var _silence: AVAudioSourceNode?
	
	/// While pairing, something else finishing must not put Kwill to sleep
	var isHeld = false
	
	var isPlaying: Bool { _engine.isRunning }

	private init() {}
	
	func start() {
		do {
			let session = AVAudioSession.sharedInstance()
			
			try session.setCategory(.playback, options: [.mixWithOthers])
			try session.setActive(true)
			if _engine.isRunning { return }
			if let old = _silence {
				// one is enough, however often this starts
				_engine.detach(old)
				_silence = nil
			}
			let silence = AVAudioSourceNode { _, _, frameCount, audioBufferList -> OSStatus in
				let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
				for buffer in ablPointer {
					memset(buffer.mData, 0, Int(buffer.mDataByteSize))
				}
				return noErr
			}
			
			_engine.attach(silence)
			_silence = silence
			_engine.connect(silence, to: _engine.mainMixerNode, format: nil)
			try _engine.start()
		} catch {
			Logger.misc.error("Couldn't stay awake in the background: \(error.localizedDescription)")
		}
	}
	
	func stop() {
		guard !isHeld else { return }
		_engine.stop()
		try? AVAudioSession.sharedInstance().setActive(false)
	}
}

#endif
