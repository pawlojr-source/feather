//
//  LocalTLSServer.swift
//  Kwill
//

import Foundation
import NIOCore
import NIOPosix
import NIOSSL
import NIOTLS

/// Handles HTTPS on this device and passes requests to the plain server behind it.
///
/// Vapor doesn't report failed secure handshakes, so this sits in front of it and
/// logs every connection.
final class LocalTLSServer {
	private let _group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
	private let _port: Int
	private let _backendPort: Int
	private let _tls: TLSConfiguration
	private let _log: InstallLog
	private var _channels: [Channel] = []
	private var _isStopped = false
	
	init(port: Int, backendPort: Int, tls: TLSConfiguration, log: InstallLog) {
		self._port = port
		self._backendPort = backendPort
		self._tls = tls
		self._log = log
	}
	
	deinit {
		stop()
	}
	
	func start() throws {
		var configuration = _tls
		configuration.applicationProtocols = ["http/1.1"]
		let context = try NIOSSLContext(configuration: configuration)
		let counter = ConnectionCounter()
		let log = _log
		let backendPort = _backendPort
		
		let bootstrap = ServerBootstrap(group: _group)
			.serverChannelOption(ChannelOptions.backlog, value: 64)
			.serverChannelOption(ChannelOptions.socket(SocketOptionLevel(SOL_SOCKET), SO_REUSEADDR), value: 1)
			.childChannelInitializer { channel in
				let id = counter.next()
				log.connected(id, from: channel.remoteAddress?.description ?? "unknown")
				
				return ClientBootstrap(group: channel.eventLoop)
					.connect(host: "127.0.0.1", port: backendPort)
					.flatMap { backend -> EventLoopFuture<Void> in
						do {
							let (front, back) = RelayHandler.pair()
							try channel.pipeline.syncOperations.addHandlers([
								HelloLogger(id: id, log: log),
								NIOSSLServerHandler(context: context),
								HandshakeLogger(id: id, log: log),
								front
							])
							try backend.pipeline.syncOperations.addHandler(back)
							return channel.eventLoop.makeSucceededFuture(())
						} catch {
							log.note("Connection \(id): couldn't be set up, \(error)")
							backend.close(promise: nil)
							return channel.eventLoop.makeFailedFuture(error)
						}
					}
			}
			.childChannelOption(ChannelOptions.socket(IPPROTO_TCP_LEVEL, TCP_NODELAY), value: 1)
		
		_channels.append(try bootstrap.bind(host: "127.0.0.1", port: _port).wait())
		log.note("Listening on 127.0.0.1 port \(_port)")
		
		// localhost can also mean ::1
		if let channel = try? bootstrap.bind(host: "::1", port: _port).wait() {
			_channels.append(channel)
			log.note("Listening on ::1 port \(_port)")
		} else {
			log.note("Couldn't listen on ::1")
		}
	}
	
	func stop() {
		guard !_isStopped else { return }
		_isStopped = true
		_channels.forEach { $0.close(promise: nil) }
		_group.shutdownGracefully(queue: .global()) { _ in }
	}
}

private let IPPROTO_TCP_LEVEL = SocketOptionLevel(IPPROTO_TCP)

// MARK: - Counter
private final class ConnectionCounter: @unchecked Sendable {
	private let _lock = NSLock()
	private var _value = 0
	
	func next() -> Int {
		_lock.lock()
		defer { _lock.unlock() }
		_value += 1
		return _value
	}
}

// MARK: - Logging handlers

/// Sits before the TLS handler, so it sees raw bytes.
private final class HelloLogger: ChannelInboundHandler {
	typealias InboundIn = ByteBuffer
	typealias InboundOut = ByteBuffer
	
	private let _id: Int
	private let _log: InstallLog
	private var _hasLogged = false
	
	init(id: Int, log: InstallLog) {
		self._id = id
		self._log = log
	}
	
	func channelRead(context: ChannelHandlerContext, data: NIOAny) {
		if !_hasLogged {
			_hasLogged = true
			_log.hello(_id, bytes: unwrapInboundIn(data).readableBytes)
		}
		context.fireChannelRead(data)
	}
}

/// Sits after the TLS handler, so it sees handshake results.
private final class HandshakeLogger: ChannelInboundHandler {
	typealias InboundIn = ByteBuffer
	typealias InboundOut = ByteBuffer
	
	private let _id: Int
	private let _log: InstallLog
	private var _isSecured = false
	
	init(id: Int, log: InstallLog) {
		self._id = id
		self._log = log
	}
	
	func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
		if let event = event as? TLSUserEvent, case .handshakeCompleted = event {
			_isSecured = true
			_log.secured(_id)
		}
		context.fireUserInboundEventTriggered(event)
	}
	
	func errorCaught(context: ChannelHandlerContext, error: Error) {
		let stage = _isSecured ? "after" : "during"
		_log.note("Connection \(_id): error \(stage) the secure handshake, \(error)")
		context.fireErrorCaught(error)
	}
	
	func channelInactive(context: ChannelHandlerContext) {
		let stage = _isSecured ? "" : " before the secure handshake finished"
		_log.note("Connection \(_id): closed\(stage)")
		context.fireChannelInactive()
	}
}

// MARK: - Relay

/// Passes data between two channels on the same event loop, without reading faster
/// than the other side can write.
private final class RelayHandler: ChannelDuplexHandler {
	typealias InboundIn = NIOAny
	typealias OutboundIn = NIOAny
	typealias OutboundOut = NIOAny
	
	private var _partner: RelayHandler?
	private var _context: ChannelHandlerContext?
	private var _hasPendingRead = false
	
	static func pair() -> (RelayHandler, RelayHandler) {
		let first = RelayHandler()
		let second = RelayHandler()
		first._partner = second
		second._partner = first
		return (first, second)
	}
	
	func handlerAdded(context: ChannelHandlerContext) {
		_context = context
	}
	
	func handlerRemoved(context: ChannelHandlerContext) {
		_context = nil
		_partner = nil
	}
	
	func channelRead(context: ChannelHandlerContext, data: NIOAny) {
		_partner?._context?.write(data, promise: nil)
	}
	
	func channelReadComplete(context: ChannelHandlerContext) {
		_partner?._context?.flush()
	}
	
	func channelInactive(context: ChannelHandlerContext) {
		_partner?._closeAfterWrites()
	}
	
	func errorCaught(context: ChannelHandlerContext, error: Error) {
		context.close(promise: nil)
	}
	
	func channelWritabilityChanged(context: ChannelHandlerContext) {
		if context.channel.isWritable {
			_partner?._resumeReading()
		}
	}
	
	func read(context: ChannelHandlerContext) {
		if let partner = _partner?._context, !partner.channel.isWritable {
			_hasPendingRead = true
		} else {
			context.read()
		}
	}
	
	private func _resumeReading() {
		guard _hasPendingRead else { return }
		_hasPendingRead = false
		_context?.read()
	}
	
	/// An empty write finishes only after everything queued before it.
	private func _closeAfterWrites() {
		guard let context = _context else { return }
		let promise = context.eventLoop.makePromise(of: Void.self)
		promise.futureResult.whenComplete { _ in
			context.close(promise: nil)
		}
		context.writeAndFlush(NIOAny(context.channel.allocator.buffer(capacity: 0)), promise: promise)
	}
}
