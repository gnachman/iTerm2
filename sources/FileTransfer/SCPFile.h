//
//  SCPFile.h
//  iTerm
//
//  Created by George Nachman on 12/21/13.
//
//

#import "FileTransferManager.h"

@class SCPPath;

@interface SCPFile : TransferrableFile

@property(nonatomic, retain) SCPPath *path;
@property(atomic, copy) NSString *localPath;

@end
