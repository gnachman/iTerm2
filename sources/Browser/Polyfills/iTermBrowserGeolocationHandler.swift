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
    private let user: iTermBrowserUser
    private let locationManager = CLLocationManager()
    private var pendingPermissionRequests = [String: CheckedContinuation<Bool, Never>]()
    private let secret: String
    
    // Active location requests
    private var pendingLocationRequests = [Int: LocationRequest]()
    private var activeWatches = [Int: WatchRequest]()

    // Location caching
    private var lastKnownLocation: CLLocation?
    private var locationTimestamp: Date?
    
    private struct LocationRequest {
        let operationId: Int
        weak var webView: iTermBrowserWebView?
        let frame: WKFrameInfo?
        let options: GeolocationOptions
        let startTime: Date
    }

    private struct WatchRequest {
        let watchId: Int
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
        let origin = message.frameInfo.securityOrigin
        let frame = message.frameInfo
        Task {
            // clearWatch and cancelOperation only stop in-flight work; they
            // never start location access, so they must run regardless of
            // permission state. Requesting permission here would let a
            // teardown call pop a prompt, and gating it behind a denial
            // would leak the watch. Handle them before the permission gate.
            switch type {
            case "clearWatch":
                await handleClearWatch(messageDict: messageDict)
                return
            case "cancelOperation":
                await handleCancelOperation(messageDict: messageDict)
                return
            default:
                break
            }

            let originString = iTermBrowserPermissionManager.normalizeOrigin(from: origin)
            let permission = await iTermBrowserPermissionManager(user: user).requestPermission(
                for: .geolocation,
                origin: originString)
            // Sync the calling frame's JS bridge with the actual decision
            // so navigator.permissions.query and the bridge's local
            // short-circuit reflect reality.
            await pushPermissionState(decision: permission, webView: webView, frame: frame)

            guard permission == .granted else {
                // Don't silently drop. Tell the page so its errorCallback fires.
                await sendDenialResponse(for: type,
                                         messageDict: messageDict,
                                         webView: webView,
                                         frame: frame)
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
        switch type {
        case "getCurrentPosition":
            if let opId = messageDict["operationId"] as? Int {
                await sendPositionError(webView: webView, frame: frame,
                                        operationId: opId, code: 1, message: denialMessage)
            }
        case "watchPosition":
            if let watchId = messageDict["watchId"] as? Int {
                await sendWatchError(webView: webView, frame: frame,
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

        let options = GeolocationOptions(from: messageDict["options"] as? [String: Any] ?? [:])
        let request = LocationRequest(operationId: operationId, webView: webView, frame: frame, options: options, startTime: Date())
        pendingLocationRequests[operationId] = request

        // Check if we can use cached position
        if let cachedPosition = getCachedPosition(maxAge: options.maximumAge) {
            await sendPositionSuccess(webView: webView, frame: frame, operationId: operationId, location: cachedPosition)
            pendingLocationRequests.removeValue(forKey: operationId)
            return
        }

        // Set timeout if specified
        if let timeout = options.timeout {
            Task {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                if pendingLocationRequests[operationId] != nil {
                    pendingLocationRequests.removeValue(forKey: operationId)
                    await sendPositionError(webView: webView, frame: frame, operationId: operationId, code: 3, message: String(localized: "BrowserGeolocation.TimeoutExpired", defaultValue: "Timeout expired", comment: "Geolocation error when the request times out"))
                }
            }
        }

        // Configure location manager for this request
        locationManager.desiredAccuracy = options.enableHighAccuracy ? kCLLocationAccuracyBest : kCLLocationAccuracyKilometer
        locationManager.startUpdatingLocation()
    }

    private func handleWatchPosition(webView: iTermBrowserWebView, frame: WKFrameInfo?, messageDict: [String: Any]) async {
        guard let watchId = messageDict["watchId"] as? Int else {
            DLog("Missing watchId in watchPosition request")
            return
        }

        let options = GeolocationOptions(from: messageDict["options"] as? [String: Any] ?? [:])
        let watch = WatchRequest(watchId: watchId, webView: webView, frame: frame, options: options)
        activeWatches[watchId] = watch

        // Configure location manager for watching
        locationManager.desiredAccuracy = options.enableHighAccuracy ? kCLLocationAccuracyBest : kCLLocationAccuracyKilometer
        locationManager.startUpdatingLocation()

        // Send cached position immediately if available and fresh enough
        if let cachedPosition = getCachedPosition(maxAge: options.maximumAge) {
            await sendWatchPositionUpdate(webView: webView, frame: frame, watchId: watchId, location: cachedPosition)
        }
    }
    
    private func handleClearWatch(messageDict: [String: Any]) async {
        guard let watchId = messageDict["watchId"] as? Int else {
            DLog("Missing watchId in clearWatch request")
            return
        }
        
        activeWatches.removeValue(forKey: watchId)
        
        // Stop location updates if no more active watches or pending requests
        if activeWatches.isEmpty && pendingLocationRequests.isEmpty {
            locationManager.stopUpdatingLocation()
        }
    }
    
    private func handleCancelOperation(messageDict: [String: Any]) async {
        guard let operationId = messageDict["operationId"] as? Int else {
            DLog("Missing operationId in cancelOperation request")
            return
        }
        
        // Remove the cancelled operation
        pendingLocationRequests.removeValue(forKey: operationId)
        
        // Stop location updates if no more active watches or pending requests
        if activeWatches.isEmpty && pendingLocationRequests.isEmpty {
            locationManager.stopUpdatingLocation()
        }
        
        DLog("Cancelled location operation: \(operationId)")
    }
    
    // MARK: - Helper Methods
    
    private func getCachedPosition(maxAge: Double?) -> CLLocation? {
        guard let lastLocation = lastKnownLocation,
              let timestamp = locationTimestamp else {
            return nil
        }
        
        let age = Date().timeIntervalSince(timestamp)
        let maxAgeSeconds = maxAge ?? 0
        
        return age <= maxAgeSeconds ? lastLocation : nil
    }
    
    private func sendPositionSuccess(webView: iTermBrowserWebView, frame: WKFrameInfo? = nil, operationId: Int, location: CLLocation) async {
        let coords = locationToCoordinates(location)
        let timestamp = Int64(location.timestamp.timeIntervalSince1970 * 1000) // JavaScript expects milliseconds

        let jsCode = """
            window.iTermGeolocationHandler.handlePositionSuccess('\(secret)', \(operationId), \(coords), \(timestamp));
        """

        do {
            _ = try await webView.safelyEvaluateJavaScript(iife(jsCode), in: frame, contentWorld: .page)
        } catch {
            // The error's user info can hold the frame's URL.
            RLog("Error sending position success: \(redacted: error, or: (error as NSError).code)")
        }
    }

    private func sendPositionError(webView: iTermBrowserWebView, frame: WKFrameInfo? = nil, operationId: Int, code: Int, message: String) async {
        let escapedMessage = message.replacingOccurrences(of: "'", with: "\\'")
        let jsCode = """
            window.iTermGeolocationHandler.handlePositionError('\(secret)', \(operationId), \(code), '\(escapedMessage)');
        """

        do {
            _ = try await webView.safelyEvaluateJavaScript(iife(jsCode), in: frame, contentWorld: .page)
        } catch {
            // The error's user info can hold the frame's URL.
            RLog("Error sending position error: \(redacted: error, or: (error as NSError).code)")
        }
    }

    private func sendWatchPositionUpdate(webView: iTermBrowserWebView, frame: WKFrameInfo? = nil, watchId: Int, location: CLLocation) async {
        let coords = locationToCoordinates(location)
        let timestamp = Int64(location.timestamp.timeIntervalSince1970 * 1000)

        let jsCode = """
            window.iTermGeolocationHandler.handleWatchPositionUpdate('\(secret)', \(watchId), \(coords), \(timestamp));
        """

        do {
            _ = try await webView.safelyEvaluateJavaScript(iife(jsCode), in: frame, contentWorld: .page)
        } catch {
            DLog("Error sending watch position update: \(error)")
        }
    }

    private func sendWatchError(webView: iTermBrowserWebView, frame: WKFrameInfo? = nil, watchId: Int, code: Int, message: String) async {
        let escapedMessage = message.replacingOccurrences(of: "'", with: "\\'")
        let jsCode = """
            window.iTermGeolocationHandler.handleWatchError('\(secret)', \(watchId), \(code), '\(escapedMessage)');
        """

        do {
            _ = try await webView.safelyEvaluateJavaScript(iife(jsCode), in: frame, contentWorld: .page)
        } catch {
            DLog("Error sending watch error: \(error)")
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
                        await sendPositionSuccess(webView: webView, frame: request.frame, operationId: request.operationId, location: location)
                    }
                }
            }

            // Handle active watches
            for watch in activeWatches.values {
                if let webView = watch.webView {
                    Task {
                        await sendWatchPositionUpdate(webView: webView, frame: watch.frame, watchId: watch.watchId, location: location)
                    }
                }
            }

            // Stop location updates if no more active watches
            if activeWatches.isEmpty {
                locationManager.stopUpdatingLocation()
            }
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
                        await sendPositionError(webView: webView, frame: request.frame, operationId: request.operationId, code: code, message: message)
                    }
                }
            }

            // Handle active watches
            for watch in activeWatches.values {
                if let webView = watch.webView {
                    Task {
                        await sendWatchError(webView: webView, frame: watch.frame, watchId: watch.watchId, code: code, message: message)
                    }
                }
            }

            locationManager.stopUpdatingLocation()
        }
    }
}
