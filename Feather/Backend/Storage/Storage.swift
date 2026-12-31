//
//  Persistence.swift
//  Feather
//
//  Created by samara on 10.04.2025.
//

import CoreData
import Foundation

// MARK: - Storage
final class Storage: ObservableObject {
	static let shared = Storage()
	let container: NSPersistentContainer
	
	private let _name: String = "Feather"

	init(inMemory: Bool = false) {
		container = NSPersistentContainer(name: _name)

		if inMemory {
			container.persistentStoreDescriptions.first?.url =
				URL(fileURLWithPath: "/dev/null")
		}
		
		container.persistentStoreDescriptions.first?.shouldMigrateStoreAutomatically = true
		container.persistentStoreDescriptions.first?.shouldInferMappingModelAutomatically = true

		_loadPersistentStoreAggressively()
		container.viewContext.automaticallyMergesChangesFromParent = true
		container.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
	}

	var context: NSManagedObjectContext {
		container.viewContext
	}
	
	func saveContext() {
		DispatchQueue.main.async {
			if self.context.hasChanges {
				try? self.context.save()
			}
		}
	}
	
	func clearContext<T: NSManagedObject>(request: NSFetchRequest<T>) {
		let deleteRequest = NSBatchDeleteRequest(fetchRequest: (request as? NSFetchRequest<NSFetchRequestResult>)!)
		_ = try? context.execute(deleteRequest)
	}
	
	func countContent<T: NSManagedObject>(for type: T.Type) -> String {
		let request = T.fetchRequest()
		return "\((try? context.count(for: request)) ?? 0)"
	}

	/// Set when the database couldn't be opened and a new one was started
	static let damagedKey = "Kwill.libraryWasDamaged"
	
	private func _loadPersistentStoreAggressively() {
		guard let (first, url) = _load() else { return }
		// some problems pass by themselves
		guard let (error, _) = _load() else { return }
		
		// The database is fine, but iOS can't open it right now. Stopping loses nothing.
		if _isTemporary(first) || _isTemporary(error) || _isLocked(url) {
			fatalError("Kwill's database can't be opened right now: \(error)")
		}
		
		_setAside(storeAt: url)
		if let (error, _) = _load() {
			fatalError("Core Data unrecoverable: \(error)")
		}
		UserDefaults.standard.set(true, forKey: Self.damagedKey)
	}
	
	/// - Returns: What went wrong and where the database is, or nil when it opened
	private func _load() -> (error: Error, url: URL?)? {
		var problem: (error: Error, url: URL?)?
		container.loadPersistentStores { description, error in
			if let error {
				problem = (error, description.url)
			}
		}
		return problem
	}
	
	/// Until the iPhone is unlocked for the first time, the file is there but can't be read.
	private func _isLocked(_ url: URL?) -> Bool {
		guard let url, FileManager.default.fileExists(atPath: url.path) else { return false }
		return (try? FileHandle(forReadingFrom: url)) == nil
	}
	
	/// The database is in use, or the iPhone is out of space.
	private func _isTemporary(_ error: Error) -> Bool {
		let error = error as NSError
		if error.domain == NSCocoaErrorDomain, error.code == NSFileWriteOutOfSpaceError {
			return true
		}
		// busy, locked, full
		if let code = error.userInfo[NSSQLiteErrorDomain] as? Int, [5, 6, 13].contains(code & 0xff) {
			return true
		}
		return (error.userInfo[NSUnderlyingErrorKey] as? Error).map { _isTemporary($0) } ?? false
	}
	
	/// Makes room for a new database without deleting anything, so apps and certificates
	/// can still be recovered.
	private func _setAside(storeAt url: URL?) {
		let manager = FileManager.default
		let folder = URL.documentsDirectory.appendingPathComponent("Damaged Library \(UUID().uuidString.prefix(8))", isDirectory: true)
		try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
		
		var items = [manager.signed, manager.unsigned, manager.certificates]
		if let url {
			items += ["", "-wal", "-shm"].map {
				url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + $0)
			}
		}
		for item in items where manager.fileExists(atPath: item.path) {
			try? manager.moveItem(at: item, to: folder.appendingPathComponent(item.lastPathComponent))
		}
		for item in [manager.signed, manager.unsigned, manager.certificates] {
			try? manager.createDirectory(at: item, withIntermediateDirectories: true)
		}
	}
}
