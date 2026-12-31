// Temporary. Starts a program that macOS then treats like an app that a person has opened, and not like part of this script.
import Darwin
@_silgen_name("responsibility_spawnattrs_setdisclaim") func setDisclaim(_ attributes: UnsafeMutablePointer<posix_spawnattr_t?>, _ value: Int32) -> Int32
var attributes: posix_spawnattr_t?
posix_spawnattr_init(&attributes)
_ = setDisclaim(&attributes, 1)
posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETEXEC))
var arguments: [UnsafeMutablePointer<CChar>?] = CommandLine.arguments.dropFirst().map { strdup($0) } + [nil]
var process: pid_t = 0
print("posix_spawn:", String(cString: strerror(posix_spawn(&process, arguments[0]!, nil, &attributes, &arguments, environ))))
