//
//  iTermScriptHistoryCall.swift
//  iTerm2SharedARC
//

import Foundation

// A message between a script and iTerm2, as the Script Console's Calls tab shows it.
//
// A protobuf description can be much larger than the serialized message.
// Keep the bytes and the time of the call until the console reads it.
@objc(iTermScriptHistoryCall)
class ScriptHistoryCall: NSObject {
    private static let dateFormatter = DateFormatter.cacheableFormatter(template: "Ld jj:mm:ssSSS")
    private let date = Date()
    private let fromClient: Bool
    private var data: Data

    @objc(initWithData:fromClient:)
    init(data: Data, fromClient: Bool) {
        self.data = data
        self.fromClient = fromClient
    }

    @objc(timestampForDate:)
    static func timestamp(for date: Date) -> String {
        return dateFormatter.string(from: date)
    }

    // Filtering rereads the whole history. Keep the text and release both
    // the serialized message and the temporary protobuf objects after each call.
    @objc private(set) lazy var text: String = autoreleasepool {
        defer { data = Data() }
        let timestamp = ScriptHistoryCall.timestamp(for: date)
        if fromClient {
            let message = try? ITMClientOriginatedMessage.parse(from: data)
            return "Script → iTerm2 \(timestamp):\n\(message?.description ?? "")\n\n"
        } else {
            let message = try? ITMServerOriginatedMessage.parse(from: data)
            return "Script ← iTerm2 \(timestamp):\n\(message?.description ?? "")\n\n"
        }
    }
}
