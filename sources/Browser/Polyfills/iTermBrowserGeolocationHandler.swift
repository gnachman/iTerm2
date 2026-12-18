//
//  iTermBrowserGeolocationHandler.swift
//  iTerm2
//
//  Created by George Nachman on 6/22/25.
//

import CoreLocation
import WebKit

@MainActor
class iTermBrowserGeolocationHandler: NSObject {
    private static var instances = [iTermBrowserUser: iTermBrowserGeolocationHandler]()
    static func instance(for user: iTermBrowserUser) -> iTermBrowserGeolocationHandler? {
        if let existing = instances[user] {
            return existing
        }
        let instance = iTermBrowserGeolocationHandler(user: user)
        instances[user] = instance
        return instance
    }

    static let messageHandlerName = "iTermGeolocation"

    // When this is set, the handler never starts or stops Core Location
    // updates, so that tests can deliver locations themselves by calling
    // locationManager(_:didUpdateLocations:). It is read only on the main
    // actor. False by default.
    static var coreLocationIsDetachedForTesting = false

    // When this is set, it is called with the type of each message from a
    // page once the handler has finished acting on it. Tests set it. It is
    // read only on the main actor. Nil by default.
    static var messageHandledRecorderForTesting: ((String) -> Void)?
    private let user: iTermBrowserUser
    private let locationManager = CLLocationManager()
    private var pendingPermissionRequests = [String: CheckedContinuation<Bool, Never>]()
    private let secret: String

    // The web views whose page script reported that it installed itself in
    // the main frame's current document. The script leaves alone a page that
    // looks like a challenge, and such a page could define
    // window.iTermGeolocationHandler itself, so the app passes the secret to
    // a main frame without being asked only for a web view in this table. A
    // web view leaves the table when its main frame commits a document, and
    // the script of a newly loaded document reports after that. A document
    // shown again from the back-forward cache runs no script and so leaves
    // its web view out. The table holds the web views weakly.
    private let webViewsWithMainFrameScript = NSHashTable<iTermBrowserWebView>.weakObjects()
    
    // Names a location request or a watch. One handler serves every browser
    // of a user, and the page script numbers its requests and watches from 1
    // in every frame, so a number alone names one only together with the
    // web view and the run of the script (one per frame per page load) that
    // sent it.
    private struct OperationKey: Hashable {
        // The web view whose page sent the message.
        var webView: ObjectIdentifier
        // The random token that names the run of the script that sent it.
        var scriptToken: String
        // The script's number for the request or watch.
        var number: Int
    }

    // Active location requests
    private var pendingLocationRequests = [OperationKey: LocationRequest]()
    private var activeWatches = [OperationKey: WatchRequest]()

    // The requests and watches whose message has arrived but that wait for
    // the permission lookup before they start. A clearWatch or
    // cancelOperation that arrives meanwhile removes its key, and the
    // request or watch then never starts, so the app acts on a page's
    // messages in the order the page sent them.
    private var startingOperations = Set<OperationKey>()

    // Whether the handler last started location updates rather than
    // stopped them. The handler checks it before stopping, and tests read
    // it.
    private(set) var isUpdatingLocation = false

    // Location caching
    private var lastKnownLocation: CLLocation?
    private var locationTimestamp: Date?
    
    private struct LocationRequest {
        let operationId: Int
        // The token of the run of the page script that made the request.
        let scriptToken: String
        weak var webView: iTermBrowserWebView?
        let frame: WKFrameInfo?
        let options: GeolocationOptions
        let startTime: Date
    }

    private struct WatchRequest {
        let watchId: Int
        // The token of the run of the page script that started the watch.
        let scriptToken: String
        weak var webView: iTermBrowserWebView?
        let frame: WKFrameInfo?
        let options: GeolocationOptions
    }
    
    private struct GeolocationOptions {
        let enableHighAccuracy: Bool
        let timeout: Double?
        let maximumAge: Double?
        
        init(from dict: [String: Any]) {
            self.enableHighAccuracy = dict["enableHighAccuracy"] as? Bool ?? false
            self.timeout = dict["timeout"] as? Double
            if let millis = dict["maximumAge"] as? Double {
                self.maximumAge = millis / 1000
            } else {
                self.maximumAge = 0
            }
        }
    }

