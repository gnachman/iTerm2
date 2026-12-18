//
//  DebugLogging.h
//  iTerm
//
//  Created by George Nachman on 10/13/13.
//
//

#include <assert.h>

#ifndef __OBJC__
#include "iTermCLogging.h"
#else
// Rest of the file is Obj-C code path
#import <Foundation/Foundation.h>
extern BOOL gDebugLogging;

// Logs the result of `messageBlock` once per (key, debug-logging
// session). The key set clears each time logging starts, so a
// diagnosis emitted into an earlier, discarded capture re-emits into
// the next one. While logging is off this neither logs nor consumes
// the key, so the one-shot can't be burned before the user enables
// logging to capture it. The block runs only when the message will
// actually be logged; expensive diagnostics belong inside it. Dedup
// is global (one emission per key across all views/windows).
void DLogOncePerLoggingSession(NSString *key, NSString *(^messageBlock)(void));
#include "iTermCLogging.h"

#define USE_STOPWATCH 0

#define ENABLE_EXTRA_DEBUGGING 0
#if ENABLE_EXTRA_DEBUGGING
#define ITExtraDebugAssert assert
#else
#define ITExtraDebugAssert(condition)
#endif

#if ITERM_DEBUG
#define ITDebugAssert assert
#else
// Cast condition to void to avoid unused variable warnings.
#define ITDebugAssert(condition) ((void)(condition))
#endif

#if !ITERM_DEBUG && USE_STOPWATCH
#define STOPWATCH_START(name) \
  NSTimeInterval start_##name = [NSDate timeIntervalSinceReferenceDate]; \
  static int count_##name; \
  static double sum_##name

