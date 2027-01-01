//
//  SRP.swift
//  Kwill
//

import CryptoKit
import Foundation

/// Proves to an Apple TV that the code on its screen was typed in, without sending the
/// code. This is SRP-6a with SHA-512, the way HomeKit uses it. iOS has nothing for it.
enum SRP {
	struct Answer {
		let publicKey: Data
		let proof: Data
		/// What the TV has to answer with, if it knows the code too
		let expectedProof: Data
		/// The secret both sides have now
		let key: Data
	}
	
	/// Takes a moment, so don't call this on the main thread.
	/// - Returns: Nil if the TV's key can't be right
	static func answer(code: String, salt: Data, serverKey: Data) -> Answer? {
		let field = Montgomery(modulus: _prime)
		let generator = BigNumber.limbs(Data([5]), count: _size)
		let server = BigNumber.limbs(serverKey, count: _size)
		guard
			serverKey.count <= _byteCount,
			BigNumber.isLess(server, _prime),
			server.contains(where: { $0 != 0 })
		else {
			return nil
		}
		
		// a key that starts with a zero could be written in two ways, so those are left out
		var secret = Data()
		var publicKey = Data([0])
		while publicKey.first == 0 {
			secret = Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })
			publicKey = BigNumber.bytes(field.power(generator, BigNumber.limbs(secret, count: 8)))
		}
		
		let paddedGenerator = Data(repeating: 0, count: _byteCount - 1) + Data([5])
		let paddedServer = Data(repeating: 0, count: _byteCount - serverKey.count) + serverKey
		let multiplier = BigNumber.limbs(_hash(BigNumber.bytes(_prime), paddedGenerator), count: _size)
		let scramble = BigNumber.limbs(_hash(publicKey, paddedServer), count: 16)
		let password = BigNumber.limbs(_hash(salt, _hash(Data("\(_user):\(code)".utf8))), count: 16)
		
		// (B - k * g^x) ^ (a + u * x)
		let verifier = field.multiply(multiplier, field.power(generator, password))
		let base = field.subtract(server, verifier)
		let exponent = BigNumber.multiply(scramble, password, adding: BigNumber.limbs(secret, count: 8))
		let key = _hash(BigNumber.bytes(field.power(base, exponent)))
		
		let mixed = zip(_hash(BigNumber.bytes(_prime)), _hash(Data([5]))).map { $0 ^ $1 }
		let proof = _hash(Data(mixed), _hash(Data(_user.utf8)), salt, publicKey, serverKey, key)
		return Answer(
			publicKey: publicKey,
			proof: proof,
			expectedProof: _hash(publicKey, proof, key),
			key: key
		)
	}
	
	private static func _hash(_ parts: Data...) -> Data {
		var hash = SHA512()
		for part in parts { hash.update(data: part) }
		return Data(hash.finalize())
	}
	
	private static let _user = "Pair-Setup"
	private static let _byteCount = 384
	private static let _size = 96
	
	/// The 3072-bit group from RFC 5054
	private static let _prime: [UInt32] = {
		let digits = Array("""
		FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD129024E088A67CC74
		020BBEA63B139B22514A08798E3404DDEF9519B3CD3A431B302B0A6DF25F1437
		4FE1356D6D51C245E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7ED
		EE386BFB5A899FA5AE9F24117C4B1FE649286651ECE45B3DC2007CB8A163BF05
		98DA48361C55D39A69163FA8FD24CF5F83655D23DCA3AD961C62F356208552BB
		9ED529077096966D670C354E4ABC9804F1746C08CA18217C32905E462E36CE3B
		E39E772C180E86039B2783A2EC07A28FB5C55DF06F4C52C9DE2BCBF695581718
		3995497CEA956AE515D2261898FA051015728E5A8AAAC42DAD33170D04507A33
		A85521ABDF1CBA64ECFB850458DBEF0A8AEA71575D060C7DB3970F85A6E1E4C7
		ABF5AE8CDB0933D71E8C94E04A25619DCEE3D2261AD2EE6BF12FFA06D98A0864
		D87602733EC86A64521F2B18177B200CBBE117577A615D6C770988C0BAD946E2
		08E24FA074E5AB3143DB5BFCE0FD108E4B82D120A93AD2CAFFFFFFFFFFFFFFFF
		""".filter { !$0.isWhitespace })
		let bytes = stride(from: 0, to: digits.count, by: 2).compactMap { UInt8(String(digits[$0...($0 + 1)]), radix: 16) }
		return BigNumber.limbs(Data(bytes), count: _size)
	}()
}

/// Large numbers as 32-bit pieces, the smallest first
enum BigNumber {
	/// - Parameter bytes: The largest first. Anything that doesn't fit in `count` pieces is dropped.
	static func limbs(_ bytes: Data, count: Int) -> [UInt32] {
		var limbs = [UInt32](repeating: 0, count: count)
		for (index, byte) in bytes.reversed().enumerated() where index / 4 < count {
			limbs[index / 4] |= UInt32(byte) << UInt32(8 * (index % 4))
		}
		return limbs
	}
	
