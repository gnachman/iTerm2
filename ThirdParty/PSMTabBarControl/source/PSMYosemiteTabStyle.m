//
//  PSMYosemiteTabStyle.m
//  PSMTabBarControl
//
//  Created by John Pannell on 2/17/06.
//  Copyright 2006 Positive Spin Media. All rights reserved.
//

#import "PSMYosemiteTabStyle.h"

#import "DebugLogging.h"
#import "iTermAdvancedSettingsModel.h"
#import "PSMCachedTitle.h"
#import "NSColor+PSM.h"
#import "PSMOverflowPopUpButton.h"
#import "PSMRolloverButton.h"
#import "PSMTabBarCell.h"
#import "PSMTabBarControl.h"
#import <objc/runtime.h>
#import "SFSymbolEnum/SFSymbolEnum.h"
#import "iTerm2SharedARC-Swift.h"

#define kPSMMetalObjectCounterRadius 7.0
#define kPSMMetalCounterMinWidth 20

@interface NSImage (External)
- (NSImage *)it_cachingImageWithTintColor:(NSColor *)tintColor key:(const void *)key;
@end


@implementation PSMTabBarCell(PSMYosemiteTabStyle)

- (NSMutableDictionary *)psm_yosemiteAssociatedDictionary {
    NSMutableDictionary *dictionary = objc_getAssociatedObject(self, _cmd);
    if (!dictionary) {
        dictionary = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(self, _cmd, dictionary, OBJC_ASSOCIATION_RETAIN);
    }
    return dictionary;
}

- (NSAttributedString *)previousAttributedString {
    return self.psm_yosemiteAssociatedDictionary[@"attributedString"];
}

- (void)setPreviousAttributedString:(NSAttributedString *)previousAttributedString {
    self.psm_yosemiteAssociatedDictionary[@"attributedString"] = [previousAttributedString copy];
}

- (CGFloat)previousWidthOfAttributedString {
    return [self.psm_yosemiteAssociatedDictionary[@"attributedStringWidth"] doubleValue];
}

- (void)setPreviousWidthOfAttributedString:(CGFloat)previousWidthOfAttributedString {
    self.psm_yosemiteAssociatedDictionary[@"attributedStringWidth"] = @(previousWidthOfAttributedString);
}

@end

@implementation PSMYosemiteTabStyle {
    NSImage *_closeButton;
    NSImage *_closeButtonDown;
    NSImage *_closeButtonOver;
    NSImage *_addTabButtonImage;
    NSImage *_addTabButtonPressedImage;
    NSImage *_addTabButtonRolloverImage;
    NSImage *_pinImage;
}

@synthesize tabBar = _tabBar;

- (NSString *)name {
    return @"Yosemite";
}

#pragma mark -
#pragma mark Creation/Destruction

- (id)init {
    if ((self = [super init]))  {
        // Load close buttons 
        _closeButton = [[NSBundle bundleForClass:self.class] imageForResource:@"TabClose_Front"];
        _closeButton.template = YES;
        _closeButtonDown = [[NSBundle bundleForClass:self.class] imageForResource:@"TabClose_Front_Pressed"];
        _closeButtonDown.template = YES;
        _closeButtonOver = [[NSBundle bundleForClass:self.class] imageForResource:@"TabClose_Front_Rollover"];
        _closeButtonOver.template = YES;

        // Load pin indicator
        NSImageSymbolConfiguration *pinConfig =
            [NSImageSymbolConfiguration configurationWithPointSize:9
                                                            weight:NSFontWeightMedium
                                                             scale:NSImageSymbolScaleMedium];
        _pinImage = [NSImage imageWithSystemSymbolName:SFSymbolGetString(SFSymbolPinFill)
                              accessibilityDescription:@"Pinned"];
        _pinImage = [_pinImage imageWithSymbolConfiguration:pinConfig];
        _pinImage.template = YES;

        // Load "new tab" buttons
        NSString *addTabImageName = @"YosemiteAddTab";
        addTabImageName = @"BigSurAddTab";

        _addTabButtonImage = [[NSImage alloc] initByReferencingFile:[[PSMTabBarControl bundle] pathForImageResource:addTabImageName]];
        _addTabButtonPressedImage = [[NSImage alloc] initByReferencingFile:[[PSMTabBarControl bundle] pathForImageResource:addTabImageName]];
        _addTabButtonRolloverImage = [[NSImage alloc] initByReferencingFile:[[PSMTabBarControl bundle] pathForImageResource:addTabImageName]];
        _addTabButtonImage.template = YES;
        _addTabButtonPressedImage.template = YES;
        _addTabButtonRolloverImage.template = YES;
    }
    return self;
}

#pragma mark - Utility

- (BOOL)windowIsMainAndAppIsActive {
    return self.tabBar.windowIsMainAndAppIsActive;
}

- (NSAppearance *)accessoryAppearance {
    return nil;
}

// The tab color fills the cell, selected or not, and textColorForCell: picks
// black or white to stand out from it.
- (NSAppearance *)richLineColorAppearanceForCell:(PSMTabBarCell *)cell {
    if (!cell.tabColor) {
        return self.accessoryAppearance;
    }
    return [PSMTabRichContentRenderer colorAppearanceContrastingWithTextColor:[self textColorForCell:cell]];
}

#pragma mark - Control Specific

- (float)leftMarginForTabBarControl {
    return self.tabBar.insets.left;
}

- (float)rightMarginForTabBarControlWithOverflow:(BOOL)withOverflow
                                    addTabButton:(BOOL)withAddTabButton {
    if (withOverflow || withAddTabButton) {
        return 24.0f;
    }
    return 0;
}

// For vertical orientation
- (float)topMarginForTabBarControl {
    return self.tabBar.insets.top;
}

- (CGFloat)edgeDragHeight {
    NSNumber *size = [self.tabBar.delegate tabView:self.tabBar valueOfOption:PSMTabBarControlOptionDragEdgeHeight];
    return size.doubleValue;
}

- (CGFloat)intercellSpacing {
    return 0.0;
}

#pragma mark - Add Tab Button

- (NSImage *)addTabButtonImage {
    return _addTabButtonImage;
}

- (NSImage *)addTabButtonPressedImage {
    return _addTabButtonPressedImage;
}

- (NSImage *)addTabButtonRolloverImage {
    return _addTabButtonRolloverImage;
}

#pragma mark - Cell Specific

- (NSRect)dragRectForTabCell:(PSMTabBarCell *)cell
                 orientation:(PSMTabBarOrientation)tabOrientation {
    NSRect dragRect = [cell frame];
    dragRect.size.width++;

    if ([cell tabState] & PSMTab_SelectedMask) {
        if (tabOrientation != PSMTabBarHorizontalOrientation) {
            dragRect.size.height += 1.0;
            dragRect.origin.y -= 1.0;
            dragRect.origin.x += 2.0;
            dragRect.size.width -= 3.0;
        }
    } else if (tabOrientation == PSMTabBarVerticalOrientation) {
        dragRect.origin.x--;
    }

    return dragRect;
}

- (NSRect)closeButtonRectForTabCell:(PSMTabBarCell *)cell {
    if (cell.isPinned) {
        return NSZeroRect;
    }
    NSRect cellFrame = [cell frame];

    if ([cell hasCloseButton] == NO) {
        return NSZeroRect;
    }

    NSRect result;
    result.size = [_closeButton size];
    result.origin.x = cellFrame.origin.x + kSPMTabBarCellInternalXMargin;
    result.origin.y = cellFrame.origin.y + floor((cellFrame.size.height - result.size.height) / 2.0);

    return result;
}

- (NSRect)iconRectForTabCell:(PSMTabBarCell *)cell {
    NSRect cellFrame = [cell frame];

    if ([cell hasIcon] == NO) {
        return NSZeroRect;
    }

    CGFloat minX;
    if ([cell count]) {
        NSRect objectCounterRect = [self objectCounterRectForTabCell:cell];
        minX = NSMinX(objectCounterRect);
    } else if (![[cell indicator] isHidden]) {
        minX = NSMinX([self indicatorRectForTabCell:cell]) - kSPMTabBarCellInternalXMargin;
    } else {
        minX = NSMaxX(cellFrame) - kSPMTabBarCellInternalXMargin;
    }
    NSRect result;
    result.size = NSMakeSize(kPSMTabBarIconWidth, kPSMTabBarIconWidth);
    result.origin.x = minX - kPSMTabBarCellIconPadding - kPSMTabBarIconWidth;
    CGFloat centeredMinY = cellFrame.origin.y + floor((cellFrame.size.height - result.size.height) / 2.0) - 1;
    if (cell.controlView.window.backingScaleFactor > 1) {
        centeredMinY += 0.5;
    }
    result.origin.y = [self minYForAccessoryOfHeight:result.size.height
                                              inCell:cell
                                        centeredMinY:centeredMinY];

    return result;
}

- (CGFloat)retinaRoundUpCell:(PSMTabBarCell *)cell value:(CGFloat)value {
    NSWindow *window = cell.controlView.window;
    if (!window) {
        return ceil(value);
    }
    CGFloat scale = window.backingScaleFactor;
    if (!scale) {
        scale = [[NSScreen mainScreen] backingScaleFactor];
    }
    if (!scale) {
        scale = 1;
    }
    return ceil(scale * value) / scale;
}

- (NSRect)indicatorRectForTabCell:(PSMTabBarCell *)cell {
    NSRect cellFrame = [cell frame];

    CGFloat minX;
    if ([cell count]) {
        // Indicator to the left of the tab number
        NSRect objectCounterRect = [self objectCounterRectForTabCell:cell];
        minX = NSMinX(objectCounterRect);
    } else {
        // Indicator on the right edge of the tab.
        minX = NSMaxX(cellFrame) - kSPMTabBarCellInternalXMargin;
    }
    NSRect result;
    result.size = NSMakeSize(kPSMTabBarIndicatorWidth, kPSMTabBarIndicatorWidth);
    result.origin.x = minX - kPSMTabBarCellIconPadding - kPSMTabBarIndicatorWidth;
    result.origin.y = [self minYForAccessoryOfHeight:result.size.height
                                              inCell:cell
                                        centeredMinY:cellFrame.origin.y + floor((cellFrame.size.height - result.size.height) / 2.0)];

    return result;
}

// A tab with rich content lines puts its icons and activity indicator on its
// first line instead of in its middle, which in a tall tab is between lines.
// Other tabs use centeredMinY, so they look as they always have.
- (CGFloat)minYForAccessoryOfHeight:(CGFloat)height
                             inCell:(PSMTabBarCell *)cell
                       centeredMinY:(CGFloat)centeredMinY {
    NSArray<PSMTabRichLine *> *richLines = [self drawnRichLinesForCell:cell];
    if (!richLines) {
        return centeredMinY;
    }
    const CGFloat midY = [PSMTabRichContentRenderer firstLineMidYForLines:richLines
                                                                   inRect:cell.frame
                                                                 baseFont:[NSFont systemFontOfSize:self.fontSize]];
    return round(midY - height / 2.0);
}

