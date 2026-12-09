//
//  iTermImageWell.m
//  iTerm2
//
//  Created by George Nachman on 12/17/14.
//
//

#import "iTermImageWell.h"

#import "DebugLogging.h"

@interface iTermImageWell () {
    NSVisualEffectView *_effectView;
    NSTextField       *_overlayLabel;
}
@end

@implementation iTermImageWell

- (void)awakeFromNib {
    [super awakeFromNib];
    [self registerForDraggedTypes:[(self.registeredDraggedTypes ?: @[]) arrayByAddingObject:NSPasteboardTypeFileURL]];
    self.wantsLayer = YES;
    self.layer.borderColor = [[NSColor whiteColor] CGColor];
    self.layer.borderWidth = 2.0;
    self.layer.cornerRadius = 6.0;

    _effectView = [[NSVisualEffectView alloc] initWithFrame:NSZeroRect];
    _effectView.material = NSVisualEffectMaterialHUDWindow;
    _effectView.blendingMode = NSVisualEffectBlendingModeWithinWindow;
    _effectView.wantsLayer = YES;
    _effectView.layer.cornerRadius = 4.0;
    [self addSubview:_effectView];

    _overlayLabel = [[NSTextField alloc] initWithFrame:NSZeroRect];
    _overlayLabel.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    _overlayLabel.textColor = [NSColor textColor];
    _overlayLabel.alignment = NSTextAlignmentCenter;
    _overlayLabel.drawsBackground = NO;
    _overlayLabel.bordered = NO;
    _overlayLabel.editable = NO;
    _overlayLabel.selectable = NO;
    [self addSubview:_overlayLabel];

    [self updateOverlayText];
}

- (void)layout {
    [super layout];

    const CGFloat paddingX = 4.0;
    const CGFloat paddingY = 4.0;
    const NSSize textSize = [_overlayLabel fittingSize];
    const NSRect bounds = self.bounds;
    const NSRect labelFrame = NSMakeRect((NSWidth(bounds) - textSize.width) / 2,
                                   (NSHeight(bounds) - textSize.height) / 2,
                                   textSize.width,
                                   textSize.height);

    const NSRect effectFrame = NSMakeRect(labelFrame.origin.x - paddingX,
                                          labelFrame.origin.y - paddingY,
                                          labelFrame.size.width + 2 * paddingX,
                                          labelFrame.size.height + 2 * paddingY);

    _overlayLabel.frame = labelFrame;
    _effectView.frame = effectFrame;

    _overlayLabel.hidden = bounds.size.width < 250;
    _effectView.hidden = bounds.size.width < 250;
}

- (void)setImage:(NSImage *)image {
    [super setImage:image];
    [self updateOverlayText];
}

- (void)updateOverlayText {
    if (self.image == nil) {
        _overlayLabel.stringValue = NSLocalizedStringWithDefaultValue(@"ImageWell.NoImageSelected", nil, [NSBundle mainBundle], @"No Image Selected\u2009—\u2009Click to set", @"Image well overlay when no image is set");
    }
    else {
        _overlayLabel.stringValue = NSLocalizedStringWithDefaultValue(@"ImageWell.ClickToChange", nil, [NSBundle mainBundle], @"Click to change", @"Image well overlay when an image is set");
    }
    [self setNeedsLayout:YES];
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    if (_acceptsFolders && [self draggedFolderURL:sender] != nil) {
        return NSDragOperationCopy;
    }
    if (![self hasFileURL:sender]) {
        // Image data alone (or a file promise) would change the picture with no file for the
        // delegate to store.
        return NSDragOperationNone;
    }
    return [super draggingEntered:sender];
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender {
    if (_acceptsFolders && [self draggedFolderURL:sender] != nil) {
        return YES;
    }
    if (![self hasFileURL:sender]) {
        return NO;
    }
    return [super prepareForDragOperation:sender];
}

- (void)concludeDragOperation:(id<NSDraggingInfo>)sender {
    // NSImageView would show the dropped image here, after the delegate has shown what it
    // stored for it (fitted to the window, say). Its delegate shows what's dropped, so the
    // picture is left as the delegate made it.
}

- (BOOL)hasFileURL:(id<NSDraggingInfo>)draggingInfo {
    return [[draggingInfo draggingPasteboard] canReadObjectForClasses:@[[NSURL class]]
                                                              options:@{ NSPasteboardURLReadingFileURLsOnlyKey: @YES }];
}

#pragma mark - Editing

// The picture shows what the delegate stored, so it isn't edited in place: an editable image
// view would otherwise clear or replace it with no file for the delegate to store.

- (void)delete:(id)sender {
}

- (void)cut:(id)sender {
}

- (void)paste:(id)sender {
}

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    const SEL action = menuItem.action;
    if (action == @selector(delete:) || action == @selector(cut:) || action == @selector(paste:)) {
        return NO;
    }
    return [self respondsToSelector:action];
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)draggingInfo {
    if (_acceptsFolders) {
        NSURL *folderURL = [self draggedFolderURL:draggingInfo];
        if (folderURL) {
            [_delegate imageWellDidPerformDropOperation:self filename:folderURL.path];
            return YES;
        }
    }

    if (![super performDragOperation:draggingInfo]) {
        return NO;
    }

    // The pasteboard holds file URLs, not the property list of filenames the old filenames
    // pasteboard type had.
    NSArray<NSURL *> *urls = [[draggingInfo draggingPasteboard] readObjectsForClasses:@[[NSURL class]]
                                                                              options:@{ NSPasteboardURLReadingFileURLsOnlyKey: @YES }];
    NSString *filename = urls.firstObject.path;
    DLog(@"Dropped %@", filename);
    if (filename) {
        [_delegate imageWellDidPerformDropOperation:self filename:filename];
    }

    return YES;
}

- (NSURL *)draggedFolderURL:(id<NSDraggingInfo>)draggingInfo {
    NSArray<NSURL *> *urls = [[draggingInfo draggingPasteboard] readObjectsForClasses:@[[NSURL class]]
                                                                              options:@{ NSPasteboardURLReadingFileURLsOnlyKey: @YES }];
    for (NSURL *url in urls) {
        NSNumber *isDir = nil;
        if ([url getResourceValue:&isDir forKey:NSURLIsDirectoryKey error:nil] && isDir.boolValue) {
            return url;
        }
    }
    return nil;
}

// If we don't override mouseDown: then mouseUp: never gets called.
- (void)mouseDown:(NSEvent *)theEvent {
}

- (void)mouseUp:(NSEvent *)theEvent {
    if (theEvent.clickCount == 1) {
        [_delegate imageWellDidClick:self];
    }
}

- (BOOL)clipsToBounds {
    return YES;
}

@end

