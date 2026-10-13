#if os(Linux)
import CircuiteFoundation
import CircuiteFoundationCrypto
@testable import CircuiteFoundationFileSystem
import Foundation
import Glibc
import Testing

@Suite(.timeLimit(.minutes(1)))
struct POSIXDirectoryRecordTests {
  enum ScanError: Error, Equatable { case quota }

  @Test func actualRecordExtentCanExceedImportedNameTuple() throws {
    let payload = [UInt8](repeating: 97, count: 600) + [0]
    try withRecord(payload) { record in
      var charged: UInt64 = 0
      let count = try POSIXDirectoryRecord.withNameBytes(record, charge: { charged += $0 }) { bytes in
        #expect(bytes.allSatisfy { $0 == 97 })
        return bytes.count
      }
      #expect(count == 600)
      #expect(charged == 601)
    }
  }

  @Test func truncatedAndUnterminatedRecordsNeverEnterCallback() throws {
    try withRecord([97, 98]) { record in
      var entered = false
      var charged: UInt64 = 0
      #expect(throws: POSIXDirectoryRecord.RecordError.unterminatedName) {
        try POSIXDirectoryRecord.withNameBytes(record, charge: { charged += $0 }) { _ in entered = true }
      }
      #expect(!entered)
      #expect(charged == 2)
      let offset = try #require(MemoryLayout<dirent>.offset(of: \dirent.d_name))
      for length in [0, offset] {
        record.pointee.d_reclen = UInt16(length)
        #expect(throws: POSIXDirectoryRecord.RecordError.invalidNameExtent) {
          try POSIXDirectoryRecord.withNameBytes(record, charge: { _ in Issue.record("Invalid record scanned") }) {
            _ in entered = true
          }
        }
      }
      #expect(!entered)
    }
  }

  @Test func scanQuotaRefusesBeforeFurtherReadOrCallback() throws {
    try withRecord([97, 98, 0]) { record in
      var admitted: UInt64 = 0
      var entered = false
      #expect(throws: ScanError.quota) {
        try POSIXDirectoryRecord.withNameBytes(record, charge: { amount in
          guard admitted + amount <= 1 else { throw ScanError.quota }
          admitted += amount
        }) { _ in entered = true }
      }
      #expect(admitted == 1)
      #expect(!entered)
    }
  }

  @Test func linuxInventoryBorrowsRealRecordsAndCountsInvalidUTF8() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer {
      do { try FileManager.default.removeItem(at: directory) }
      catch { Issue.record("Fixture cleanup failed: \(error)") }
    }
    let longName = String(repeating: "a", count: 255)
    try Data("observed".utf8).write(to: directory.appendingPathComponent(longName))
    let descriptor = directory.path.withCString { Glibc.open($0, O_RDONLY | O_DIRECTORY | O_CLOEXEC) }
    #expect(descriptor >= 0)
    let invalidName: [CChar] = [CChar(bitPattern: 0xff), 0]
    let invalidDescriptor = try invalidName.withUnsafeBufferPointer {
      let address = try #require($0.baseAddress)
      return Glibc.openat(descriptor, address, O_CREAT | O_WRONLY | O_CLOEXEC, 0o600)
    }
    try POSIXArtifactFile.close(descriptor)
    #expect(invalidDescriptor >= 0)
    try POSIXArtifactFile.close(invalidDescriptor)
    let rootID = try ArtifactRootID(rawValue: "linux-record")
    let root = try ArtifactRootCapability(rootID: rootID, directoryURL: directory, digester: SHA256ContentDigester())
    let intent = try ArtifactDirectoryInventoryIntent(rootID: rootID, maximumVisitedEntryCount: 10,
      maximumDepth: 1, maximumResultCount: 10, maximumWorkUnitCount: 10_000,
      maximumDurationNanoseconds: 5_000_000_000)
    let first = try await root.enumerate(intent)
    let second = try await root.enumerate(intent)
    try await root.close().wait()
    #expect(first.entries == second.entries)
    #expect(first.entries.map { $0.relativePath.segments } == [[longName]])
    #expect(first.progress.visitedEntryCount == 4)
    #expect(throws: POSIXArtifactFileError.self) { try POSIXArtifactFile.close(-1) }
  }

  private func withRecord<Result>(_ payload: [UInt8], _ body: (UnsafeMutablePointer<dirent>) throws -> Result)
    throws -> Result {
    let offset = try #require(MemoryLayout<dirent>.offset(of: \dirent.d_name))
    let recordCount = offset + payload.count
    let allocation = UnsafeMutableRawPointer.allocate(byteCount: max(recordCount, MemoryLayout<dirent>.size),
                                                       alignment: MemoryLayout<dirent>.alignment)
    let record = allocation.bindMemory(to: dirent.self, capacity: 1)
    record.initialize(to: dirent())
    defer { record.deinitialize(count: 1); allocation.deallocate() }
    record.pointee.d_reclen = UInt16(recordCount)
    // The fixture owns the complete initialized allocation; its scoped borrow cannot escape.
    payload.withUnsafeBytes { bytes in
      allocation.advanced(by: offset).copyMemory(from: bytes.baseAddress!, byteCount: bytes.count)
    }
    return try body(record)
  }
}
#endif