#define STOPWATCH_LAP(name) \
  do { \
    count_##name++; \
    sum_##name += [NSDate timeIntervalSinceReferenceDate] - start_##name; \
    if (count_##name % 10000 == 0) { \
      NSLog(@"%s: %fms (%d)", #name, 1000.0 * sum_##name / count_##name, count_##name); \
    } \
  } while (0)
#else
#define STOPWATCH_START(name)
#define STOPWATCH_LAP(name)
#endif


// I use a variadic macro here because of an apparent compiler bug in XCode 4.2 that thinks a
// variadic objc call as an argument is not a single value.
// Unlike DLog, this takes one NSString, not a format, and evaluates it even when debug logging
// is off (DebugLogImpl checks gDebugLogging only after the argument has been computed).
#define DebugLog(args...) DebugLogImpl(__FILE__, __LINE__, __FUNCTION__, args)

//#define GENERAL_VERBOSE_LOGGING
#ifdef GENERAL_VERBOSE_LOGGING
#define DLog NSLog
#define ELog NSLog
#else
#define DLog(args...) \
    do { \
        if (gDebugLogging) { \
            DebugLogImpl(__FILE__, __LINE__, __FUNCTION__, [NSString stringWithFormat:args]); \
        } \
    } while (0)

// Write to crash log immediately and unconditionally. Use this when you expect to crash right away.
#define CrashLog(args...) \
    do { \
        LogForNextCrash(__FILE__, __LINE__, __FUNCTION__, [NSString stringWithFormat:args], YES); \
    } while (0)

// Info log: no private info. Low-volume. Logged to crash reports.
// The arguments are evaluated once for the crash log and once more for DLog when debug logging
// is on, so an argument with a side effect runs once or twice. A Swift function evaluates it
// exactly once, which is equivalent only for arguments without side effects.
#define ILog(args...) \
    do { \
        DLog(args); \
        LogForNextCrash(__FILE__, __LINE__, __FUNCTION__, [NSString stringWithFormat:args], NO); \
    } while (0)

// Error log: no private info. Low-volume. Logged to crash reports.
// The arguments are evaluated twice (crash log and NSLog), or three times when debug logging is
// on (DLog as well). An argument like strerror(errno) is read again after the earlier logging
// calls, which may have changed errno. A Swift replacement evaluates each argument once.
#define ELog(args...) \
    do { \
        DLog(args); \
        LogForNextCrash(__FILE__, __LINE__, __FUNCTION__, [NSString stringWithFormat:args], NO); \
        NSLog(args); \
    } while (0)

// Retrospective log: like DLog, but when debug logging is OFF the message is
// retained in a byte-bounded in-memory ring (instead of being dropped) so the
// lead-up to a low-frequency event can be recovered after the fact. The ring is
// deliberately NOT included in debug logs (the user never opted into capturing
// it); retrieve it explicitly via iTermRetrospectiveLogString when you have a
// specific reason to surface it. When debug logging is already on, this behaves
// identically to DLog. Use for low-frequency events only; the format string is
// always evaluated.
#define RLog(args...) \
    RetrospectiveLogImpl(__FILE__, __LINE__, __FUNCTION__, [NSString stringWithFormat:args])
#endif

// System log: like RLog, and it also writes the message to the macOS unified log
// (subsystem com.googlecode.iterm2, category SLog) at the default level, which is
// persisted for days. Use it for rare, high-value events whose cause is otherwise
// lost when the process exits, such as decisions made while quitting or
// upgrading. The message is stored as public, so it must never contain private
// information (paths, commands, terminal contents, hosts, user text) and must
// not use RLogRedact. Retrieve with:
//   log show --last 1d --predicate 'subsystem == "com.googlecode.iterm2" AND category == "SLog"'
#define SLog(args...) \
    iTermSystemLogImpl(__FILE__, __LINE__, __FUNCTION__, [NSString stringWithFormat:args])

// For use as an RLog format argument. Resolves to `full` when debug logging is
// enabled and `redacted` when it is not. RLog feeds the live debug log when the
// user has opted into debug logging and the always-on retrospective ring
// otherwise; this lets a value be complete in the opt-in log but redacted in the
// ring (which must not accumulate private data). Both arguments are evaluated
// eagerly, so keep them cheap. Example:
//   RLog(@"Key up: %@", RLogRedact(event, event.it_redactedDescription));
NSObject *RLogRedact(id full, id redacted);

// Nothing uses ITAssert, and a use would not compile: it passes two arguments to assert(),
// which takes one. Code that wants this behavior uses ITAssertWithMessage.
#define ITAssert(condition) \
  do { \
    if (!(condition)) { \
      DLog(@"Crashing because %s from:\n%@", #condition, [NSThread callStackSymbols]); \
      if (TurnOffDebugLoggingSilently()) { \
        NSRunAlertPanel(@"Critical Error", @"A critical error occurred and a debug log was created. Please send /tmp/debuglog.txt to the developers.", @"OK", nil, nil); \
      } \
      assert(NO, "ITAssert: " #condition); \
    } \
  } while (0)

#if __has_feature(objc_arc)
#define ITCriticalErrorCreateAlert [[NSAlert alloc] init]
#else
#define ITCriticalErrorCreateAlert [[[NSAlert alloc] init] autorelease]
#endif

// The break below leaves only this macro's own do/while, never a loop in the caller. Each use
// has its own static haveAlerted, so the alert appears at most once per call site per launch;
// a Swift port needs state per call site, not one flag. The first failure turns debug logging
// on before ELog, so the message arguments are evaluated three times then (once if logging is
// on for a later failure, zero times if it is off).
#define ITCriticalError(condition, args...) \
  do { \
    if (!(condition)) { \
      static BOOL haveAlerted; \
      if (haveAlerted) { \
        DLog(@"Critical error %s from:\n%@", #condition, [NSThread callStackSymbols]); \
        DLog(args); \
        break; \
      } \
      haveAlerted = YES; \
      TurnOnDebugLoggingSilently(); \
      ELog(@"Critical error %s from:\n%@", #condition, [NSThread callStackSymbols]); \
      ELog(args); \
      if (TurnOffDebugLoggingSilently()) { \
        dispatch_async(dispatch_get_main_queue(), ^{ \
          NSAlert *alert = ITCriticalErrorCreateAlert; \
          alert.messageText = @"Critical Error"; \
          alert.informativeText =  @"A critical error occurred and a debug log was created. Please send /tmp/debuglog.txt to the developers."; \
          [alert addButtonWithTitle:@"OK"]; \
          [alert runModal]; \
        }); \
      } \
    } \
  } while (0)

#define IT_STRINGIFY(x) #x

#if BETA
#define ITBetaAssertSampled(percentage, condition, args...) \
  do { \
    if (!(condition) && arc4random_uniform(100) < percentage) { \
      DLog(@"Crashing because %s from:\n%@", #condition, [NSThread callStackSymbols]); \
      ELog(args); \
      assert(NO); \
    } \
  } while (0)
#else  // BETA
#define ITBetaAssertSampled(percentage, condition, args...) \
  do { \
    if (!(condition) && arc4random_uniform(100) < percentage) { \
      ELog(@"BETA ASSERT: Failed beta assert because %s from:\n%@", #condition, [NSThread callStackSymbols]); \
      ELog(args); \
    } \
  } while (0)
#endif

// Which definition applies depends on the target as well as the configuration: the app targets
// define BETA in Development, Beta and Nightly, but ModernTests and pidinfo do not, so code they
// compile logs and continues even in a Development build. The message arguments are evaluated
// only on failure, two or three times (ELog). The Swift form is it_betaAssert.
#if BETA
#define ITBetaAssert(condition, args...) \
  do { \
    if (!(condition)) { \
      DLog(@"Crashing because %s from:\n%@", #condition, [NSThread callStackSymbols]); \
      ELog(args); \
      assert(NO); \
    } \
  } while (0)
#else  // BETA
#define ITBetaAssert(condition, args...) \
  do { \
    if (!(condition)) { \
      ELog(@"BETA ASSERT: Failed beta assert because %s from:\n%@", #condition, [NSThread callStackSymbols]); \
      ELog(args); \
    } \
  } while (0)
#endif

// Without BETA this expands to nothing: neither the condition nor the message is evaluated, so a
// condition with a side effect behaves differently by build. it_conservativeBetaAssert keeps
// that by taking both as autoclosures.
#if BETA
#define ITConservativeBetaAssert(condition, args...) \
  do { \
    if (!(condition)) { \
      DLog(@"Crashing because %s from:\n%@", #condition, [NSThread callStackSymbols]); \
      ELog(args); \
      assert(NO); \
    } \
  } while (0)
#else  // BETA
#define ITConservativeBetaAssert(condition, args...)
#endif

// YES when this code was compiled with BETA defined (the Development, Beta and Nightly
// configurations), where ITBetaAssert crashes; NO in Deployment, where it logs and continues.
// it_betaAssert and the other Swift migration helpers read this to decide whether a failure
// crashes. Swift has its own BETA compilation condition, which only it_conservativeBetaAssert
// uses. This is not const only so that tests can check the Deployment behavior of the Swift
// helpers; nothing else assigns it.
extern BOOL iTermBetaAssertionsCrash;

// YES when this file was compiled with BETA defined. Unlike iTermBetaAssertionsCrash it never
// changes. ModernTests compares it with the Swift BETA compilation condition.
BOOL iTermBetaMacroIsDefined(void);

// Saturating conversions from floating point to integer, for it_floatToInteger and
// it_floatToIntegerUnchecked in sources/Infrastructure/SwiftMigrationHelpers.swift
// (docs/swift-migration/translation-rules.md section 1; decisions.md, 2026-11-20). Each truncates
// toward zero, gives the nearest bound of its result type for a value outside it (infinities
// included), and gives 0 for NaN, the same on every processor. None is undefined behavior for any
// input, unlike a C cast of an out-of-range value, and none traps, unlike Swift's Int32(x).
//
// On arm64 each is the single instruction FCVTZS or FCVTZU, which the Arm Architecture Reference
// Manual defines to do exactly this for 32 and 64 bit results. It is written as inline assembly
// because the ACLE intrinsics in <arm_neon.h> cover only conversions between types of the same
// width (vcvtd_s64_f64, vcvts_s32_f32 and their unsigned forms), and a 64 bit conversion clamped to
// 32 bits costs six instructions more. On other processors (x86_64, which has no saturating
// conversion) each is its Portable form, which compares first and casts only a value whose
// truncation is in range, which C defines. The Portable forms are compiled on every processor so
// that ModernTests checks them on arm64 too.

static inline int32_t iTermSaturatingInt32FromFloatPortable(float value) {
    if (value >= 2147483648.0f) {  // 2^31
        return INT32_MAX;
    }
    if (value >= -2147483648.0f) {  // -2^31; the next float below it truncates out of range
        return (int32_t)value;
    }
    return value < 0 ? INT32_MIN : 0;  // 0 for NaN
}

static inline uint32_t iTermSaturatingUInt32FromFloatPortable(float value) {
    if (value >= 4294967296.0f) {  // 2^32
        return UINT32_MAX;
    }
    if (value > -1.0f) {  // a value in (-1, 0) truncates to 0
        return (uint32_t)value;
    }
    return 0;  // at most -1, or NaN
}

static inline int64_t iTermSaturatingInt64FromFloatPortable(float value) {
    if (value >= 9223372036854775808.0f) {  // 2^63
        return INT64_MAX;
    }
    if (value >= -9223372036854775808.0f) {  // -2^63
        return (int64_t)value;
    }
    return value < 0 ? INT64_MIN : 0;  // 0 for NaN
}

static inline uint64_t iTermSaturatingUInt64FromFloatPortable(float value) {
    if (value >= 18446744073709551616.0f) {  // 2^64
        return UINT64_MAX;
    }
    if (value > -1.0f) {
        return (uint64_t)value;
    }
    return 0;  // at most -1, or NaN
}

static inline int32_t iTermSaturatingInt32FromDoublePortable(double value) {
    if (value >= 2147483648.0) {  // 2^31
        return INT32_MAX;
    }
    if (value > -2147483649.0) {  // -2^31 - 1, exact in a double
        return (int32_t)value;
    }
    return value < 0 ? INT32_MIN : 0;  // 0 for NaN
}

static inline uint32_t iTermSaturatingUInt32FromDoublePortable(double value) {
    if (value >= 4294967296.0) {  // 2^32
        return UINT32_MAX;
    }
    if (value > -1.0) {
        return (uint32_t)value;
    }
    return 0;  // at most -1, or NaN
}

static inline int64_t iTermSaturatingInt64FromDoublePortable(double value) {
    if (value >= 9223372036854775808.0) {  // 2^63
        return INT64_MAX;
    }
    if (value >= -9223372036854775808.0) {  // -2^63; the next double below it truncates out of range
        return (int64_t)value;
    }
    return value < 0 ? INT64_MIN : 0;  // 0 for NaN
}

static inline uint64_t iTermSaturatingUInt64FromDoublePortable(double value) {
    if (value >= 18446744073709551616.0) {  // 2^64
        return UINT64_MAX;
    }
    if (value > -1.0) {
        return (uint64_t)value;
    }
    return 0;  // at most -1, or NaN
}

#if defined(__aarch64__)
static inline int32_t iTermSaturatingInt32FromFloat(float value) {
    int32_t result;
    __asm__("fcvtzs %w0, %s1" : "=r"(result) : "w"(value));
    return result;
}

static inline uint32_t iTermSaturatingUInt32FromFloat(float value) {
    uint32_t result;
    __asm__("fcvtzu %w0, %s1" : "=r"(result) : "w"(value));
    return result;
}

static inline int64_t iTermSaturatingInt64FromFloat(float value) {
    int64_t result;
    __asm__("fcvtzs %x0, %s1" : "=r"(result) : "w"(value));
    return result;
}

static inline uint64_t iTermSaturatingUInt64FromFloat(float value) {
    uint64_t result;
    __asm__("fcvtzu %x0, %s1" : "=r"(result) : "w"(value));
    return result;
}

static inline int32_t iTermSaturatingInt32FromDouble(double value) {
    int32_t result;
    __asm__("fcvtzs %w0, %d1" : "=r"(result) : "w"(value));
    return result;
}

static inline uint32_t iTermSaturatingUInt32FromDouble(double value) {
    uint32_t result;
    __asm__("fcvtzu %w0, %d1" : "=r"(result) : "w"(value));
    return result;
}

static inline int64_t iTermSaturatingInt64FromDouble(double value) {
    int64_t result;
    __asm__("fcvtzs %x0, %d1" : "=r"(result) : "w"(value));
    return result;
}

static inline uint64_t iTermSaturatingUInt64FromDouble(double value) {
    uint64_t result;
    __asm__("fcvtzu %x0, %d1" : "=r"(result) : "w"(value));
    return result;
}
#else
static inline int32_t iTermSaturatingInt32FromFloat(float value) {
    return iTermSaturatingInt32FromFloatPortable(value);
}

static inline uint32_t iTermSaturatingUInt32FromFloat(float value) {
    return iTermSaturatingUInt32FromFloatPortable(value);
}

static inline int64_t iTermSaturatingInt64FromFloat(float value) {
    return iTermSaturatingInt64FromFloatPortable(value);
}

static inline uint64_t iTermSaturatingUInt64FromFloat(float value) {
    return iTermSaturatingUInt64FromFloatPortable(value);
}

static inline int32_t iTermSaturatingInt32FromDouble(double value) {
    return iTermSaturatingInt32FromDoublePortable(value);
}

static inline uint32_t iTermSaturatingUInt32FromDouble(double value) {
    return iTermSaturatingUInt32FromDoublePortable(value);
}

static inline int64_t iTermSaturatingInt64FromDouble(double value) {
    return iTermSaturatingInt64FromDoublePortable(value);
}

static inline uint64_t iTermSaturatingUInt64FromDouble(double value) {
    return iTermSaturatingUInt64FromDoublePortable(value);
}
#endif

// Wraps the lock expression of a @synchronized statement:
//   @synchronized(ITNonnilLock(_lock)) { ... }
// @synchronized(nil) runs its block with no lock and no error. This evaluates the expression once,
// beta-asserts that the result is not nil (crash in Development, Beta and Nightly builds; log in
// Deployment, which then does what it always did), and yields that same object to lock. See
// docs/swift-migration/concurrency.md section 2.
#define ITNonnilLock(lockExpression) \
  ({ \
    id it_nonnilLock_ = (lockExpression); \
    ITBetaAssert(it_nonnilLock_ != nil, @"@synchronized(%s) at %s:%d has a nil lock and runs unprotected", \
                 #lockExpression, __FILE__, __LINE__); \
    it_nonnilLock_; \
  })

// Names a class that Objective-C once declared as a lightweight generic and that is now written in
// Swift, which cannot give Objective-C a generic class. The macro expands to the bare class name, so
//   iTermSwiftErasedGeneric(iTermResult, NSNumber *) *result
// compiles exactly as `iTermResult *result` does. The type arguments after the class name are not
// compiled; they stay in the source so that they can be searched for and restored when the class
// becomes a Swift generic. See docs/swift-migration/translation-rules.md section 10.
#define iTermSwiftErasedGeneric(cls, ...) cls

// Crashes in every build: it calls __assert_rtn directly, so NDEBUG does not remove it. The
// condition's source text is pasted into a format string, so a % in the condition would be read
// as a format specifier, and args must begin with a string literal. On failure the message
// arguments are evaluated three or four times; the condition is evaluated once.
#define ITAssertWithMessage(condition, args...) \
    do { \
        if (!(condition)) { \
            DLog(@"Crashing because %s from:\n%@", #condition, [NSThread callStackSymbols]); \
            ELog(args); \
            __assert_rtn(__func__, __FILE__, __LINE__, [[NSString stringWithFormat:@#condition ": " args] UTF8String]); \
        } \
    } while (0)

void iTermFatalError(NSString *s) __attribute__((noreturn));

NSString *iTermDebugLogHeaderString(void);
void ToggleDebugLogging(void);
int DebugLogImpl(const char *file, int line, const char *function, NSString* value);
void RetrospectiveLogImpl(const char *file, int line, const char *function, NSString *value);
// Implemented in SwiftDebugLogging.swift. Use the SLog macro rather than calling this directly.
void iTermSystemLogImpl(const char *file, int line, const char *function, NSString *message);
// Returns the current contents of the retrospective ring (lines retained by
// RLog while debug logging was off). Deliberately NOT included in debug logs,
// since the user never opted into capturing it; surface it only when you have a
// specific reason to. iTermClearRetrospectiveLog empties the ring.
NSString *iTermRetrospectiveLogString(void);
void iTermClearRetrospectiveLog(void);
void LogForNextCrash(const char *file, int line, const char *function, NSString* value, BOOL force);
void TurnOnDebugLoggingSilently(void);
BOOL TurnOffDebugLoggingSilently(void);
void TurnOnDebugLoggingAutomatically(void);

// Any thread. Adds `provider`'s description of a subsystem's state, under `name`, to the header
// and footer of debug logs. The provider is called with the debug log lock held, so it must not
// log, and must not take a lock that is held anywhere logging happens.
void iTermRegisterDebugLogStateProvider(NSString *name, NSString *(^provider)(void));

void SetPinnedDebugLogMessage(NSString *key, NSString *value, ...) NS_FORMAT_FUNCTION(2,3);
void AppendPinnedDebugLogMessage(NSString *key, NSString *value, ...);

// Pins `message` exactly as it is, without treating it as a format string.
// SWIFT-MIGRATION-SHIM: Swift cannot call SetPinnedDebugLogMessage, which is variadic.
NS_INLINE void SetPinnedDebugLogString(NSString *key, NSString *message) {
    SetPinnedDebugLogMessage(key, @"%@", message);
}

_Noreturn NS_INLINE void iTermCrashWithMessage(const char *file,
                                               int line,
                                               const char  *function,
                                               const char  *message) {
    __assert_rtn(function, file, line, message);
}

@interface NSException(iTerm)
@property (nonatomic, readonly) NSArray<NSString *> *it_originalCallStackSymbols;
@property (nonatomic, readonly) NSString *it_compressedDescription;
- (NSException *)it_rethrowWithMessage:(NSString *)format, ...;
@end

#endif  // __OBJC__

#define VLog(args...)
//#define VLog(args...) NSLog(args)
