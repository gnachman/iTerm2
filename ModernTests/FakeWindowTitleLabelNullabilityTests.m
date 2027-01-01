//
//  FakeWindowTitleLabelNullabilityTests.m
//  ModernTests
//
//  -[iTermFakeWindowTitleLabel setTitle:subtitle:icon:alignmentProvider:] is
//  called by iTermRootTerminalView with a nil subtitle and a nil icon, the
//  normal case for a new window, under nonnull claims (unit N10 of
//  docs/swift-migration/nullability-triage.md). The body stores copies and
//  handles a missing subtitle and icon explicitly. These tests make the call
//  from Objective-C, as iTermRootTerminalView does. Before the parameters
//  were made nullable, this call was a -Wnonnull warning and a nullability
//  sanitizer report.
//

#import <XCTest/XCTest.h>

#import <Cocoa/Cocoa.h>

// iTermFakeWindowTitleLabel is a Swift class
// (sources/TerminalView/iTermFakeWindowTitleLabel.swift). ModernTests cannot
// import iTerm2SharedARC-Swift.h, so declare what these tests call.
NS_ASSUME_NONNULL_BEGIN
@interface iTermFakeWindowTitleLabel : NSTextField
@property (nullable, nonatomic, readonly) NSString *windowTitle;
@property (nullable, nonatomic, readonly) NSImage *windowIcon;
@property (nullable, nonatomic, readonly) NSString *subtitle;
- (void)setTitle:(nullable NSString *)title
        subtitle:(nullable NSString *)subtitle
            icon:(nullable NSImage *)icon
alignmentProvider:(NSTextAlignment (^NS_NOESCAPE)(NSTextField *scratch))alignmentProvider;
@end
NS_ASSUME_NONNULL_END

@interface FakeWindowTitleLabelNullabilityTests : XCTestCase
@end

@implementation FakeWindowTitleLabelNullabilityTests

- (void)testNilSubtitleAndIconShowOnlyTheTitle {
    iTermFakeWindowTitleLabel *label = [[iTermFakeWindowTitleLabel alloc] init];
    [label setTitle:@"Title"
           subtitle:nil
               icon:nil
  alignmentProvider:^NSTextAlignment(NSTextField *scratch) {
        return NSTextAlignmentLeft;
    }];
    XCTAssertEqualObjects(label.stringValue, @"Title");
    XCTAssertEqualObjects(label.windowTitle, @"Title");
    XCTAssertNil(label.subtitle);
    XCTAssertEqual(label.maximumNumberOfLines, 1);
}

@end