// How far a progress bar fades into its tab below its solid band.
static const CGFloat PSMTabBarProgressBarFadeHeight = 6;

// The solid band runs along the cell's top edge and the rest fades into the
// cell, so the bar reads as part of this tab rather than its neighbor's.
- (NSRect)progressBarRectForTabCell:(PSMTabBarCell *)cell {
    NSRect cellFrame = [cell frame];
    return NSMakeRect(cellFrame.origin.x,
                      cellFrame.origin.y,
                      cellFrame.size.width,
                      MIN(NSHeight(cellFrame), PSMTabBarProgressBarHeight + PSMTabBarProgressBarFadeHeight));
}

- (NSRect)adjustedCellRect:(NSRect)rect generic:(NSRect)generic {
    return rect;
}

- (NSRect)dirtyFrameForCell:(PSMTabBarCell *)cell {
    return NSInsetRect(cell.frame, -2, -2);
}

- (PSMRolloverButton *)makeAddTabButtonWithFrame:(NSRect)addTabButtonRect {
    PSMRolloverButton *_addTabButton = [[PSMRolloverButton alloc] initWithFrame:addTabButtonRect];
    if (_addTabButton) {
        NSImage *newButtonImage = [self addTabButtonImage];
        if (newButtonImage) {
            [_addTabButton setUsualImage:newButtonImage];
        }
        newButtonImage = [self addTabButtonPressedImage];
        if (newButtonImage) {
            [_addTabButton setAlternateImage:newButtonImage];
        }
        newButtonImage = [self addTabButtonRolloverImage];
        if (newButtonImage) {
            [_addTabButton setRolloverImage:newButtonImage];
        }
        [_addTabButton setTitle:@""];
        [_addTabButton setImagePosition:NSImageOnly];
        [_addTabButton setButtonType:NSButtonTypeMomentaryChange];
        [_addTabButton setBordered:NO];
        [_addTabButton setBezelStyle:NSBezelStyleShadowlessSquare];
    }
    return _addTabButton;
}

- (NSButton *)makeOverflowButtonWithFrame:(NSRect)frame {
    return [[PSMOverflowPopUpButton alloc] initWithFrame:frame pullsDown:YES];
}

- (NSRect)frameForOverflowButtonWithAddTabButton:(BOOL)showAddTabButton
                                   enclosureSize:(NSSize)enclosureSize
                                  standardHeight:(CGFloat)standardHeight {
    NSRect cellRect;

    cellRect.size.height = standardHeight;
    cellRect.size.width = [self rightMarginForTabBarControlWithOverflow:YES
                                                           addTabButton:showAddTabButton];
    if ([self orientation] == PSMTabBarHorizontalOrientation) {
        cellRect.origin.y = 0;
        cellRect.origin.x = enclosureSize.width - [self rightMarginForTabBarControlWithOverflow:YES
                                                                                   addTabButton:showAddTabButton] + 1;
    } else {
        cellRect.origin.x = 0;
        cellRect.origin.y = enclosureSize.height - standardHeight;
        cellRect.size.width = enclosureSize.width;
    }
    return cellRect;
}

- (NSRect)frameForAddTabButtonWithCellWidths:(NSArray<NSNumber *> *)widths height:(CGFloat)height {
    NSRect cellRect;
    cellRect.origin.y = 0;
    cellRect.origin.x = [self leftMarginForTabBarControl] + [[widths valueForKeyPath:@"@sum.floatValue"] floatValue];
    cellRect.size.width = self.addTabButtonSize.width;
    cellRect.size.height = height;
    return cellRect;
}

- (NSSize)addTabButtonSize {
    return NSMakeSize(24, 24);
}

- (CGFloat)tabBarHeight {
    return [iTermAdvancedSettingsModel defaultTabBarHeight];
}

- (NSRect)objectCounterRectForTabCell:(PSMTabBarCell *)cell {
    NSRect cellFrame = [cell frame];

    if ([cell count] == 0) {
        return NSZeroRect;
    }

    float countWidth = [self retinaRoundUpCell:cell value:[[self attributedObjectCountValueForTabCell:cell] size].width];
    countWidth += (2 * kPSMMetalObjectCounterRadius - 6.0);
    if (countWidth < kPSMMetalCounterMinWidth) {
        countWidth = kPSMMetalCounterMinWidth;
    }

    NSRect result;
    result.size = NSMakeSize(countWidth, 2 * kPSMMetalObjectCounterRadius); // temp
    result.origin.x = cellFrame.origin.x + cellFrame.size.width - kSPMTabBarCellInternalXMargin - result.size.width;
    result.origin.y = cellFrame.origin.y + floor((cellFrame.size.height - result.size.height) / 2.0);

    return result;
}

- (CGFloat)widthOfLeftMatterInCell:(PSMTabBarCell *)cell {
    CGFloat resultWidth = 0.0;

    // left margin
    resultWidth = kSPMTabBarCellInternalXMargin;

    // close button?
    resultWidth += [_closeButton size].width + kPSMTabBarCellPadding;

    // icon?
    if ([cell hasIcon]) {
        resultWidth += kPSMTabBarIconWidth + kPSMTabBarCellIconPadding;
    }
    return resultWidth;
}

- (CGFloat)widthOfRightMatterInCell:(PSMTabBarCell *)cell {
    CGFloat resultWidth = 0;
    // object counter?
    if ([cell count] > 0) {
        resultWidth += [self objectCounterRectForTabCell:cell].size.width + kPSMTabBarCellPadding;
    } else {
        resultWidth += [_closeButton size].width + kPSMTabBarCellPadding;
    }

    // indicator?
    if ([[cell indicator] isHidden] == NO) {
        resultWidth += kPSMTabBarCellPadding + kPSMTabBarIndicatorWidth;
    }

    // right margin
    resultWidth += kSPMTabBarCellInternalXMargin;
    return resultWidth;
}

- (float)minimumWidthOfTabCell:(PSMTabBarCell *)cell {
    if (cell.isPinned) {
        return self.tabBar.pinnedTabWidth;
    }
    return ceil([self widthOfLeftMatterInCell:cell] +
                kPSMMinimumTitleWidth +
                [self widthOfRightMatterInCell:cell]);
}

- (CGFloat)widthOfAttributedStringInCell:(PSMTabBarCell *)cell {
    NSAttributedString *attributedString = [cell attributedStringValue];
    if (![cell.previousAttributedString isEqualToAttributedString:attributedString]) {
        cell.previousAttributedString = attributedString;
        CGFloat width = [attributedString size].width;
        cell.previousWidthOfAttributedString = width;
        return width;
    } else {
        return cell.previousWidthOfAttributedString;
    }
}

- (float)desiredWidthOfTabCell:(PSMTabBarCell *)cell {
    if (cell.isPinned) {
        return self.tabBar.pinnedTabWidth;
    }
    // Rich content replaces the title, so fit its widest line instead.
    NSArray<PSMTabRichLine *> *richLines = [self richLinesForCell:cell];
    const CGFloat labelWidth = richLines
        ? [PSMTabRichContentRenderer preferredWidthForLines:richLines baseFont:[NSFont systemFontOfSize:self.fontSize]]
        : [self widthOfAttributedStringInCell:cell];
    return ceil([self widthOfLeftMatterInCell:cell] +
                labelWidth +
                [self widthOfRightMatterInCell:cell]);
}

#pragma mark - Cell Values

- (NSAttributedString *)attributedObjectCountValueForTabCell:(PSMTabBarCell *)cell {
    const NSInteger count = cell.count;
    NSString *contents = [@(count) stringValue];
    NSString *const modifierString = [cell modifierString];
    if (modifierString.length > 0 && count < 9) {
        contents = [modifierString stringByAppendingString:contents];
    } else if (modifierString.length > 0 && [cell isLast]) {
        contents = [modifierString stringByAppendingString:@"9"];
    } else {
        contents = @"";
    }
    NSDictionary *attributes =
        @{ NSFontAttributeName: [NSFont systemFontOfSize:self.fontSize],
           NSForegroundColorAttributeName: [self textColorForCell:cell] };
    return [[NSAttributedString alloc] initWithString:contents attributes:attributes];
}

- (NSColor *)textColorDefaultSelected:(BOOL)selected backgroundColor:(NSColor *)backgroundColor windowIsMainAndAppIsActive:(BOOL)mainAndActive {
    CGFloat value;
    if (mainAndActive) {
        value = 0;
    } else {
        if (selected) {
            value = 189;
        } else {
            value = 164;
        }
    }
    return [NSColor colorWithSRGBRed:value/255.0 green:value/255.0 blue:value/255.0 alpha:1];
}

- (NSColor *)textColorForCell:(PSMTabBarCell *)cell {
    DLog(@"cell=%@", cell);
    const BOOL selected = (cell.state == NSControlStateValueOn);
    if ([self anyTabHasColor]) {
        DLog(@"anyTabHasColor. computing tab color brightness.");
        CGFloat cellBrightness = [self tabColorBrightness:cell];
        DLog(@"brightness of %@ is %@", cell, @(cellBrightness));
        if (selected) {
            DLog(@"is selected");
            // Select cell when any cell has a tab color
            if (cellBrightness > 0.5) {
                DLog(@"is bright. USE BLACK TEXT COLOR");
                // bright tab
                return [NSColor blackColor];
            } else {
                DLog(@"is dark. Use white text");
                // dark tab
                return [NSColor whiteColor];
            }
        } else {
            DLog(@"Not selected");
            // Non-selected cell when any cell has a tab color
            CGFloat prominence = [[_tabBar.delegate tabView:_tabBar valueOfOption:PSMTabBarControlOptionColoredUnselectedTabTextProminence] doubleValue];
            if (cellBrightness > 0.5) {
                // Light tab
                return [NSColor colorWithWhite:0 alpha:prominence];
            } else {
                // Dark tab
                return [NSColor colorWithWhite:1 alpha:prominence];
            }
        }
    } else {
        DLog(@"No tab has color");
        // No cell has a tab color
        const BOOL mainAndActive = self.windowIsMainAndAppIsActive;
        if (selected) {
            DLog(@"selected");
            return [self textColorDefaultSelected:YES backgroundColor:nil windowIsMainAndAppIsActive:mainAndActive];
        } else {
            DLog(@"not selected");
            return [self textColorDefaultSelected:NO backgroundColor:nil windowIsMainAndAppIsActive:mainAndActive];
        }
    }
}

- (PSMHTMLTitleMode)htmlTitleMode {
    return [PSMTitleMarkup modeForRawValue:[[_tabBar.delegate tabView:_tabBar valueOfOption:PSMTabBarControlOptionHTMLTitleMode] integerValue]];
}

