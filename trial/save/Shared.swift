import Foundation

@objc protocol SaveService {
    /// Shows macOS's window for a file ("file") or a folder ("folder"), writes `picture` there and says what else it may do.
    func save(_ picture: Data, called name: String, in folder: String, way: String, reply: @escaping @Sendable (String) -> Void)
}

/// What the system says to one attempt.
func said(_ what: String, _ attempt: () -> Int32) -> String {
    errno = 0
    let result = attempt()
    return "\(what): \(result >= 0 ? "ALLOWED" : String(cString: strerror(errno)))"
}

func probe(_ path: String, _ flags: Int32) -> Int32 {
    let file = open(path, flags, 0o644)
    if file >= 0 { close(file) }
    return file
}

/// What a file looks like from outside.
func about(_ path: String) -> String {
    var it = stat()
    guard lstat(path, &it) == 0 else { return String(cString: strerror(errno)) }
    return "inode \(it.st_ino) bytes \(it.st_size) changed \(it.st_mtimespec.tv_sec).\(it.st_mtimespec.tv_nsec) state \(it.st_ctimespec.tv_sec).\(it.st_ctimespec.tv_nsec)"
}
