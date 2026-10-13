#if canImport(Darwin)
import Darwin
#elseif os(Linux)
import Glibc
#endif

/// Borrows a libc-owned directory record only until the next readdir call.
enum POSIXDirectoryRecord {
  enum RecordError: Error, Equatable {
    case invalidNameExtent
    case unterminatedName
  }

  // The directory stream owns the initialized record; no pointer escapes the callback.
  // Linux d_reclen bounds the actual allocation, which may exceed sizeof(dirent).
  // Reading bytes does not rebind memory or mutate it; scan work precedes each read.
  static func withNameBytes<Result>(
    _ record: UnsafeMutablePointer<dirent>,
    charge: (UInt64) throws -> Void,
    _ body: (UnsafeRawBufferPointer) throws -> Result
  ) throws -> Result {
#if canImport(Darwin)
    let count = Int(record.pointee.d_namlen)
    return try withUnsafeBytes(of: &record.pointee.d_name) { bytes in
      guard count < bytes.count else { throw RecordError.invalidNameExtent }
      try charge(UInt64(count))
      return try body(UnsafeRawBufferPointer(rebasing: bytes.prefix(count)))
    }
#elseif os(Linux)
    guard let offset = MemoryLayout<dirent>.offset(of: \dirent.d_name) else {
      throw RecordError.invalidNameExtent
    }
    let recordCount = Int(record.pointee.d_reclen)
    guard offset < recordCount else { throw RecordError.invalidNameExtent }
    let bytes = UnsafeRawBufferPointer(start: UnsafeRawPointer(record).advanced(by: offset),
                                      count: recordCount - offset)
    for index in bytes.indices {
      try charge(1)
      if bytes[index] == 0 {
        return try body(UnsafeRawBufferPointer(rebasing: bytes.prefix(index)))
      }
    }
    throw RecordError.unterminatedName
#endif
  }
}