    init(user: iTermBrowserUser) {
        self.user = user
        guard let secret = String.makeSecureHexString() else {
            it_fatalError("Failed to generate secure token for geolocation handler")
        }
        self.secret = secret
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
     }

    enum AuthorizationStatus {
        case denied
        case notDetermined
        case systemAuthorized
    }

    var systemAuthorizationStatus: AuthorizationStatus {
        switch CLLocationManager().authorizationStatus {
        case .notDetermined:
                .notDetermined
        case .restricted, .denied:
                .denied
        case .authorizedAlways, .authorized:
                .systemAuthorized
        @unknown default:
                .notDetermined
        }
    }

    func requestAuthorization(for origin: String) async -> Bool {
        return await withCheckedContinuation { continuation in
            // Cancel any existing permission request from this origin
            let existingContinuation = pendingPermissionRequests[origin]
            // Store the new request
            pendingPermissionRequests[origin] = continuation
            if let existingContinuation {
                existingContinuation.resume(returning: false)
                RLog("Cancelled existing permission request from origin: \(redacted: origin)")
            }
            

            // Only request system permission if this is the first pending request
            if pendingPermissionRequests.count == 1 {
                locationManager.requestWhenInUseAuthorization()
            }
        }
    }
    
    // MARK: - JavaScript Bridge Support
    
    var javascript: String {
        return iTermBrowserTemplateLoader.loadTemplate(named: "geolocation-bridge",
                                                       type: "js",
                                                       substitutions: [ "SECRET": secret ])
    }
    
    func handleMessage(webView: iTermBrowserWebView, message: WKScriptMessage) {
        guard let messageDict = message.body as? [String: Any],
              let type = messageDict["type"] as? String,
              let sessionSecret = messageDict["sessionSecret"] as? String,
              sessionSecret == secret else {
            DLog("Invalid geolocation message format")
            return
        }
        if type == "scriptLoaded" {
            if message.frameInfo.isMainFrame {
                if messageDict["installed"] as? Bool == true {
                    webViewsWithMainFrameScript.add(webView)
                } else {
                    webViewsWithMainFrameScript.remove(webView)
                }
            }
            return
        }
        // The token is written into the scripts that answer the request, so
        // only the form that the page script makes is accepted.
        let scriptToken = messageDict["scriptToken"] as? String ?? ""
        guard scriptToken.count == 32, scriptToken.allSatisfy({ "0123456789abcdef".contains($0) }) else {
            DLog("Geolocation message without a valid script token")
            return
        }
        let origin = message.frameInfo.securityOrigin
        let frame = message.frameInfo
        let number = (messageDict["operationId"] as? Int) ?? (messageDict["watchId"] as? Int)
        let key = number.map { Self.operationKey(webView: webView, messageDict: messageDict, number: $0) }

        // clearWatch and cancelOperation only stop work; they never start
        // location access, so they are acted on at once, without the
        // permission lookup. Requesting permission here would let a teardown
        // call pop a prompt, and gating it behind a denial would leak the
        // watch.
        switch type {
        case "clearWatch":
            if let key {
                startingOperations.remove(key)
                activeWatches.removeValue(forKey: key)
                stopLocationUpdatesIfIdle()
            }
            Self.messageHandledRecorderForTesting?(type)
            return
        case "cancelOperation":
            if let key {
                startingOperations.remove(key)
                pendingLocationRequests.removeValue(forKey: key)
                stopLocationUpdatesIfIdle()
                DLog("Cancelled location operation: \(key.number)")
            }
            Self.messageHandledRecorderForTesting?(type)
            return
        case "getCurrentPosition", "watchPosition":
            if let key {
                startingOperations.insert(key)
            }
        default:
            break
        }

        Task {
            let originString = iTermBrowserPermissionManager.normalizeOrigin(from: origin)
            let permission = await iTermBrowserPermissionManager(user: user).requestPermission(
                for: .geolocation,
                origin: originString)
            // Sync the calling frame's JS bridge with the actual decision
            // so navigator.permissions.query and the bridge's local
            // short-circuit reflect reality.
            await pushPermissionState(decision: permission, webView: webView, frame: frame)

            if let key, startingOperations.remove(key) == nil {
                // The page stopped the watch or cancelled the request, or
                // its document went away, while permission was looked up.
                DLog("Not starting geolocation \(type) \(key.number), which was stopped before it started")
                Self.messageHandledRecorderForTesting?(type)
                return
            }

            guard permission == .granted else {
                // Don't silently drop. Tell the page so its errorCallback fires.
                await sendDenialResponse(for: type,
                                         messageDict: messageDict,
                                         webView: webView,
                                         frame: frame)
                Self.messageHandledRecorderForTesting?(type)
                return
            }
            switch type {
            case "getCurrentPosition":
                await handleGetCurrentPosition(webView: webView, frame: frame, messageDict: messageDict)
            case "watchPosition":
                await handleWatchPosition(webView: webView, frame: frame, messageDict: messageDict)
            default:
                RLog("Unknown geolocation message type: \(type)")
            }
            Self.messageHandledRecorderForTesting?(type)
        }
    }

