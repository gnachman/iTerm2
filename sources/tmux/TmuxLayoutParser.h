//
//  TmuxLayoutParser.h
//  iTerm
//
//  Created by George Nachman on 11/28/11.
//

#import <Cocoa/Cocoa.h>

// Trees consist of arrays of dictionaries. The dictionaries have these keys defined:
// All nodes:
extern NSString *kLayoutDictNodeType;     // Node type from enum LayoutNodeType. NSNumber.

// Intermediate nodes only:
extern NSString *kLayoutDictChildrenKey;  // Sub-tree. Returns an array.

// Root only, for JSON layouts: the window's floating panes as leaf dictionaries, back to front.
// They are not in the tree.
extern NSString *kLayoutDictFloatingPanesKey;

// Leaf nodes only:
extern NSString *kLayoutDictWidthKey;     // Width of node. String. Use -intValue.
extern NSString *kLayoutDictHeightKey;    // Height. String. Use -intValue.
extern NSString *kLayoutDictXOffsetKey;   // X position. String. Use -intValue.
extern NSString *kLayoutDictYOffsetKey;   // Y position. String. Use -intValue.
extern NSString *kLayoutDictWindowPaneKey;  // window pane number (leaf nodes only)
extern NSString *kLayoutDictZIndexKey;      // Floating leaves only. NSNumber. 0 is the front.
extern NSString *kLayoutDictActiveKey;      // Leaves only, in JSON layouts. @YES on tmux's active pane, else absent.

// These values are filled in by other classes:
extern NSString *kLayoutDictPixelWidthKey;
extern NSString *kLayoutDictPixelHeightKey;
extern NSString *kLayoutDictMaximumPixelWidthKey;  // Largest size with same number of cells
extern NSString *kLayoutDictMaximumPixelHeightKey;  // Largest size with same number of cells
extern NSString *kLayoutDictHistoryKey;       // Array of screen_char_t-filled NSData
extern NSString *kLayoutDictAltHistoryKey;    // Alternate screen history
extern NSString *kLayoutDictStateKey;         // see TmuxStateParser
extern NSString *kLayoutDictHotkeyKey;        // Session hotkey dictionary
extern NSString *kLayoutDictTabColorKey;      // Tab color

// Children of leaf:
extern NSString *kLayoutDictTabOpenedManually;  // Was this tab opened by a user-initiated action?
extern NSString *kLayoutDictAllInitialWindowsAdded;  // Have we finished initial window loading?
extern NSString *kLayoutDictTabIndex;           // Which index the tab should have in the native window

typedef NS_ENUM(NSInteger, LayoutNodeType) {
    kLeafLayoutNode,
    kHSplitLayoutNode,
    kVSplitLayoutNode
};

// Value of tmux's per-window pane-border-status option.
typedef NS_ENUM(NSInteger, iTermTmuxPaneBorderStatus) {
    iTermTmuxPaneBorderStatusOff,
    iTermTmuxPaneBorderStatusTop,
    iTermTmuxPaneBorderStatusBottom
};

// Maps the string tmux reports for the pane-border-status option (off/top/bottom)
// to iTermTmuxPaneBorderStatus. Unknown values are treated as off.
iTermTmuxPaneBorderStatus iTermTmuxPaneBorderStatusFromString(NSString *value);

@interface TmuxLayoutParser : NSObject

+ (instancetype)sharedInstance;

// Accepts both the v1 format and the JSON format a client gets after opting in to new layouts.
- (NSMutableDictionary *)parsedLayoutFromString:(NSString *)layout;

// tmux 3.8 and later send an empty layout for a window whose panes are all floating to a client
// that has not opted in to the new layout format (verified against tmux next-3.9, in both
// %layout-change and list-windows). Such a window has nothing a tiled layout can show. It is
// not a malformed layout, so it must not end the connection.
- (BOOL)layoutHasNoTiledPanes:(NSString *)layout;

// tmux reserves a row of each pane for pane-border-status, but the layout string it
// sends control clients does not encode that reservation: it reports the full window
// height for every pane (see issue 12925). This adjusts leaf geometry in place so it
// matches the real pane grid tmux gives the shell. Returns parseTree for convenience.
//
// The rule (verified against tmux 3.7b for single, side-by-side, stacked, and nested
// layouts):
//   top:    a leaf whose top edge is the window's top edge (yoff == 0) gives up its
//           first row: yoff += 1, height -= 1. Others are unchanged (they reuse the
//           border row of the split above them).
//   bottom: a leaf whose bottom edge is the window's bottom edge
//           (yoff + height == windowHeight) gives up its last row: height -= 1.
// Width and x-offset are never affected.
- (NSMutableDictionary *)parseTree:(NSMutableDictionary *)parseTree
        adjustedForPaneBorderStatus:(iTermTmuxPaneBorderStatus)status;
- (NSMutableDictionary *)windowPane:(int)windowPane
                        inParseTree:(NSMutableDictionary *)parseTree;
// Tiled panes first, then floats back to front.
- (NSArray *)windowPanesInParseTree:(NSDictionary *)parseTree;

// For each leaf node, perform selector taking the NSMutableDictionary for the
// current node as the first arg and obj as the second arg. If it returns
// nil, the DFS continues; otherwise the DFS stops and that value is returned
// here. Floats are visited after the tiled leaves.
- (id)depthFirstSearchParseTree:(NSMutableDictionary *)parseTree
                callingSelector:(SEL)selector
                       onTarget:(id)target
                     withObject:(id)obj;

@end
