//
//  iTermAPIServer.h
//  iTerm2
//
//  Created by George Nachman on 11/3/16.
//
//

#import <Foundation/Foundation.h>
#import "Api.pbobjc.h"

extern NSString *const iTermAPIServerAuthorizationKey;
// For both message notifications, the Script Console reads the serialized bytes from userInfo[@"data"].
extern NSString *const iTermAPIServerDidReceiveMessage;
extern NSString *const iTermAPIServerWillSendMessage;
extern NSString *const iTermAPIServerConnectionRejected;
extern NSString *const iTermAPIServerConnectionAccepted;
extern NSString *const iTermAPIServerConnectionClosed;

@protocol iTermAPIServerConnection;

@protocol iTermAPIServerDelegate<NSObject>
- (BOOL)apiServerAuthorizeProcesses:(NSArray<NSNumber *> *)pids
                      preauthorized:(BOOL)preauthorized
            authorizedByParentGrant:(BOOL)authorizedByParentGrant
                      disableAuthUI:(BOOL)disableAuthUI
                       advisoryName:(NSString *)advisoryName
                             reason:(out NSString **)reason
                        displayName:(out NSString **)displayName;
- (void)apiServerGetBuffer:(ITMGetBufferRequest *)request handler:(void (^)(ITMGetBufferResponse *))handler;
- (void)apiServerGetPrompt:(ITMGetPromptRequest *)request handler:(void (^)(ITMGetPromptResponse *))handler;
- (void)apiServerListPrompts:(ITMListPromptsRequest *)request handler:(void (^)(ITMListPromptsResponse *))handler;
- (void)apiServerScreenshot:(ITMScreenshotRequest *)request handler:(void (^)(ITMScreenshotResponse *))handler;
- (void)apiServerNotification:(ITMNotificationRequest *)request
                connectionKey:(NSString *)connectionKey
                      handler:(void (^)(ITMNotificationResponse *))handler;
- (void)apiServerDidCloseConnectionWithKey:(NSString *)connectionKey;
- (void)apiServerRegisterTool:(ITMRegisterToolRequest *)request
                      handler:(void (^)(ITMRegisterToolResponse *))handler;
- (void)apiServerSetProfileProperty:(ITMSetProfilePropertyRequest *)request
                            handler:(void (^)(ITMSetProfilePropertyResponse *))handler;
- (void)apiServerGetProfileProperty:(ITMGetProfilePropertyRequest *)request
                            handler:(void (^)(ITMGetProfilePropertyResponse *))handler;
- (void)apiServerListSessions:(ITMListSessionsRequest *)request
                      handler:(void (^)(ITMListSessionsResponse *))handler;
- (void)apiServerSendText:(ITMSendTextRequest *)request
                  handler:(void (^)(ITMSendTextResponse *))handler;
- (void)apiServerCreateTab:(ITMCreateTabRequest *)request
            libraryVersion:(NSString *)libraryVersion
             connectionGuid:(NSString *)connectionGuid
                   handler:(void (^)(ITMCreateTabResponse *))handler;
- (void)apiServerSplitPane:(ITMSplitPaneRequest *)request
                   handler:(void (^)(ITMSplitPaneResponse *))handler;
- (void)apiServerSetProperty:(ITMSetPropertyRequest *)request
                     handler:(void (^)(ITMSetPropertyResponse *))handler;
- (void)apiServerGetProperty:(ITMGetPropertyRequest *)request
                     handler:(void (^)(ITMGetPropertyResponse *))handler;
- (void)apiServerInject:(ITMInjectRequest *)request
                handler:(void (^)(ITMInjectResponse *))handler;
- (void)apiServerActivate:(ITMActivateRequest *)request
                  handler:(void (^)(ITMActivateResponse *))handler;
- (void)apiServerVariable:(ITMVariableRequest *)request
                  handler:(void (^)(ITMVariableResponse *))handler;
- (void)apiServerSavedArrangement:(ITMSavedArrangementRequest *)request
                          handler:(void (^)(ITMSavedArrangementResponse *))response;
- (void)apiServerFocus:(ITMFocusRequest *)request
        libraryVersion:(NSString *)libraryVersion
               handler:(void (^)(ITMFocusResponse *))response;
- (void)apiServerListProfiles:(ITMListProfilesRequest *)request
                      handler:(void (^)(ITMListProfilesResponse *))response;