- (PSMCachedTitleInputs *)cachedTitleInputsForTabCell:(PSMTabBarCell *)cell {
    const PSMHTMLTitleMode htmlMode = [self htmlTitleMode];
    id<PSMPUAFontProvider> puaFontProvider = [_tabBar.delegate tabView:_tabBar valueOfOption:PSMTabBarControlOptionPUAFontProvider];
    // When the style can't draw a separate subtitle line (short bar / single-line
    // style), fold subtitleString into the title so its content still shows,
    // unless the delegate would rather not show it at all.
    NSString *title = cell.stringValue;
    if (!self.supportsMultiLineLabels && cell.subtitleString.length > 0 && [self foldsSubtitleIntoTitle]) {
        title = [NSString stringWithFormat:@"%@ %@", cell.stringValue, cell.subtitleString];
    } else if (cell.subtitleString) {
        title = [PSMTitleMarkup linesForTitle:cell.stringValue subtitle:cell.subtitleString mode:htmlMode][0];
    }
    PSMCachedTitleInputs *inputs = [[PSMCachedTitleInputs alloc] initWithTitle:title
                                                               truncationStyle:cell.truncationStyle
                                                                         color:[self textColorForCell:cell]
                                                                       graphic:[(id)[(NSTabViewItem *)[cell representedObject] identifier] psmTabGraphic]
                                                                   orientation:_orientation
                                                                      fontSize:self.fontSize
                                                                      htmlMode:htmlMode
                                                               puaFontProvider:puaFontProvider];
    return inputs;
}

- (BOOL)foldsSubtitleIntoTitle {
    PSMTabBarControl *tabBar = _tabBar;
    NSNumber *value = tabBar ? [tabBar.delegate tabView:tabBar valueOfOption:PSMTabBarControlOptionFoldsSubtitleIntoTitle] : nil;
    return value ? value.boolValue : YES;
}

- (PSMCachedTitleInputs *)cachedSubtitleInputsForTabCell:(PSMTabBarCell *)cell {
    if (!cell.subtitleString) {
        return nil;
    }
    const PSMHTMLTitleMode htmlMode = [self htmlTitleMode];
    id<PSMPUAFontProvider> puaFontProvider = [_tabBar.delegate tabView:_tabBar valueOfOption:PSMTabBarControlOptionPUAFontProvider];
    NSColor *color = [self textColorForCell:cell];
    NSColor *subtitleColor = nil;
    id tab = [(NSTabViewItem *)[cell representedObject] identifier];
    if ([tab respondsToSelector:@selector(psmTabStatusSubtitleColor)]) {
        subtitleColor = [tab psmTabStatusSubtitleColor];
    }
    if (!subtitleColor) {
        subtitleColor = [color colorWithAlphaComponent:color.alphaComponent * 0.7];
    }
    NSString *subtitle = [PSMTitleMarkup linesForTitle:cell.stringValue subtitle:cell.subtitleString mode:htmlMode][1];
    PSMCachedTitleInputs *inputs = [[PSMCachedTitleInputs alloc] initWithTitle:subtitle
                                                               truncationStyle:cell.truncationStyle
                                                                         color:subtitleColor
                                                                       graphic:nil
                                                                   orientation:_orientation
                                                                      fontSize:self.subtitleFontSize
                                                                      htmlMode:htmlMode
                                                               puaFontProvider:puaFontProvider];
    return inputs;
}

- (CGFloat)fontSize {
    // A style not attached to a tab bar has no delegate to ask; the message to the nil
    // delegate gave no override. The delegate's tabView parameter is nonnull.
    PSMTabBarControl *tabBar = _tabBar;
    NSNumber *override = tabBar ? [tabBar.delegate tabView:tabBar valueOfOption:PSMTabBarControlOptionFontSizeOverride] : nil;
    if (override) {
        return override.doubleValue;
    }
    return 11.0;
}

- (CGFloat)subtitleFontSize {
    return round(self.fontSize * 0.8);
}

#pragma mark - Drawing

- (NSColor *)topLineColorSelected:(BOOL)selected {
    return [NSColor clearColor];
}

- (NSColor *)verticalLineColorSelected:(BOOL)selected {
    return [NSColor colorWithWhite:0 alpha:0.07];
}

- (NSColor *)bottomLineColorSelected:(BOOL)selected {
    return [NSColor colorWithSRGBRed:230.0/255.0 green:230.0/255.0 blue:230.0/255.0 alpha:1];
}

- (NSColor *)bigSurBackgroundColorSelected:(BOOL)selected highlightAmount:(CGFloat)highlightAmount {
    if (selected) {
        // Reveal the visual effect view with material NSVisualEffectMaterialTitlebar beneath the tab bar.
        // Per NSColor.h, windowFrameColor is described as:
        // Historically used as the color of the window chrome, which is no longer able to be represented by a color. No longer used.
        return [NSColor clearColor];
    }
    // `base` gives how much darker the unselected tab is as an alpha value.
    CGFloat base = [[_tabBar.delegate tabView:_tabBar valueOfOption:PSMTabBarControlOptionLightModeInactiveTabDarkness] doubleValue];
    return [NSColor colorWithWhite:0 alpha:base + (1 - base) * (highlightAmount * 0.05)];
}

- (NSColor *)backgroundColorSelected:(BOOL)selected highlightAmount:(CGFloat)highlightAmount {
    return [self bigSurBackgroundColorSelected:selected highlightAmount:highlightAmount];
}

- (void)drawHorizontalLineInFrame:(NSRect)rect y:(CGFloat)y {
    NSRectFillUsingOperation(NSMakeRect(NSMinX(rect), y, rect.size.width + 1, 1),
                             NSCompositingOperationSourceOver);
}

- (void)drawVerticalLineInFrame:(NSRect)rect x:(CGFloat)x {
    CGFloat topInset = 1;
    CGFloat bottomInset = 0;
    NSRect modifiedRect = NSMakeRect(x, NSMinY(rect) + topInset, 1, rect.size.height - topInset - bottomInset);
    NSRectFillUsingOperation(modifiedRect, NSCompositingOperationSourceOver);
}

- (NSColor *)cellBackgroundColorForTabColor:(NSColor *)tabColor
                                    selected:(BOOL)selected {
    // Alpha the non-key window's tab colors a bit to make it clearer which window is key.
    CGFloat alpha;
    const BOOL keyMainAndActive = self.windowIsMainAndAppIsActive;
    if (keyMainAndActive) {
        if (selected) {
            alpha = 1;
        } else {
            alpha = 0.4;
        }
    } else {
        if (selected) {
            alpha = 0.6;
        } else {
            alpha = 0.3;
        }
    }
    CGFloat components[4];
    [tabColor getComponents:components];
    for (int i = 0; i < 3; i++) {
        components[i] = components[i] * alpha + 0.5 * (1 - alpha);
    }
    NSColor *color = [NSColor colorWithColorSpace:tabColor.colorSpace components:components count:4];
    return color;
}

- (NSColor *)effectiveBackgroundColorForTabWithTabColor:(NSColor *)tabColor
                                               selected:(BOOL)selected
                                        highlightAmount:(CGFloat)highlightAmount
                                                 window:(NSWindow *)window {
    DLog(@"Computing effective background color for tab with color %@ selected=%@ highlight=%@", tabColor, @(selected), @(highlightAmount));
    NSColor *base = [[self backgroundColorSelected:selected highlightAmount:highlightAmount] it_srgbForColorInWindow:window];
    DLog(@"base=%@", base);
    if (tabColor) {
        NSColor *cellbg = [self cellBackgroundColorForTabColor:tabColor selected:selected];
        DLog(@"cellbg=%@", cellbg);
        NSColor *overcoat = [cellbg it_srgbForColorInWindow:window];
        DLog(@"overcoat=%@", overcoat);
        const CGFloat a = overcoat.alphaComponent;
        const CGFloat q = 1-a;
        CGFloat r = q * base.redComponent + a * overcoat.redComponent;
        CGFloat g = q * base.greenComponent + a * overcoat.greenComponent;
        CGFloat b = q * base.blueComponent + a * overcoat.blueComponent;
        CGFloat components[4] = { r, g, b, 1 };
        NSColor *result = [NSColor colorWithColorSpace:tabColor.colorSpace components:components count:4];
        DLog(@"return %@", result);
        return result;
    } else {
        DLog(@"return base %@", base);
        return base;
    }
}

- (void)drawShadowForUnselectedTabInRect:(NSRect)backgroundRect {
    const CGFloat shadowHeight = 4;
    NSRect shadowRect = backgroundRect;
    shadowRect.size.height = shadowHeight;
    static NSImage *image;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        image = [[NSBundle bundleForClass:[self class]] imageForResource:@"UnselectedTabShadow"];
    });
    [image drawInRect:shadowRect];
}

- (void)drawCellBackgroundSelected:(BOOL)selected
                            inRect:(NSRect)cellFrame
                      withTabColor:(NSColor *)tabColor
                   highlightAmount:(CGFloat)highlightAmount
                        horizontal:(BOOL)horizontal {
    [[self backgroundColorSelected:selected highlightAmount:highlightAmount] set];
    NSRect backgroundRect = cellFrame;
    NSEdgeInsets backgroundInsets = [self backgroundInsetsWithHorizontalOrientation:horizontal];
    backgroundRect.origin.x += backgroundInsets.left;
    backgroundRect.origin.y += backgroundInsets.top;
    backgroundRect.size.width -= backgroundInsets.left + backgroundInsets.right;
    backgroundRect.size.height -= backgroundInsets.top + backgroundInsets.bottom;
    if (!horizontal) {
        // The bar background color is extended by a half point to get a two-tone effect with the
        // right-side line but here we want to remove it completely.
        backgroundRect.size.width += 0.5;
    }
    NSRectFill(backgroundRect);

    if (tabColor) {
        NSColor *color = [self cellBackgroundColorForTabColor:tabColor selected:selected];
        // Alpha the inactive tab's colors a bit to make it clear which tab is active.
        [color set];
        NSRectFillUsingOperation(cellFrame, NSCompositingOperationSourceOver);
    }

    if (!selected && _orientation == PSMTabBarHorizontalOrientation) {
        [self drawShadowForUnselectedTabInRect:backgroundRect];
    }
}

- (NSEdgeInsets)backgroundInsetsWithHorizontalOrientation:(BOOL)horizontal {
    NSEdgeInsets insets = NSEdgeInsetsZero;
    return insets;
}