	static func bytes(_ limbs: [UInt32]) -> Data {
		var bytes = Data(capacity: limbs.count * 4)
		for limb in limbs.reversed() {
			for shift: UInt32 in [24, 16, 8, 0] {
				bytes.append(UInt8(truncatingIfNeeded: limb >> shift))
			}
		}
		return bytes
	}
	
	static func isLess(_ a: [UInt32], _ b: [UInt32]) -> Bool {
		for index in a.indices.reversed() where a[index] != b[index] {
			return a[index] < b[index]
		}
		return false
	}
	
	/// a * b + c, for a c that's no longer than the others
	static func multiply(_ a: [UInt32], _ b: [UInt32], adding c: [UInt32]) -> [UInt32] {
		var result = c + [UInt32](repeating: 0, count: a.count + b.count + 1 - c.count)
		for i in a.indices {
			var carry: UInt64 = 0
			for j in b.indices {
				let sum = UInt64(result[i + j]) + UInt64(a[i]) * UInt64(b[j]) + carry
				result[i + j] = UInt32(truncatingIfNeeded: sum)
				carry = sum >> 32
			}
			var place = i + b.count
			while carry != 0 {
				let sum = UInt64(result[place]) + carry
				result[place] = UInt32(truncatingIfNeeded: sum)
				carry = sum >> 32
				place += 1
			}
		}
		return result
	}
}

/// Arithmetic that wraps around at an odd number, without ever dividing
struct Montgomery {
	private let _modulus: [UInt32]
	private let _inverse: UInt32
	/// R squared, which turns numbers into the form this works with
	private let _square: [UInt32]
	
	init(modulus: [UInt32]) {
		_modulus = modulus
		var inverse: UInt32 = 1
		for _ in 0..<5 {
			inverse = inverse &* (2 &- modulus[0] &* inverse)
		}
		_inverse = 0 &- inverse
		
		var square = [UInt32](repeating: 0, count: modulus.count)
		square[0] = 1
		for _ in 0..<(2 * 32 * modulus.count) {
			square = Self._double(square, modulus)
		}
		_square = square
	}
	
	func multiply(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
		_reduce(_reduce(a, _square), b)
	}
	
	/// a - b, for numbers that are both below the modulus
	func subtract(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
		guard BigNumber.isLess(a, b) else { return Self._minus(a, b) }
		return Self._minus(_modulus, Self._minus(b, a))
	}
	
	func power(_ base: [UInt32], _ exponent: [UInt32]) -> [UInt32] {
		var one = [UInt32](repeating: 0, count: _modulus.count)
		one[0] = 1
		let factor = _reduce(base, _square)
		var result = _reduce(one, _square)
		for limb in exponent.reversed() {
			for bit in (0..<UInt32(32)).reversed() {
				result = _reduce(result, result)
				if (limb >> bit) & 1 == 1 {
					result = _reduce(result, factor)
				}
			}
		}
		return _reduce(result, one)
	}
	
	/// a * b / R
	private func _reduce(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
		let size = _modulus.count
		var total = [UInt32](repeating: 0, count: size + 2)
		for i in 0..<size {
			let digit = UInt64(a[i])
			var carry: UInt64 = 0
			for j in 0..<size {
				let sum = UInt64(total[j]) + digit * UInt64(b[j]) + carry
				total[j] = UInt32(truncatingIfNeeded: sum)
				carry = sum >> 32
			}
			let top = UInt64(total[size]) + carry
			total[size] = UInt32(truncatingIfNeeded: top)
			total[size + 1] = UInt32(truncatingIfNeeded: top >> 32)
			
			let factor = UInt64(total[0] &* _inverse)
			carry = (UInt64(total[0]) + factor * UInt64(_modulus[0])) >> 32
			for j in 1..<size {
				let sum = UInt64(total[j]) + factor * UInt64(_modulus[j]) + carry
				total[j - 1] = UInt32(truncatingIfNeeded: sum)
				carry = sum >> 32
			}
			let rest = UInt64(total[size]) + carry
			total[size - 1] = UInt32(truncatingIfNeeded: rest)
			total[size] = total[size + 1] &+ UInt32(truncatingIfNeeded: rest >> 32)
		}
		let result = Array(total[0..<size])
		let isTooLarge = total[size] != 0 || !BigNumber.isLess(result, _modulus)
		return isTooLarge ? Self._minus(result, _modulus) : result
	}
	
	/// Wraps around if b is larger
	private static func _minus(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
		var result = a
		var borrow: UInt64 = 0
		for index in a.indices {
			let difference = UInt64(a[index]) &- UInt64(b[index]) &- borrow
			result[index] = UInt32(truncatingIfNeeded: difference)
			borrow = difference >> 63
		}
		return result
	}
	
	private static func _double(_ a: [UInt32], _ modulus: [UInt32]) -> [UInt32] {
		var result = a
		var carry: UInt32 = 0
		for index in a.indices {
			result[index] = (a[index] << 1) | carry
			carry = a[index] >> 31
		}
		return carry != 0 || !BigNumber.isLess(result, modulus) ? _minus(result, modulus) : result
	}
}