- (void)apiServerServerOriginatedRPCResult:(ITMServerOriginatedRPCResultRequest *)request
                             connectionKey:(NSString *)connectionKey
                                   handler:(void (^)(ITMServerOriginatedRPCResultResponse *))response;
- (void)apiServerRestartSession:(ITMRestartSessionRequest *)request
                        handler:(void (^)(ITMRestartSessionResponse *))response;
- (void)apiServerMenuItem:(ITMMenuItemRequest *)request
                  handler:(void (^)(ITMMenuItemResponse *))response;
- (void)apiServerSetTabLayout:(ITMSetTabLayoutRequest *)request
                      handler:(void (^)(ITMSetTabLayoutResponse *))response;
- (void)apiServerGetBroadcastDomains:(ITMGetBroadcastDomainsRequest *)request
                             handler:(void (^)(ITMGetBroadcastDomainsResponse *))response;
- (void)apiServerTmuxRequest:(ITMTmuxRequest *)request
                     handler:(void (^)(ITMTmuxResponse *))handler;
- (void)apiServerReorderTabsRequest:(ITMReorderTabsRequest *)request
                            handler:(void (^)(ITMReorderTabsResponse *))response;
- (void)apiServerPreferencesRequest:(ITMPreferencesRequest *)request
                            handler:(void (^)(ITMPreferencesResponse *))response;
- (void)apiServerColorPresetRequest:(ITMColorPresetRequest *)request
                            handler:(void (^)(ITMColorPresetResponse *))response;
- (void)apiServerSelectionRequest:(ITMSelectionRequest *)request
                          handler:(void (^)(ITMSelectionResponse *))response;
- (void)apiServerStatusBarComponentRequest:(ITMStatusBarComponentRequest *)request
                                   handler:(void (^)(ITMStatusBarComponentResponse *))response;
- (void)apiServerSetBroadcastDomainsRequest:(ITMSetBroadcastDomainsRequest *)request
                                    handler:(void (^)(ITMSetBroadcastDomainsResponse *))completion;
- (void)apiServerCloseRequest:(ITMCloseRequest *)request
                      handler:(void (^)(ITMCloseResponse *))response;
- (void)apiServerInvokeFunctionRequest:(ITMInvokeFunctionRequest *)request
                               handler:(void (^)(ITMInvokeFunctionResponse *))response;
@end

@interface iTermAPIServer : NSObject

@property (nonatomic, weak) id<iTermAPIServerDelegate> delegate;

// Key to the websocket connection. Valid only during delegate callbacks.
@property (nonatomic, weak, readonly) id currentKey;

// Whether the server socket is listening and ready to accept connections.
@property (nonatomic, readonly) BOOL socketReady;

#if DEBUG
// A server that serves in-process connections only and never binds the API socket. Development
// builds only, for live harnesses running inside the test host, which must not contend with a
// real iTerm2 for its socket.
- (instancetype)initWithoutListening;
#endif

- (void)postAPINotification:(ITMNotification *)notification toConnectionKey:(NSString *)connectionKey;
- (NSString *)websocketKeyForConnectionKey:(NSString *)connectionKey;

// The client's x-iterm2-library-version header, e.g. "python 2.25". Nil if unknown.
- (NSString *)libraryVersionForConnectionKey:(NSString *)connectionKey;

// Runs the block when the socket is ready. If already ready, runs immediately.
- (void)whenReadyRunBlock:(void (^)(void))block;

- (void)stop;

// Closes the listening socket so new clients are refused, while existing connections keep
// working. Called when the app begins to quit. See the comment at the call site.
- (void)stopAcceptingConnections;

#pragma mark - In-process dispatch

// Run requests through the same handlers and subscription machinery as a socket
// client, using a synthetic connection instead of a real websocket. Used by the
// embedded it2 command tree over SSH integration. Thread-safe. These do NOT apply
// the API permission gate; the caller is responsible for authorizing the origin.
- (void)registerInProcessConnection:(id<iTermAPIServerConnection>)connection
                        displayName:(NSString *)displayName;
- (void)dispatchInProcessRequest:(ITMClientOriginatedMessage *)request
                      connection:(id<iTermAPIServerConnection>)connection;
- (void)unregisterInProcessConnection:(id<iTermAPIServerConnection>)connection;

@end