- (void)drawCellBackgroundAndFrameHorizontallyOriented:(BOOL)horizontal
                                                inRect:(NSRect)cellFrame
                                              selected:(BOOL)selected
                                          withTabColor:(NSColor *)tabColor
                                               isFirst:(BOOL)isFirst
                                                isLast:(BOOL)isLast
                                       highlightAmount:(CGFloat)highlightAmount {
    [self drawCellBackgroundSelected:selected
                              inRect:cellFrame
                        withTabColor:tabColor
                     highlightAmount:highlightAmount
                          horizontal:horizontal];
    if (horizontal) {
        BOOL shouldDrawLeftLine;
        if (isFirst && NSMinX(cellFrame) > 1) {
            shouldDrawLeftLine = YES;
        } else {
            // Because alpha is less than 1, we don't want to double-draw. I don't think
            // drawing the left line is necessary in earlier macOS versions either but I
            // don't feel like adding any risk at the moment.
            shouldDrawLeftLine = NO;
        }
        if (shouldDrawLeftLine) {
            // Left line
            [[self verticalLineColorSelected:selected] set];
            [self drawVerticalLineInFrame:cellFrame x:NSMinX(cellFrame)];
        }
        // Right line
        [[self verticalLineColorSelected:selected] set];
        CGFloat rightAdjustment = 0;
        rightAdjustment = isLast ? 0 : 1;
        [self drawVerticalLineInFrame:cellFrame x:NSMaxX(cellFrame) - rightAdjustment];

        // Top line
        [[self topLineColorSelected:selected] set];
        // Bottom line
    } else {
        // Bottom line
        [[self verticalLineColorSelected:selected] set];
        const NSEdgeInsets insets = [self insetsForTabBarDividers];
        cellFrame.origin.x += insets.left;
        cellFrame.size.width -= (insets.left + insets.right);
        [self drawHorizontalLineInFrame:cellFrame y:NSMaxY(cellFrame) - 1];
    }
}

- (NSEdgeInsets)insetsForTabBarDividers {
    return NSEdgeInsetsMake(0, 0.5, 0, 2);
}

- (void)drawTabCell:(PSMTabBarCell *)cell highlightAmount:(CGFloat)highlightAmount {
    // TODO: Test hidden control, whose height is less than 2. Maybe it happens while dragging?
    [self drawCellBackgroundAndFrameHorizontallyOriented:(_orientation == PSMTabBarHorizontalOrientation)
                                                  inRect:cell.frame
                                                selected:([cell state] == NSControlStateValueOn)
                                            withTabColor:[cell tabColor]
                                                 isFirst:cell == _tabBar.cells.firstObject
                                                  isLast:cell == _tabBar.cells.lastObject
                                         highlightAmount:highlightAmount];
    [self drawInteriorWithTabCell:cell inView:[cell controlView] highlightAmount:highlightAmount];
}

- (CGFloat)tabColorBrightness:(PSMTabBarCell *)cell {
    NSColor *color = [self effectiveBackgroundColorForTabWithTabColor:cell.tabColor
                                                             selected:(cell.state == NSControlStateValueOn)
                                                      highlightAmount:0
                                                               window:cell.controlView.window];
    // This gets blended over a NSVisualEffectView, whose color is a mystery. Assume it's
    // related to light/dark mode.
    NSAppearanceName bestMatch = [_tabBar.effectiveAppearance bestMatchFromAppearancesWithNames:@[ NSAppearanceNameDarkAqua,
                                                                                                   NSAppearanceNameVibrantDark,
                                                                                                   NSAppearanceNameAqua,
                                                                                                   NSAppearanceNameVibrantLight ]];
    const CGFloat frontAlpha = color.alphaComponent;
    CGFloat backBrightness;
    const CGFloat frontBrightness = [color it_hspBrightness];
    if ([bestMatch isEqualToString:NSAppearanceNameDarkAqua] ||
        [bestMatch isEqualToString:NSAppearanceNameVibrantDark]) {
        backBrightness = 0;
    } else {
        backBrightness = 1;
    }
    return backBrightness * (1 - frontAlpha) + frontAlpha * frontBrightness;
}

- (BOOL)anyTabHasColor {
    return [_tabBar.cells indexOfObjectPassingTest:^BOOL(PSMTabBarCell * _Nonnull cell, NSUInteger idx, BOOL * _Nonnull stop) {
        return cell.tabColor != nil;
    }] != NSNotFound;
}

- (void)drawPostHocDecorationsOnSelectedCell:(PSMTabBarCell *)cell
                               tabBarControl:(PSMTabBarControl *)bar {
    if (self.anyTabHasColor) {
        const CGFloat brightness = [self tabColorBrightness:cell];
        NSRect rect = NSInsetRect(cell.frame, -0.5, 0.5);
        NSBezierPath *path;

        NSColor *outerColor;
        NSColor *innerColor;
        NSNumber *strengthNumber = [bar.delegate tabView:bar valueOfOption:PSMTabBarControlOptionColoredSelectedTabOutlineStrength] ?: @0.5;
        CGFloat strength = strengthNumber.doubleValue;
        const BOOL keyMainAndActive = self.windowIsMainAndAppIsActive;
        const CGFloat alpha = MIN(MAX(strength, 0), 1) * (keyMainAndActive ? 1 : 0.6);
        if (brightness > 0.5) {
            outerColor = [NSColor colorWithWhite:1 alpha:alpha];
            innerColor = [NSColor colorWithWhite:0 alpha:alpha];
        } else {
            outerColor = [NSColor colorWithWhite:0 alpha:alpha];
            innerColor = [NSColor colorWithWhite:1 alpha:alpha];
        }

        [outerColor set];
        const CGFloat width = MIN(MAX(strength, 1), 3);
        rect = NSInsetRect(rect, width - 1, width - 1);
        path = [NSBezierPath bezierPathWithRect:rect];
        [path setLineWidth:width];
        [path stroke];

        [innerColor set];
        rect = NSInsetRect(rect, width, width);
        path = [NSBezierPath bezierPathWithRect:rect];
        [path setLineWidth:width];
        [path stroke];
    }
}

const void *PSMTabStyleLightColorKey = "light";
const void *PSMTabStyleDarkColorKey = "dark";

- (void)drawInteriorWithTabCell:(PSMTabBarCell *)cell
                         inView:(NSView*)controlView
                highlightAmount:(CGFloat)highlightAmount {
    NSRect cellFrame = [cell frame];
    float labelPosition = cellFrame.origin.x + kSPMTabBarCellInternalXMargin;

    // close button
    NSSize closeButtonSize = NSZeroSize;
    NSRect closeButtonRect = [cell closeButtonRectForFrame:cellFrame];
    NSImage *closeButton = nil;
    const BOOL showCloseButton = !cell.isPinned;

    closeButton = _closeButton;
    if ([cell closeButtonOver]) {
        closeButton = _closeButtonOver;
    }
    if ([cell closeButtonPressed]) {
        closeButton = _closeButtonDown;
    }
    NSColor *closeButtonTintColor;
    const void *colorKey;
    if ([self tabColorBrightness:cell] < 0.5) {
        colorKey = PSMTabStyleLightColorKey;
        closeButtonTintColor = [NSColor whiteColor];
    } else {
        colorKey = PSMTabStyleDarkColorKey;
        closeButtonTintColor = [NSColor blackColor];
    }
    closeButton = [closeButton it_cachingImageWithTintColor:closeButtonTintColor
                                                        key:colorKey];

    CGFloat reservedSpace = 0;
    closeButtonSize = [closeButton size];
    PSMCachedTitle *cachedTitle = cell.cachedTitle;

    if ([cell hasCloseButton] && showCloseButton) {
        if (cell.isCloseButtonSuppressed && _orientation == PSMTabBarHorizontalOrientation) {
            // Do not use this much space on the left for the label, but the label is centered as
            // though it is not reserved if it's not too long.
            //
            //                Center
            //                   V
            // [(reserved)  short-label            ]
            // [(reserved)long-------------label   ]
            reservedSpace = closeButtonSize.width + kPSMTabBarCellPadding;
        } else {
            labelPosition += closeButtonSize.width + kPSMTabBarCellPadding;
        }
    } else if (cell.isPinned) {
        // Reserve space for pin indicator icon so it doesn't overlap the title.
        labelPosition += closeButtonSize.width + kPSMTabBarCellPadding;
    }

    // Draw close button
    CGFloat closeButtonAlpha = 0;
    if ([cell hasCloseButton] && [cell closeButtonVisible] && showCloseButton) {
        if (cell.isCloseButtonSuppressed) {
            closeButtonAlpha = highlightAmount;
        } else {
            closeButtonAlpha = 1;
        }
        const BOOL keyMainAndActive = self.windowIsMainAndAppIsActive;
        if (!keyMainAndActive) {
            closeButtonAlpha /= 2;
        }
        [closeButton drawAtPoint:closeButtonRect.origin
                        fromRect:NSZeroRect
                       operation:NSCompositingOperationSourceOver
                        fraction:closeButtonAlpha];

    }
    // Draw pin indicator for pinned tabs. A compact one has room for only one
    // of its pin and graphic, and prefers the graphic. In a vertical bar the
    // pin goes before the graphic.
    const BOOL compactPinned = [self isCompactPinnedCell:cell];
    const BOOL showsPin = cell.isPinned && _pinImage && (!compactPinned || !cachedTitle.inputs.graphic);
    if (showsPin) {
        NSImage *pinIcon = [_pinImage it_cachingImageWithTintColor:closeButtonTintColor
                                                               key:colorKey];
        NSSize pinSize = [pinIcon size];
        NSRect pinRect;
        pinRect.size = pinSize;
        pinRect.origin.x = cellFrame.origin.x + kSPMTabBarCellInternalXMargin;
        // A rich tab puts it on its first line, like its other accessories.
        pinRect.origin.y = [self minYForAccessoryOfHeight:pinSize.height
                                                   inCell:cell
                                             centeredMinY:cellFrame.origin.y + floor((cellFrame.size.height - pinSize.height) / 2.0)];
        CGFloat pinAlpha = self.windowIsMainAndAppIsActive ? 0.6 : 0.3;
        [pinIcon drawInRect:pinRect
                   fromRect:NSZeroRect
                  operation:NSCompositingOperationSourceOver
                   fraction:pinAlpha
             respectFlipped:YES
                      hints:nil];
    }
    // Draw graphic icon (i.e., the app icon, not new-output indicator icon) over close button.
    if (cachedTitle.inputs.graphic) {
        // Normally the graphic takes the close button's place. A pinned tab
        // that shows its pin puts the graphic after the pin instead.
        const CGFloat graphicX = showsPin ? labelPosition : NSMinX(cellFrame) + 6;
        const CGFloat width = [self drawGraphicForCell:cell
                                                 image:cachedTitle.inputs.graphic
                                                     x:graphicX
                                                 alpha:1 - closeButtonAlpha];
        if (showsPin) {
            labelPosition = graphicX + width;
        } else if (_orientation == PSMTabBarHorizontalOrientation) {
            reservedSpace = MAX(reservedSpace, width);
        } else {
            labelPosition = MAX(labelPosition, width + kPSMTabBarCellPadding);
        }
    }

    // icon
    BOOL drewIcon = NO;
    NSRect iconRect = NSZeroRect;
    if ([cell hasIcon]) {
        // There is an icon. Draw it as long as the amount of space left for the label is more than
        // the size of the icon. This is a heuristic to roughly prioritize the label over the icon.
        const CGFloat labelWidth = [self widthForLabelInCell:cell
                                               labelPosition:labelPosition
                                                     hasIcon:YES
                                                    iconRect:iconRect
                                                 cachedTitle:cachedTitle
                                               reservedSpace:reservedSpace
                                                boundingSize:NULL
                                                    truncate:NULL];
        NSImage *icon = [(id)[(NSTabViewItem *)[cell representedObject] identifier] icon];
        const CGFloat minimumLabelWidth =
        [[self.tabBar.delegate tabView:self.tabBar
                         valueOfOption:PSMTabBarControlOptionMinimumSpaceForLabel] doubleValue];
        if (labelWidth > minimumLabelWidth) {
            drewIcon = YES;
            iconRect = [self iconRectForTabCell:cell];

            // center in available space (in case icon image is smaller than kPSMTabBarIconWidth)
            if ([icon size].width < kPSMTabBarIconWidth) {
                iconRect.origin.x += (kPSMTabBarIconWidth - [icon size].width)/2.0;
            }
            if ([icon size].height < kPSMTabBarIconWidth) {
                iconRect.origin.y -= (kPSMTabBarIconWidth - [icon size].height)/2.0;
            }

            [icon drawInRect:iconRect
                    fromRect:NSZeroRect
                   operation:NSCompositingOperationSourceOver
                    fraction:1.0
              respectFlipped:YES
                       hints:nil];
        }
    }

    // object counter
    if ([cell count] > 0) {
        NSRect myRect = [self objectCounterRectForTabCell:cell];
        // draw attributed string centered in area
        NSRect counterStringRect;
        NSAttributedString *counterString = [self attributedObjectCountValueForTabCell:cell];
        counterStringRect.size = [counterString size];
        counterStringRect.origin.x = myRect.origin.x + floor((myRect.size.width - counterStringRect.size.width) / 2.0);
        counterStringRect.origin.y = myRect.origin.y + floor((myRect.size.height - counterStringRect.size.height) / 2.0);
        [counterString drawInRect:counterStringRect];
    }

    // Rich content replaces the title and subtitle.
    NSArray<PSMTabRichLine *> *richLines = [self drawnRichLinesForCell:cell];
    if (richLines) {
        const NSRect richRect = [self richContentRectForCell:cell
                                               labelPosition:labelPosition
                                                     hasIcon:drewIcon
                                                    iconRect:iconRect
                                               reservedSpace:reservedSpace];
        NSColor *textColor = [self textColorForCell:cell];
        [PSMTabRichContentRenderer drawLines:richLines
                                      inRect:richRect
                                    baseFont:[NSFont systemFontOfSize:self.fontSize]
                                   textColor:textColor
                              secondaryColor:[textColor colorWithAlphaComponent:textColor.alphaComponent * 0.7]
                                   alignment:NSTextAlignmentLeft
                             colorAppearance:[self richLineColorAppearanceForCell:cell]
                                   highlight:self.tabBar.searchHighlightQuery];
        return;
    }

    // label rect
    CGFloat mainLabelHeight = 0;
    PSMCachedTitle *cachedSubtitle = cell.cachedSubtitle;
    const CGFloat labelOffset = [self willDrawSubtitle:cachedSubtitle] ? [self verticalOffsetForTitleWhenSubtitlePresent] : 0;
    // A compact pinned tab skips its title if a graphic icon is present, shows
    // only the title's first character otherwise, and never shows its
    // subtitle. In a vertical bar a pinned tab shows all of them.
    BOOL skipLabel = compactPinned && cachedTitle.inputs.graphic != nil;
    if (!cachedTitle.isEmpty && !skipLabel) {
        NSRect labelRect;
        labelRect.origin.x = labelPosition;
        NSSize boundingSize;
        BOOL truncate;
        labelRect.size.width = [self widthForLabelInCell:cell
                                           labelPosition:labelPosition
                                                 hasIcon:drewIcon
                                                iconRect:iconRect
                                             cachedTitle:cachedTitle
                                           reservedSpace:reservedSpace
                                            boundingSize:&boundingSize
                                                truncate:&truncate];
        labelRect.origin.y = cellFrame.origin.y + floor((cellFrame.size.height - boundingSize.height) / 2.0) + labelOffset;
        labelRect.size.height = boundingSize.height;

        NSAttributedString *attributedString;
        if (compactPinned) {
            // Show only the first character to keep the tab compact.
            NSString *firstChar = [PSMTitleMarkup firstCharacterFor:cachedTitle.inputs.title
                                                               mode:cachedTitle.inputs.htmlMode];
            NSAttributedString *fullString = [cachedTitle attributedStringForcingLeftAlignment:YES
                                                                             truncatedForWidth:labelRect.size.width];
            NSDictionary *attrs = fullString.length > 0
                ? [fullString attributesAtIndex:0 effectiveRange:NULL]
                : @{};
            attributedString = [[NSAttributedString alloc] initWithString:firstChar attributes:attrs];
        } else {
            attributedString = [cachedTitle attributedStringForcingLeftAlignment:truncate
                                                               truncatedForWidth:labelRect.size.width];
        }
        if (truncate) {
            labelRect.origin.x += reservedSpace;
        }

        attributedString = [PSMTabSearchHighlight highlightingAttributedString:attributedString
                                                                         query:self.tabBar.searchHighlightQuery];
        [attributedString drawInRect:labelRect];
        mainLabelHeight = NSHeight(labelRect);
    }

    if ([self supportsMultiLineLabels] && !skipLabel && !compactPinned) {
        [self drawSubtitle:cachedSubtitle
                         x:labelPosition
                      cell:cell
                   hasIcon:drewIcon
                  iconRect:iconRect
             reservedSpace:reservedSpace
                 cellFrame:cellFrame
               labelOffset:labelOffset
           mainLabelHeight:mainLabelHeight];
    }
}

