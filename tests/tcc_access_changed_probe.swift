// Reports how macOS announces a change to TCC permissions, which iTermIT2ParentGrants relies on.
//
// Listens for com.apple.tcc.access.changed both as a distributed notification and through
// notify(3), and prints each one that arrives. Run it, then change a permission in another
// terminal, for example:
//
//   swiftc -o /tmp/tcc_probe tests/tcc_access_changed_probe.swift && /tmp/tcc_probe
//   tccutil reset AppleEvents com.example.does-not-exist
//
// It exits after 60 seconds.

import Foundation
import notify

let name = "com.apple.tcc.access.changed"

DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name),
                                                    object: nil,
                                                    queue: .main) { note in
    print("distributed notification: object=\(String(describing: note.object)) userInfo=\(String(describing: note.userInfo))")
    fflush(stdout)
}

var token: Int32 = 0
let status = notify_register_dispatch(name, &token, DispatchQueue.main) { _ in
    print("notify(3)")
    fflush(stdout)
}
print("listening (notify_register_dispatch status \(status))")
fflush(stdout)

DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
    exit(0)
}
RunLoop.main.run()
