//
//  SplitSelectionView.h
//  iTerm2
//
//  The halves and modes of SplitSelectionView, the view drawn over each session
//  while the user selects a pane or a split in it, and the protocol of its
//  delegate. The view itself is in SplitSelectionView.swift.
//
//  Created by George Nachman on 8/26/11.
//

#import <Cocoa/Cocoa.h>

@class PTYSession;

typedef NS_ENUM(NSInteger, SplitSessionHalf) {
    kNoHalf,
    kNorthHalf,
    kSouthHalf,
    kEastHalf,
    kWestHalf,
    kFullPane
};

typedef NS_ENUM(NSInteger, SplitSelectionViewMode) {
    // Clicking cancels
    SplitSelectionViewModeSourceMove,
    SplitSelectionViewModeSourceSwap,

    // Clicking moves/swaps
    SplitSelectionViewModeTargetMove,
    SplitSelectionViewModeTargetSwap,

    // Clicking selects
    SplitSelectionViewModeInspect,
    SplitSelectionViewModeSelect
};

@class PTYSession;

@protocol SplitSelectionViewDelegate <NSObject>

// dest will be null when canceling.
- (void)didSelectDestinationSession:(PTYSession *)session
                               half:(SplitSessionHalf)half;
@end