- (NSRect)richContentRectForCell:(PSMTabBarCell *)cell
                   labelPosition:(CGFloat)labelPosition
                         hasIcon:(BOOL)hasIcon
                        iconRect:(NSRect)iconRect
                   reservedSpace:(CGFloat)reservedSpace {
    // Pass no title: the classic title isn't drawn, and its length would
    // otherwise decide whether reservedSpace is taken out of the width.
    const CGFloat width = [self widthForLabelInCell:cell
                                      labelPosition:labelPosition
                                            hasIcon:hasIcon
                                           iconRect:iconRect
                                        cachedTitle:nil
                                      reservedSpace:0
                                       boundingSize:NULL
                                           truncate:NULL];
    // Stay clear of the close button even while it's hidden, since the lines
    // are left-aligned rather than centered around it like a single title.
    const NSRect cellFrame = cell.frame;
    return NSMakeRect(labelPosition + reservedSpace,
                      NSMinY(cellFrame),
                      MAX(0, width - reservedSpace),
                      NSHeight(cellFrame));
}

// The rich lines this tab draws. A pinned tab in a horizontal bar is too narrow
// for them and shows only its title's first character, but in a vertical bar
// it is as wide as any other tab, so it draws them.
- (NSArray<PSMTabRichLine *> *)drawnRichLinesForCell:(PSMTabBarCell *)cell {
    if ([self isCompactPinnedCell:cell]) {
        return nil;
    }
    return [self richLinesForCell:cell];
}

// A pinned tab in a horizontal bar is narrow, so it shows little more than its
// pin. In a vertical bar it is as wide as any other tab.
- (BOOL)isCompactPinnedCell:(PSMTabBarCell *)cell {
    return cell.isPinned && _orientation == PSMTabBarHorizontalOrientation;
}

- (NSArray<PSMTabRichLine *> *)richLinesForCell:(PSMTabBarCell *)cell {
    id tab = [(NSTabViewItem *)[cell representedObject] identifier];
    if (![tab respondsToSelector:@selector(psmTabRichLines)]) {
        return nil;
    }
    // No lines draws nothing, so treat it as no rich content.
    NSArray<PSMTabRichLine *> *lines = [tab psmTabRichLines];
    return lines.count > 0 ? lines : nil;
}

- (CGFloat)verticalOffsetForTitleWhenSubtitlePresent {
    return -5;
}

- (CGFloat)verticalOffsetForSubtitle {
    return -2;
}

- (BOOL)supportsMultiLineLabels {
    return NSHeight(self.tabBar.bounds) >= 28;
}

- (BOOL)willDrawSubtitle:(PSMCachedTitle *)subtitle {
    return [self supportsMultiLineLabels] && subtitle && !subtitle.isEmpty;
}

- (void)drawSubtitle:(PSMCachedTitle *)cachedSubtitle
                   x:(CGFloat)labelPosition
                cell:(PSMTabBarCell *)cell
             hasIcon:(BOOL)drewIcon
            iconRect:(NSRect)iconRect
       reservedSpace:(CGFloat)reservedSpace
           cellFrame:(NSRect)cellFrame
         labelOffset:(CGFloat)labelOffset
     mainLabelHeight:(CGFloat)mainLabelHeight {
    // A tab with no subtitle has a nil cachedSubtitle, as -willDrawSubtitle: knows. Going on
    // would only measure and draw nil, and pass the nil string to PSMTabSearchHighlight, whose
    // parameter is non-optional Swift.
    if (!cachedSubtitle || cachedSubtitle.isEmpty) {
        return;
    }
    NSRect labelRect;
    labelRect.origin.x = labelPosition;
    NSSize boundingSize;
    BOOL truncate;
    labelRect.size.width = [self widthForLabelInCell:cell
                                       labelPosition:labelPosition
                                             hasIcon:drewIcon
                                            iconRect:iconRect
                                         cachedTitle:cachedSubtitle
                                       reservedSpace:reservedSpace
                                        boundingSize:&boundingSize
                                            truncate:&truncate];
    labelRect.origin.y = cellFrame.origin.y + floor((cellFrame.size.height - boundingSize.height) / 2.0) + labelOffset + mainLabelHeight + [self verticalOffsetForSubtitle];
    labelRect.size.height = boundingSize.height;

    NSAttributedString *attributedString = [cachedSubtitle attributedStringForcingLeftAlignment:truncate
                                                                              truncatedForWidth:labelRect.size.width];
    if (truncate) {
        labelRect.origin.x += reservedSpace;
    }

    attributedString = [PSMTabSearchHighlight highlightingAttributedString:attributedString
                                                                     query:self.tabBar.searchHighlightQuery];
    [attributedString drawInRect:labelRect];
}

- (CGFloat)drawGraphicForCell:(PSMTabBarCell *)cell
                        image:(NSImage *)image
                            x:(CGFloat)x
                        alpha:(CGFloat)alpha {
    const NSRect cellFrame = cell.frame;
    NSRect rect = NSMakeRect(x,
                             [self minYForAccessoryOfHeight:kPSMTabBarIconWidth
                                                     inCell:cell
                                               centeredMinY:NSMinY(cellFrame) + (NSHeight(cellFrame) - kPSMTabBarIconWidth) / 2.0],
                             kPSMTabBarIconWidth,
                             kPSMTabBarIconWidth);
    [image drawInRect:rect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:alpha respectFlipped:YES hints:nil];
    return NSWidth(rect) + kPSMTabBarCellPadding + 2;
}