    // Push the JS bridge's permissionState for the geolocation polyfill.
    // Pass nil for "no decision recorded yet" (maps to "prompt"); pass a
    // concrete BrowserPermissionDecision when one exists. Pass frame=nil
    // to target the main frame; pass a WKFrameInfo to target a subframe.
    private func pushPermissionState(decision: BrowserPermissionDecision?,
                                     webView: iTermBrowserWebView,
                                     frame: WKFrameInfo?) async {
        let permissionString: String
        switch decision {
        case .granted: permissionString = "granted"
        case .denied: permissionString = "denied"
        case nil: permissionString = "prompt"
        }
        let jsCode = "window.iTermGeolocationHandler.setPermission('\(secret)', '\(permissionString)');"
        do {
            _ = try await webView.safelyEvaluateJavaScript(iife(jsCode), in: frame, contentWorld: .page)
        } catch {
            // The error's user info can hold the frame's URL.
            RLog("Error pushing geolocation permission state: \(redacted: error, or: (error as NSError).code)")
        }
    }

    private func sendDenialResponse(for type: String,
                                    messageDict: [String: Any],
                                    webView: iTermBrowserWebView,
                                    frame: WKFrameInfo?) async {
        let denialMessage = String(localized: "BrowserGeolocation.UserDenied", defaultValue: "User denied the request for Geolocation.", comment: "Geolocation error when the user denies the permission request")
        let scriptToken = messageDict["scriptToken"] as? String ?? ""
        switch type {
        case "getCurrentPosition":
            if let opId = messageDict["operationId"] as? Int {
                await sendPositionError(webView: webView, frame: frame, scriptToken: scriptToken,
                                        operationId: opId, code: 1, message: denialMessage)
            }
        case "watchPosition":
            if let watchId = messageDict["watchId"] as? Int {
                await sendWatchError(webView: webView, frame: frame, scriptToken: scriptToken,
                                     watchId: watchId, code: 1, message: denialMessage)
            }
        default:
            // clearWatch / cancelOperation / unknown — no callback to fire.
            break
        }
    }
}

// MARK: - Location Request Handling

@MainActor
extension iTermBrowserGeolocationHandler {
    private func handleGetCurrentPosition(webView: iTermBrowserWebView, frame: WKFrameInfo?, messageDict: [String: Any]) async {
        guard let operationId = messageDict["operationId"] as? Int else {
            DLog("Missing operationId in getCurrentPosition request")
            return
        }
        let key = Self.operationKey(webView: webView, messageDict: messageDict, number: operationId)

        let options = GeolocationOptions(from: messageDict["options"] as? [String: Any] ?? [:])
        let request = LocationRequest(operationId: operationId, scriptToken: key.scriptToken, webView: webView, frame: frame, options: options, startTime: Date())
        pendingLocationRequests[key] = request

        // Check if we can use cached position
        if let cachedPosition = getCachedPosition(maxAge: options.maximumAge) {
            pendingLocationRequests.removeValue(forKey: key)
            await sendPositionSuccess(webView: webView, frame: frame, scriptToken: key.scriptToken, operationId: operationId, location: cachedPosition)
            return
        }

        // Set timeout if specified
        if let timeout = options.timeout {
            Task {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                if pendingLocationRequests[key] != nil {
                    pendingLocationRequests.removeValue(forKey: key)
                    stopLocationUpdatesIfIdle()
                    await sendPositionError(webView: webView, frame: frame, scriptToken: key.scriptToken, operationId: operationId, code: 3, message: String(localized: "BrowserGeolocation.TimeoutExpired", defaultValue: "Timeout expired", comment: "Geolocation error when the request times out"))
                }
            }
        }

        // Configure location manager for this request
        locationManager.desiredAccuracy = options.enableHighAccuracy ? kCLLocationAccuracyBest : kCLLocationAccuracyKilometer
        startLocationUpdates()
    }

