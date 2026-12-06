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
    private enum Payload {
        // The serialized message, parsed and described the first time the console reads it.
        case serialized(Data)
        // A message that could not be serialized, described when the call was made.
        case unserializable(String)
        // The text has been computed and the payload released.
        case consumed
    }

    private static let dateFormatter = DateFormatter.cacheableFormatter(template: "Ld jj:mm:ssSSS")
    private let date = Date()
    private let fromClient: Bool
    private var payload: Payload

    @objc(initWithData:fromClient:)
    init(data: Data, fromClient: Bool) {
        self.payload = .serialized(data)
        self.fromClient = fromClient
    }

    // Use this when serializing the message failed. Unserializable messages are rare,
    // so describing one right away does not cost much.
    @objc(initWithUnserializableMessage:fromClient:)
    init(unserializableMessage message: GPBMessage, fromClient: Bool) {
        self.payload = .unserializable("Could not serialize this message:\n\(message.description)")
        self.fromClient = fromClient
    }

    @objc(timestampForDate:)
    static func timestamp(for date: Date) -> String {
        return dateFormatter.string(from: date)
    }

    // Filtering rereads the whole history. Keep the text and release both
    // the serialized message and the temporary protobuf objects after each call.
    @objc private(set) lazy var text: String = autoreleasepool {
        defer { payload = .consumed }
        let timestamp = ScriptHistoryCall.timestamp(for: date)
        let direction = fromClient ? "Script → iTerm2" : "Script ← iTerm2"
        return "\(direction) \(timestamp):\n\(body)\n\n"
    }

    private var body: String {
        switch payload {
        case .serialized(let data):
            do {
                if fromClient {
                    return try ITMClientOriginatedMessage.parse(from: data).description
                }
                return try ITMServerOriginatedMessage.parse(from: data).description
            } catch {
                DLog("Failed to parse \(data.count) bytes for the Script Console: \(error)")
                return "Could not parse this \(data.count)-byte message: \(error.localizedDescription)"
            }
        case .unserializable(let description):
            return description
        case .consumed:
            it_fatalError("Script Console call text was requested after its payload was released")
        }
    }
}