- (CGFloat)widthForLabelInCell:(PSMTabBarCell *)cell
                 labelPosition:(CGFloat)labelPosition
                       hasIcon:(BOOL)drewIcon
                      iconRect:(NSRect)iconRect
                   cachedTitle:(PSMCachedTitle *)cachedTitle
                 reservedSpace:(CGFloat)reservedSpace
                  boundingSize:(NSSize *)boundingSizeOut
                      truncate:(BOOL *)truncateOut {
    const NSRect cellFrame = cell.frame;
    NSRect labelRect = NSMakeRect(labelPosition,
                                  0,
                                  cellFrame.size.width - (labelPosition - cellFrame.origin.x) - kPSMTabBarCellPadding,
                                  cellFrame.size.height);
    if (drewIcon) {
        // Reduce size of label if there is an icon or activity indicator
        labelRect.size.width -= iconRect.size.width + kPSMTabBarCellIconPadding;
    } else if (![[cell indicator] isHidden]) {
        labelRect.size.width -= cell.indicator.frame.size.width + kPSMTabBarCellIconPadding;
    }

    if ([cell count] > 0) {
        labelRect.size.width -= ([self objectCounterRectForTabCell:cell].size.width + kPSMTabBarCellPadding);
    }

    NSSize boundingSize = [cachedTitle boundingRectWithSize:labelRect.size].size;

    BOOL truncate = NO;
    if (_orientation == PSMTabBarHorizontalOrientation) {
        CGFloat effectiveLeftMargin = (labelRect.size.width - boundingSize.width) / 2;
        if (effectiveLeftMargin < reservedSpace) {
            labelRect.size.width -= reservedSpace;
            truncate = YES;
        }
    }
    if (truncateOut) {
        *truncateOut = truncate;
    }

    if (boundingSizeOut) {
        *boundingSizeOut = boundingSize;
    }
    return labelRect.size.width;
}

- (NSColor *)tabBarColor {
    return [NSColor colorWithSRGBRed:225.0 / 255.0
                               green:225.0 / 255.0
                                blue:225.0 / 255.0
                               alpha:1];
}

- (void)drawBackgroundInRect:(NSRect)rect
                       color:(NSColor*)backgroundColor
                  horizontal:(BOOL)horizontal {
    if (_orientation == PSMTabBarVerticalOrientation && [_tabBar frame].size.width < 2) {
        return;
    }

    [NSGraphicsContext saveGraphicsState];
    [[NSGraphicsContext currentContext] setShouldAntialias:NO];

    [backgroundColor set];
    NSRectFillUsingOperation(rect, NSCompositingOperationSourceOver);

    [[self bottomLineColorSelected:NO] set];
    if (_orientation == PSMTabBarHorizontalOrientation) {
        [NSBezierPath strokeLineFromPoint:NSMakePoint(rect.origin.x,
                                                      rect.origin.y + rect.size.height - 0.5)
                                  toPoint:NSMakePoint(rect.origin.x + rect.size.width,
                                                      rect.origin.y + rect.size.height - 0.5)];
        
        [[self topLineColorSelected:NO] set];
        // this looks ok with tabs on top but doesn't appear w/ tabs on bottom for some reason
        [NSBezierPath strokeLineFromPoint:NSMakePoint(rect.origin.x,
                                                      rect.origin.y - 0.5)
                                  toPoint:NSMakePoint(rect.origin.x + rect.size.width,
                                                      rect.origin.y - 0.5)];
    } else {
        // Draw a divider between the tabbar and the content.
        [NSBezierPath strokeLineFromPoint:NSMakePoint(rect.origin.x,
                                                      rect.origin.y + 0.5)
                                  toPoint:NSMakePoint(rect.origin.x,
                                                      rect.origin.y + rect.size.height + 0.5)];
        
        [NSBezierPath strokeLineFromPoint:NSMakePoint(rect.origin.x + rect.size.width,
                                                      rect.origin.y + 0.5)
                                  toPoint:NSMakePoint(rect.origin.x + rect.size.width,
                                                      rect.origin.y + rect.size.height + 0.5)];
    }

    [NSGraphicsContext restoreGraphicsState];
}

- (NSColor *)accessoryFillColor {
    return [NSColor windowBackgroundColor];
}

- (NSColor *)accessoryStrokeColor {
    return [NSColor darkGrayColor];
}

- (NSColor *)accessoryTextColor {
    return [NSColor blackColor];
}

- (void)fillPath:(NSBezierPath*)path {
    [[self accessoryFillColor] set];
    [path fill];
    [[NSColor colorWithCalibratedWhite:0.0 alpha:0.2] set];
    [path fill];
    [[self accessoryStrokeColor] set];
    [path stroke];
}

- (BOOL)useLightControls {
    return NO;
}

- (void)drawTabBar:(PSMTabBarControl *)bar
            inRect:(NSRect)rect
          clipRect:(NSRect)clipRect
        horizontal:(BOOL)horizontal
      withOverflow:(BOOL)withOverflow {
    if (_orientation != [bar orientation]) {
        _orientation = [bar orientation];
    }

    if (_tabBar != bar) {
        _tabBar = bar;
    }

    // Background to the right of the rightmost tab and left of the leftmost tab.
    NSColor *marginColor = [self backgroundColorSelected:NO highlightAmount:0];
    // A scroll-margin pass asks us to paint just the bar background into a strip: it clips the graphics
    // context to the strip and passes an empty clipRect so no cells draw. Filling an empty rect would
    // paint nothing and leave the margin bare, so fall back to the full inRect (already clipped to the
    // strip by the caller) in that case.
    [self drawBackgroundInRect:(NSIsEmptyRect(clipRect) ? rect : clipRect)
                         color:marginColor
                    horizontal:horizontal];

    // Draw line above tab bar.
    NSColor *topLineColor = [self topLineColorSelected:NO];
    [topLineColor set];
    NSRect insetRect;
    insetRect = clipRect;

    // no tab view == not connected
    if (![bar tabView]) {
        NSRect labelRect = rect;
        labelRect.size.height -= 4.0;
        labelRect.origin.y += 4.0;
        NSString *contents = @"PSMTabBarControl";
        NSMutableAttributedString *attrStr = [[NSMutableAttributedString alloc] initWithString:contents];
        NSRange range = NSMakeRange(0, [contents length]);
        [attrStr addAttribute:NSFontAttributeName
                        value:[NSFont systemFontOfSize:self.fontSize]
                        range:range];
        NSMutableParagraphStyle *centeredParagraphStyle = [[NSParagraphStyle defaultParagraphStyle] mutableCopy];
        [centeredParagraphStyle setAlignment:NSTextAlignmentCenter];
        [attrStr addAttribute:NSParagraphStyleAttributeName
                        value:centeredParagraphStyle
                        range:range];
        [attrStr drawInRect:labelRect];
        return;
    }

    const BOOL attachedToTitleBar = [[bar.delegate tabView:bar valueOfOption:PSMTabBarControlOptionAttachedToTitleBar] boolValue];
    // draw cells
    for (int i = 0; i < 2; i++) {
        NSInteger stateToDraw = (i == 0 ? NSControlStateValueOn : NSControlStateValueOff);
        for (PSMTabBarCell *cell in [bar cells]) {
            // A collapsed member is normally skipped, but while a collapse/expand
            // slide is shrinking/growing its width it must draw (width > 0
            // mid-slide; exactly 0 when fully collapsed, skipped again then).
            const BOOL hiddenByCollapse = cell.isHiddenByCollapse;
            if (![cell isInOverflowMenu] && !hiddenByCollapse &&
                NSIntersectsRect(NSInsetRect([cell frame], -1, -1), clipRect)) {
                if (cell.state == stateToDraw) {
                    // Mid-slide a shrinking member can be far shorter than its
                    // title; clip it to its frame so the label cannot spill past
                    // the group outline (its label rect can even go negative-width
                    // in the final frames). Not the selected tab: it draws a shadow
                    // and progress ring outside its frame and the invariant keeps it
                    // out of the animating group, so it is always full size.
                    if (bar.collapseAnimating && cell.state != NSControlStateValueOn) {
                        [NSGraphicsContext saveGraphicsState];
                        [[NSBezierPath bezierPathWithRect:cell.frame] addClip];
                        [cell drawWithFrame:cell.frame inView:bar];
                        [NSGraphicsContext restoreGraphicsState];
                    } else {
                        [cell drawWithFrame:[cell frame] inView:bar];
                    }
                    if ([self shouldDrawTopLineSelected:(stateToDraw == NSControlStateValueOn) attached:attachedToTitleBar position:bar.tabLocation]) {
                        [topLineColor set];
                        NSRectFill(NSMakeRect(NSMinX(cell.frame), 0, NSWidth(cell.frame), 1));
                    }
                    if (stateToDraw == NSControlStateValueOn) {
                        // Can quit early since only one can be selected
                        break;
                    }
                }
            }
        }
    }

    if (bar.showAddTabButton && attachedToTitleBar) {
        NSRect frame = bar.addTabButton.frame;
        frame.size.width = NSWidth(bar.bounds) - NSMinX(frame);
        [topLineColor set];
        frame.size.width = INFINITY;
        frame = NSIntersectionRect(frame, NSIntersectionRect(clipRect, insetRect));
        NSRectFill(NSMakeRect(NSMinX(frame), 0, NSWidth(frame), 1));
    }

    [self drawDividerBetweenTabBarAndContent:rect bar:bar];

    for (PSMTabBarCell *cell in [bar cells]) {
        const BOOL hiddenByCollapse = cell.isHiddenByCollapse;
        if (![cell isInOverflowMenu] && !hiddenByCollapse &&
            NSIntersectsRect([cell frame], clipRect) && cell.state == NSControlStateValueOn) {
            [cell drawPostHocDecorationsOnSelectedCell:cell tabBarControl:bar];
        }
    }

    [self drawTabGroupRunDecorationsForTabBar:bar clipRect:clipRect];
}

// Squared tab-group run decoration, shared by the non-Tahoe styles (Yosemite,
// Dark, Compact, and Minimal, which subclasses this). Corners are squared and
// the 1pt outline sits just outside the tabs (no inward inset). The name and the
// colored area up to the first tab are a solid group-color block, with the name
// in a contrasting color.
static const CGFloat kPSMSquaredGroupNamePad = 10;   // horizontal padding in the name block
static const CGFloat kPSMSquaredGroupNameVPad = 6;   // vertical padding (vertical bar)
static const CGFloat kPSMSquaredGroupBArea = 6;      // colored area between the name and the first tab
static const CGFloat kPSMSquaredGroupOutset = 1;     // outline sits this far outside the tabs
static const CGFloat kPSMSquaredCollapsedChevron = 14;  // room for the collapse chevron on a collapsed chip
static const CGFloat kPSMSquaredSubgroupInset = 3;   // how far a sub-group's box sits inside its parent's