    private func handleWatchPosition(webView: iTermBrowserWebView, frame: WKFrameInfo?, messageDict: [String: Any]) async {
        guard let watchId = messageDict["watchId"] as? Int else {
            DLog("Missing watchId in watchPosition request")
            return
        }
        let key = Self.operationKey(webView: webView, messageDict: messageDict, number: watchId)

        let options = GeolocationOptions(from: messageDict["options"] as? [String: Any] ?? [:])
        let watch = WatchRequest(watchId: watchId, scriptToken: key.scriptToken, webView: webView, frame: frame, options: options)
        activeWatches[key] = watch

        // Configure location manager for watching
        locationManager.desiredAccuracy = options.enableHighAccuracy ? kCLLocationAccuracyBest : kCLLocationAccuracyKilometer
        startLocationUpdates()

        // Send cached position immediately if available and fresh enough
        if let cachedPosition = getCachedPosition(maxAge: options.maximumAge) {
            await deliverWatchPositionUpdate(key: key, watch: watch, location: cachedPosition)
        }
    }
    
    // Forgets whether the page script installed itself in the main frame of
    // `webView`. Called when that main frame commits a document.
    func forgetMainFrameScript(for webView: iTermBrowserWebView) {
        webViewsWithMainFrameScript.remove(webView)
    }

    // Forgets every request and watch of the page in `webView`, and those of
    // web views that are gone, and stops location updates if none are left.
    // Called when the main frame commits a new document and when the web
    // view is torn down, because no script that made them can take an
    // answer then.
    func forgetOperations(for webView: iTermBrowserWebView) {
        let identifier = ObjectIdentifier(webView)
        pendingLocationRequests = pendingLocationRequests.filter { key, request in
            key.webView != identifier && request.webView != nil
        }
        activeWatches = activeWatches.filter { key, watch in
            key.webView != identifier && watch.webView != nil
        }
        startingOperations = startingOperations.filter { $0.webView != identifier }
        stopLocationUpdatesIfIdle()
    }

    // Sends a position to a watch's script, and forgets the watch if no
    // script took it: its web view is gone, or the frame has a new document
    // whose script has another token.
    private func deliverWatchPositionUpdate(key: OperationKey, watch: WatchRequest, location: CLLocation) async {
        guard let webView = watch.webView,
              await sendWatchPositionUpdate(webView: webView,
                                            frame: watch.frame,
                                            scriptToken: watch.scriptToken,
                                            watchId: watch.watchId,
                                            location: location) else {
            DLog("Forgetting geolocation watch \(watch.watchId), which no script took")
            activeWatches.removeValue(forKey: key)
            stopLocationUpdatesIfIdle()
            return
        }
    }

    private func stopLocationUpdatesIfIdle() {
        if activeWatches.isEmpty && pendingLocationRequests.isEmpty && isUpdatingLocation {
            stopLocationUpdates()
        }
    }
    
    // MARK: - Helper Methods

    // The key for the request or watch numbered `number` by the script that
    // sent `messageDict` from the page in `webView`.
    private static func operationKey(webView: iTermBrowserWebView,
                                     messageDict: [String: Any],
                                     number: Int) -> OperationKey {
        return OperationKey(webView: ObjectIdentifier(webView),
                            scriptToken: messageDict["scriptToken"] as? String ?? "",
                            number: number)
    }

    private func startLocationUpdates() {
        isUpdatingLocation = true
        if !Self.coreLocationIsDetachedForTesting {
            locationManager.startUpdatingLocation()
        }
    }