// A sub-group's box would otherwise share its parent's edges across the bar and
// at the trailing end (both use the same outset), so the two outlines would
// merge. Pull it in on those sides so it reads as nested, leaving a 2pt gap
// inside the parent's outline. The leading edge is the sub-group's chip, which
// the parent's outline never runs along.
static NSRect PSMSquaredSubgroupBox(NSRect box, BOOL horizontal) {
    const CGFloat inset = kPSMSquaredSubgroupInset;
    if (horizontal) {
        box.origin.y += inset;
        box.size.height = MAX(0, NSHeight(box) - 2 * inset);
        box.size.width = MAX(0, NSWidth(box) - inset);
    } else {
        box.origin.x += inset;
        box.size.width = MAX(0, NSWidth(box) - 2 * inset);
        box.size.height = MAX(0, NSHeight(box) - inset);
    }
    return box;
}
static const CGFloat kPSMSquaredCollapsedAttention = 20;  // room for the attention icon on a collapsed chip
static const CGFloat kPSMSquaredCollapsedNameBandPad = 4;  // above and below the name, and below the lines, on a collapsed chip with rich content
static const CGFloat kPSMCollapsedAttentionIconSize = 16;  // side of the attention icon (drawn at the size tabs use)

- (BOOL)usesExternalTabGroupDecoration {
    return YES;
}

- (NSFont *)squaredGroupNameFont {
    return [NSFont boldSystemFontOfSize:[NSFont systemFontSize]];
}

- (CGFloat)tabGroupChipCellWidthForName:(NSString *)name {
    const CGFloat textWidth = ceil([(name ?: @"") sizeWithAttributes:@{ NSFontAttributeName: [self squaredGroupNameFont] }].width);
    return textWidth + kPSMSquaredGroupNamePad * 2 + kPSMSquaredGroupBArea;
}

- (CGFloat)tabGroupChipCellHeightForName:(NSString *)name {
    NSFont *font = [self squaredGroupNameFont];
    const CGFloat textHeight = ceil(font.ascender - font.descender);
    return textHeight + kPSMSquaredGroupNameVPad * 2 + kPSMSquaredGroupBArea;
}

// Text color that contrasts with the group color (the name sits on the color).
- (NSColor *)squaredGroupNameTextColorForColor:(NSColor *)color {
    return [color psmContrastingTextColor];
}

- (void)drawTabGroupRunDecorationsForTabBar:(PSMTabBarControl *)bar clipRect:(NSRect)clipRect {
    if (![self usesExternalTabGroupDecoration] || bar.suppressTabGroupRunDecoration) {
        return;
    }
    // An empty clipRect is the "background only" signal used when repainting a
    // scroll margin strip (the stoplight band, the add-button margin). The cell
    // loop honors it; the run/chip decoration must too, or a chip or outline
    // scrolled into that strip would draw under the window buttons.
    if (NSIsEmptyRect(clipRect)) {
        return;
    }
    const BOOL horizontal = (bar.orientation == PSMTabBarHorizontalOrientation);
    // The bar owns run detection (placeholder transparency, join-slot union);
    // this style only draws the geometry it is handed.
    [bar enumerateTabGroupRunsWithRect:nil
                                 block:^(PSMTabBarCell *chip,
                                         NSRect tabsRect,
                                         PSMTabBarCell *firstTab,
                                         NSString *gid) {
        [self drawSquaredTabGroupRunHorizontal:horizontal
                                          chip:chip
                                      tabsRect:tabsRect
                                      firstTab:firstTab
                                       groupID:gid
                                         inBar:bar];
    }];
    // A fully collapsed run has no visible members, so the block above never
    // fires for it; draw the collapsed chip's self-contained affordance.
    // nil when no drop is aimed at a collapsed group. -isEqualToString: is declared nonnull
    // and returns NO for nil.
    NSString *dropTargetGID = [bar collapsedTabGroupDropTargetIdentifier];
    [bar enumerateCollapsedTabGroupChipsWithBlock:^(PSMTabBarCell *chip,
                                                    NSInteger memberCount,
                                                    NSString *gid) {
        [self drawSquaredCollapsedTabGroupChip:chip
                                   memberCount:memberCount
                                       groupID:gid
                                         inBar:bar
                                  isDropTarget:(dropTargetGID && [gid isEqualToString:dropTargetGID])];
    }];
}

// The collapsed chip's label: "Name  N", or just "N" when the group is unnamed.
- (NSString *)collapsedLabelForName:(NSString *)name count:(NSInteger)count {
    if (name.length > 0) {
        return [NSString stringWithFormat:@"%@  %@", name, @(count)];
    }
    return [@(count) stringValue];
}

- (CGFloat)tabGroupCollapsedChipCellWidthForName:(NSString *)name
                                     memberCount:(NSInteger)count
                                          nested:(BOOL)nested {
    NSString *label = [self collapsedLabelForName:name count:count];
    const CGFloat textWidth = ceil([label sizeWithAttributes:@{ NSFontAttributeName: [self squaredGroupNameFont] }].width);
    // A sub-group's box gives up its trailing inset (PSMSquaredSubgroupBox), so
    // reserve it or the label is truncated.
    const CGFloat inset = nested ? kPSMSquaredSubgroupInset : 0;
    return textWidth + kPSMSquaredGroupNamePad * 2 + kPSMSquaredCollapsedAttention + kPSMSquaredCollapsedChevron + inset;
}

// The name band is as tall as an expanded group's header, so the name stays
// put when the group collapses.
- (CGFloat)tabGroupCollapsedChipHeightForRichLines:(NSArray<PSMTabRichLine *> *)lines
                                      headerHeight:(CGFloat)headerHeight {
    return headerHeight + [PSMTabRichContentRenderer contentHeightForLines:lines
                                                                  baseFont:[NSFont systemFontOfSize:self.fontSize]] + kPSMSquaredCollapsedNameBandPad;
}

- (CGFloat)tabGroupCollapsedChipWidthForRichLines:(NSArray<PSMTabRichLine *> *)lines {
    return kPSMSquaredGroupNamePad * 2 + [PSMTabRichContentRenderer preferredWidthForLines:lines
                                                                                  baseFont:[NSFont systemFontOfSize:self.fontSize]];
}

- (void)drawSquaredCollapsedTabGroupChip:(PSMTabBarCell *)chip
                             memberCount:(NSInteger)count
                                 groupID:(NSString *)gid
                                   inBar:(PSMTabBarControl *)bar
                            isDropTarget:(BOOL)isDropTarget {
    id<PSMTabGroup> group = [bar.tabGroupDataSource tabGroupWithIdentifier:gid];
    NSColor *groupColor = group.color ?: [NSColor systemBlueColor];
    NSString *name = group.name ?: @"";
    NSColor *textColor = [self squaredGroupNameTextColorForColor:groupColor];
    NSFont *font = [self squaredGroupNameFont];
    const CGFloat outset = kPSMSquaredGroupOutset;

    // The whole chip, and the part of it within the bar. They differ when a
    // scrolled bar shows only part of the chip.
    NSRect fullBox = NSMakeRect(NSMinX(chip.frame), NSMinY(chip.frame) - outset,
                                NSWidth(chip.frame), NSHeight(chip.frame) + 2 * outset);
    NSRect box = NSIntersectionRect(fullBox, bar.bounds);
    // Leave the trailing divider (see drawSquaredTabGroupRunHorizontal): the
    // bottom row on a horizontal bar, the right column on a vertical bar.
    // Reducing height on a vertical bar would drop the name band's midY half a
    // point below the expanded run's, so the name jumps at the collapse handoff.
    if (bar.orientation == PSMTabBarHorizontalOrientation) {
        box.size.height = MAX(0, NSHeight(box) - 1);
        fullBox.size.height = MAX(0, NSHeight(fullBox) - 1);
    } else {
        box.size.width = MAX(0, NSWidth(box) - 1);
        fullBox.size.width = MAX(0, NSWidth(fullBox) - 1);
    }
    // Center the label and chevron on the box as it is before a sub-group's
    // inset. On a vertical bar the inset comes off the bottom only, which would
    // lift them half the inset above the expanded sub-group's name band (whose
    // top edge it doesn't move), so the name would jump on collapse.
    const CGFloat midY = NSMidY(box);
    if (chip.tabGroupParentIdentifier.length > 0) {
        box = PSMSquaredSubgroupBox(box, bar.orientation == PSMTabBarHorizontalOrientation);
        // Rich content lines are laid out in the whole chip, and must stay
        // inside the inset block too.
        fullBox = PSMSquaredSubgroupBox(fullBox, bar.orientation == PSMTabBarHorizontalOrientation);
    }
    if (NSWidth(box) <= 0 || NSHeight(box) <= 0) {
        return;
    }

    // Solid group-color block.
    [groupColor set];
    NSRectFill(box);

    // Label ("Name  N"), left-aligned, leaving room for the chevron.
    NSString *label = [self collapsedLabelForName:name count:count];
    NSMutableParagraphStyle *para = [[NSMutableParagraphStyle alloc] init];
    para.alignment = NSTextAlignmentLeft;
    para.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *attrs = @{ NSFontAttributeName: font,
                             NSForegroundColorAttributeName: textColor,
                             NSParagraphStyleAttributeName: para };
    const CGFloat textHeight = ceil(font.ascender - font.descender);
    const CGFloat pad = kPSMSquaredGroupNamePad;
    const CGFloat chevronW = kPSMSquaredCollapsedChevron;
    const CGFloat attentionW = kPSMSquaredCollapsedAttention;
    // With rich content, the members' combined lines go below a band with the
    // name. On a vertical bar the band is as tall as an expanded group's
    // header, so the name doesn't move when the group collapses. These are
    // laid out in the whole chip, so they scroll with it, and clipped to the
    // part that's showing.
    NSArray<PSMTabRichLine *> *richLines = [bar richLinesForTabGroupIdentifier:gid];
    NSRect nameBand = box;
    if (richLines) {
        const CGFloat preferred = (bar.orientation == PSMTabBarHorizontalOrientation
                                   ? textHeight + kPSMSquaredCollapsedNameBandPad * 2
                                   : [bar heightOfTabGroupChipCell:chip collapsed:NO]);
        // Give up some of the name's padding before dropping a line. A
        // vertical chip is made tall enough not to need to (see
        // -tabGroupCollapsedChipHeightForRichLines:headerHeight:).
        const CGFloat bandHeight =
            [PSMTabRichContentRenderer nameBandHeightWithPreferred:preferred
                                                           minimum:textHeight
                                                         available:NSMaxY(fullBox) - MAX(NSMinY(chip.frame), NSMinY(fullBox))
                                                             lines:richLines
                                                          baseFont:[NSFont systemFontOfSize:self.fontSize]
                                                     bottomPadding:kPSMSquaredCollapsedNameBandPad];
        // A sub-group's inset can move the box's top edge below the chip's.
        const CGFloat bandTop = MAX(NSMinY(chip.frame), NSMinY(fullBox));
        nameBand = NSMakeRect(NSMinX(fullBox), bandTop, NSWidth(fullBox), MIN(bandHeight, NSMaxY(fullBox) - bandTop));
    }
    // Without lines, the name and chevron center on the box as it was before
    // a sub-group's inset (see midY).
    const CGFloat nameMidY = richLines ? NSMidY(nameBand) : midY;
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(box);
    NSRect textRect = NSMakeRect(NSMinX(nameBand) + pad,
                                 nameMidY - textHeight / 2.0,
                                 MAX(0, NSWidth(nameBand) - pad * 2 - attentionW - chevronW),
                                 textHeight);
    [[PSMTabSearchHighlight highlightingAttributedString:[[NSAttributedString alloc] initWithString:label attributes:attrs]
                                                query:bar.searchHighlightQuery] drawInRect:textRect];

    if (richLines) {
        // Lines sit on the group's color, so they use the label's contrasting
        // color rather than their own.
        NSMutableArray<PSMTabRichLine *> *plainLines = [NSMutableArray arrayWithCapacity:richLines.count];
        for (PSMTabRichLine *line in richLines) {
            [plainLines addObject:line.lineWithoutColor];
        }
        const NSRect linesRect = NSMakeRect(NSMinX(fullBox) + pad,
                                            NSMaxY(nameBand),
                                            MAX(0, NSWidth(fullBox) - pad * 2),
                                            MAX(0, NSMaxY(fullBox) - NSMaxY(nameBand) - kPSMSquaredCollapsedNameBandPad));
        [PSMTabRichContentRenderer drawLines:plainLines
                                      inRect:linesRect
                                    baseFont:[NSFont systemFontOfSize:self.fontSize]
                                   textColor:textColor
                              secondaryColor:[textColor colorWithAlphaComponent:textColor.alphaComponent * 0.7]
                                   alignment:NSTextAlignmentLeft
                             colorAppearance:nil];
    }

    // Attention icon for the hidden members, in a slot reserved between the
    // label and the chevron whether or not there is an icon to show.
    NSImage *attention = [bar attentionImageForTabGroupIdentifier:gid];
    if (attention) {
        const CGFloat side = kPSMCollapsedAttentionIconSize;
        // Center what's drawn, not the canvas: some icons (new output, bell)
        // sit off center in theirs.
        const NSPoint slotCenter = NSMakePoint(NSMaxX(nameBand) - pad - chevronW - attentionW / 2.0, nameMidY);
        const NSRect iconRect = [PSMIconContentBounds rectCenteringVisibleContentOfImage:attention
                                                                                 atPoint:slotCenter
                                                                                    size:side];
        // The chip is a solid block of the group's color, which can match the
        // icon (a blue status dot on a blue group) or swamp a glyph chosen for
        // the window's appearance. A 1pt outline in the window background
        // color, following the icon's shape, keeps it legible.
        // Clipped to the chip (above): when a scrolled bar shows only part
        // of it, the icon must not spill onto the neighboring cell.
        [PSMIconContentBounds drawImage:attention
                                 inRect:iconRect
                           outlineColor:[NSColor windowBackgroundColor]
                                  width:1];
    }

    // Downward chevron: the collapse affordance.
    const CGFloat cx = NSMaxX(nameBand) - pad - chevronW / 2.0;
    const CGFloat cy = nameMidY;
    const CGFloat half = 3;
    NSBezierPath *chevron = [NSBezierPath bezierPath];
    [chevron moveToPoint:NSMakePoint(cx - half, cy + half / 2.0)];
    [chevron lineToPoint:NSMakePoint(cx, cy - half / 2.0)];
    [chevron lineToPoint:NSMakePoint(cx + half, cy + half / 2.0)];
    chevron.lineWidth = 1.5;
    chevron.lineCapStyle = NSLineCapStyleRound;
    chevron.lineJoinStyle = NSLineJoinStyleRound;
    [textColor setStroke];
    [chevron stroke];
    [NSGraphicsContext restoreGraphicsState];

    // Squared enclosing outline.
    [groupColor set];
    NSFrameRectWithWidthUsingOperation(box, 1, NSCompositingOperationSourceOver);

    // Drop-target feedback: while a dragged tab is poised to join this collapsed
    // group, frame the block in the accent color so the user sees the drop lands
    // INSIDE the group (no member cells open a slot to show it).
    // NSFrameRect* fills the border with the current FILL color, so use -set (not
    // -setStroke) or the frame would draw in whatever fill color was last set.
    if (isDropTarget) {
        [[NSColor controlAccentColor] set];
        NSFrameRectWithWidthUsingOperation(NSInsetRect(box, -1, -1), 2, NSCompositingOperationSourceOver);
    }
}

- (void)drawSquaredTabGroupRunHorizontal:(BOOL)horizontal
                                    chip:(PSMTabBarCell *)chip
                                tabsRect:(NSRect)tabsRect
                                firstTab:(PSMTabBarCell *)firstTab
                                 groupID:(NSString *)gid
                                   inBar:(PSMTabBarControl *)bar {
    id<PSMTabGroup> group = [bar.tabGroupDataSource tabGroupWithIdentifier:gid];
    NSColor *groupColor = group.color ?: [NSColor systemBlueColor];
    NSString *name = group.name ?: @"";
    NSColor *textColor = [self squaredGroupNameTextColorForColor:groupColor];
    NSFont *font = [self squaredGroupNameFont];
    const NSRect chipFrame = chip.frame;
    const NSRect firstVis = firstTab.frame;
    const CGFloat outset = kPSMSquaredGroupOutset;

    // The run spans from the chip's leading edge to the tabs' trailing edge, at
    // the tab height. No trailing outset: the box's trailing line sits flush
    // with the tabs' far edge, not 1pt beyond it.
    NSRect pill;
    if (horizontal) {
        pill = NSMakeRect(NSMinX(chipFrame),
                          NSMinY(tabsRect) - outset,
                          NSMaxX(tabsRect) - NSMinX(chipFrame),
                          NSHeight(tabsRect) + 2 * outset);
    } else {
        pill = NSMakeRect(NSMinX(tabsRect) - outset,
                          NSMinY(chipFrame),
                          NSWidth(tabsRect) + 2 * outset,
                          NSMaxY(tabsRect) - NSMinY(chipFrame));
    }

    // When the tabs fill the whole bar (e.g. Compact/Yosemite have no cell
    // inset), the outset would push the top/leading edge past the bar; clamp so
    // it sits flush on-bar. No-op for themes whose tabs leave room for the outset.
    const NSRect barBounds = bar.bounds;
    pill = NSIntersectionRect(pill, barBounds);

    // The trailing row (bottom for horizontal, right for vertical) is owned by
    // the tab-bar/content divider that a neighbor paints after us, so pull the
    // box in 1pt there. This lets a uniform 1pt divider show beneath the whole
    // run and keeps the box's trailing stroke from being overpainted.
    NSRect box = pill;
    if (horizontal) {
        box.size.height = MAX(0, NSHeight(box) - 1);
    } else {
        box.size.width = MAX(0, NSWidth(box) - 1);
    }
    if (chip.tabGroupParentIdentifier.length > 0) {
        box = PSMSquaredSubgroupBox(box, horizontal);
    }

    // Solid group-color block: the chip name area up to the first tab, sized to
    // the box so the divider reads identically under the chip and under the tabs.
    NSRect solid;
    if (horizontal) {
        solid = NSMakeRect(NSMinX(box), NSMinY(box),
                           MAX(0, NSMinX(firstVis) - NSMinX(box)), NSHeight(box));
    } else {
        solid = NSMakeRect(NSMinX(box), NSMinY(box),
                           NSWidth(box), MAX(0, NSMinY(firstVis) - NSMinY(box)));
    }

    // Solid group-color block for the name and the colored area up to the tab.
    [groupColor set];
    NSRectFill(solid);

    // Name (bold, left-aligned, on the color).
    if (name.length > 0) {
        NSMutableParagraphStyle *para = [[NSMutableParagraphStyle alloc] init];
        para.alignment = NSTextAlignmentLeft;
        para.lineBreakMode = NSLineBreakByTruncatingTail;
        NSDictionary *attrs = @{ NSFontAttributeName: font,
                                 NSForegroundColorAttributeName: textColor,
                                 NSParagraphStyleAttributeName: para };
        const CGFloat textHeight = ceil(font.ascender - font.descender);
        const CGFloat pad = kPSMSquaredGroupNamePad;
        // On a vertical bar, center the name in a header-sized band at the
        // top. Mid-slide the chip's slot animates between header and
        // collapsed heights, and the name must not ride along.
        NSRect nameRect = solid;
        if (!horizontal) {
            nameRect.size.height = MIN(NSHeight(solid), [bar heightOfTabGroupChipCell:chip collapsed:NO]);
        }
        NSRect textRect = NSMakeRect(NSMinX(nameRect) + pad,
                                     NSMidY(nameRect) - textHeight / 2.0,
                                     MAX(0, NSWidth(nameRect) - pad * 2),
                                     textHeight);
        [[PSMTabSearchHighlight highlightingAttributedString:[[NSAttributedString alloc] initWithString:name attributes:attrs]
                                                query:bar.searchHighlightQuery] drawInRect:textRect];
    }

    // Squared enclosing outline (1pt) on the trailing-inset box computed above.
    // The box is integral, so frame it directly on whole pixels (no half-pixel
    // inset, which would blur the strokes and clip them at the bar edge).
    [groupColor set];
    NSFrameRectWithWidthUsingOperation(box, 1, NSCompositingOperationSourceOver);
}

- (void)drawDividerBetweenTabBarAndContent:(NSRect)rect bar:(PSMTabBarControl *)bar {
    if (_orientation != PSMTabBarHorizontalOrientation) {
        [[self bottomLineColorSelected:NO] set];
        NSRect rightLineRect = rect;
        rightLineRect.origin.y -= 1;
        const CGFloat x = (bar.tabLocation == PSMTab_RightTab) ? NSMinX(rect) : NSMaxX(rect) - 1;
        [self drawVerticalLineInFrame:rightLineRect x:x];
    } else {
        switch (bar.tabLocation) {
            case PSMTab_LeftTab:
            case PSMTab_RightTab:
                break;
            case PSMTab_TopTab:
                // Bottom line
                [[self bottomLineColorSelected:YES] set];
                NSRectFill(NSMakeRect(0, NSMaxY(rect) - 1, NSWidth(rect), 1));
                break;
            case PSMTab_BottomTab:
                // Top line
                [[self bottomLineColorSelected:YES] set];
                NSRectFill(NSMakeRect(0, NSMinY(rect), NSWidth(rect), 1));
                break;
        }
    }
}

- (BOOL)shouldDrawTopLineSelected:(BOOL)selected
                         attached:(BOOL)attached
                         position:(PSMTabPosition)position {
    switch (position) {
        case PSMTab_BottomTab:
        case PSMTab_LeftTab:
        case PSMTab_RightTab:
            return YES;

        case PSMTab_TopTab:
            if (!attached) {
                return NO;
            }
            if (!selected) {
                return YES;
            }
            // Leave out the line on the selected tab when it's attached to the tabbar so it looks like
            // it's the same surface.
            return NO;
    }
}

@end