    private func stopLocationUpdates() {
        isUpdatingLocation = false
        if !Self.coreLocationIsDetachedForTesting {
            locationManager.stopUpdatingLocation()
        }
    }

    // How many location requests and watches are recorded for `webView`.
    // Tests read it.
    func numberOfOperations(for webView: iTermBrowserWebView) -> Int {
        let identifier = ObjectIdentifier(webView)
        return pendingLocationRequests.keys.filter { $0.webView == identifier }.count +
            activeWatches.keys.filter { $0.webView == identifier }.count
    }
    
    private func getCachedPosition(maxAge: Double?) -> CLLocation? {
        guard let lastLocation = lastKnownLocation,
              let timestamp = locationTimestamp else {
            return nil
        }
        
        let age = Date().timeIntervalSince(timestamp)
        let maxAgeSeconds = maxAge ?? 0
        
        return age <= maxAgeSeconds ? lastLocation : nil
    }
    
    // Each send function below passes the script token of the run of the
    // page script that made the request, and returns whether that script
    // took the answer.
    @discardableResult
    private func sendPositionSuccess(webView: iTermBrowserWebView, frame: WKFrameInfo? = nil, scriptToken: String, operationId: Int, location: CLLocation) async -> Bool {
        let coords = locationToCoordinates(location)
        let timestamp = Int64(location.timestamp.timeIntervalSince1970 * 1000) // JavaScript expects milliseconds

        let jsCode = """
            return window.iTermGeolocationHandler.handlePositionSuccess('\(secret)', '\(scriptToken)', \(operationId), \(coords), \(timestamp));
        """

        do {
            return try await webView.safelyEvaluateJavaScript(iife(jsCode), in: frame, contentWorld: .page) as? Bool == true
        } catch {
            // The error's user info can hold the frame's URL.
            RLog("Error sending position success: \(redacted: error, or: (error as NSError).code)")
            return false
        }
    }

    @discardableResult
    private func sendPositionError(webView: iTermBrowserWebView, frame: WKFrameInfo? = nil, scriptToken: String, operationId: Int, code: Int, message: String) async -> Bool {
        let escapedMessage = message.replacingOccurrences(of: "'", with: "\\'")
        let jsCode = """
            return window.iTermGeolocationHandler.handlePositionError('\(secret)', '\(scriptToken)', \(operationId), \(code), '\(escapedMessage)');
        """

        do {
            return try await webView.safelyEvaluateJavaScript(iife(jsCode), in: frame, contentWorld: .page) as? Bool == true
        } catch {
            // The error's user info can hold the frame's URL.
            RLog("Error sending position error: \(redacted: error, or: (error as NSError).code)")
            return false
        }
    }

    private func sendWatchPositionUpdate(webView: iTermBrowserWebView, frame: WKFrameInfo? = nil, scriptToken: String, watchId: Int, location: CLLocation) async -> Bool {
        let coords = locationToCoordinates(location)
        let timestamp = Int64(location.timestamp.timeIntervalSince1970 * 1000)

        let jsCode = """
            return window.iTermGeolocationHandler.handleWatchPositionUpdate('\(secret)', '\(scriptToken)', \(watchId), \(coords), \(timestamp));
        """

        do {
            return try await webView.safelyEvaluateJavaScript(iife(jsCode), in: frame, contentWorld: .page) as? Bool == true
        } catch {
            DLog("Error sending watch position update: \(error)")
            return false
        }
    }

    @discardableResult
    private func sendWatchError(webView: iTermBrowserWebView, frame: WKFrameInfo? = nil, scriptToken: String, watchId: Int, code: Int, message: String) async -> Bool {
        let escapedMessage = message.replacingOccurrences(of: "'", with: "\\'")
        let jsCode = """
            return window.iTermGeolocationHandler.handleWatchError('\(secret)', '\(scriptToken)', \(watchId), \(code), '\(escapedMessage)');
        """

        do {
            return try await webView.safelyEvaluateJavaScript(iife(jsCode), in: frame, contentWorld: .page) as? Bool == true
        } catch {
            DLog("Error sending watch error: \(error)")
            return false
        }
    }
    
    private func locationToCoordinates(_ location: CLLocation) -> String {
        let coords: [String: Any] = [
            "latitude": location.coordinate.latitude,
            "longitude": location.coordinate.longitude,
            "altitude": location.altitude < 0 ? "null" : "\(location.altitude)",
            "accuracy": location.horizontalAccuracy,
            "altitudeAccuracy": location.verticalAccuracy < 0 ? "null" : "\(location.verticalAccuracy)",
            "heading": location.course < 0 ? "null" : "\(location.course)",
            "speed": location.speed < 0 ? "null" : "\(location.speed)"
        ]
        
        let coordsString = coords.map { key, value in
            "\"\(key)\": \(value)"
        }.joined(separator: ", ")
        
        return "{\(coordsString)}"
    }
    
    // MARK: - Permission State Updates
    
    func updatePermissionState(for origin: String, webView: iTermBrowserWebView, frame: WKFrameInfo? = nil) async {
        if frame == nil && !webViewsWithMainFrameScript.contains(webView) {
            DLog("Not reporting the permission to a main frame where the page script did not install itself")
            return
        }
        let decision = await iTermBrowserPermissionManager(user: user).getPermissionDecision(
            for: .geolocation,
            origin: origin
        )
        await pushPermissionState(decision: decision, webView: webView, frame: frame)
    }
}

extension iTermBrowserGeolocationHandler: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            let requests = pendingPermissionRequests
            pendingPermissionRequests.removeAll()
            let authorized = systemAuthorizationStatus == .systemAuthorized
            for (origin, continuation) in requests {
                continuation.resume(returning: authorized)
                RLog("Authorization result for \(redacted: origin): \(authorized)")
            }
        }
    }
    
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            guard let location = locations.last else { return }

            // Update cache
            lastKnownLocation = location
            locationTimestamp = Date()

            // Handle pending single requests
            let requests = Array(pendingLocationRequests.values)
            pendingLocationRequests.removeAll()

            for request in requests {
                if let webView = request.webView {
                    Task {
                        await sendPositionSuccess(webView: webView, frame: request.frame, scriptToken: request.scriptToken, operationId: request.operationId, location: location)
                    }
                }
            }

            // Handle active watches. A watch that no script takes is
            // forgotten.
            for (key, watch) in activeWatches {
                Task {
                    await deliverWatchPositionUpdate(key: key, watch: watch, location: location)
                }
            }

            // Stop location updates if no more active watches
            stopLocationUpdatesIfIdle()
        }
    }
    
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            let code: Int
            let message: String

            if let clError = error as? CLError {
                switch clError.code {
                case .denied:
                    code = 1
                    message = String(localized: "BrowserGeolocation.UserDenied", defaultValue: "User denied the request for Geolocation.", comment: "Geolocation error when the user denies the permission request")
                case .network:
                    code = 2
                    message = String(localized: "BrowserGeolocation.NetworkError", defaultValue: "Network error while retrieving location.", comment: "Geolocation error when a network failure occurs")
                case .locationUnknown:
                    code = 2
                    message = String(localized: "BrowserGeolocation.LocationUnavailable", defaultValue: "Location information is unavailable.", comment: "Geolocation error when the location cannot be determined")
                default:
                    code = 2
                    message = String(localized: "BrowserGeolocation.RetrievalError", defaultValue: "An error occurred while retrieving location: \(clError.localizedDescription)", comment: "Geolocation error message with underlying error details")
                }
            } else {
                code = 2
                message = String(localized: "BrowserGeolocation.RetrievalError", defaultValue: "An error occurred while retrieving location: \(error.localizedDescription)", comment: "Geolocation error message with underlying error details")
            }

            // Handle pending single requests
            let requests = Array(pendingLocationRequests.values)
            pendingLocationRequests.removeAll()

            for request in requests {
                if let webView = request.webView {
                    Task {
                        await sendPositionError(webView: webView, frame: request.frame, scriptToken: request.scriptToken, operationId: request.operationId, code: code, message: message)
                    }
                }
            }

            // Handle active watches
            for watch in activeWatches.values {
                if let webView = watch.webView {
                    Task {
                        await sendWatchError(webView: webView, frame: watch.frame, scriptToken: watch.scriptToken, watchId: watch.watchId, code: code, message: message)
                    }
                }
            }

            stopLocationUpdates()
        }
    }
}
