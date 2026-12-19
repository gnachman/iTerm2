#!/usr/bin/env python3
"""Tests for qualify_unit.py, the light path's qualifying checks
(docs/swift-migration/lifecycle.md section 3).

Run with:
  python3 -B -m unittest discover -s tools/swift_migration/tests -p 'test_qualify_unit.py'

The fixture is the entry-point census's (tests/fixtures/entry_points, built
by entry_points_harness.py with the real extractor and Swift reader) plus
the small classes QUALIFY_FILES writes, each made to pass or to fail
particular conditions. No xcodebuild, nothing written to tmp/codedb.
"""

import collections
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.dirname(HERE))

import entry_points_harness as harness  # noqa: E402  (imports codedb and swiftdb first)
import qualify_unit as qu  # noqa: E402

PADDING = ''.join('// padding line %d\n' % i for i in range(520))

QUALIFY_FILES = {
    # A leaf: small, one outside user, its own test, nothing else.
    'sources/Leaf.h': '#import <Foundation/Foundation.h>\n@interface iTermQLeaf : NSObject\n'
                      '@property (nonatomic, copy) NSString *leafName;\n- (NSString *)leafGreeting;\n@end\n',
    'sources/Leaf.m': '#import "Leaf.h"\n@implementation iTermQLeaf\n- (NSString *)leafGreeting {\n'
                      '    return [@"hi " stringByAppendingString:self.leafName ?: @""];\n}\n@end\n',
    'sources/LeafUser.m': '#import "Leaf.h"\nvoid LeafUse(void) {\n    iTermQLeaf *leaf = [[iTermQLeaf alloc] init];\n'
                          '    leaf.leafName = @"x";\n    [leaf leafGreeting];\n}\n',
    'ModernTests/iTermQLeafTests.m': '#import "../sources/Leaf.h"\nvoid LeafTest(void) {\n'
                                     '    [[[iTermQLeaf alloc] init] leafGreeting];\n}\n',
    # Everything wrong.
    'sources/Busy.h': '#import <Foundation/Foundation.h>\n@interface iTermQBusy : NSObject <NSSecureCoding>\n'
                      '@property (copy) NSString *busyName;\n- (void)busyWork;\n@end\n',
    'sources/Busy.m': '#import "Busy.h"\n#import <objc/runtime.h>\n@implementation iTermQBusy\n'
                      '+ (BOOL)supportsSecureCoding {\n    return YES;\n}\n'
                      '+ (void)load {\n}\n'
                      '- (instancetype)initWithCoder:(NSCoder *)coder {\n    return [super init];\n}\n'
                      '- (void)encodeWithCoder:(NSCoder *)coder {\n'
                      '    [coder encodeObject:self.busyName forKey:@"n"];\n}\n'
                      '- (void)dealloc {\n    [[NSNotificationCenter defaultCenter] removeObserver:self];\n'
                      '    [super dealloc];\n}\n'
                      '- (void)busyWork {\n    @synchronized(self) {\n    }\n'
                      '    dispatch_async(dispatch_get_main_queue(), ^{\n    });\n'
                      '    [[NSUserDefaults standardUserDefaults] setObject:@"v" forKey:@"k"];\n'
                      '    objc_setAssociatedObject(self, "k", @1, OBJC_ASSOCIATION_RETAIN);\n'
                      '    NSLog(@"%@", NSStringFromClass(self.class));\n'
                      '    [self.busyName writeToFile:@"/tmp/x" atomically:YES encoding:NSUTF8StringEncoding '
                      'error:nil];\n}\n@end\n' + PADDING,
    'sources/BusyUser1.m': '#import "Busy.h"\nvoid BusyUse1(void) {\n    [[[iTermQBusy alloc] init] busyWork];\n}\n',
    'sources/BusyUser2.m': '#import "Busy.h"\nvoid BusyUse2(void) {\n    [[[iTermQBusy alloc] init] busyWork];\n}\n',
    'sources/BusyUser3.m': '#import "Busy.h"\nvoid BusyUse3(void) {\n    [[[iTermQBusy alloc] init] busyWork];\n}\n',
    'sources/BusyUser4.m': '#import "Busy.h"\nid BusyUse4(iTermQBusy *busy) {\n'
                           '    return [busy valueForKey:@"busyName"];\n}\n',
    # A leaf in a hot-path directory.
    'sources/VT100/Hot.h': '#import <Foundation/Foundation.h>\n@interface iTermQHot : NSObject\n'
                           '- (int)hotValue;\n@end\n',
    'sources/VT100/Hot.m': '#import "Hot.h"\n@implementation iTermQHot\n- (int)hotValue {\n    return 1;\n}\n@end\n',
    # A leaf that a file no target compiles names.
    'sources/Shy.h': '#import <Foundation/Foundation.h>\n@interface iTermQShy : NSObject\n- (int)shyValue;\n@end\n',
    'sources/Shy.m': '#import "Shy.h"\n@implementation iTermQShy\n- (int)shyValue {\n    return 2;\n}\n@end\n',
    'sources/ShyUnbuilt.m': '#import "Shy.h"\nvoid ShyUse(void) {\n    [[[iTermQShy alloc] init] shyValue];\n}\n',
    # A method whose selector another class shares and that a #selector
    # names (iTermWidget's go): the census hit may be for the other class.
    'sources/Shared.h': '#import <Foundation/Foundation.h>\n@interface iTermQShared : NSObject\n- (void)go;\n@end\n',
    'sources/Shared.m': '#import "Shared.h"\n@implementation iTermQShared\n- (void)go {\n}\n@end\n',
    # A method only this class has, named by @selector elsewhere.
    'sources/Sel.h': '#import <Foundation/Foundation.h>\n@interface iTermQSel : NSObject\n- (void)qselUnique;\n@end\n',
    'sources/Sel.m': '#import "Sel.h"\n@implementation iTermQSel\n- (void)qselUnique {\n}\n@end\n',
    'sources/SelUser.m': '#import "Sel.h"\nSEL SelUse(void) {\n    return @selector(qselUnique);\n}\n',
    # Objective-C++.
    'sources/Cxx.h': '#import <Foundation/Foundation.h>\n@interface iTermQCxx : NSObject\n- (int)cxxValue;\n@end\n',
    'sources/Cxx.mm': '#import "Cxx.h"\n@implementation iTermQCxx\n- (int)cxxValue {\n    return 3;\n}\n@end\n',
    # A -dealloc that only releases.
    'sources/Rel.h': '#import <Foundation/Foundation.h>\n@interface iTermQRel : NSObject {\n    NSString *_held;\n}\n'
                     '- (void)hold:(NSString *)s;\n@end\n',
    'sources/Rel.m': '#import "Rel.h"\n@implementation iTermQRel\n- (void)hold:(NSString *)s {\n'
                     '    [_held release];\n    _held = [s retain];\n}\n- (void)dealloc {\n    [_held release];\n'
                     '    [super dealloc];\n}\n@end\n',
    # An override of an NSObject method whose name a resource mentions.
    'sources/Init.h': '#import <Foundation/Foundation.h>\n@interface iTermQInit : NSObject\n'
                      '- (instancetype)init;\n@end\n',
    'sources/Init.m': '#import "Init.h"\n@implementation iTermQInit\n- (instancetype)init {\n'
                      '    return [super init];\n}\n'
                      '@end\n',
    'OtherResources/init.json': '{"call": "init"}\n',
    # Methods only one class has, whose names the text search finds outside
    # the app's code: as an argument name in the Python client library and
    # in another Python file, and in a file under tools/. None of these is a
    # caller.
    'sources/PyArg.h': '#import <Foundation/Foundation.h>\n@interface iTermQPyArg : NSObject\n'
                       '- (int)qpyArgUnique;\n@end\n',
    'sources/PyArg.m': '#import "PyArg.h"\n@implementation iTermQPyArg\n- (int)qpyArgUnique {\n'
                       '    return 6;\n}\n@end\n',
    'api/library/python/iterm2/iterm2/qalert.py': 'def get_alert(qpyArgUnique=None):\n'
                                                  '    return qpyArgUnique\n',
    'Companion/PushRelay/qrelay.py': 'qpyArgUnique = 1\n',
    'sources/ToolText.h': '#import <Foundation/Foundation.h>\n@interface iTermQToolText : NSObject\n'
                          '- (int)qtoolTextUnique;\n@end\n',
    'sources/ToolText.m': '#import "ToolText.h"\n@implementation iTermQToolText\n- (int)qtoolTextUnique {\n'
                          '    return 7;\n}\n@end\n',
    'tools/qtool.json': '{"name": "qtoolTextUnique"}\n',
    'AILiveHarness/qharness.json': '{"name": "qtoolTextUnique"}\n',
    # The same, named also in a resource of the app, which is a caller.
    'sources/AppText.h': '#import <Foundation/Foundation.h>\n@interface iTermQAppText : NSObject\n'
                         '- (int)qappTextUnique;\n@end\n',
    'sources/AppText.m': '#import "AppText.h"\n@implementation iTermQAppText\n- (int)qappTextUnique {\n'
                         '    return 8;\n}\n@end\n',
    'sources/Resources/qapp.json': '{"selector": "qappTextUnique"}\n',
    'api/library/python/iterm2/iterm2/qapp.py': 'qappTextUnique = 2\n',
    # The hot-path list, naming one fixture class.
    'docs/swift-migration/hot-paths.md': '# Hot paths\n\n| Unit | Reason | Added |\n|---|---|---|\n'
                                         '| `iTermQListedHot` | per frame | 2026-11-22 |\n',
    'sources/ListedHot.h': '#import <Foundation/Foundation.h>\n@interface iTermQListedHot : NSObject\n'
                           '- (int)listedValue;\n@end\n',
    'sources/ListedHot.m': '#import "ListedHot.h"\n@implementation iTermQListedHot\n- (int)listedValue {\n'
                           '    return 4;\n}\n@end\n',
}


def add_class(files, name, members, body, stem=None, ext='.m', imports=''):
    """A class iTermQName in sources/Name.h and Name.m (or stem)."""
    stem = stem or name.replace('iTermQ', 'Q')
    files['sources/%s.h' % stem] = ('#import <Foundation/Foundation.h>\n%s@interface %s : NSObject%s\n@end\n' %
                                    (imports, name, members))
    files['sources/%s%s' % (stem, ext)] = '#import "%s.h"\n@implementation %s\n%s@end\n' % (stem, name, body)


def one_line_method(sel, value):
    return '- (int)%s {\n    return %d;\n}\n' % (sel, value)


# One class per condition id (and per trigger of condition 7), each made to
# FAIL that condition and no other; and the MANUAL triggers.
add_class(QUALIFY_FILES, 'iTermQBig', '\n- (int)qbigValue;',
          one_line_method('qbigValue', 5) + ''.join('// big %d\n' % i for i in range(520)))
add_class(QUALIFY_FILES, 'iTermQTyped', '\n- (int)qtypedValue;', one_line_method('qtypedValue', 6))
for _i in range(1, 5):
    QUALIFY_FILES['sources/TypedUser%d.h' % _i] = (
        '#import <Foundation/Foundation.h>\n@class iTermQTyped;\n// iTermQTyped in a comment does not count\n'
        '@interface QTypedHolder%d : NSObject\n@property (nonatomic, strong) iTermQTyped *typed%d;\n@end\n' % (_i, _i))
add_class(QUALIFY_FILES, 'iTermQXib', '\n- (int)qxibValue;', one_line_method('qxibValue', 7))
QUALIFY_FILES['sources/QXib.xib'] = (
    '<?xml version="1.0" encoding="UTF-8"?>\n<document type="com.apple.InterfaceBuilder3.Cocoa.XIB" version="3.0">\n'
    '    <objects>\n        <customObject id="-2" userLabel="File\'s Owner" customClass="iTermQXib"/>\n'
    '    </objects>\n</document>\n')
add_class(QUALIFY_FILES, 'iTermQPlist', '\n- (int)qplistValue;', one_line_method('qplistValue', 8))
QUALIFY_FILES['plists/QInfo.plist'] = (
    '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0">\n<dict>\n\t<key>NSPrincipalClass</key>\n'
    '\t<string>iTermQPlist</string>\n</dict>\n</plist>\n')
add_class(QUALIFY_FILES, 'iTermQCoder', ' <NSCoding>\n- (int)qcoderValue;',
          '- (instancetype)initWithCoder:(NSCoder *)coder {\n    return [super init];\n}\n'
          '- (void)encodeWithCoder:(NSCoder *)coder {\n}\n' + one_line_method('qcoderValue', 9))
add_class(QUALIFY_FILES, 'iTermQReflect', '\n- (NSString *)qreflectName;',
          '- (NSString *)qreflectName {\n    return NSStringFromClass(self.class);\n}\n')
add_class(QUALIFY_FILES, 'iTermQKvo', '\n- (void)qkvoTouch;',
          '- (void)qkvoTouch {\n    [self willChangeValueForKey:@"qkvoOther"];\n'
          '    [self didChangeValueForKey:@"qkvoOther"];\n}\n')
add_class(QUALIFY_FILES, 'iTermQLoad', '\n- (int)qloadValue;',
          '+ (void)load {\n}\n' + one_line_method('qloadValue', 10))
add_class(QUALIFY_FILES, 'iTermQDealloc', '\n- (int)qdeallocValue;',
          one_line_method('qdeallocValue', 11) + '- (void)dealloc {\n'
          '    [[NSNotificationCenter defaultCenter] removeObserver:self];\n}\n')
add_class(QUALIFY_FILES, 'iTermQAtomic', '\n@property (copy) NSString *qatomName;', '')
add_class(QUALIFY_FILES, 'iTermQAssoc', '\n- (void)qassocAttach;',
          '- (void)qassocAttach {\n    objc_setAssociatedObject(self, "k", nil, OBJC_ASSOCIATION_RETAIN);\n}\n',
          imports='#import <objc/runtime.h>\n')
add_class(QUALIFY_FILES, 'iTermQSwizzle', '\n+ (void)qswizzleSwap:(Method)a with:(Method)b;',
          '+ (void)qswizzleSwap:(Method)a with:(Method)b {\n    method_exchangeImplementations(a, b);\n}\n',
          imports='#import <objc/runtime.h>\n')
add_class(QUALIFY_FILES, 'iTermQIvar', ' {\n@public\n    int qivarCount;\n}\n- (int)qivarValue;',
          '- (int)qivarValue {\n    return qivarCount;\n}\n')
QUALIFY_FILES['sources/IvarUser.m'] = ('#import "QIvar.h"\nvoid IvarUse(void) {\n'
                                       '    iTermQIvar *o = [[iTermQIvar alloc] init];\n    o->qivarCount = 1;\n}\n')
add_class(QUALIFY_FILES, 'iTermQLock', '\n- (void)qlockRun;',
          '- (void)qlockRun {\n    @synchronized(self) {\n    }\n}\n')
add_class(QUALIFY_FILES, 'iTermQQueue', '\n- (void)qqueueRun;',
          '- (void)qqueueRun {\n    dispatch_async(dispatch_get_main_queue(), ^{\n    });\n}\n')
add_class(QUALIFY_FILES, 'iTermQStore', '\n- (void)qstoreSave;',
          '- (void)qstoreSave {\n    [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"q"];\n}\n')
# Profile keys: a header of string macros, as ITAddressBookMgr.h is.
QUALIFY_FILES['sources/QKeys.h'] = ''.join('#define KEY_QFIELD%d @"QField%d"\n' % (_i, _i) for _i in range(25))
add_class(QUALIFY_FILES, 'iTermQProfileKey', '\n- (id)qprofileKeyRead:(NSDictionary *)d;',
          '- (id)qprofileKeyRead:(NSDictionary *)d {\n    return d[KEY_QFIELD3];\n}\n', imports='#import "QKeys.h"\n')
# One level of helper: a send to a class that itself fails condition 7.
add_class(QUALIFY_FILES, 'iTermQStoreClient', '\n- (void)qstoreClientRun;',
          '- (void)qstoreClientRun {\n    [[[iTermQStore alloc] init] qstoreSave];\n}\n',
          imports='#import "QStore.h"\n')
# Sent to from per-frame code (PTYTextView*).
add_class(QUALIFY_FILES, 'iTermQPerFrame', '\n- (int)qperFrameValue;', one_line_method('qperFrameValue', 12))
QUALIFY_FILES['sources/PTYTextViewQ.m'] = ('#import "QPerFrame.h"\nvoid PTYTextViewQUse(void) {\n'
                                           '    [[[iTermQPerFrame alloc] init] qperFrameValue];\n}\n')
# Used only by a class (iTermQMid) that per-frame code uses: one level.
add_class(QUALIFY_FILES, 'iTermQDeep', '\n- (int)qdeepValue;', one_line_method('qdeepValue', 13))
add_class(QUALIFY_FILES, 'iTermQMid', '\n- (int)qmidValue;',
          '- (int)qmidValue {\n    return [[[iTermQDeep alloc] init] qdeepValue];\n}\n', imports='#import "QDeep.h"\n')
QUALIFY_FILES['sources/PTYTextViewQ2.m'] = ('#import "QMid.h"\nvoid PTYTextViewQ2Use(void) {\n'
                                            '    [[[iTermQMid alloc] init] qmidValue];\n}\n')
# Schedules work with a timer.
add_class(QUALIFY_FILES, 'iTermQTimer', '\n- (void)qtimerStart;',
          '- (void)qtimerStart {\n    [NSTimer scheduledTimerWithTimeInterval:1 repeats:NO block:^(NSTimer *t) {\n'
          '    }];\n}\n')


def body_method(sel, lines):
    """A method whose body is lines long, opening brace to closing brace."""
    return '- (int)%s {\n%s    return 0;\n}\n' % (sel, ''.join('    // body line\n' for _ in range(lines - 3)))


# The trivial path (conditions T1 to T10).
# The shape of the category the trivial path was made for: two methods, one
# reached by key-value coding, on a class whose own file is large.
add_class(QUALIFY_FILES, 'iTermQApp', '\n- (int)qappValue;', one_line_method('qappValue', 20))
QUALIFY_FILES['sources/QAppScripting.h'] = ('#import "QApp.h"\n@interface iTermQApp (Scripting)\n'
                                            '- (id)currentScriptingThing;\n@end\n')
QUALIFY_FILES['sources/QAppScripting.m'] = (
    '#import "QAppScripting.h"\n@implementation iTermQApp (Scripting)\n'
    '- (id)valueForUndefinedKey:(NSString *)key {\n    return @[];\n}\n'
    '- (id)currentScriptingThing {\n    return @([self qappValue]);\n}\n@end\n')
# A category whose body has a block, which ARC copies differently.
QUALIFY_FILES['sources/QAppBlocks.m'] = (
    '#import "QApp.h"\n@implementation iTermQApp (Blocks)\n'
    '- (void)qappRun {\n    void (^b)(void) = ^{\n    };\n    b();\n}\n@end\n')
# A category in a file named for its class: part of the class's unit, and
# also classified on its own, since it can move alone.
QUALIFY_FILES['sources/iTermQApp+Extra.m'] = ('#import "QApp.h"\n@implementation iTermQApp (Extra)\n'
                                              '- (int)qappExtra {\n    return 2;\n}\n@end\n')
# A category of an SDK class, a unit of its own.
QUALIFY_FILES['sources/NSString+QExtra.h'] = ('#import <Foundation/Foundation.h>\n@interface NSString (QExtra)\n'
                                              '- (NSString *)qextraTrimmed;\n@end\n')
QUALIFY_FILES['sources/NSString+QExtra.m'] = (
    '#import "NSString+QExtra.h"\n@implementation NSString (QExtra)\n- (NSString *)qextraTrimmed {\n'
    '    return [self stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];\n}\n@end\n')
# The boundary at 50 body lines: two methods of 25, then one line more.
add_class(QUALIFY_FILES, 'iTermQFifty', '\n- (int)qfiftyA;\n- (int)qfiftyB;',
          body_method('qfiftyA', 25) + body_method('qfiftyB', 25))
add_class(QUALIFY_FILES, 'iTermQFiftyOne', '\n- (int)qfiftyOneA;\n- (int)qfiftyOneB;',
          body_method('qfiftyOneA', 25) + body_method('qfiftyOneB', 26))
# T2: a static variable that is not const (and one that is, which passes).
add_class(QUALIFY_FILES, 'iTermQStatic', '\n- (int)qstaticNext;',
          '- (int)qstaticNext {\n    return ++gQStaticCount;\n}\n')
QUALIFY_FILES['sources/QStatic.m'] = QUALIFY_FILES['sources/QStatic.m'].replace(
    '@implementation', 'static int gQStaticCount;\nstatic NSString *const kQStaticName = @"q";\n@implementation')
# T4: ownership code without ARC: a retain, a retained-result family, and
# the same block in a file without ARC and in one with it.
add_class(QUALIFY_FILES, 'iTermQRetain', '\n- (id)qretainKeep:(id)x;',
          '- (id)qretainKeep:(id)x {\n    return [x retain];\n}\n')
add_class(QUALIFY_FILES, 'iTermQMaker', '\n- (id)newQMakerThing;',
          '- (id)newQMakerThing {\n    return [[NSObject alloc] init];\n}\n')
BLOCK_BODY = '- (void)qblockRun {\n    void (^b)(void) = ^{\n    };\n    b();\n}\n'
add_class(QUALIFY_FILES, 'iTermQBlock', '\n- (void)qblockRun;', BLOCK_BODY)
add_class(QUALIFY_FILES, 'iTermQBlockArc', '\n- (void)qblockRun;', BLOCK_BODY)
# T6: a C pointer; and an &error out-parameter, which passes.
add_class(QUALIFY_FILES, 'iTermQPointer', '\n- (int)qpointerFirst:(int *)values;',
          '- (int)qpointerFirst:(int *)values {\n    return values[0];\n}\n')
add_class(QUALIFY_FILES, 'iTermQErrorOut', '\n- (NSString *)qerrorOutRead:(NSString *)path;',
          '- (NSString *)qerrorOutRead:(NSString *)path {\n    NSError *error = nil;\n'
          '    NSString *s = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:&error];\n'
          '    return s ?: error.localizedDescription;\n}\n')
# T8: an Objective-C subclass outside the unit.
add_class(QUALIFY_FILES, 'iTermQParent', '\n- (int)qparentValue;', one_line_method('qparentValue', 21))
QUALIFY_FILES['sources/QChild.h'] = '#import "QParent.h"\n@interface iTermQChild : iTermQParent\n@end\n'
QUALIFY_FILES['sources/QChild.m'] = '#import "QChild.h"\n@implementation iTermQChild\n@end\n'
# Named in the sdef: that does not stop the trivial path.
add_class(QUALIFY_FILES, 'iTermQScript', '\n- (int)qscriptValue;', one_line_method('qscriptValue', 22))
# Two classes in one file: the second's storage and -dealloc stop the
# first, since a port moves the whole file.
QUALIFY_FILES['sources/QPair.h'] = ('#import <Foundation/Foundation.h>\n@interface iTermQPairA : NSObject\n'
                                    '- (int)qpairAValue;\n@end\n@interface iTermQPairB : NSObject\n'
                                    '@property (nonatomic) int qpairBCount;\n@end\n')
QUALIFY_FILES['sources/QPair.m'] = ('#import "QPair.h"\n@implementation iTermQPairA\n- (int)qpairAValue {\n'
                                    '    return 1;\n}\n@end\n@implementation iTermQPairB\n- (void)dealloc {\n'
                                    '    [super dealloc];\n}\n@end\n')
# Core Data is stored state: a send to its classes, or a category of an
# entity's class (the fixture's model maps the entity Thing to iTermThingMO).
add_class(QUALIFY_FILES, 'iTermQCoreData', '\n- (id)qcoreDataInsert:(NSManagedObjectContext *)context;',
          '- (id)qcoreDataInsert:(NSManagedObjectContext *)context {\n'
          '    return [NSEntityDescription insertNewObjectForEntityForName:@"Thing" inManagedObjectContext:context];\n'
          '}\n', imports='#import <CoreData/CoreData.h>\n')
QUALIFY_FILES['sources/QThing.h'] = ('#import <Foundation/Foundation.h>\n@interface iTermThingMO : NSObject\n@end\n'
                                     '@interface iTermThingMO (QAdditions)\n- (NSString *)qthingKey;\n@end\n')
QUALIFY_FILES['sources/QThingAdditions.m'] = ('#import "QThing.h"\n@implementation iTermThingMO (QAdditions)\n'
                                              '- (NSString *)qthingKey {\n    return @"k";\n}\n@end\n')
# An associated object set through a macro another header defines: the
# text search of the unit's files cannot see it, Clang's AST can.
QUALIFY_FILES['sources/QSetMacro.h'] = ('#import <objc/runtime.h>\n#define QSET(o, k, v) objc_setAssociatedObject(o, '
                                          'k, v, OBJC_ASSOCIATION_RETAIN_NONATOMIC)\n')
add_class(QUALIFY_FILES, 'iTermQAssocMacro', '\n- (void)qassocMacroSet:(id)v;',
          '- (void)qassocMacroSet:(id)v {\n    QSET(self, @selector(qassocMacroSet:), v);\n}\n',
          imports='#import "QSetMacro.h"\n')
# Core Foundation ownership, which a Swift port cannot promise to
# Objective-C callers, in files compiled with ARC; and a borrowed CGContextRef
# passing through, which is allowed.
CG = '#import <CoreGraphics/CoreGraphics.h>\n'
add_class(QUALIFY_FILES, 'iTermQCFRelease', '\n- (void)qcfFree:(CGColorRef)c;',
          '- (void)qcfFree:(CGColorRef)c {\n    CGColorRelease(c);\n}\n', imports=CG)
add_class(QUALIFY_FILES, 'iTermQCFCreate', '\n- (CGColorRef)qcfColor;',
          '- (CGColorRef)qcfColor {\n    return CGColorCreateGenericRGB(1, 0, 0, 1);\n}\n', imports=CG)
add_class(QUALIFY_FILES, 'iTermQBridgeTransfer', '\n- (id)qbridgeTake:(CFStringRef)s;',
          '- (id)qbridgeTake:(CFStringRef)s {\n    return (__bridge_transfer NSString *)s;\n}\n', imports=CG)
add_class(QUALIFY_FILES, 'iTermQRetainedNew', '\n- (CGImageRef)newQImage;',
          '- (CGImageRef)newQImage CF_RETURNS_RETAINED {\n    return NULL;\n}\n', imports=CG)
add_class(QUALIFY_FILES, 'iTermQBorrowedCtx', '\n- (void)qborrowedDraw:(CGContextRef)ctx;',
          '- (void)qborrowedDraw:(CGContextRef)ctx {\n    CGContextFillRect(ctx, CGRectMake(0, 0, 1, 1));\n}\n',
          imports=CG)
# Reserved paths (docs/swift-migration/reserved.md): a class under the
# reserved directory, one in a directory whose name only starts the same,
# and a class elsewhere whose CLASS+Something category file is under it.
QUALIFY_FILES['docs/swift-migration/reserved.md'] = (
    '# Reserved\n\n| Path prefix | Date | Reason | Ends |\n|---|---|---|---|\n'
    '| `sources/Settings/` | 2026-11-27 | being reworked | when the owner says so |\n'
    '| sources/settings/ | 2026-11-27 | the wrong case, which matches nothing | never |\n')
QUALIFY_FILES['sources/Settings/QReserved.h'] = ('#import <Foundation/Foundation.h>\n@interface iTermQReserved : '
                                                 'NSObject\n- (int)qreservedValue;\n@end\n')
QUALIFY_FILES['sources/Settings/QReserved.m'] = ('#import "QReserved.h"\n@implementation iTermQReserved\n' +
                                                 one_line_method('qreservedValue', 30) + '@end\n')
QUALIFY_FILES['sources/SettingsExtra/QSettingsExtra.h'] = (
    '#import <Foundation/Foundation.h>\n@interface iTermQSettingsExtra : NSObject\n- (int)qsettingsExtraValue;\n'
    '@end\n')
QUALIFY_FILES['sources/SettingsExtra/QSettingsExtra.m'] = (
    '#import "QSettingsExtra.h"\n@implementation iTermQSettingsExtra\n' + one_line_method('qsettingsExtraValue', 31) +
    '@end\n')
add_class(QUALIFY_FILES, 'iTermQOutside', '\n- (int)qoutsideValue;', one_line_method('qoutsideValue', 32))
QUALIFY_FILES['sources/Settings/iTermQOutside+Pane.m'] = (
    '#import "../QOutside.h"\n@implementation iTermQOutside (Pane)\n' + one_line_method('qoutsidePane', 33) +
    '@end\n')
# Two classes in one file outside the reserved directory, the second with a
# CLASS+Something category file under it: a port of either moves the file.
QUALIFY_FILES['sources/QPairR.h'] = ('#import <Foundation/Foundation.h>\n@interface iTermQPairRA : NSObject\n'
                                     '- (int)qpairRAValue;\n@end\n@interface iTermQPairRB : NSObject\n'
                                     '- (int)qpairRBValue;\n@end\n')
QUALIFY_FILES['sources/QPairR.m'] = ('#import "QPairR.h"\n@implementation iTermQPairRA\n' +
                                     one_line_method('qpairRAValue', 34) + '@end\n@implementation iTermQPairRB\n' +
                                     one_line_method('qpairRBValue', 35) + '@end\n')
QUALIFY_FILES['sources/Settings/iTermQPairRB+Pane.m'] = (
    '#import "../QPairR.h"\n@implementation iTermQPairRB (Pane)\n' + one_line_method('qpairRBPane', 36) + '@end\n')
# T9: a class whose implementation file the test project (write_bridging_project)
# also puts in the target pidinfo, which has no Swift bridging header.
add_class(QUALIFY_FILES, 'iTermQTwoTargets', '\n- (int)qtwoTargetsValue;', one_line_method('qtwoTargetsValue', 40))
# T10: a class whose header a file under the reserved prefix imports
# directly and uses; one whose header such a file reads through an
# intermediate header outside the prefix and uses; one whose header such a
# file reads but does not use (it passes: a port changes at most an import
# line there, which reserved.md allows); one that a header under the prefix
# uses, read only by a file outside it (MANUAL: the database records what
# each compiled file reads, not which header imports which); and a category
# of an SDK class whose method a file under the prefix calls, reaching the
# category's header through an intermediate header.
add_class(QUALIFY_FILES, 'iTermQImportedDirect', '\n- (int)qimportedDirectValue;',
          one_line_method('qimportedDirectValue', 41))
QUALIFY_FILES['sources/Settings/QDirectImporter.m'] = (
    '#import "../QImportedDirect.h"\nint QDirectImporterUse(void) {\n'
    '    return [[[iTermQImportedDirect alloc] init] qimportedDirectValue];\n}\n')
add_class(QUALIFY_FILES, 'iTermQImportedVia', '\n- (int)qimportedViaValue;', one_line_method('qimportedViaValue', 42))
QUALIFY_FILES['sources/QViaHeader.h'] = '#import "QImportedVia.h"\n'
QUALIFY_FILES['sources/Settings/QViaImporter.m'] = (
    '#import "../QViaHeader.h"\nint QViaImporterUse(void) {\n'
    '    return [[[iTermQImportedVia alloc] init] qimportedViaValue];\n}\n')
add_class(QUALIFY_FILES, 'iTermQReadOnly', '\n- (int)qreadOnlyValue;', one_line_method('qreadOnlyValue', 44))
QUALIFY_FILES['sources/Settings/QReadOnlyImporter.m'] = ('#import "../QReadOnly.h"\nint QReadOnlyImporterUse(void) {\n'
                                                         '    return 0;\n}\n')
add_class(QUALIFY_FILES, 'iTermQImportedByHeader', '\n- (int)qimportedByHeaderValue;',
          one_line_method('qimportedByHeaderValue', 43))
QUALIFY_FILES['sources/Settings/QReservedHeader.h'] = (
    '#import "../QImportedByHeader.h"\n@interface iTermQReservedHolder : NSObject\n'
    '@property (nonatomic, strong) iTermQImportedByHeader *held;\n@end\n')
QUALIFY_FILES['sources/QHeaderReader.m'] = ('#import "Settings/QReservedHeader.h"\nint QHeaderReaderUse(void) {\n'
                                            '    return 0;\n}\n')
QUALIFY_FILES['sources/NSString+QReservedUse.h'] = (
    '#import <Foundation/Foundation.h>\n@interface NSString (QReservedUse)\n- (NSString *)qreservedUseTrimmed;\n@end\n')
QUALIFY_FILES['sources/NSString+QReservedUse.m'] = (
    '#import "NSString+QReservedUse.h"\n@implementation NSString (QReservedUse)\n- (NSString *)qreservedUseTrimmed {\n'
    '    return [self substringFromIndex:0];\n}\n@end\n')
QUALIFY_FILES['sources/QReservedUseUmbrella.h'] = '#import "NSString+QReservedUse.h"\n'
QUALIFY_FILES['sources/Settings/QCategoryUser.m'] = (
    '#import "../QReservedUseUmbrella.h"\nNSString *QCategoryUserUse(void) {\n'
    '    return [@"x" qreservedUseTrimmed];\n}\n')
# More uses of a header's declarations by a file under the reserved prefix:
# a macro the header defines; a C function it declares (the names come from
# Clang's AST, the calls from function_ref); and a category of an SDK class
# declared and implemented in a class unit's own files.
add_class(QUALIFY_FILES, 'iTermQMacroHeader', '\n- (int)qmacroHeaderValue;', one_line_method('qmacroHeaderValue', 45))
QUALIFY_FILES['sources/QMacroHeader.h'] += '#define QMACRO_HEADER_VALUE 7\n'
QUALIFY_FILES['sources/Settings/QMacroUser.m'] = ('#import "../QMacroHeader.h"\nint QMacroUserUse(void) {\n'
                                                  '    return QMACRO_HEADER_VALUE;\n}\n')
add_class(QUALIFY_FILES, 'iTermQFunc', '\n- (int)qfuncValue;', one_line_method('qfuncValue', 46))
QUALIFY_FILES['sources/QFunc.h'] += 'int QFuncValue(void);\n'
QUALIFY_FILES['sources/QFunc.m'] += 'int QFuncValue(void) {\n    return 1;\n}\n'
QUALIFY_FILES['sources/Settings/QFuncUser.m'] = ('#import "../QFunc.h"\nint QFuncUserUse(void) {\n'
                                                 '    return QFuncValue();\n}\n')
add_class(QUALIFY_FILES, 'iTermQInlineFunc', '\n- (int)qinlineFuncValue;', one_line_method('qinlineFuncValue', 50))
QUALIFY_FILES['sources/QInlineFunc.h'] += 'NS_INLINE int QInlineValue(void) {\n    return 2;\n}\n'
QUALIFY_FILES['sources/Settings/QInlineUser.m'] = ('#import "../QInlineFunc.h"\nint QInlineUserUse(void) {\n'
                                                   '    return QInlineValue();\n}\n')
add_class(QUALIFY_FILES, 'iTermQCatHost', '\n- (int)qcatHostValue;', one_line_method('qcatHostValue', 47))
QUALIFY_FILES['sources/QCatHost.h'] += '@interface NSScanner (QCatHost)\n+ (int)qcatHostTick;\n@end\n'
QUALIFY_FILES['sources/QCatHost.m'] += ('@implementation NSScanner (QCatHost)\n+ (int)qcatHostTick {\n'
                                        '    return 1;\n}\n@end\n')
QUALIFY_FILES['sources/Settings/QCatHostUser.m'] = ('#import "../QCatHost.h"\nint QCatHostUserUse(void) {\n'
                                                    '    return [NSScanner qcatHostTick];\n}\n')
# A header whose inline function calls another of its inline functions,
# read by a file under the reserved prefix that calls neither: the call
# function_ref records in that file's unit is the header's own, not a use.
add_class(QUALIFY_FILES, 'iTermQInlinePair', '\n- (int)qinlinePairValue;', one_line_method('qinlinePairValue', 51))
QUALIFY_FILES['sources/QInlinePair.h'] += ('NS_INLINE int QInlinePairB(void) {\n    return 1;\n}\n'
                                           'NS_INLINE int QInlinePairA(void) {\n    return QInlinePairB();\n}\n')
QUALIFY_FILES['sources/Settings/QInlinePairReader.m'] = (
    '#import "../QInlinePair.h"\nint QInlinePairReaderUse(void) {\n    return 0;\n}\n')
# A C function declared in a class unit's CLASS+Something header and
# defined in that category file, called by a file under the reserved
# prefix.
add_class(QUALIFY_FILES, 'iTermQPlusHost', '\n- (int)qplusHostValue;', one_line_method('qplusHostValue', 52))
QUALIFY_FILES['sources/iTermQPlusHost+Extra.h'] = ('#import "QPlusHost.h"\n@interface iTermQPlusHost (Extra)\n'
                                                   '- (int)qplusHostExtra;\n@end\nint QPlusExtraValue(void);\n')
QUALIFY_FILES['sources/iTermQPlusHost+Extra.m'] = (
    '#import "iTermQPlusHost+Extra.h"\n@implementation iTermQPlusHost (Extra)\n- (int)qplusHostExtra {\n'
    '    return 2;\n}\n@end\nint QPlusExtraValue(void) {\n    return 3;\n}\n')
QUALIFY_FILES['sources/Settings/QPlusUser.m'] = ('#import "../iTermQPlusHost+Extra.h"\nint QPlusUserUse(void) {\n'
                                                 '    return QPlusExtraValue();\n}\n')
# A file under the reserved prefix that StaleUnitTest changes after the
# extraction to name a selector keyword of a unit whose header it does not
# import.
add_class(QUALIFY_FILES, 'iTermQStaleNoImport', '\n- (int)qstaleNoImportValue;',
          one_line_method('qstaleNoImportValue', 53))
QUALIFY_FILES['sources/Settings/QStaleNamer.m'] = ('#import <Foundation/Foundation.h>\nint QStaleNamerUse(void) {\n'
                                                   '    return 0;\n}\n')
# Files under the reserved prefix that import a header and use nothing in
# it; StaleUnitTest changes both after the extraction, one to add a use of
# the class and one only to add a comment.
add_class(QUALIFY_FILES, 'iTermQStaleUse', '\n- (int)qstaleUseValue;', one_line_method('qstaleUseValue', 48))
QUALIFY_FILES['sources/Settings/QStaleUser.m'] = ('#import "../QStaleUse.h"\nint QStaleUserUse(void) {\n'
                                                  '    return 0;\n}\n')
add_class(QUALIFY_FILES, 'iTermQStaleImport', '\n- (int)qstaleImportValue;', one_line_method('qstaleImportValue', 49))
QUALIFY_FILES['sources/Settings/QStaleImportOnly.m'] = (
    '#import "../QStaleImport.h"\nint QStaleImportOnlyUse(void) {\n    return 0;\n}\n')
# Condition 7: a read of user defaults is a requirement, not a FAIL.
add_class(QUALIFY_FILES, 'iTermQPrefRead', '\n- (BOOL)qprefReadFlag;',
          '- (BOOL)qprefReadFlag {\n    return [[NSUserDefaults standardUserDefaults] boolForKey:@"q"];\n}\n')
# Sending a selector that only contains the word "Arrangement" stores
# nothing; the class that defines it is about arrangements.
add_class(QUALIFY_FILES, 'iTermQArrHelper', '\n- (int)qdrawArrangementThumb;',
          one_line_method('qdrawArrangementThumb', 50))
add_class(QUALIFY_FILES, 'iTermQArrSend', '\n- (int)qarrSendRun;',
          '- (int)qarrSendRun {\n    return [[[iTermQArrHelper alloc] init] qdrawArrangementThumb];\n}\n',
          imports='#import "QArrHelper.h"\n')
# A send the extractor records as reflective (setAction:) that the registry
# classifies NOT-REFLECTIVE (REGISTRY_NOT_REFLECTIVE): no evidence for 3d.
add_class(QUALIFY_FILES, 'iTermQNotRefl',
          '\n@property (nonatomic) NSInteger action;\n- (void)qnotReflSet:(iTermQNotRefl *)o value:(NSInteger)v;',
          '- (void)qnotReflSet:(iTermQNotRefl *)o value:(NSInteger)v {\n    [o setAction:v];\n}\n')
REGISTRY_NOT_REFLECTIVE = (
    '#### `sources/QNotRefl.m`\n\n'
    '- `sources/QNotRefl.m:4` in `-[iTermQNotRefl qnotReflSet:value:]`: `setAction:` on `v`\n\n'
    '  **NOT-REFLECTIVE.** `action` is an integer property, not a selector.\n\n  Names: none.\n\n')
# Condition 5b: a stack trace and a main-thread check are not concurrency;
# dispatch_once is a requirement (a static let).
add_class(QUALIFY_FILES, 'iTermQStack', '\n- (BOOL)qstackLog;',
          '- (BOOL)qstackLog {\n    NSLog(@"%@", [NSThread callStackSymbols]);\n    return [NSThread isMainThread];\n}\n')
add_class(QUALIFY_FILES, 'iTermQOnce', '\n+ (id)qonceShared;',
          '+ (id)qonceShared {\n    static id shared;\n    static dispatch_once_t onceToken;\n'
          '    dispatch_once(&onceToken, ^{\n        shared = [[NSObject alloc] init];\n    });\n    return shared;\n}\n')
# A -dealloc whose only send is inside a log macro's expansion.
QUALIFY_FILES['sources/QLog.h'] = ('#import <Foundation/Foundation.h>\n'
                                   '#define DLog(args...) NSLog(@"%@", [NSString stringWithFormat:args])\n')
add_class(QUALIFY_FILES, 'iTermQDeallocLog', '\n- (int)qdeallocLogValue;',
          one_line_method('qdeallocLogValue', 51) + '- (void)dealloc {\n    DLog(@"gone %@", self);\n}\n',
          imports='#import "QLog.h"\n')
# Two classes in one file, the second named in a xib: the light conditions
# are judged for both.
QUALIFY_FILES['sources/QPairX.h'] = ('#import <Foundation/Foundation.h>\n@interface iTermQPairX : NSObject\n'
                                     '- (int)qpairXValue;\n@end\n@interface iTermQPairY : NSObject\n'
                                     '- (int)qpairYValue;\n@end\n')
QUALIFY_FILES['sources/QPairX.m'] = ('#import "QPairX.h"\n@implementation iTermQPairX\n' +
                                     one_line_method('qpairXValue', 52) + '@end\n@implementation iTermQPairY\n' +
                                     one_line_method('qpairYValue', 53) + '@end\n')
QUALIFY_FILES['sources/QPairY.xib'] = (
    '<?xml version="1.0" encoding="UTF-8"?>\n<document type="com.apple.InterfaceBuilder3.Cocoa.XIB" version="3.0">\n'
    '    <objects>\n        <customObject id="-2" userLabel="File\'s Owner" customClass="iTermQPairY"/>\n'
    '    </objects>\n</document>\n')
# Condition 2 at its boundary: ten users pass, eleven fail (type mentions in
# headers, as iTermQTyped's users are).
for _name, _count in (('iTermQTen', 10), ('iTermQEleven', 11)):
    _sel = _name[len('iTermQ'):].lower() + 'Value'
    add_class(QUALIFY_FILES, _name, '\n- (int)%s;' % _sel, one_line_method(_sel, _count))
    for _i in range(1, _count + 1):
        QUALIFY_FILES['sources/%sUser%d.h' % (_name[5:], _i)] = (
            '#import <Foundation/Foundation.h>\n@class %s;\n@interface %sHolder%d : NSObject\n'
            '@property (nonatomic, strong) %s *held%d;\n@end\n' % (_name, _name[5:], _i, _name, _i))
# Condition 3b: the class of a Core Data entity.
add_class(QUALIFY_FILES, 'iTermQEntity', '\n- (int)qentityValue;', one_line_method('qentityValue', 54))
QUALIFY_FILES['QEntityModel.xcdatamodeld/QEntityModel.xcdatamodel/contents'] = (
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
    '<model type="com.apple.IDECoreDataModeler.DataModel" documentVersion="1.0">\n'
    '    <entity name="QEntity" representedClassName="iTermQEntity" syncable="YES"/>\n</model>\n')
# A requirement next to a reading in the same condition: a profile key (read
# for 7) beside a read of user defaults, and a timer (read for 5b) beside
# dispatch_once.
add_class(QUALIFY_FILES, 'iTermQKeyRead', '\n- (BOOL)qkeyReadFlag;',
          '- (BOOL)qkeyReadFlag {\n    return [[NSUserDefaults standardUserDefaults] boolForKey:KEY_QFIELD3];\n}\n',
          imports='#import "QKeys.h"\n')
add_class(QUALIFY_FILES, 'iTermQTimerOnce', '\n+ (id)qtimerOnceShared;',
          '+ (id)qtimerOnceShared {\n    static id shared;\n    static dispatch_once_t onceToken;\n'
          '    dispatch_once(&onceToken, ^{\n        shared = [NSTimer scheduledTimerWithTimeInterval:1 repeats:NO '
          'block:^(NSTimer *timer) {}];\n    });\n    return shared;\n}\n')
# A file of the unit that archives through a category on another class:
# condition 8, though no class of the unit adopts NSCoding.
add_class(QUALIFY_FILES, 'iTermQArchHost', '\n- (int)qarchHostValue;',
          one_line_method('qarchHostValue', 59) + '@end\n@interface NSObject (QArchHost) <NSCoding>\n@end\n'
          '@implementation NSObject (QArchHost)\n- (id)initWithCoder:(NSCoder *)coder {\n    return self;\n}\n'
          '- (void)encodeWithCoder:(NSCoder *)coder {\n}\n')
# Two classes in one file with six outside users each: twelve users of the
# unit, though each class alone has six.
QUALIFY_FILES['sources/QPairU.h'] = ('#import <Foundation/Foundation.h>\n@interface iTermQPairU : NSObject\n'
                                     '- (int)qpairUValue;\n@end\n@interface iTermQPairV : NSObject\n'
                                     '- (int)qpairVValue;\n@end\n')
QUALIFY_FILES['sources/QPairU.m'] = ('#import "QPairU.h"\n@implementation iTermQPairU\n' +
                                     one_line_method('qpairUValue', 55) + '@end\n@implementation iTermQPairV\n' +
                                     one_line_method('qpairVValue', 56) + '@end\n')
for _cls in ('iTermQPairU', 'iTermQPairV'):
    for _i in range(1, 7):
        QUALIFY_FILES['sources/%sUser%d.h' % (_cls[5:], _i)] = (
            '#import <Foundation/Foundation.h>\n@class %s;\n@interface %sHolder%d : NSObject\n'
            '@property (nonatomic, strong) %s *held%d;\n@end\n' % (_cls, _cls[5:], _i, _cls, _i))
# Condition 7 and C file calls: fopen is read (it may only read), fprintf to
# a stream other than stderr or stdout writes, and fprintf to stderr logs.
add_class(QUALIFY_FILES, 'iTermQFileOpen', '\n- (void)qfileOpenAt:(const char *)path;',
          '- (void)qfileOpenAt:(const char *)path {\n    FILE *f = fopen(path, "w");\n    fputs("x", f);\n'
          '    fclose(f);\n    fprintf(stderr, "opened\\n");\n}\n', imports='#import <stdio.h>\n')
add_class(QUALIFY_FILES, 'iTermQFileWrite', '\n- (void)qfileWriteTo:(FILE *)f;',
          '- (void)qfileWriteTo:(FILE *)f {\n    fprintf(f, "x\\n");\n}\n', imports='#import <stdio.h>\n')
# Two classes in one file, the second with a category file that takes a
# lock: the unit's 5a is judged over that file too.
QUALIFY_FILES['sources/QPairL.h'] = ('#import <Foundation/Foundation.h>\n@interface iTermQPairL : NSObject\n'
                                     '- (int)qpairLValue;\n@end\n@interface iTermQPairM : NSObject\n'
                                     '- (int)qpairMValue;\n@end\n')
QUALIFY_FILES['sources/QPairL.m'] = ('#import "QPairL.h"\n@implementation iTermQPairL\n' +
                                     one_line_method('qpairLValue', 57) + '@end\n@implementation iTermQPairM\n' +
                                     one_line_method('qpairMValue', 58) + '@end\n')
QUALIFY_FILES['sources/iTermQPairM+Lock.m'] = ('#import "QPairL.h"\n@implementation iTermQPairM (Lock)\n'
                                               '- (void)qpairMLock {\n    @synchronized(self) {\n    }\n}\n@end\n')
# Condition 9 for files not compiled with ARC: a synthesized object
# property that does not retain, which FAILs alone.
add_class(QUALIFY_FILES, 'iTermQAssignProp', '\n@property (nonatomic, assign) id qassignDelegate;', '')
# Every signal of manual memory management beyond plain retain and release,
# in one class, each with its own evidence line: Core Foundation ownership,
# a manual pool, a retain count, an unretained instance variable, an
# unretained property, an instance variable written without a retain while
# another is retained, an associated object, Block_copy, dealloc sent to
# another object, an override of -release, and work in -dealloc.
add_class(QUALIFY_FILES, 'iTermQManualMix',
          ' {\n    NSString *_owned;\n    NSString *_peer;\n    __unsafe_unretained id _loose;\n'
          '    void (^_handler)(void);\n}\n@property (nonatomic, assign) id qmixDelegate;\n'
          '- (void)qmixWork:(NSString *)s;\n- (void)qmixKill:(id)x;',
          '- (void)qmixWork:(NSString *)s {\n    [_owned release];\n    _owned = [s retain];\n    _peer = s;\n'
          '    _loose = s;\n    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];\n    [pool drain];\n'
          '    NSLog(@"%lu", (unsigned long)[s retainCount]);\n    CFRetain((CFTypeRef)s);\n'
          '    CFRelease((CFTypeRef)s);\n    objc_setAssociatedObject(self, "k", s, OBJC_ASSOCIATION_RETAIN);\n'
          '    _handler = Block_copy(^{\n    });\n}\n'
          '- (void)qmixKill:(id)x {\n    [x dealloc];\n}\n'
          '- (oneway void)release {\n    [super release];\n}\n'
          '- (void)dealloc {\n    [[NSNotificationCenter defaultCenter] removeObserver:self];\n    [_owned release];\n'
          '    [super dealloc];\n}\n',
          imports='#import <objc/runtime.h>\n#import <Block.h>\n')
# What may be more than plain and is read: an autorelease pool, a __block
# object variable, keeping itself alive, a delegate cleared by hand, a cast
# between C and Objective-C pointers, an instance variable written without a
# retain in a class that retains none, and one the code never writes.
add_class(QUALIFY_FILES, 'iTermQManualRead',
          ' {\n    NSString *_unowned;\n    id _outlet;\n}\n- (void)qreadWork:(NSString *)s cache:(NSCache *)c;',
          '- (void)qreadWork:(NSString *)s cache:(NSCache *)c {\n    _unowned = s;\n'
          '    __block NSString *captured = s;\n    void (^b)(void) = ^{\n        captured = nil;\n    };\n    b();\n'
          '    @autoreleasepool {\n        [[s retain] autorelease];\n    }\n    [self retain];\n'
          '    [self autorelease];\n    c.delegate = nil;\n    void *p = (void *)self;\n    id back = (id)p;\n'
          '    NSLog(@"%@ %@", back, _outlet);\n}\n')
# Without ARC: an autorelease pool and nothing else (nothing ARC changes,
# no object state); an instance variable retained in one method and
# assigned without a retain in another, released in -dealloc; and a copy
# property with no -dealloc, whose only memory evidence is its storage.
add_class(QUALIFY_FILES, 'iTermQPoolOnly', '\n- (void)qpoolOnlyRun;',
          '- (void)qpoolOnlyRun {\n    @autoreleasepool {\n        NSLog(@"x");\n    }\n}\n')
add_class(QUALIFY_FILES, 'iTermQMixedWrite', ' {\n    NSString *_held;\n}\n- (void)qmixedKeep:(NSString *)s;\n'
          '- (void)qmixedBorrow:(NSString *)s;',
          '- (void)qmixedKeep:(NSString *)s {\n    [_held release];\n    _held = [s retain];\n}\n'
          '- (void)qmixedBorrow:(NSString *)s {\n    _held = s;\n}\n'
          '- (void)dealloc {\n    [_held release];\n    [super dealloc];\n}\n')
add_class(QUALIFY_FILES, 'iTermQCopyOnly', '\n@property (nonatomic, copy) NSString *qcopyOnlyName;', '')
# Leaf.m and QAssoc.m are compiled with ARC so that condition 9 has nothing
# to say about them: the clean leaf passes every condition, and the
# associated object fails only 4e.
ARC_FILES = ('sources/Leaf.m', 'sources/QAssoc.m', 'sources/QBlockArc.m', 'sources/QCFRelease.m',
             'sources/QCFCreate.m', 'sources/QBridgeTransfer.m', 'sources/QRetainedNew.m', 'sources/QBorrowedCtx.m',
             'sources/QDealloc.m', 'sources/QQueue.m',
             'sources/QOnce.m', 'sources/QDeallocLog.m', 'sources/QStoreClient.m', 'sources/QTimerOnce.m')
SDEF_CLASS = '    <class name="qscript" code="Qscr" plural="qscripts">\n      <cocoa class="iTermQScript"/>\n    </class>\n'

EXTRA_MAINS = tuple(f for f in QUALIFY_FILES if f.endswith(('.m', '.mm')) and f.startswith('sources/') and
                    f != 'sources/ShyUnbuilt.m')
EXTRA_TEST_MAINS = ('ModernTests/iTermQLeafTests.m',)
# Modules keep each file's AST dump small (Foundation is not dumped), as in
# the app's own compile commands; one file is compiled with ARC.
MODULE_CACHE = tempfile.mkdtemp(prefix='qualify-test-modcache-')
EXTRA_ARGS = dict((m, ['-fmodules', '-fmodules-cache-path=' + MODULE_CACHE]) for m in EXTRA_MAINS)
for _m in ARC_FILES:
    EXTRA_ARGS[_m] = EXTRA_ARGS[_m] + ['-fobjc-arc']


def write_qualify_files(root):
    for rel, text in QUALIFY_FILES.items():
        path = os.path.join(root, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, 'w') as f:
            f.write(text)
    sdef = os.path.join(root, 'iTerm2.sdef')
    with open(sdef) as f:
        text = f.read()
    with open(sdef, 'w') as f:
        f.write(text.replace('  </suite>', SDEF_CLASS + '  </suite>'))
    registry = os.path.join(root, 'docs', 'swift-migration', 'reflective-sites.md')
    with open(registry) as f:
        text = f.read()
    with open(registry, 'w') as f:
        f.write(text.replace('## 4. Callers of generic helpers', REGISTRY_NOT_REFLECTIVE + '## 4. Callers of generic '
                             'helpers'))


def build_fixture():
    return harness.build(edit=write_qualify_files, extra_mains=EXTRA_MAINS, extra_test_mains=EXTRA_TEST_MAINS,
                         extra_args=EXTRA_ARGS)


FIXTURE_BRIDGING_HEADER = 'sources/Fixture-Bridging-Header.h'


def write_bridging_project(root, name, app_bridging=True):
    """A project file NAME.xcodeproj/project.pbxproj under root for T9: the
    fixture's targets App (with the Swift bridging header unless
    app_bridging is false) and ModernTests, and the target pidinfo with no
    bridging header, which also compiles sources/QTwoTargets.m. The harness's
    own project file has no build settings, and changing it would make the
    fixture's database out of date, so the tests name this one with
    --project. Returns its path."""
    targets = [('App', FIXTURE_BRIDGING_HEADER if app_bridging else None, []),
               ('ModernTests', None, []),
               ('pidinfo', None, ['sources/QTwoTargets.m'])]
    objects = ['G = {isa = PBXGroup; children = (); sourceTree = "<group>"; };']
    n = 0
    for target, bridging, files in targets:
        build_files = []
        for f in files:
            n += 1
            objects.append('F%d = {isa = PBXFileReference; path = "%s"; sourceTree = SOURCE_ROOT; };' % (n, f))
            objects.append('B%d = {isa = PBXBuildFile; fileRef = F%d; };' % (n, n))
            build_files.append('B%d' % n)
        settings = 'SWIFT_OBJC_BRIDGING_HEADER = "%s"; ' % bridging if bridging else ''
        configs = []
        for config in ('Debug', 'Release'):
            configs.append('C_%s_%s' % (target, config))
            objects.append('C_%s_%s = {isa = XCBuildConfiguration; buildSettings = {%s}; name = %s; };' % (
                target, config, settings, config))
        objects.append('L_%s = {isa = XCConfigurationList; buildConfigurations = (%s); };' % (
            target, ', '.join(configs)))
        objects.append('P_%s = {isa = PBXSourcesBuildPhase; files = (%s); };' % (target, ', '.join(build_files)))
        objects.append('T_%s = {isa = PBXNativeTarget; name = %s; buildConfigurationList = L_%s; '
                       'buildPhases = (P_%s); };' % (target, target, target, target))
    objects.append('ROOT = {isa = PBXProject; mainGroup = G; targets = (%s); };' % ', '.join(
        'T_%s' % t for t, _, _ in targets))
    path = os.path.join(root, name + '.xcodeproj', 'project.pbxproj')
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w') as f:
        f.write('// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tobjects = {\n\t\t%s\n\t};\n\trootObject = ROOT;\n}\n'
                % '\n\t\t'.join(objects))
    return path


def tearDownModule():
    harness.cleanup()
    shutil.rmtree(MODULE_CACHE, ignore_errors=True)


class QualifyTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.root, cls.paths = build_fixture()
        cls.project = write_bridging_project(cls.root, 'Bridging')
        cls.no_bridging_project = write_bridging_project(cls.root, 'NoBridging', app_bridging=False)

    def args(self, project=None):
        p = self.paths
        return ['--root', self.root, '--db', p.db, '--cdb', p.cdb, '--fragments', p.fragments, '--swift-work',
                p.swift_work, '--swift-reader', p.swift_reader, '--extractor', p.extractor,
                '--project', project or self.project]

    def run_json(self, *argv):
        out = io.StringIO()
        status = qu.main(self.args() + ['--json'] + list(argv), out=out)
        return status, json.loads(out.getvalue())

    def run_text(self, *argv):
        out = io.StringIO()
        status = qu.main(self.args() + list(argv), out=out)
        return status, out.getvalue()

    def statuses(self, d):
        return dict((c['id'], c['status']) for c in d['conditions'])

    def condition(self, d, cid):
        return next(c for c in d['conditions'] if c['id'] == cid)

    def test_every_condition_of_lifecycle_section_3_is_reported(self):
        status, d = self.run_json('iTermQLeaf')
        self.assertEqual([c['id'] for c in d['conditions']], list(qu.CONDITION_IDS))
        for c in d['conditions']:
            self.assertIn(c['status'], ('PASS', 'FAIL', 'MANUAL', qu.REQUIRES))
            self.assertTrue(c['how'], c['id'])
            self.assertTrue(c['evidence'], c['id'])

    def test_a_leaf_passes_everything_but_the_callers_thread(self):
        status, d = self.run_json('iTermQLeaf')
        st = self.statuses(d)
        self.assertEqual(st.pop('5c'), 'MANUAL')
        self.assertEqual(set(st.values()), {'PASS'}, st)
        self.assertEqual(status, 0)
        self.assertEqual(d['exit_status'], 0)
        self.assertEqual(d['unit_files'], ['sources/Leaf.h', 'sources/Leaf.m'])

    def test_users_from_the_database_without_the_units_own_tests(self):
        status, d = self.run_json('iTermQLeaf')
        users = self.condition(d, '2')
        text = '\n'.join(users['evidence'])
        self.assertIn('sources/LeafUser.m', text)
        self.assertIn('1 file', text)
        self.assertIn('not counted: ModernTests/iTermQLeafTests.m (the unit\'s own tests)', text)

    def test_the_callers_thread_can_be_recorded(self):
        status, d = self.run_json('iTermQLeaf', '--callers-thread', 'main thread: LeafUse runs from a menu action')
        c = self.condition(d, '5c')
        self.assertEqual(c['status'], 'RECORDED')
        self.assertEqual(status, 0)
        status, text = self.run_text('iTermQLeaf', '--callers-thread', 'main thread')
        self.assertRegex(text, r'(?m)^RECORDED +5c ')
        self.assertNotRegex(text, r'(?m)^PASS +5c ')
        self.assertIn('recorded by a person: main thread: LeafUse runs from a menu action', c['evidence'])

    def test_text_output_prints_status_evidence_and_how(self):
        status, text = self.run_text('iTermQLeaf')
        self.assertEqual(status, 0)
        self.assertRegex(text, r'(?m)^PASS +1 ')
        self.assertRegex(text, r'(?m)^MANUAL +5c ')
        self.assertIn('how: ', text)

    def test_everything_wrong(self):
        status, d = self.run_json('iTermQBusy')
        st = self.statuses(d)
        for cid in ('1', '3c', '3e', '4b', '4d', '4e', '5a', '5b', '7'):
            self.assertEqual(st[cid], 'FAIL', (cid, self.condition(d, cid)))
        for cid in ('3d', '4c'):
            self.assertEqual(st[cid], qu.REQUIRES, (cid, self.condition(d, cid)))
        self.assertEqual(st['2'], 'PASS', 'four users are ten or fewer')
        self.assertEqual(status, 1)
        self.assertIn('-[iTermQBusy dealloc] sends removeObserver:', '\n'.join(self.condition(d, '4c')['evidence']))
        self.assertIn('busyName', '\n'.join(self.condition(d, '4d')['evidence']))
        self.assertIn('sources/BusyUser4.m', '\n'.join(self.condition(d, '3e')['evidence']))
        self.assertIn('NSStringFromClass', '\n'.join(self.condition(d, '3d')['evidence']))
        self.assertIn('4 files', '\n'.join(self.condition(d, '2')['evidence']))

    def test_hot_path_directory(self):
        status, d = self.run_json('iTermQHot')
        st = self.statuses(d)
        self.assertEqual(st['6'], 'FAIL')
        self.assertEqual(status, 1)

    def test_hot_path_list(self):
        status, d = self.run_json('iTermQListedHot')
        c = self.condition(d, '6')
        self.assertEqual(c['status'], 'FAIL')
        self.assertIn('hot-paths.md lists iTermQListedHot', c['evidence'])

    def test_a_unit_under_a_reserved_prefix_is_reserved(self):
        status, d = self.run_json('iTermQReserved')
        self.assertEqual(status, qu.EXIT_RESERVED)
        self.assertEqual(d['path'], 'reserved')
        self.assertEqual(d['reserved'], 'sources/Settings/')
        self.assertEqual([c['id'] for c in d['conditions']], list(qu.CONDITION_IDS), 'every condition is reported')
        self.assertEqual([c['id'] for c in d['trivial_conditions']], list(qu.TRIVIAL_CONDITIONS))
        status, text = self.run_text('iTermQReserved')
        self.assertIn('\nPath: reserved (sources/Settings/: not to be ported; docs/swift-migration/reserved.md).\n',
                      text)

    def test_a_unit_in_a_directory_that_only_starts_like_a_reserved_one_is_not_reserved(self):
        status, d = self.run_json('iTermQSettingsExtra')
        self.assertEqual(d['path'], 'trivial', d)
        self.assertIsNone(d['reserved'])
        self.assertEqual(status, 0)

    def test_a_category_file_under_a_reserved_prefix_reserves_the_class_unit_and_the_split_unit(self):
        status, d = self.run_json('iTermQOutside')
        self.assertEqual((d['path'], status), ('reserved', qu.EXIT_RESERVED))
        status, d = self.run_json('iTermQOutside(Pane)')
        self.assertEqual((d['path'], status), ('reserved', qu.EXIT_RESERVED))

    def test_another_class_of_the_file_with_a_category_file_under_a_reserved_prefix_reserves_the_unit(self):
        for name in ('iTermQPairRA', 'iTermQPairRB'):
            status, d = self.run_json(name)
            self.assertEqual((d['path'], d['reserved'], status), ('reserved', 'sources/Settings/', qu.EXIT_RESERVED),
                             name)

    def test_reserved_names_another_table(self):
        other = os.path.join(self.root, 'tmp-other-reserved.md')
        with open(other, 'w') as f:
            f.write('| Path prefix | Date | Reason | Ends |\n|---|---|---|---|\n'
                    '| sources/SettingsExtra/ | 2026-11-27 | a test | never |\n')
        try:
            status, d = self.run_json('iTermQSettingsExtra', '--reserved', other)
            self.assertEqual((d['path'], d['reserved'], status), ('reserved', 'sources/SettingsExtra/',
                                                                  qu.EXIT_RESERVED))
            status, d = self.run_json('iTermQReserved', '--reserved', other)
            self.assertEqual(d['path'], 'trivial', d)
            status = qu.main(self.args() + ['iTermQReserved', '--reserved', other + '.absent'], out=io.StringIO())
            self.assertEqual(status, 2)
        finally:
            os.remove(other)

    def test_interface_builder_and_registry(self):
        status, d = self.run_json('iTermWidget')
        st = self.statuses(d)
        # A First Responder action that names one of the class's selectors
        # keeps 3a MANUAL: whether it reaches the class is read.
        self.assertEqual(st['3a'], 'MANUAL')
        self.assertIn('sources/Main.xib', '\n'.join(self.condition(d, '3a')['evidence']))
        self.assertIn('First Responder action', '\n'.join(self.condition(d, '3a')['evidence']))
        # The file of this project still makes the nib-loading test a
        # requirement beside the reading.
        self.assertEqual(self.condition(d, '3a')['evidence'][0], 'requires: ' + qu.REQUIREMENTS['3a'])
        self.assertIn('3a', d['requires'])
        self.assertEqual(st['3d'], qu.REQUIRES)
        self.assertIn('3d', d['requires'])
        self.assertEqual(st['3d'], qu.REQUIRES)
        self.assertIn('iTermWidget.fooBar', '\n'.join(self.condition(d, '3d')['evidence']))

    def test_a_file_the_database_does_not_parse_is_counted_by_text(self):
        status, d = self.run_json('iTermQShy')
        c = self.condition(d, '2')
        self.assertEqual(c['status'], 'PASS')
        self.assertIn('sources/ShyUnbuilt.m', '\n'.join(c['evidence']))
        self.assertIn('text search', '\n'.join(c['evidence']))
        self.assertEqual(status, 0)

    def test_a_census_hit_on_a_shared_selector_is_manual(self):
        status, d = self.run_json('iTermQShared')
        c = self.condition(d, '3f')
        self.assertEqual(c['status'], 'MANUAL', c)
        self.assertIn('-go', '\n'.join(c['evidence']))

    def test_a_census_hit_on_a_selector_only_this_class_has_is_required(self):
        status, d = self.run_json('iTermQSel')
        c = self.condition(d, '3f')
        self.assertEqual(c['status'], qu.REQUIRES, c)
        self.assertIn('-qselUnique', '\n'.join(c['evidence']))

    def test_a_census_hit_on_a_selector_nsobject_declares_is_not_evidence(self):
        status, d = self.run_json('iTermQInit')
        c = self.condition(d, '3f')
        self.assertEqual(c['status'], 'PASS', c)
        self.assertIn('-init', '\n'.join(c['evidence']))
        self.assertIn('NSObject', '\n'.join(c['evidence']))

    def test_a_text_match_in_python_is_not_evidence(self):
        # Python runs outside the app and reaches it only through the
        # scripting API, which never resolves a selector from a name, so a
        # word in a Python file is not a caller, wherever the file is.
        status, d = self.run_json('iTermQPyArg')
        c = self.condition(d, '3f')
        self.assertEqual(c['status'], 'PASS', c)
        text = '\n'.join(c['evidence'])
        self.assertIn('not evidence: -qpyArgUnique', text)
        self.assertIn('api/library/python/iterm2/iterm2/qalert.py', text)
        self.assertIn('Companion/PushRelay/qrelay.py', text)
        self.assertIn('Python, which reaches the app only through the scripting API', text)
        self.assertNotIn('tools/', text)
        self.assertNotIn('FAIL', [x['status'] for x in d['conditions']])

    def test_a_text_match_under_tools_or_in_tests_is_not_evidence(self):
        # Each file is given the reason that fits its kind, and the Python
        # reason is not given for files that are not Python.
        status, d = self.run_json('iTermQToolText')
        c = self.condition(d, '3f')
        self.assertEqual(c['status'], 'PASS', c)
        text = '\n'.join(c['evidence'])
        self.assertIn('not evidence: -qtoolTextUnique: text 2', text)
        self.assertIn('under tools/, which is not part of the app: tools/qtool.json', text)
        self.assertIn('test code, which is not part of the app: AILiveHarness/qharness.json', text)
        self.assertNotIn('Python', text)

    def test_a_text_match_in_an_app_resource_is_not_evidence(self):
        # A json, strings or js file names no selector the app resolves: the
        # formats that can are parsed into their own census columns.
        status, d = self.run_json('iTermQAppText')
        c = self.condition(d, '3f')
        self.assertEqual(c['status'], 'PASS', c)
        text = '\n'.join(c['evidence'])
        self.assertIn('not evidence: -qappTextUnique: text 1 in resource files', text)
        self.assertIn('api/library/python/iterm2/iterm2/qapp.py', text)

    # Each condition the tool can FAIL, with a fixture that FAILs it and
    # nothing else (5c is never FAIL: it is MANUAL or RECORDED; the
    # conditions in REQUIRES_ALONE name a check instead of failing).
    ALONE = [('1', 'iTermQBig'), ('2', 'iTermQEleven'), ('3b', 'iTermQEntity'),
             ('3c', 'iTermQCoder'), ('3e', 'iTermQKvo'),
             ('4a', 'iTermQCxx'), ('4b', 'iTermQLoad'), ('4d', 'iTermQAtomic'),
             ('4e', 'iTermQAssoc'), ('4f', 'iTermQSwizzle'), ('4g', 'iTermQIvar'), ('5a', 'iTermQLock'),
             ('5b', 'iTermQQueue'), ('6', 'iTermQHot'), ('7', 'iTermQStore'), ('8', 'iTermQParent'),
             ('8', 'iTermQCoreData'), ('9', 'iTermQAssignProp')]
    REQUIRES_ALONE = [('3a', 'iTermQXib'), ('3d', 'iTermQReflect'), ('3f', 'iTermQSel'), ('4c', 'iTermQDealloc'),
                      ('9', 'iTermQRel'), ('9', 'iTermQRetain')]

    def test_every_failable_condition_fails_alone_on_its_fixture(self):
        # 9 both names a check (plain retain and release) and FAILs (more
        # than plain), so it is in both lists.
        never = set(cid for cid, _ in self.REQUIRES_ALONE) - set(cid for cid, _ in self.ALONE) | {'5c'}
        self.assertEqual(sorted(set(cid for cid, _ in self.ALONE)), sorted(x for x in qu.CONDITION_IDS
                                                                           if x not in never))
        for cid, cls_name in self.ALONE:
            status, d = self.run_json(cls_name)
            fails = sorted(c['id'] for c in d['conditions'] if c['status'] == 'FAIL')
            self.assertEqual(fails, [cid], (cls_name, [c for c in d['conditions'] if c['status'] != 'PASS']))
            self.assertEqual(status, 1, cls_name)

    def test_the_clean_fixture_passes_every_failable_condition(self):
        status, d = self.run_json('iTermQLeaf')
        for c in d['conditions']:
            self.assertEqual(c['status'], 'MANUAL' if c['id'] == '5c' else 'PASS', c)

    def test_type_only_mentions_count_as_users(self):
        status, d = self.run_json('iTermQTyped')
        c = self.condition(d, '2')
        text = '\n'.join(c['evidence'])
        self.assertIn('4 files', text)
        for i in range(1, 5):
            self.assertIn('sources/TypedUser%d.h' % i, text)
        self.assertIn('text search', text)

    def test_ivar_access_from_outside_counts_and_fails(self):
        status, d = self.run_json('iTermQIvar')
        self.assertIn('sources/IvarUser.m', '\n'.join(self.condition(d, '4g')['evidence']))
        self.assertIn('sources/IvarUser.m', '\n'.join(self.condition(d, '2')['evidence']))

    def test_a_send_to_a_class_that_stores_makes_storage_manual(self):
        status, d = self.run_json('iTermQStoreClient')
        c = self.condition(d, '7')
        self.assertEqual(c['status'], 'MANUAL', c)
        self.assertIn('iTermQStore', '\n'.join(c['evidence']))
        self.assertEqual(status, 0)

    def test_a_profile_key_used_with_no_write_is_manual(self):
        status, d = self.run_json('iTermQProfileKey')
        c = self.condition(d, '7')
        self.assertEqual(c['status'], 'MANUAL', c)
        self.assertIn('KEY_QFIELD3', '\n'.join(c['evidence']))

    def test_a_read_of_user_defaults_is_a_requirement_and_a_write_fails(self):
        status, d = self.run_json('iTermQPrefRead')
        c = self.condition(d, '7')
        self.assertEqual(c['status'], qu.REQUIRES, c)
        self.assertIn('boolForKey: to NSUserDefaults', '\n'.join(c['evidence']))
        self.assertEqual(c['evidence'][0], 'requires: ' + qu.REQUIREMENTS['7'])
        self.assertEqual(status, 0)
        status, d = self.run_json('iTermQStore')
        self.assertEqual(self.condition(d, '7')['status'], 'FAIL')

    def test_sending_a_selector_that_mentions_arrangements_stores_nothing(self):
        status, d = self.run_json('iTermQArrSend')
        c = self.condition(d, '7')
        self.assertEqual(c['status'], 'PASS', c)
        status, d = self.run_json('iTermQArrHelper')
        c = self.condition(d, '7')
        self.assertEqual(c['status'], 'FAIL', 'defining such a selector still fails')
        self.assertIn('defines -qdrawArrangementThumb (an arrangement)', c['evidence'])

    def test_a_site_the_registry_calls_not_reflective_is_not_evidence(self):
        status, d = self.run_json('iTermQNotRefl')
        c = self.condition(d, '3d')
        self.assertEqual(c['status'], 'PASS', c)

    def test_a_stack_trace_and_a_main_thread_check_are_not_thread_use(self):
        status, d = self.run_json('iTermQStack')
        c = self.condition(d, '5b')
        self.assertEqual(c['status'], 'PASS', c)

    def test_dispatch_once_is_a_requirement(self):
        status, d = self.run_json('iTermQOnce')
        c = self.condition(d, '5b')
        self.assertEqual(c['status'], qu.REQUIRES, c)
        self.assertEqual(c['evidence'][0], 'requires: dispatch_once becomes a static let')
        self.assertIn('dispatch_once', '\n'.join(c['evidence'][1:]))

    def test_a_send_inside_a_log_macro_in_dealloc_is_not_work(self):
        status, d = self.run_json('iTermQDeallocLog')
        c = self.condition(d, '4c')
        self.assertEqual(c['status'], 'PASS', c)

    def test_an_objective_c_subclass_fails_the_light_path(self):
        status, d = self.run_json('iTermQParent')
        c = self.condition(d, '8')
        self.assertEqual(c['status'], 'FAIL', c)
        self.assertIn('declares the Objective-C subclass iTermQChild', '\n'.join(c['evidence']))
        self.assertEqual((d['path'], status), ('full', 1))

    def test_another_class_of_the_file_named_in_a_xib_is_a_requirement_of_the_unit(self):
        status, d = self.run_json('iTermQPairX')
        c = self.condition(d, '3a')
        self.assertEqual(c['status'], qu.REQUIRES, c)
        self.assertIn('iTermQPairY: sources/QPairY.xib', '\n'.join(c['evidence']))

    def test_ten_users_pass_and_eleven_fail(self):
        for name, count, expected in (('iTermQTyped', 4, 'PASS'), ('iTermQTen', 10, 'PASS'),
                                      ('iTermQEleven', 11, 'FAIL')):
            status, d = self.run_json(name)
            c = self.condition(d, '2')
            self.assertEqual(c['status'], expected, (name, c))
            self.assertIn('%d files' % count, '\n'.join(c['evidence']), name)

    def test_a_requirement_is_kept_when_the_same_condition_is_also_read(self):
        for name, cid in (('iTermQKeyRead', '7'), ('iTermQTimerOnce', '5b')):
            status, d = self.run_json(name)
            c = self.condition(d, cid)
            self.assertEqual(c['status'], 'MANUAL', (name, c))
            self.assertEqual(c['evidence'][0], 'requires: ' + qu.REQUIREMENTS[cid], name)
            self.assertIn(cid, d['requires'], name)
            status, text = self.run_text(name)
            self.assertRegex(text, r'REQUIRES: (?:[^.]*, )?%s[,.]' % cid)
        status, d = self.run_json('--list')
        row = next(r for r in d['classes'] if r['class'] == 'iTermQKeyRead')
        self.assertIn('7', row['manual'])
        self.assertIn('7', row['requires'])

    def test_the_users_of_every_class_of_the_file_are_counted_together(self):
        status, d = self.run_json('iTermQPairU')
        c = self.condition(d, '2')
        self.assertEqual(c['status'], 'FAIL', c)
        self.assertIn('12 files outside the unit use one of its classes', '\n'.join(c['evidence']))

    def test_fopen_is_read_and_fprintf_to_a_file_writes(self):
        status, d = self.run_json('iTermQFileOpen')
        c = self.condition(d, '7')
        self.assertEqual(c['status'], 'MANUAL', c)
        text = '\n'.join(c['evidence'])
        self.assertIn('fopen', text)
        self.assertNotIn('fprintf', text, 'fprintf to stderr is logging')
        status, d = self.run_json('iTermQFileWrite')
        c = self.condition(d, '7')
        self.assertEqual(c['status'], 'FAIL', c)
        self.assertIn('fprintf', '\n'.join(c['evidence']))

    def test_archiving_by_another_container_in_the_units_files_fails_condition_8(self):
        status, d = self.run_json('iTermQArchHost')
        c = self.condition(d, '8')
        self.assertEqual(c['status'], 'FAIL', c)
        text = '\n'.join(c['evidence'])
        self.assertIn('NSObject(QArchHost) adopts NSCoding (archived)', text)
        self.assertTrue(any(e.startswith('defines ') and 'NSObject(QArchHost) initWithCoder:' in e and
                            e.endswith('(archived)') for e in c['evidence']), c)

    def test_another_classs_category_file_is_judged(self):
        status, d = self.run_json('iTermQPairL')
        c = self.condition(d, '5a')
        self.assertEqual(c['status'], 'FAIL', c)
        self.assertIn('iTermQPairM: sources/iTermQPairM+Lock.m', '\n'.join(c['evidence']))

    def test_a_class_of_the_unit_whose_checks_cannot_run_is_named_and_manual(self):
        real = qu.Checker.__init__

        def init(ch, facts, cls, *args, **kwargs):
            if kwargs.get('other_class') and cls == 'iTermQPairY':
                raise qu.QualifyError('a failure made by the test')
            real(ch, facts, cls, *args, **kwargs)
        with mock.patch.object(qu.Checker, '__init__', init):
            status, d = self.run_json('iTermQPairX')
        c = self.condition(d, '4a')
        self.assertEqual(c['status'], 'MANUAL', c)
        self.assertIn('iTermQPairY: not judged, because its checks could not run (a failure made by the test)',
                      '\n'.join(c['evidence']))

    def test_list_judges_arc_ownership_by_its_text_prefilter(self):
        # --list runs no Clang for an ARC unit whose text names no Core
        # Foundation ownership; one that does is judged from the AST, and
        # iTermQCFCreate returns a created CGColorRef.
        status, d = self.run_json('--list')
        names = [c['class'] for c in d['classes']]
        self.assertIn('iTermQBorrowedCtx', names)
        self.assertNotIn('iTermQCFCreate', names)

    def test_thread_checks_that_are_not_concurrency_leave_the_trivial_path_open(self):
        # T3 reads 5b: a stack trace and a main-thread check are not thread
        # use on either path.
        status, d = self.run_json('iTermQStack')
        self.assertEqual(d['path'], 'trivial', [c for c in d['trivial_conditions'] if c['status'] != 'PASS'])

    def test_each_requirement_is_printed_and_listed_and_fails_nothing(self):
        for cid, name in self.REQUIRES_ALONE:
            status, d = self.run_json(name)
            c = self.condition(d, cid)
            self.assertEqual(c['status'], qu.REQUIRES, (name, c))
            self.assertEqual(c['evidence'][0], 'requires: ' + qu.REQUIREMENTS[cid], name)
            self.assertEqual(d['requires'], [cid], name)
            self.assertNotIn('FAIL', [x['status'] for x in d['conditions']], (name, d['conditions']))
            self.assertEqual(status, 0, name)
            status, text = self.run_text(name)
            self.assertRegex(text, r'(?m)^REQUIRES %s ' % cid)
            self.assertIn('; REQUIRES: %s. Exit 0.' % cid, text)
        status, text = self.run_text('iTermQDealloc')
        self.assertIn('\nPath: light (not trivial: T7); requires: 4c.\n', text)
        # A trivial unit's requirements are listed on its path line too.
        status, text = self.run_text('iTermQXib')
        self.assertIn('\nPath: trivial; requires: 3a.\n', text)

    def test_sent_to_from_per_frame_code_is_manual(self):
        status, d = self.run_json('iTermQPerFrame')
        c = self.condition(d, '6')
        self.assertEqual(c['status'], 'MANUAL', c)
        self.assertIn('sources/PTYTextViewQ.m', '\n'.join(c['evidence']))
        status, d = self.run_json('iTermQLeaf')
        self.assertIn('PTYTextView', '\n'.join(self.condition(d, '6')['evidence']))

    def test_used_by_a_class_that_per_frame_code_uses_is_manual(self):
        status, d = self.run_json('iTermQDeep')
        c = self.condition(d, '6')
        self.assertEqual(c['status'], 'MANUAL', c)
        text = '\n'.join(c['evidence'])
        self.assertIn('iTermQMid', text)
        self.assertIn('sources/PTYTextViewQ2.m', text)

    def test_a_timer_is_manual(self):
        status, d = self.run_json('iTermQTimer')
        c = self.condition(d, '5b')
        self.assertEqual(c['status'], 'MANUAL', c)
        self.assertIn('schedules work: timer', '\n'.join(c['evidence']))

    def test_objective_c_plus_plus(self):
        status, d = self.run_json('iTermQCxx')
        self.assertEqual(self.statuses(d)['4a'], 'FAIL')

    def test_a_dealloc_that_only_releases_passes(self):
        status, d = self.run_json('iTermQRel')
        self.assertEqual(self.statuses(d)['4c'], 'PASS', self.condition(d, '4c'))

    # --- Condition 9: the move to ARC.

    def test_plain_retain_and_release_without_arc_is_light_with_a_requirement(self):
        status, d = self.run_json('iTermQRel')
        c = self.condition(d, '9')
        self.assertEqual(c['status'], qu.REQUIRES, c)
        self.assertEqual(c['evidence'][0], 'requires: ' + qu.REQUIREMENTS['9'])
        text = '\n'.join(c['evidence'])
        self.assertIn('plain: sources/Rel.m: line 5 sends retain', text)
        self.assertIn('object _held is retained (assigned-owned, release)', text)
        self.assertEqual((d['path'], d['requires'], status), ('light', ['9'], 0))
        status, text = self.run_text('iTermQRel')
        self.assertIn('\nPath: light (not trivial: T2, T4, T7); requires: 9.\n', text)

    def test_the_trivial_path_still_fails_what_arc_changes(self):
        # 9's requirement is not read by any trivial condition: T4 judges
        # the AST itself, and a unit that needs the move is not trivial.
        for name in ('iTermQRel', 'iTermQRetain', 'iTermQMaker', 'iTermQBlock'):
            status, d = self.run_json(name)
            self.assertEqual(self.condition(d, '9')['status'], qu.REQUIRES, (name, self.condition(d, '9')))
            self.assertEqual(self.trivial_statuses(d)['T4'], 'FAIL', name)
            self.assertNotIn('9', ' '.join(c['how'] for c in d['trivial_conditions']), name)
            self.assertEqual(d['path'], 'light', name)

    def test_a_unit_without_arc_and_without_object_state_passes_9(self):
        status, d = self.run_json('iTermQScript')
        c = self.condition(d, '9')
        self.assertEqual(c['status'], 'PASS', c)
        self.assertIn('no object instance variable, so there is no ownership to state', c['evidence'])

    def test_an_unretained_synthesized_property_fails_9(self):
        status, d = self.run_json('iTermQAssignProp')
        c = self.condition(d, '9')
        self.assertEqual(c['status'], 'FAIL', c)
        self.assertIn('@property qassignDelegate (nonatomic,assign) is synthesized with a setter that does not '
                      'retain _qassignDelegate', '\n'.join(c['evidence']))
        self.assertEqual(d['path'], 'full')

    # Each signal of iTermQManualMix, with the text its evidence line holds.
    MIX_SIGNALS = [
        ('Core Foundation, by the AST', 'Core Foundation ownership: line 11 calls CFRetain'),
        ('Core Foundation, by the text', 'CFRelease (text): Core Foundation ownership'),
        ('a manual pool', 'NSAutoreleasePool (text): a manual autorelease pool'),
        ('drain', 'line 9 sends drain'),
        ('a retain count', 'retainCount (text): reads a retain count'),
        ('__unsafe_unretained', 'sources/QManualMix.h:7: __unsafe_unretained (text): an unretained reference'),
        ('an assign property', '@property qmixDelegate (nonatomic,assign) is synthesized with a setter that does not '
                               'retain _qmixDelegate'),
        ('written without a retain', 'object _peer is written without a retain and never released, while the '
                                     'class retains another instance variable'),
        ('an associated object', 'calls objc_setAssociatedObject (an associated object)'),
        ('Block_copy', '(text): a block kept with Block_copy or Block_release'),
        ('dealloc to another object', '[x dealloc] (text): sends dealloc to an object other than super'),
        ('an override of release', '-[iTermQManualMix release] overrides reference counting'),
        ('work in -dealloc', '-[iTermQManualMix dealloc] sends removeObserver:: work in -dealloc beyond releasing'),
    ]

    def test_each_signal_beyond_plain_retain_and_release_fails_9(self):
        status, d = self.run_json('iTermQManualMix')
        c = self.condition(d, '9')
        self.assertEqual(c['status'], 'FAIL', c)
        text = '\n'.join(c['evidence'])
        for what, line in self.MIX_SIGNALS:
            self.assertIn(line, text, what)
        self.assertNotIn('object _owned', text, 'a retained and released instance variable is plain')
        self.assertEqual(d['path'], 'full')
        self.assertNotIn('9', d['requires'], 'a FAIL names no requirement')

    # Each thing iTermQManualRead has to read.
    READ_SIGNALS = [
        ('@autoreleasepool', '@autoreleasepool (text): an autorelease pool: does an object made inside it escape?'),
        ('__block', '__block NSString * (text): a __block object variable'),
        ('[self retain]', '[self retain] (text): keeps itself alive by hand'),
        ('[self autorelease]', '[self autorelease] (text): keeps itself alive by hand'),
        ('a delegate cleared', '.delegate = nil (text): clears a delegate, data source or target by hand'),
        ('a cast', 'a cast between C and Objective-C pointers (CPointerToObjCPointerCast): who owns the object'),
        ('written without a retain', 'object _unowned is written without a retain and never released: ' +
         qu.IVAR_READING),
        ('never written', 'object _outlet is never written, retained or released by the unit\'s code (a nib outlet, '
                          'or set some other way): ' + qu.IVAR_READING),
    ]

    def test_an_unowned_instance_variable_is_read_as_owned_only_by_this_class(self):
        # The reading may settle only on this class's own ownership: an
        # instance variable found unretained sends the unit to the full path.
        self.assertIn('settles in the unit\'s favour only if this class in fact owns the object', qu.IVAR_READING)
        self.assertIn('found unretained, deliberately or because another object keeps it alive, it sends the unit to '
                      'the full path', qu.IVAR_READING)
        self.assertIn('one found unretained sends the unit to the full path', qu.REQUIREMENTS['9'])
        self.assertIn('every inner pointer kept from an autoreleased object', qu.REQUIREMENTS['9'])

    def test_reads_without_object_state_or_anything_arc_changes_pass_9(self):
        status, d = self.run_json('iTermQPoolOnly')
        c = self.condition(d, '9')
        self.assertEqual(c['status'], 'PASS', c)
        self.assertIn('noted, not a requirement: sources/QPoolOnly.m:4: @autoreleasepool (text)',
                      '\n'.join(c['evidence']))
        self.assertEqual((d['path'], d['requires']), ('trivial', []))

    def test_a_write_without_a_retain_beside_retained_ones_is_named(self):
        status, d = self.run_json('iTermQMixedWrite')
        c = self.condition(d, '9')
        self.assertEqual(c['status'], qu.REQUIRES, c)
        self.assertIn('object _held is retained (assigned-owned, release); also written without a retain at '
                      'sources/QMixedWrite.m:8 in -[iTermQMixedWrite qmixedBorrow:]', '\n'.join(c['evidence']))

    def test_object_state_alone_is_a_requirement(self):
        status, d = self.run_json('iTermQCopyOnly')
        c = self.condition(d, '9')
        self.assertEqual(c['status'], qu.REQUIRES, c)
        self.assertIn('is retained (property qcopyOnlyName (nonatomic,copy))', '\n'.join(c['evidence']))

    def test_what_may_be_more_than_plain_is_read_with_the_requirement(self):
        status, d = self.run_json('iTermQManualRead')
        c = self.condition(d, '9')
        self.assertEqual(c['status'], 'MANUAL', c)
        self.assertEqual(c['evidence'][0], 'requires: ' + qu.REQUIREMENTS['9'])
        text = '\n'.join(c['evidence'])
        for what, line in self.READ_SIGNALS:
            self.assertIn(line, text, what)
        self.assertIn('9', d['requires'])
        self.assertEqual(d['path'], 'light')

    def test_not_an_objective_c_class(self):
        err = io.StringIO()
        out = io.StringIO()
        with mock.patch('sys.stderr', err):
            status = qu.main(self.args() + ['iTermPanel'], out=out)
        self.assertEqual(status, 2)
        self.assertIn('no Objective-C @implementation', err.getvalue())

    def test_list_prints_the_classes_with_no_failure_sorted_by_size(self):
        status, d = self.run_json('--list')
        names = [c['class'] for c in d['classes']]
        for good in ('iTermQLeaf', 'iTermQShy', 'iTermQShared', 'iTermQSel', 'iTermQDeallocLog', 'iTermQRel'):
            self.assertIn(good, names)
        for bad in ('iTermQBusy', 'iTermQHot', 'iTermWidget', 'iTermQCxx', 'iTermQAssignProp', 'iTermQManualMix'):
            self.assertNotIn(bad, names)
        rel = next(c for c in d['classes'] if c['class'] == 'iTermQRel')
        self.assertEqual(rel['requires'], ['9'])
        read = next(c for c in d['classes'] if c['class'] == 'iTermQManualRead')
        self.assertEqual((read['manual'], read['requires']), (['9'], ['9']))
        lines = [c['lines'] for c in d['classes']]
        self.assertEqual(lines, sorted(lines))
        shy = next(c for c in d['classes'] if c['class'] == 'iTermQShy')
        self.assertEqual(shy['manual'], [])
        self.assertEqual(shy['users'], 1)  # counted by the labelled text search
        leaf = next(c for c in d['classes'] if c['class'] == 'iTermQLeaf')
        self.assertEqual(leaf['users'], 1)
        self.assertEqual(d['qualifying'], len(names))
        self.assertGreater(d['considered'], len(names))

    # --- The trivial path.

    def trivial_statuses(self, d):
        return dict((c['id'], c['status']) for c in d['trivial_conditions'])

    def trivial_condition(self, d, tid):
        return next(c for c in d['trivial_conditions'] if c['id'] == tid)

    def test_every_trivial_condition_is_reported(self):
        status, d = self.run_json('iTermQScript')
        self.assertEqual([c['id'] for c in d['trivial_conditions']], list(qu.TRIVIAL_CONDITIONS))
        for c in d['trivial_conditions']:
            self.assertIn(c['status'], ('PASS', 'FAIL', 'MANUAL'))
            self.assertTrue(c['evidence'] and c['how'], c['id'])

    def test_named_in_the_sdef_but_trivial(self):
        status, d = self.run_json('iTermQScript')
        self.assertEqual(self.statuses(d)['3b'], qu.REQUIRES)
        self.assertEqual(set(self.trivial_statuses(d).values()), {'PASS'}, d['trivial_conditions'])
        self.assertEqual(d['path'], 'trivial')
        self.assertEqual(d['body_lines'], 3)
        self.assertEqual(status, 0, 'the exit status answers the light conditions, and a requirement fails none')
        status, text = self.run_text('iTermQScript')
        self.assertIn('\nPath: trivial; requires: 3b.\n', text)
        self.assertRegex(text, r'(?m)^PASS +T1 ')

    def test_reflective_names_do_not_stop_the_trivial_path(self):
        for cls_name, cid, expected in (('iTermQXib', '3a', qu.REQUIRES), ('iTermQPlist', '3b', qu.REQUIRES),
                                        ('iTermQSel', '3f', qu.REQUIRES), ('iTermQReflect', '3d', qu.REQUIRES),
                                        ('iTermQEleven', '2', 'FAIL'), ('iTermQBig', '1', 'FAIL')):
            status, d = self.run_json(cls_name)
            self.assertEqual(self.statuses(d)[cid], expected, cls_name)
            self.assertEqual(d['path'], 'trivial', (cls_name, [c for c in d['trivial_conditions']
                                                               if c['status'] != 'PASS']))

    def test_body_lines_not_file_lines(self):
        status, d = self.run_json('iTermQBig')
        self.assertGreater(d['implementation_lines'], 500)
        self.assertEqual(d['body_lines'], 3)

    def test_the_boundary_at_fifty_body_lines(self):
        status, d = self.run_json('iTermQFifty')
        self.assertEqual(d['body_lines'], 50)
        self.assertEqual(self.trivial_statuses(d)['T1'], 'PASS')
        self.assertEqual(d['path'], 'trivial')
        status, d = self.run_json('iTermQFiftyOne')
        self.assertEqual(d['body_lines'], 51)
        self.assertEqual(self.trivial_statuses(d)['T1'], 'FAIL')
        self.assertEqual(d['path'], 'light')

    # Each trivial condition, with a fixture that fails it and no other.
    TRIVIAL_ALONE = [('T1', 'iTermQFiftyOne'), ('T2', 'iTermQStatic'), ('T2', 'iTermQLeaf'), ('T2', 'iTermQIvar'),
                     ('T3', 'iTermQLock'), ('T4', 'iTermQRetain'), ('T4', 'iTermQMaker'), ('T4', 'iTermQBlock'),
                     ('T5', 'iTermQCxx'), ('T6', 'iTermQPointer'), ('T7', 'iTermQLoad'), ('T7', 'iTermQSwizzle'),
                     ('T8', 'iTermQStore'), ('T8', 'iTermQHot'), ('T8', 'iTermQCoder'), ('T8', 'iTermQParent'),
                     ('T8', 'iTermQCoreData'), ('T9', 'iTermQTwoTargets'),
                     ('T10', 'iTermQImportedDirect'), ('T10', 'iTermQImportedVia'), ('T10', 'NSString(QReservedUse)'),
                     ('T10', 'iTermQMacroHeader'), ('T10', 'iTermQFunc'), ('T10', 'iTermQCatHost'),
                     ('T10', 'iTermQInlineFunc'), ('T10', 'iTermQPlusHost')]

    def test_every_trivial_condition_fails_alone_on_its_fixture(self):
        self.assertEqual(sorted(set(t for t, _ in self.TRIVIAL_ALONE)), sorted(qu.TRIVIAL_CONDITIONS))
        for tid, cls_name in self.TRIVIAL_ALONE:
            status, d = self.run_json(cls_name)
            bad = sorted(c['id'] for c in d['trivial_conditions'] if c['status'] != 'PASS')
            self.assertEqual(bad, [tid], (cls_name, [c for c in d['trivial_conditions'] if c['status'] != 'PASS']))
            self.assertEqual(self.trivial_statuses(d)[tid], 'FAIL', cls_name)
            self.assertNotEqual(d['path'], 'trivial', cls_name)

    def test_a_manual_condition_is_never_trivial(self):
        for cls_name, tid in (('iTermQStoreClient', 'T8'), ('iTermQPerFrame', 'T8'), ('iTermQTimer', 'T3'),
                              ('iTermQProfileKey', 'T8')):
            status, d = self.run_json(cls_name)
            self.assertEqual(self.trivial_statuses(d)[tid], 'MANUAL', (cls_name, self.trivial_condition(d, tid)))
            self.assertNotEqual(d['path'], 'trivial', cls_name)

    # --- T9: the targets that compile the unit and their bridging headers.

    def test_one_target_with_a_bridging_header_passes_t9(self):
        status, d = self.run_json('iTermQScript')
        c = self.trivial_condition(d, 'T9')
        self.assertEqual(c['status'], 'PASS', c)
        text = '\n'.join(c['evidence'])
        self.assertIn('App', text)
        self.assertIn(FIXTURE_BRIDGING_HEADER, text)
        self.assertEqual(d['path'], 'trivial')

    def test_two_targets_fail_t9_and_name_both(self):
        status, d = self.run_json('iTermQTwoTargets')
        c = self.trivial_condition(d, 'T9')
        self.assertEqual(c['status'], 'FAIL', c)
        text = '\n'.join(c['evidence'])
        self.assertIn('App', text)
        self.assertIn('pidinfo', text)
        self.assertIn('pidinfo has no Swift bridging header', text)
        self.assertNotEqual(d['path'], 'trivial')
        status, text = self.run_text('iTermQTwoTargets')
        self.assertRegex(text, r'(?m)^FAIL +T9 ')
        self.assertIn('(not trivial: T9)', text)

    def test_one_target_without_a_bridging_header_fails_t9(self):
        out = io.StringIO()
        qu.main(self.args(self.no_bridging_project) + ['--json', 'iTermQScript'], out=out)
        d = json.loads(out.getvalue())
        c = self.trivial_condition(d, 'T9')
        self.assertEqual(c['status'], 'FAIL', c)
        self.assertIn('App has no Swift bridging header', '\n'.join(c['evidence']))
        self.assertNotEqual(d['path'], 'trivial')

    def test_a_missing_project_file_makes_t9_manual(self):
        out = io.StringIO()
        qu.main(self.args(os.path.join(self.root, 'Absent.xcodeproj', 'project.pbxproj')) +
                ['--json', 'iTermQScript'], out=out)
        d = json.loads(out.getvalue())
        c = self.trivial_condition(d, 'T9')
        self.assertEqual(c['status'], 'MANUAL', c)
        self.assertNotEqual(d['path'], 'trivial')

    # --- T10: files under a reserved prefix that read the unit's header.

    def test_no_reserved_importer_passes_t10(self):
        status, d = self.run_json('iTermQLeaf')
        self.assertEqual(self.trivial_condition(d, 'T10')['status'], 'PASS', self.trivial_condition(d, 'T10'))

    def test_a_reserved_file_importing_the_header_fails_t10(self):
        status, d = self.run_json('iTermQImportedDirect')
        c = self.trivial_condition(d, 'T10')
        self.assertEqual(c['status'], 'FAIL', c)
        self.assertIn('sources/Settings/QDirectImporter.m', '\n'.join(c['evidence']))
        self.assertIn('sources/QImportedDirect.h', '\n'.join(c['evidence']))
        self.assertNotEqual(d['path'], 'trivial')

    def test_a_reserved_file_reading_the_header_through_another_header_fails_t10(self):
        status, d = self.run_json('iTermQImportedVia')
        c = self.trivial_condition(d, 'T10')
        self.assertEqual(c['status'], 'FAIL', c)
        text = '\n'.join(c['evidence'])
        self.assertIn('sources/Settings/QViaImporter.m', text)
        self.assertNotIn('sources/Settings/QDirectImporter.m', text)
        status, text = self.run_text('iTermQImportedVia')
        self.assertIn('(not trivial: T10)', text)

    def test_a_reserved_file_reading_the_header_without_using_it_passes_t10(self):
        status, d = self.run_json('iTermQReadOnly')
        c = self.trivial_condition(d, 'T10')
        self.assertEqual(c['status'], 'PASS', c)
        text = '\n'.join(c['evidence'])
        self.assertIn('1 compiled file under a reserved prefix reads sources/QReadOnly.h but uses nothing', text)
        self.assertIn('sources/Settings/QReadOnlyImporter.m', text)
        self.assertEqual(d['path'], 'trivial')

    def test_a_reserved_file_calling_a_category_method_through_another_header_fails_t10(self):
        status, d = self.run_json('NSString(QReservedUse)')
        c = self.trivial_condition(d, 'T10')
        self.assertEqual(c['status'], 'FAIL', c)
        self.assertIn('sources/Settings/QCategoryUser.m', '\n'.join(c['evidence']))
        self.assertIn('sends qreservedUseTrimmed', '\n'.join(c['evidence']))
        self.assertEqual(d['path'], 'full', 'a category that is not trivial takes the full path')

    def test_a_reserved_file_expanding_a_macro_of_the_header_fails_t10(self):
        status, d = self.run_json('iTermQMacroHeader')
        c = self.trivial_condition(d, 'T10')
        self.assertEqual(c['status'], 'FAIL', c)
        self.assertIn('sources/Settings/QMacroUser.m:3 expands the macro QMACRO_HEADER_VALUE', '\n'.join(c['evidence']))

    def test_a_reserved_file_calling_a_c_function_of_the_header_fails_t10(self):
        status, d = self.run_json('iTermQFunc')
        c = self.trivial_condition(d, 'T10')
        self.assertEqual(c['status'], 'FAIL', c)
        self.assertIn('sources/Settings/QFuncUser.m:3 names the C function QFuncValue (text search)',
                      '\n'.join(c['evidence']))

    def test_a_reserved_file_calling_an_inline_c_function_of_the_header_fails_t10(self):
        status, d = self.run_json('iTermQInlineFunc')
        c = self.trivial_condition(d, 'T10')
        self.assertEqual(c['status'], 'FAIL', c)
        self.assertIn('sources/Settings/QInlineUser.m: its unit calls the C function QInlineValue (in QInlineUserUse)',
                      '\n'.join(c['evidence']))

    def test_a_call_inside_the_headers_own_inline_function_is_not_a_use(self):
        status, d = self.run_json('iTermQInlinePair')
        c = self.trivial_condition(d, 'T10')
        self.assertEqual(c['status'], 'PASS', c)
        self.assertIn('1 compiled file under a reserved prefix reads sources/QInlinePair.h but uses nothing',
                      '\n'.join(c['evidence']))

    def test_a_c_function_of_a_class_units_category_header_is_looked_for(self):
        status, d = self.run_json('iTermQPlusHost')
        c = self.trivial_condition(d, 'T10')
        self.assertEqual(c['status'], 'FAIL', c)
        self.assertIn('sources/Settings/QPlusUser.m:3 names the C function QPlusExtraValue (text search)',
                      '\n'.join(c['evidence']))

    def test_a_reserved_file_using_a_category_declared_in_a_class_units_header_fails_t10(self):
        status, d = self.run_json('iTermQCatHost')
        c = self.trivial_condition(d, 'T10')
        self.assertEqual(c['status'], 'FAIL', c)
        self.assertIn('sources/Settings/QCatHostUser.m:3 sends qcatHostTick', '\n'.join(c['evidence']))

    def test_a_reserved_header_that_uses_the_class_makes_t10_manual(self):
        status, d = self.run_json('iTermQImportedByHeader')
        c = self.trivial_condition(d, 'T10')
        self.assertEqual(c['status'], 'MANUAL', c)
        self.assertIn('sources/Settings/QReservedHeader.h', '\n'.join(c['evidence']))
        self.assertNotEqual(d['path'], 'trivial')

    def test_the_trivial_evidence_names_what_stops_it(self):
        status, d = self.run_json('iTermQStatic')
        text = '\n'.join(self.trivial_condition(d, 'T2')['evidence'])
        self.assertIn('gQStaticCount', text)
        self.assertNotIn('kQStaticName', text, 'a const static is not state')
        status, d = self.run_json('iTermQRetain')
        self.assertIn('sends retain', '\n'.join(self.trivial_condition(d, 'T4')['evidence']))
        status, d = self.run_json('iTermQPointer')
        self.assertIn('a C pointer (int *)', '\n'.join(self.trivial_condition(d, 'T6')['evidence']))
        status, d = self.run_json('iTermQParent')
        self.assertIn('iTermQChild', '\n'.join(self.trivial_condition(d, 'T8')['evidence']))

    def test_arc_makes_a_block_harmless(self):
        status, d = self.run_json('iTermQBlockArc')
        self.assertEqual(self.trivial_statuses(d)['T4'], 'PASS', self.trivial_condition(d, 'T4'))
        self.assertIn('compiled with ARC', '\n'.join(self.trivial_condition(d, 'T4')['evidence']))
        self.assertEqual(d['path'], 'trivial')

    def test_without_arc_nothing_ownership_related_folds_the_arc_step(self):
        status, d = self.run_json('iTermQScript')
        self.assertIn('the port is the move to ARC', '\n'.join(self.trivial_condition(d, 'T4')['evidence']))

    def test_an_error_out_parameter_is_not_an_unsafe_pointer(self):
        status, d = self.run_json('iTermQErrorOut')
        self.assertEqual(self.trivial_statuses(d)['T6'], 'PASS', self.trivial_condition(d, 'T6'))
        self.assertEqual(d['path'], 'trivial')

    def test_the_scripting_category_shape_is_trivial(self):
        status, d = self.run_json('iTermQApp(Scripting)')
        self.assertEqual(d['unit_files'], ['sources/QAppScripting.h', 'sources/QAppScripting.m'])
        self.assertEqual(d['path'], 'trivial', [c for c in d['trivial_conditions'] if c['status'] != 'PASS'])
        self.assertEqual(d['body_lines'], 6)
        self.assertEqual(d['conditions'], [], 'the light conditions are not evaluated for a category')
        self.assertEqual(status, 0)
        status, text = self.run_text('iTermQApp(Scripting)')
        self.assertIn('not evaluated for a category unit', text)

    def test_a_category_that_is_not_trivial_takes_the_full_path(self):
        status, d = self.run_json('iTermQApp(Blocks)')
        self.assertEqual(self.trivial_statuses(d)['T4'], 'FAIL')
        self.assertEqual(d['path'], 'full')
        self.assertEqual(status, 1)

    def test_a_category_of_a_core_data_entity_is_not_trivial(self):
        status, d = self.run_json('iTermThingMO(QAdditions)')
        c = self.trivial_condition(d, 'T8')
        self.assertEqual(c['status'], 'FAIL', c)
        self.assertIn('Core Data entity', '\n'.join(c['evidence']))
        self.assertEqual(d['path'], 'full')

    def test_an_associated_object_through_a_macro_is_seen(self):
        status, d = self.run_json('iTermQAssocMacro')
        c = self.trivial_condition(d, 'T7')
        self.assertEqual(c['status'], 'FAIL', c)
        self.assertIn('objc_setAssociatedObject', '\n'.join(c['evidence']))
        self.assertNotEqual(d['path'], 'trivial')

    def test_core_foundation_ownership_is_not_trivial_even_with_arc(self):
        for cls_name, what in (('iTermQCFRelease', 'CGColorRelease'), ('iTermQCFCreate', 'CGColorCreateGenericRGB'),
                               ('iTermQBridgeTransfer', '__bridge_transfer'), ('iTermQRetainedNew', 'retained')):
            status, d = self.run_json(cls_name)
            c = self.trivial_condition(d, 'T4')
            self.assertEqual(c['status'], 'FAIL', (cls_name, c))
            self.assertIn(what, '\n'.join(c['evidence']), cls_name)
            self.assertNotEqual(d['path'], 'trivial', cls_name)

    def test_a_borrowed_core_graphics_value_passing_through_is_trivial(self):
        status, d = self.run_json('iTermQBorrowedCtx')
        self.assertEqual(d['path'], 'trivial', [c for c in d['trivial_conditions'] if c['status'] != 'PASS'])

    def test_every_class_of_the_file_counts(self):
        status, d = self.run_json('iTermQPairA')
        st = self.trivial_statuses(d)
        self.assertEqual(st['T2'], 'FAIL', self.trivial_condition(d, 'T2'))
        self.assertIn('qpairBCount', '\n'.join(self.trivial_condition(d, 'T2')['evidence']))
        self.assertEqual(st['T7'], 'FAIL', self.trivial_condition(d, 'T7'))
        self.assertNotEqual(d['path'], 'trivial')

    def test_classify(self):
        status, d = self.run_json('--classify')
        self.assertEqual(status, 0)
        by = dict((u['unit'], u) for u in d['classified'])
        for name in ('iTermQScript', 'iTermQXib', 'iTermQFifty', 'iTermQErrorOut', 'NSString(QExtra)',
                     'iTermQApp(Scripting)'):
            self.assertEqual(by[name]['path'], 'trivial', by[name])
        # iTermQRel and iTermQManualRead manage their own memory, the first
        # plainly and the second with things to read: the port is the move to
        # ARC (light condition 9). iTermQAssignProp and iTermQManualMix do
        # more than plain retain and release: full.
        for name in ('iTermQFiftyOne', 'iTermQDeallocLog', 'iTermQRel', 'iTermQManualRead'):
            self.assertEqual(by[name]['path'], 'light', by[name])
        for name in ('iTermQBusy', 'iTermQApp(Blocks)', 'iTermQCxx', 'iTermQAssignProp', 'iTermQManualMix'):
            self.assertEqual(by[name]['path'], 'full', by[name])
        self.assertEqual(by['iTermQFiftyOne']['not_trivial_because'], ['T1'])
        for name, tid in (('iTermQTwoTargets', 'T9'), ('iTermQImportedDirect', 'T10'), ('iTermQImportedVia', 'T10')):
            self.assertEqual((by[name]['path'], by[name]['not_trivial_because']), ('light', [tid]), by[name])
        self.assertEqual(by['iTermQReadOnly']['path'], 'trivial', by['iTermQReadOnly'])
        self.assertEqual((by['NSString(QReservedUse)']['path'], by['NSString(QReservedUse)']['not_trivial_because']),
                         ('full', ['T10']))
        self.assertEqual(sum(d['counts'].values()), d['units'])
        self.assertEqual(by['iTermQApp(Extra)']['part_of'], 'iTermQApp')
        self.assertEqual(by['iTermQApp(Extra)']['path'], 'trivial')
        self.assertIsNone(by['iTermQApp']['part_of'])
        self.assertEqual(sum(d['split_counts'].values()),
                         sum(1 for u in d['classified'] if u['part_of']))
        self.assertEqual(d['units'], sum(1 for u in d['classified'] if not u['part_of']))
        pair = [u for u in d['classified'] if 'iTermQPairA' in u['classes'] or 'iTermQPairB' in u['classes']]
        self.assertEqual(len(pair), 1, 'one unit per implementation file')
        self.assertEqual(pair[0]['classes'], ['iTermQPairA', 'iTermQPairB'])
        trivial = [u['body_lines'] for u in d['classified'] if u['path'] == 'trivial']
        self.assertEqual(trivial, sorted(trivial))
        status, text = self.run_text('--classify')
        self.assertRegex(text, r'trivial \d+, light \d+, full \d+, reserved \d+')
        for name in ('iTermQReserved', 'iTermQOutside', 'iTermQOutside(Pane)'):
            self.assertEqual((by[name]['path'], by[name]['reserved']), ('reserved', 'sources/Settings/'), by[name])
        self.assertEqual(by['iTermQOutside(Pane)']['part_of'], 'iTermQOutside')
        self.assertEqual(by['iTermQSettingsExtra']['path'], 'trivial', by['iTermQSettingsExtra'])
        self.assertIsNone(by['iTermQSettingsExtra']['reserved'])
        self.assertEqual(d['counts']['reserved'], sum(1 for u in d['classified']
                                                      if u['path'] == 'reserved' and not u['part_of']))
        self.assertEqual(d['split_counts']['reserved'], sum(1 for u in d['classified']
                                                            if u['path'] == 'reserved' and u['part_of']))
        self.assertIn('iTermQPairRB(Pane)', [u['unit'] for u in d['classified'] if u['path'] == 'reserved'])
        pair = next(u for u in d['classified'] if 'iTermQPairRA' in u['classes'])
        self.assertEqual(pair['classes'], ['iTermQPairRA', 'iTermQPairRB'])
        self.assertEqual((pair['path'], pair['reserved']), ('reserved', 'sources/Settings/'), pair)
        self.assertEqual(d['reserved_unmatched'], ['sources/settings/'])
        self.assertIn('WARN: the reserved prefix sources/settings/', text)

    def test_list_puts_the_reserved_classes_apart(self):
        status, d = self.run_json('--list')
        listed = [c['class'] for c in d['classes']]
        self.assertNotIn('iTermQReserved', listed)
        self.assertIn('iTermQSettingsExtra', listed)
        reserved = dict((c['class'], c['reserved']) for c in d['reserved_classes'])
        self.assertEqual(reserved.get('iTermQReserved'), 'sources/Settings/')
        self.assertEqual(d['reserved'], len(d['reserved_classes']))

    def test_list_agrees_with_the_single_class_answer(self):
        status, d = self.run_json('--list')
        for c in d['classes']:
            s, one = self.run_json(c['class'])
            self.assertEqual(s, 0, c['class'])
            manual = sorted(x['id'] for x in one['conditions'] if x['status'] == 'MANUAL' and x['id'] != '5c')
            self.assertEqual(manual, c['manual'], c['class'])
            self.assertEqual(sorted(one['requires']), c['requires'], c['class'])


class StaleUnitTest(unittest.TestCase):
    """A unit whose file changed after the extraction: its database rows may
    be wrong, so a condition decided from them is MANUAL, never PASS."""

    @classmethod
    def setUpClass(cls):
        cls.root, cls.paths = build_fixture()
        for rel in ('sources/Leaf.m', 'ModernTests/iTermQLeafTests.m', 'sources/LeafUser.m',
                    'sources/Settings/QStaleImportOnly.m'):
            with open(os.path.join(cls.root, rel), 'a') as f:
                f.write('// changed after the extraction\n')
        with open(os.path.join(cls.root, 'sources/Settings/QStaleNamer.m'), 'a') as f:
            f.write('int QStaleNamerLater(id x) {\n    return [x qstaleNoImportValue];\n}\n')
        with open(os.path.join(cls.root, 'sources/Settings/QStaleUser.m'), 'a') as f:
            # A send to an object of unknown class: no class name for the
            # text search, so only the stale-file branch can see it.
            f.write('int QStaleUserLater(id x) {\n    return [x qstaleUseValue];\n}\n')

    def t10(self, unit):
        p = self.paths
        out = io.StringIO()
        qu.main(['--root', self.root, '--db', p.db, '--cdb', p.cdb, '--fragments', p.fragments, '--swift-work',
                 p.swift_work, '--swift-reader', p.swift_reader, '--extractor', p.extractor, '--json', unit], out=out)
        return next(c for c in json.loads(out.getvalue())['trivial_conditions'] if c['id'] == 'T10')

    def test_a_stale_reserved_file_that_now_uses_the_header_makes_t10_manual(self):
        c = self.t10('iTermQStaleUse')
        self.assertEqual(c['status'], 'MANUAL', c)
        self.assertIn('sources/Settings/QStaleUser.m, under sources/Settings/, imports the header and names '
                      'qstaleUseValue', '\n'.join(c['evidence']))

    def test_a_stale_reserved_file_that_names_the_unit_without_importing_its_header_passes_t10(self):
        c = self.t10('iTermQStaleNoImport')
        self.assertEqual(c['status'], 'PASS', c)

    def test_a_stale_reserved_file_that_only_imports_the_header_passes_t10(self):
        c = self.t10('iTermQStaleImport')
        self.assertEqual(c['status'], 'PASS', c)

    def test_database_conditions_are_manual_with_the_reason(self):
        p = self.paths
        out = io.StringIO()
        status = qu.main(['--root', self.root, '--db', p.db, '--cdb', p.cdb, '--fragments', p.fragments,
                          '--swift-work', p.swift_work, '--swift-reader', p.swift_reader, '--extractor', p.extractor,
                          '--json', 'iTermQLeaf'], out=out)
        d = json.loads(out.getvalue())
        c = dict((x['id'], x) for x in d['conditions'])
        for cid in ('3c', '3e', '4b', '4c', '4d', '5a', '7'):
            self.assertEqual(c[cid]['status'], 'MANUAL', c[cid])
            self.assertTrue(any('sources/Leaf.m: stale' in e for e in c[cid]['evidence']), c[cid])
        self.assertEqual(c['1']['status'], 'PASS')
        # A stale file that mentions its selectors and properties may hold
        # references the database does not show.
        for cid in ('3e', '3f'):
            self.assertEqual(c[cid]['status'], 'MANUAL', c[cid])
            self.assertTrue(any('sources/LeafUser.m' in e for e in c[cid]['evidence']), c[cid])
            # A stale file of a test target is not an app caller (the census
            # counts tests apart).
            self.assertFalse(any('iTermQLeafTests.m' in e for e in c[cid]['evidence']), c[cid])
        # The unit's own test, stale too, is still not a user.
        # LeafUser.m is stale but still counted, by the database and the text
        # search of its present contents.
        self.assertEqual(c['2']['status'], 'PASS', c['2'])
        self.assertFalse(any('iTermQLeafTests.m names it' in e for e in c['2']['evidence']), c['2'])
        self.assertEqual(status, 0)


class IncompletenessTest(unittest.TestCase):
    """The incomplete lines are given whole (database_incomplete, as before)
    and split into the database's own rows, which a database refresh makes
    current, and the registry and resource files, which it cannot."""

    def test_the_database_lines_are_kept_apart_from_the_registry_and_resource_lines(self):
        class Resources:
            problems = [('sources/X.xib', 'cannot be read')]

        class Census:
            resources = Resources()

            def objc_incomplete(self):
                return ['INCOMPLETE: 3 of 10 units are not current']

            def swift_incomplete(self):
                return ['INCOMPLETE: 1 of 11 Swift modules are not current']

            def registry_incomplete(self):
                return ['INCOMPLETE: 2 dynamic reflective call sites are not in the registry']

        d = qu.incompleteness(Census())
        rows = ['INCOMPLETE: 3 of 10 units are not current', 'INCOMPLETE: 1 of 11 Swift modules are not current']
        other = ['INCOMPLETE: 2 dynamic reflective call sites are not in the registry',
                 'INCOMPLETE: sources/X.xib: cannot be read']
        self.assertEqual(list(d.keys()),
                         ['database_incomplete', 'database_rows_incomplete', 'registry_or_resources_incomplete'])
        self.assertEqual(d['database_incomplete'], rows + other)
        self.assertEqual(d['database_rows_incomplete'], rows)
        self.assertEqual(d['registry_or_resources_incomplete'], other)
        self.assertEqual(qu.database_incomplete(Census()), rows + other)


RESERVED_DOC = ('# Reserved paths\n\nSome words.\n\n'
                '| Path prefix | Date | Reason | Ends |\n|---|---|---|---|\n'
                '| `sources/Settings/` | 2026-11-27 | being reworked | when the owner says so |\n'
                '| sources/Other | 2026-11-27 | a second row | never |\n\nMore words after the table.\n')


class TargetsConditionTest(unittest.TestCase):
    """T9 decided from the targets that compile a file and the bridging
    headers of the project's targets, without a database."""

    BRIDGING = {'iTerm2Shared': [], 'iTerm2SharedARC': ['sources/iTerm2SharedARC-Bridging-Header.h'],
                'pidinfo': []}

    def test_one_target_with_a_bridging_header_passes(self):
        status, ev = qu.targets_condition({'iTerm2SharedARC': ['code database']}, self.BRIDGING)
        self.assertEqual(status, 'PASS', ev)

    def test_the_non_arc_target_counts_as_the_arc_target_its_file_moves_to(self):
        status, ev = qu.targets_condition({'iTerm2Shared': ['project file']}, self.BRIDGING)
        self.assertEqual(status, 'PASS', ev)
        self.assertIn('iTerm2SharedARC', '\n'.join(ev))

    def test_two_targets_fail(self):
        status, ev = qu.targets_condition({'iTerm2SharedARC': ['code database'], 'pidinfo': ['project file']},
                                          self.BRIDGING)
        self.assertEqual(status, 'FAIL', ev)

    def test_the_non_arc_target_and_another_still_fail(self):
        status, ev = qu.targets_condition({'iTerm2Shared': ['project file'], 'pidinfo': ['project file']},
                                          self.BRIDGING)
        self.assertEqual(status, 'FAIL', ev)

    def test_a_target_without_a_bridging_header_fails(self):
        status, ev = qu.targets_condition({'pidinfo': ['code database']}, self.BRIDGING)
        self.assertEqual(status, 'FAIL', ev)
        self.assertIn('pidinfo has no Swift bridging header', '\n'.join(ev))

    def test_a_target_of_another_project_is_manual(self):
        status, ev = qu.targets_condition({'SignedArchive:sign': ['code database']}, self.BRIDGING)
        self.assertEqual(status, 'MANUAL', ev)

    def test_no_target_or_no_project_is_manual(self):
        self.assertEqual(qu.targets_condition({}, self.BRIDGING)[0], 'MANUAL')
        status, ev = qu.targets_condition({'iTerm2SharedARC': ['code database']}, None,
                                          project_error='the project file cannot be read')
        self.assertEqual(status, 'MANUAL', ev)
        self.assertIn('the project file cannot be read', '\n'.join(ev))


class ReservedPathTest(unittest.TestCase):
    """docs/swift-migration/reserved.md: a unit whose implementation file is
    under a reserved path prefix takes no path at all. These tests need no
    code database: they drive the reading of the table, the prefix match,
    the path and exit status, the counts and the text forms directly."""

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix='qualify-reserved-test-')

    def tearDown(self):
        shutil.rmtree(self.dir, ignore_errors=True)

    def write(self, text, name='reserved.md'):
        path = os.path.join(self.dir, name)
        with open(path, 'w') as f:
            f.write(text)
        return path

    def test_the_table_gives_the_prefixes(self):
        self.assertEqual(qu.read_reserved(self.write(RESERVED_DOC)), ['sources/Settings/', 'sources/Other'])

    def test_a_table_with_no_rows_reserves_nothing(self):
        path = self.write('# Reserved\n\n| Path prefix | Date | Reason | Ends |\n|---|---|---|---|\n')
        self.assertEqual(qu.read_reserved(path), [])

    def test_a_missing_default_file_reserves_nothing(self):
        self.assertEqual(qu.read_reserved(os.path.join(self.dir, 'absent.md')), [])

    def test_a_missing_file_named_on_the_command_line_is_an_error(self):
        with self.assertRaises(qu.QualifyError):
            qu.read_reserved(os.path.join(self.dir, 'absent.md'), required=True)

    def test_a_malformed_table_is_an_error(self):
        header = '| Path prefix | Date | Reason | Ends |\n|---|---|---|---|\n'
        for bad in ('# Reserved\n\nNo table at all.\n',
                    header + '| sources/Settings/ | 2026-11-27 | too few cells |\n',
                    header + '|  | 2026-11-27 | no prefix | never |\n',
                    header + '| /sources/Settings/ | 2026-11-27 | absolute | never |\n',
                    header + '| sources/../Settings/ | 2026-11-27 | climbs out | never |\n',
                    header + '| sources/Settings/ | yesterday | not a date | never |\n',
                    '| Path prefix | Date | Reason | Ends |\n| sources/Settings/ | 2026-11-27 | no rule | never |\n'):
            with self.assertRaises(qu.QualifyError, msg=bad):
                qu.read_reserved(self.write(bad))

    def test_a_row_after_a_blank_line_in_the_table_is_an_error(self):
        path = self.write('| Path prefix | Date | Reason | Ends |\n|---|---|---|---|\n'
                          '| sources/Settings/ | 2026-11-27 | first | never |\n\n'
                          '| sources/Other/ | 2026-11-27 | dropped by the blank line | never |\n')
        with self.assertRaisesRegex(qu.QualifyError, r'reserved\.md:5:'):
            qu.read_reserved(path)

    def test_a_prefix_that_matches_no_file_is_reported(self):
        files = ['sources/Settings/Pane.m', 'sources/Leaf.m']
        self.assertEqual(qu.unmatched_prefixes(files, ['sources/Settings/', 'sources/settings/', 'sources/Gone']),
                         ['sources/settings/', 'sources/Gone'])
        self.assertEqual(qu.unmatched_prefixes(files, []), [])

    def test_the_classify_text_warns_about_a_prefix_that_matches_nothing(self):
        d = self.classify_doc()
        d['reserved_unmatched'] = ['sources/settings/']
        out = io.StringIO()
        qu.write_classify(d, out)
        self.assertIn('\nWARN: the reserved prefix sources/settings/ in docs/swift-migration/reserved.md matches no '
                      'implementation file', out.getvalue())
        out = io.StringIO()
        qu.write_classify(self.classify_doc(), out)
        self.assertNotIn('WARN', out.getvalue())

    def test_the_exit_status_is_documented(self):
        self.assertIn('%d when the unit is reserved' % qu.EXIT_RESERVED, qu.__doc__)

    def test_a_unit_under_a_reserved_prefix_is_reserved(self):
        prefixes = ['sources/Settings/']
        self.assertEqual(qu.reserved_prefix(['sources/Settings/iTermSplitViewAnimation.m'], prefixes),
                         'sources/Settings/')
        self.assertEqual(qu.reserved_prefix(['sources/Settings/Deeper/Pane.m'], prefixes), 'sources/Settings/')

    def test_a_unit_elsewhere_is_not_reserved(self):
        self.assertIsNone(qu.reserved_prefix(['sources/Leaf.m'], ['sources/Settings/']))
        self.assertIsNone(qu.reserved_prefix(['sources/Leaf.m'], []))

    def test_prefixes_match_whole_path_components(self):
        for prefix in ('sources/Settings/', 'sources/Settings'):
            self.assertIsNone(qu.reserved_prefix(['sources/SettingsExtra/Foo.m'], [prefix]), prefix)
            self.assertIsNone(qu.reserved_prefix(['sources/SettingsFoo.m'], [prefix]), prefix)
            self.assertEqual(qu.reserved_prefix(['sources/Settings/Foo.m'], [prefix]), prefix)

    def test_any_implementation_file_of_the_unit_reserves_it(self):
        # A class unit includes its CLASS+Something category files.
        self.assertEqual(qu.reserved_prefix(['sources/Foo.m', 'sources/Settings/Foo+Pane.m'], ['sources/Settings/']),
                         'sources/Settings/')

    def test_the_reserved_path_and_its_exit_status(self):
        passing = [qu.Condition('T1', 'PASS', [], 'how')]
        failing = [qu.Condition('T1', 'FAIL', [], 'how')]
        self.assertEqual(qu.path_and_status(passing, False, None, None), ('trivial', 0))
        self.assertEqual(qu.path_and_status(failing, False, None, None), ('light', 0))
        self.assertEqual(qu.path_and_status(failing, True, None, None), ('full', 1))
        self.assertEqual(qu.path_and_status(passing, False, 'Cat', None), ('trivial', 0))
        self.assertEqual(qu.path_and_status(failing, False, 'Cat', None), ('full', 1))
        for trivial, fails, category in ((passing, False, None), (failing, True, None), (passing, False, 'Cat')):
            self.assertEqual(qu.path_and_status(trivial, fails, category, 'sources/Settings/'),
                             ('reserved', qu.EXIT_RESERVED))
        self.assertNotIn(qu.EXIT_RESERVED, (0, 1, 2, 3, 4, 5, 6))

    def test_the_classify_counts(self):
        units = [{'path': 'trivial'}, {'path': 'light'}, {'path': 'reserved'}, {'path': 'reserved'},
                 {'path': 'full'}]
        counts = qu.path_counts(units)
        self.assertEqual(list(counts.items()), [('trivial', 1), ('light', 1), ('full', 1), ('reserved', 2)])

    def single(self, path, reserved):
        cond = collections.OrderedDict([('id', 'T1'), ('condition', 'c'), ('status', 'PASS'), ('evidence', []),
                                        ('how', 'h')])
        return collections.OrderedDict([
            ('class', 'iTermQReserved'), ('unit_files', ['sources/Settings/QReserved.m']),
            ('implementation_lines', 5), ('body_lines', 3), ('path', path), ('reserved', reserved),
            ('database_incomplete', []), ('conditions', []), ('trivial_conditions', [cond]),
            ('exit_status', qu.EXIT_RESERVED if reserved else 0)])

    def test_the_single_unit_text_names_the_prefix_in_place_of_the_path(self):
        out = io.StringIO()
        qu.write_text(self.single('reserved', 'sources/Settings/'), out)
        text = out.getvalue()
        self.assertIn('\nPath: reserved (sources/Settings/: not to be ported; docs/swift-migration/reserved.md).\n',
                      text)
        self.assertNotIn('Path: trivial', text)
        self.assertIn('PASS    T1', text, 'every condition is still printed')
        self.assertIn('Exit %d.' % qu.EXIT_RESERVED, text)
        out = io.StringIO()
        qu.write_text(self.single('trivial', None), out)
        self.assertIn('\nPath: trivial.\n', out.getvalue())

    def classify_doc(self):
        unit = collections.OrderedDict([('unit', 'iTermQReserved'), ('classes', ['iTermQReserved']),
                                        ('file', 'sources/Settings/QReserved.m'), ('path', 'reserved'),
                                        ('reserved', 'sources/Settings/'), ('part_of', None), ('body_lines', None),
                                        ('implementation_lines', 5), ('not_trivial_because', []),
                                        ('stop_status', None)])
        return collections.OrderedDict([
            ('units', 1), ('counts', qu.path_counts([unit])), ('split_counts', qu.path_counts([])),
            ('database_incomplete', []), ('reserved_unmatched', []), ('classified', [unit]), ('exit_status', 0)])

    def test_the_classify_text_counts_and_lists_the_reserved_units(self):
        out = io.StringIO()
        qu.write_classify(self.classify_doc(), out)
        text = out.getvalue()
        self.assertRegex(text, r'trivial 0, light 0, full 0, reserved 1')
        row = next(line for line in text.split('\n') if line.startswith('reserved '))
        header = next(line for line in text.split('\n') if line.startswith('path '))
        self.assertRegex(row, r'^reserved +- +5  iTermQReserved +-     sources/Settings/QReserved.m  '
                              r'\(reserved: sources/Settings/\)$')
        self.assertEqual(row.index('sources/Settings/QReserved.m'), header.index('file'), 'columns stay aligned')

    def test_the_classify_text_of_a_document_without_reserved_counts(self):
        d = self.classify_doc()
        d['counts'] = collections.OrderedDict([('trivial', 0), ('light', 0), ('full', 0)])
        d['split_counts'] = collections.OrderedDict([('trivial', 0), ('light', 0), ('full', 0)])
        for u in d['classified']:
            u['path'] = 'light'
            del u['reserved']
        out = io.StringIO()
        qu.write_classify(d, out)
        self.assertIn('trivial 0, light 0, full 0\n', out.getvalue())

    def test_the_list_text_shows_the_reserved_classes_apart(self):
        d = collections.OrderedDict([
            ('considered', 2), ('qualifying', 1), ('reserved', 1), ('database_incomplete', []),
            ('classes', [collections.OrderedDict([('class', 'iTermQLeaf'), ('file', 'sources/Leaf.m'), ('lines', 6),
                                                  ('users', 1), ('manual', [])])]),
            ('reserved_classes', [collections.OrderedDict([('class', 'iTermQReserved'),
                                                           ('file', 'sources/Settings/QReserved.m'),
                                                           ('reserved', 'sources/Settings/')])]),
            ('exit_status', 0)])
        out = io.StringIO()
        qu.write_list(d, out)
        text = out.getvalue()
        table, _, after = text.partition('Reserved')
        self.assertIn('iTermQLeaf', table)
        self.assertNotIn('iTermQReserved', table)
        self.assertIn('iTermQReserved', after)
        self.assertIn('sources/Settings/', after)


GIT_QUIET = ['-c', 'user.name=Test', '-c', 'user.email=test@example.invalid', '-c', 'commit.gpgsign=false',
             '-c', 'core.hooksPath=/dev/null', '-c', 'init.defaultBranch=master']


def git(root, *args):
    """Runs git in root, a scratch repository under the system's temporary
    directory, and returns its output."""
    return subprocess.run(['git', '-C', root] + GIT_QUIET + list(args), check=True, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, universal_newlines=True).stdout.strip()


def write(root, rel, text):
    path = os.path.join(root, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w') as f:
        f.write(text)


def commit(root, message):
    git(root, 'add', '-A')
    git(root, 'commit', '-q', '-m', message)
    return git(root, 'rev-parse', 'HEAD')


def write_stamp(stamp_dir, commit_sha, dirty=()):
    os.makedirs(stamp_dir, exist_ok=True)
    with open(os.path.join(stamp_dir, 'refresh.stamp'), 'w') as f:
        f.write('commit=%s\ntree=x\ndate=2026-12-09T00:50:00Z\n' % commit_sha)
        for line in dirty:
            f.write('dirty=%s\n' % line)


PORT = 'Port iTermQP to Swift\n\nSwift-Port: iTermQP kind=port\n'
PBX = ('// !$*UTF8*$!\n{\n'
       '\t\tB1 /* QU.m in Sources */ = {isa = PBXBuildFile; fileRef = F1 /* QU.m */; };\n'
       '\t\tB2 /* QP.m in Sources */ = {isa = PBXBuildFile; fileRef = F2 /* QP.m */; };\n'
       '\t\tF1 /* QU.m */ = {isa = PBXFileReference; path = QU.m; sourceTree = "<group>"; };\n'
       '\t\tF2 /* QP.m */ = {isa = PBXFileReference; path = QP.m; sourceTree = "<group>"; };\n'
       '\t\tF3 /* MyQU.m */ = {isa = PBXFileReference; path = MyQU.m; sourceTree = "<group>"; };\n'
       '}\n')


class DatabaseBaseTest(unittest.TestCase):
    """--db-base: a unit may be qualified from a database that is behind
    HEAD only by ports landed since the commit the database is current
    with, when none of them changed the unit's files, the files its
    compiles read, its project file entries, or added Objective-C that
    names its classes (decisions.md, 2026-12-09)."""

    UNIT = ['sources/QU.h', 'sources/QU.m']
    READS = ['sources/QU.h', 'sources/QShared.h']
    CLASSES = ['iTermQU']
    MEMBERS = ['doThing', 'helperName']

    def setUp(self):
        self.tmp = os.path.realpath(tempfile.mkdtemp(prefix='qualify-db-base-'))
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
        self.root = os.path.join(self.tmp, 'repo')
        self.stamp_dir = os.path.join(self.tmp, 'codedb')
        os.makedirs(self.root)
        git(self.root, 'init', '-q')
        write(self.root, '.gitignore', 'tmp/\n')
        write(self.root, 'sources/QShared.h', '#define QSHARED 1\n')
        write(self.root, 'sources/QU.h', '#import "QShared.h"\n@interface iTermQU : NSObject\n@end\n')
        write(self.root, 'sources/QU.m', '#import "QU.h"\n@implementation iTermQU\n@end\n')
        write(self.root, 'sources/QP.h', '@interface iTermQP : NSObject\n@end\n')
        write(self.root, 'sources/QP.m', '#import "QP.h"\n#import "QU.h"\n@implementation iTermQP\n'
                                         '- (void)f { [[iTermQU alloc] init]; }\n@end\n')
        write(self.root, 'sources/QImporter.m', '#import "QP.h"\nvoid QImporter(void) {}\n')
        write(self.root, qu.PROJECT, PBX)
        write(self.root, 'docs/swift-migration/claims.md', 'claims\n')
        self.base = commit(self.root, 'base')
        write_stamp(self.stamp_dir, self.base)

    def land_port(self, message=PORT, extra=None):
        """A port of iTermQP: its Objective-C deleted, its Swift added (which
        uses iTermQU), an importer's import changed, its project file
        entries replaced, its Swift test added."""
        os.remove(os.path.join(self.root, 'sources/QP.h'))
        os.remove(os.path.join(self.root, 'sources/QP.m'))
        write(self.root, 'sources/QP.swift', '@objc class iTermQP: NSObject {\n'
                                             '    func f() { _ = iTermQU() }\n}\n')
        write(self.root, 'sources/QImporter.m', '#import "iTerm2SharedARC-Swift.h"\nvoid QImporter(void) {}\n')
        write(self.root, qu.PROJECT, PBX.replace('QP.m', 'QP.swift'))
        write(self.root, 'ModernTests/iTermQPTests.swift', 'final class iTermQPTests: XCTestCase {}\n')
        if extra:
            extra()
        return commit(self.root, message)

    def problems(self, base=None, root=None):
        """(problems, summary, unparsed) for the unit iTermQU."""
        return qu.db_base_problems(root or self.root, base or self.base, self.UNIT, self.READS, self.CLASSES,
                                   self.stamp_dir, members=self.MEMBERS)

    def assertRefused(self, problems, *fragments):
        self.assertTrue(problems, 'expected a refusal')
        text = '\n'.join(problems)
        for frag in fragments:
            self.assertIn(frag, text)

    def test_unrelated_ports_and_document_commits_are_accepted(self):
        self.land_port()
        write(self.root, 'docs/swift-migration/claims.md', 'claims, later\n')
        commit(self.root, 'Record the night')
        problems, summary, unparsed = self.problems()
        self.assertEqual(problems, [])
        self.assertIn('2 commits', summary)
        # The port's Swift is listed for the use conditions; the importer
        # whose import line changed names nothing of the unit.
        self.assertEqual([u.split(' ')[0] for u in unparsed],
                         ['ModernTests/iTermQPTests.swift', 'sources/QP.swift'])

    def test_the_database_at_head_is_accepted(self):
        problems, summary, unparsed = self.problems()
        self.assertEqual(problems, [])
        self.assertIn('0 commits', summary)
        self.assertEqual(unparsed, [])

    def test_a_commit_of_another_kind_is_refused(self):
        self.land_port(message='Fix a bug\n\nSwift-Port: 2-wrong-behavior-x kind=fix\n')
        self.assertRefused(self.problems()[0], 'kind=fix')

    def test_a_port_commit_that_also_names_another_kind_is_refused(self):
        self.land_port(message=PORT + 'Swift-Port: iTermQOther kind=test\n')
        self.assertRefused(self.problems()[0], 'kind=test')

    def test_a_code_commit_with_no_trailer_is_refused(self):
        self.land_port(message='Change something\n')
        self.assertRefused(self.problems()[0], 'no Swift-Port trailer')

    def test_a_port_that_changes_a_file_the_unit_reads_is_refused(self):
        self.land_port(extra=lambda: write(self.root, 'sources/QShared.h', '#define QSHARED 2\n'))
        self.assertRefused(self.problems()[0], 'sources/QShared.h')

    def test_a_port_that_changes_a_file_of_the_unit_is_refused(self):
        self.land_port(extra=lambda: write(self.root, 'sources/QU.m', '#import "iTerm2SharedARC-Swift.h"\n'
                                                                      '#import "QU.h"\n@implementation iTermQU\n'
                                                                      '@end\n'))
        self.assertRefused(self.problems()[0], 'sources/QU.m')

    def test_a_port_that_changes_the_units_project_file_entries_is_refused(self):
        def move():
            with open(os.path.join(self.root, qu.PROJECT)) as f:
                text = f.read()
            write(self.root, qu.PROJECT, text.replace('path = QU.m;', 'path = Moved/QU.m;'))
        self.land_port(extra=move)
        self.assertRefused(self.problems()[0], qu.PROJECT, 'QU.m')

    def test_a_similarly_named_project_entry_is_not_the_units(self):
        def rename():
            with open(os.path.join(self.root, qu.PROJECT)) as f:
                text = f.read()
            write(self.root, qu.PROJECT, text.replace('MyQU.m', 'MyQU2.m'))
        self.land_port(extra=rename)
        self.assertEqual(self.problems()[0], [])

    def test_added_objective_c_that_names_a_class_of_the_unit_is_refused(self):
        self.land_port(extra=lambda: write(self.root, 'ModernTests/iTermQPTests.m',
                                           '@interface iTermQFakeU : iTermQU\n@end\n'))
        self.assertRefused(self.problems()[0], 'ModernTests/iTermQPTests.m', 'iTermQU')

    def test_a_longer_name_containing_a_class_name_is_not_a_mention(self):
        self.land_port(extra=lambda: write(self.root, 'sources/QImporter.m',
                                           '#import "iTerm2SharedARC-Swift.h"\nvoid QImporter(iTermQUser *u) {}\n'))
        self.assertEqual(self.problems()[0], [])

    def test_a_port_test_that_uses_the_unit_without_naming_it_is_listed_as_unparsed(self):
        # The review's case: the port's test reaches iTermQU only through a
        # property. A fresh database would count it as a user (condition 2);
        # the database at the base has no row for it, so the file must be
        # read, never taken as a PASS.
        self.land_port(extra=lambda: write(self.root, 'ModernTests/iTermQPTests.swift',
                                           'final class iTermQPTests: XCTestCase {\n'
                                           '    func testF() { let p = iTermQP(); p.helper.doThing() }\n}\n'))
        problems, _, unparsed = self.problems()
        self.assertEqual(problems, [])
        self.assertTrue(any(u.startswith('ModernTests/iTermQPTests.swift') for u in unparsed), unparsed)

    def test_objective_c_that_reaches_the_unit_through_a_member_is_listed_as_unparsed(self):
        # The review's second case: a later port adds a send to iTermQU
        # through a typed property, never naming the class.
        self.land_port()
        write(self.root, 'sources/QImporter.m', '#import "iTerm2SharedARC-Swift.h"\n'
                                                'void QImporter(id o) { [[o helper] doThing]; }\n')
        commit(self.root, 'Port iTermQR to Swift\n\nSwift-Port: iTermQR kind=port\n')
        problems, _, unparsed = self.problems()
        self.assertEqual(problems, [])
        self.assertIn('sources/QImporter.m (added or changed; names doThing)', unparsed)

    def test_a_merge_after_the_base_is_refused(self):
        git(self.root, 'checkout', '-q', '-b', 'side')
        write(self.root, 'docs/swift-migration/side.md', 'side\n')
        commit(self.root, 'side')
        git(self.root, 'checkout', '-q', 'master')
        write(self.root, 'sources/QOther.m', 'void QOther(void) {}\n')
        commit(self.root, PORT)
        git(self.root, 'merge', '-q', '--no-ff', '-m', 'Merge side\n\n' + PORT, 'side')
        self.assertRefused(self.problems()[0], 'is a merge')

    def rebase_with_test_files(self):
        """Commits the files a test-only fix changes, as they were before it,
        and makes that commit the base the database is current with."""
        write(self.root, 'ModernTests/Resources/SettingsSnapshots/General.json', '{"a": 1}\n')
        write(self.root, 'ModernTests/SettingsToolTipTests.swift', 'final class SettingsToolTipTests {}\n')
        write(self.root, 'ModernTests/PTYSessionScreenFrameTests.m', 'void QFrame(void) {}\n')
        write(self.root, 'sources/Settings/mul.lproj/PreferencePanel.xcstrings', '{"strings": {}}\n')
        write(self.root, 'xcstrings/Localizable.xcstrings', '{"strings": {}}\n')
        self.base = commit(self.root, 'Add tests and strings')
        write_stamp(self.stamp_dir, self.base)

    def land_test_only_fix(self):
        """A fix that changes only tests, a test golden file and two string
        catalogs, the shape of “Bring the Settings tests up to date with the
        tmux tooltip and GPU queue setting”."""
        write(self.root, 'ModernTests/Resources/SettingsSnapshots/General.json', '{"a": 2}\n')
        write(self.root, 'ModernTests/SettingsToolTipTests.swift', 'final class SettingsToolTipTests { let x = 1 }\n')
        write(self.root, 'sources/Settings/mul.lproj/PreferencePanel.xcstrings', '{"strings": {"x": {}}}\n')
        write(self.root, 'xcstrings/Localizable.xcstrings', '{"strings": {"x": {}}}\n')
        return commit(self.root, 'Bring the Settings tests up to date\n\nSwift-Port: settings-tests kind=fix\n')

    def test_commits_that_change_no_app_source_are_tolerated_and_named(self):
        self.rebase_with_test_files()
        self.land_test_only_fix()
        write(self.root, 'ModernTests/PTYSessionScreenFrameTests.m', 'void QFrame(void) { }\n')
        commit(self.root, 'Release the synthetic session after each screen frame test')
        problems, summary, unparsed = self.problems()
        self.assertEqual(problems, [])
        self.assertIn('Bring the Settings tests up to date', summary)
        self.assertIn('Release the synthetic session after each screen frame test', summary)
        # The changed Swift test may use the unit, so the conditions that
        # count uses still name it to be read.
        self.assertEqual([u.split(' ')[0] for u in unparsed], ['ModernTests/SettingsToolTipTests.swift'])

    def test_a_test_only_commit_that_also_changes_one_app_source_is_refused(self):
        self.rebase_with_test_files()
        write(self.root, 'ModernTests/SettingsToolTipTests.swift', 'final class SettingsToolTipTests { }\n')
        write(self.root, 'sources/QImporter.m', '#import "QP.h"\nvoid QImporter(void) { }\n')
        commit(self.root, 'Fix the importer\n\nSwift-Port: importer kind=fix\n')
        self.assertRefused(self.problems()[0], 'Fix the importer', 'kind=fix')

    def test_a_rename_from_a_test_folder_into_sources_is_refused(self):
        self.rebase_with_test_files()
        git(self.root, 'mv', 'ModernTests/PTYSessionScreenFrameTests.m', 'sources/QFrame.m')
        commit(self.root, 'Move a helper into the app\n\nSwift-Port: move kind=fix\n')
        self.assertRefused(self.problems()[0], 'Move a helper into the app')

    def test_a_rename_from_sources_into_a_test_folder_is_refused(self):
        self.rebase_with_test_files()
        git(self.root, 'mv', 'sources/QImporter.m', 'ModernTests/QImporter.m')
        commit(self.root, 'Move the importer into the tests\n\nSwift-Port: move kind=fix\n')
        self.assertRefused(self.problems()[0], 'Move the importer into the tests')

    def test_a_project_file_change_is_refused(self):
        self.rebase_with_test_files()
        with open(os.path.join(self.root, qu.PROJECT)) as f:
            text = f.read()
        write(self.root, qu.PROJECT, text.replace('MyQU.m', 'MyQU2.m'))
        write(self.root, 'ModernTests/SettingsToolTipTests.swift', 'final class SettingsToolTipTests { }\n')
        commit(self.root, 'Rename a test helper\n\nSwift-Port: rename kind=fix\n')
        self.assertRefused(self.problems()[0], 'Rename a test helper')

    def test_a_change_to_the_migrations_own_tools_is_tolerated(self):
        write(self.root, 'tools/swift_migration/nightly_start.sh', '#!/bin/sh\nexit 0\n')
        write(self.root, 'tools/swift_migration/qualify_unit.py', 'print(1)\n')
        self.base = commit(self.root, 'Add the night tools')
        write_stamp(self.stamp_dir, self.base)
        write(self.root, 'tools/swift_migration/nightly_start.sh', '#!/bin/sh\nexit 1\n')
        write(self.root, 'tools/swift_migration/qualify_unit.py', 'print(2)\n')
        write(self.root, 'docs/swift-migration/claims.md', 'claims, later\n')
        commit(self.root, 'Record the migration work of the day')
        problems, summary, _ = self.problems()
        self.assertEqual(problems, [])
        self.assertIn('Record the migration work of the day', summary)

    def test_a_change_to_what_builds_the_database_is_refused(self):
        for path in qu.DB_BUILDER_PATHS:
            with self.subTest(path=path):
                name = path + ('refresh.sh' if path.endswith('/') else '')
                write(self.root, name, '# before\n')
                self.base = commit(self.root, 'Add ' + name)
                write_stamp(self.stamp_dir, self.base)
                write(self.root, name, '# after\n')
                commit(self.root, 'Change ' + name)
                self.assertRefused(self.problems()[0], 'Change ' + name)

    def test_the_database_builders_cover_what_the_code_database_imports(self):
        # Every module of tools/swift_migration/ that a file under codedb/
        # imports, directly or through another such module, can change what
        # a refresh records, so it must be among DB_BUILDER_PATHS.
        tools = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        local = set(f[:-3] for f in os.listdir(tools) if f.endswith('.py'))
        todo = [os.path.join('codedb', f) for f in os.listdir(os.path.join(tools, 'codedb')) if f.endswith('.py')]
        seen = set()
        while todo:
            f = todo.pop()
            if f in seen:
                continue
            seen.add(f)
            with open(os.path.join(tools, f)) as fh:
                text = fh.read()
            for m in re.finditer(r'^\s*(?:import|from)\s+([A-Za-z_]\w*)|import_module\(\'(\w+)\'\)', text, re.M):
                name = m.group(1) or m.group(2)
                if name in local:
                    todo.append(name + '.py')
        for f in sorted(x for x in seen if not x.startswith('codedb/')):
            self.assertIn('tools/swift_migration/' + f, qu.DB_BUILDER_PATHS)

    def test_a_tolerated_commit_and_a_refused_one_together_are_refused(self):
        self.rebase_with_test_files()
        self.land_test_only_fix()
        write(self.root, 'sources/QOther.m', 'void QOther(void) {}\n')
        commit(self.root, 'Add another function\n')
        problems = self.problems()[0]
        self.assertRefused(problems, 'Add another function')
        self.assertNotIn('Bring the Settings tests up to date', '\n'.join(problems))

    def test_db_base_manual_turns_only_a_passing_use_condition_manual(self):
        unparsed = ['sources/QP.swift (Swift, added or changed)']
        c2 = qu.Condition('2', 'PASS', ['1 file outside the unit uses it'], 'how')
        got = qu.db_base_manual(c2, unparsed)
        self.assertEqual(got.status, 'MANUAL')
        self.assertIn('  sources/QP.swift (Swift, added or changed)', got.evidence)
        self.assertEqual(qu.db_base_manual(c2, []).status, 'PASS')
        self.assertEqual(qu.db_base_manual(qu.Condition('2', 'FAIL', [], 'how'), unparsed).status, 'FAIL')
        self.assertEqual(qu.db_base_manual(qu.Condition('7', 'PASS', [], 'how'), unparsed).status, 'PASS')

    def test_db_base_manual_makes_a_requirement_manual_and_keeps_it(self):
        unparsed = ['sources/QP.swift (Swift, added or changed)']
        for cid in ('3d', '3f'):
            c = qu.Condition(cid, qu.REQUIRES, qu.requires(cid, ['a site']), 'how')
            got = qu.db_base_manual(c, unparsed)
            self.assertEqual(got.status, 'MANUAL', cid)
            self.assertEqual(got.evidence[0], 'requires: ' + qu.REQUIREMENTS[cid])
            self.assertIn('  sources/QP.swift (Swift, added or changed)', got.evidence)
            self.assertEqual(qu.required_ids([got]), [cid])

    def test_a_stamp_for_another_commit_is_refused(self):
        head = self.land_port()
        write_stamp(self.stamp_dir, head)
        self.assertRefused(self.problems()[0], 'refresh.stamp', head)

    def test_a_missing_stamp_is_refused(self):
        os.remove(os.path.join(self.stamp_dir, 'refresh.stamp'))
        self.assertRefused(self.problems()[0], 'refresh.stamp')

    def test_an_unfinished_refresh_is_refused(self):
        write(self.stamp_dir, 'refresh.incomplete', 'started\n')
        self.assertRefused(self.problems()[0], 'refresh.incomplete')

    def test_a_stamp_of_a_tree_with_uncommitted_code_is_refused(self):
        write_stamp(self.stamp_dir, self.base, dirty=['abc docs/swift-migration/claims.md', 'abc sources/QP.m'])
        self.assertRefused(self.problems()[0], 'dirty', 'sources/QP.m')

    def test_a_stamp_with_only_uncommitted_documents_is_accepted(self):
        # A real night's stamp records the documents edited during the
        # refresh, which orchestration.md section 6 allows.
        write_stamp(self.stamp_dir, self.base, dirty=['bf479b5 docs/swift-migration/claims.md',
                                                      'c0ffee1 .claude/skills/swift-migration-unit/SKILL.md'])
        self.land_port()
        self.assertEqual(self.problems()[0], [])

    def test_a_base_that_is_not_an_ancestor_of_head_is_refused(self):
        git(self.root, 'checkout', '-q', '-b', 'side')
        side = self.land_port()
        git(self.root, 'checkout', '-q', 'master')
        write_stamp(self.stamp_dir, side)
        self.assertRefused(self.problems(base=side)[0], 'not an ancestor')

    def test_an_unknown_base_is_refused(self):
        self.assertRefused(self.problems(base='no-such-commit')[0], 'no-such-commit')

    def stage_port(self, extra=None):
        """The port of iTermQP collected into the index and not committed, as
        the orchestrator holds a unit through its review and gate; the new
        files are left untracked here, which must count the same."""
        os.remove(os.path.join(self.root, 'sources/QP.h'))
        os.remove(os.path.join(self.root, 'sources/QP.m'))
        write(self.root, 'sources/QP.swift', '@objc class iTermQP: NSObject {\n'
                                             '    func f() { _ = iTermQU() }\n}\n')
        write(self.root, 'sources/QImporter.m', '#import "iTerm2SharedARC-Swift.h"\nvoid QImporter(void) {}\n')
        write(self.root, qu.PROJECT, PBX.replace('QP.m', 'QP.swift'))
        if extra:
            extra()
        git(self.root, 'add', '-u')

    def test_an_uncommitted_port_is_checked_like_a_landed_one(self):
        self.stage_port()
        problems, _, unparsed = self.problems()
        self.assertEqual(problems, [])
        self.assertIn('sources/QP.swift (Swift, added or changed)', unparsed)

    def test_an_uncommitted_change_to_a_file_the_unit_reads_is_a_temporary_refusal(self):
        self.stage_port(extra=lambda: write(self.root, 'sources/QShared.h', '#define QSHARED 2\n'))
        problems = self.problems()[0]
        self.assertRefused(problems, 'sources/QShared.h', 'uncommitted')
        self.assertTrue(qu.db_base_refusal_is_temporary(problems), problems)

    def test_a_committed_change_to_a_file_the_unit_reads_is_not_temporary(self):
        self.land_port(extra=lambda: write(self.root, 'sources/QShared.h', '#define QSHARED 2\n'))
        problems = self.problems()[0]
        self.assertRefused(problems, 'sources/QShared.h')
        self.assertFalse(qu.db_base_refusal_is_temporary(problems), problems)

    def test_untracked_objective_c_that_names_a_class_of_the_unit_is_refused(self):
        self.stage_port(extra=lambda: write(self.root, 'ModernTests/iTermQPTests.m',
                                            '@interface iTermQFakeU : iTermQU\n@end\n'))
        self.assertRefused(self.problems()[0], 'ModernTests/iTermQPTests.m', 'iTermQU')

    def test_untracked_objective_c_that_names_a_member_is_listed_as_unparsed(self):
        self.stage_port(extra=lambda: write(self.root, 'ModernTests/iTermQPTests.m',
                                            'void T(id o) { [[o helper] doThing]; }\n'))
        problems, _, unparsed = self.problems()
        self.assertEqual(problems, [])
        self.assertIn('ModernTests/iTermQPTests.m (added or changed; names doThing)', unparsed)

    def test_an_uncommitted_change_to_the_units_project_entries_is_refused(self):
        def move():
            with open(os.path.join(self.root, qu.PROJECT)) as f:
                text = f.read()
            write(self.root, qu.PROJECT, text.replace('path = QU.m;', 'path = Moved/QU.m;'))
        self.stage_port(extra=move)
        self.assertRefused(self.problems()[0], qu.PROJECT, 'QU.m', 'uncommitted')

    def test_an_uncommitted_new_objective_c_app_file_is_not_a_ports_change(self):
        # A port adds Swift and deletes Objective-C; new Objective-C outside
        # the test folders is some other kind of change.
        self.stage_port(extra=lambda: write(self.root, 'sources/QNew.m', 'void QNew(void) {}\n'))
        self.assertRefused(self.problems()[0], 'sources/QNew.m', 'not the change set of a port')

    def test_a_committed_new_objective_c_app_file_is_not_a_ports_change(self):
        self.land_port(extra=lambda: write(self.root, 'sources/QNew.m', 'void QNew(void) {}\n'))
        problems = self.problems()[0]
        self.assertRefused(problems, 'sources/QNew.m', 'not the change set of a port')
        self.assertFalse(qu.db_base_refusal_is_temporary(problems), problems)

    def test_a_new_objective_c_file_in_a_test_folder_is_allowed(self):
        # A port's tests may be Objective-C; they are not app code.
        self.land_port(extra=lambda: write(self.root, 'ModernTests/iTermQPObjCTests.m', 'void T(void) {}\n'))
        self.assertEqual(self.problems()[0], [])

    def test_tool_files_are_neither_app_code_nor_files_to_read(self):
        # Migration tool fixtures under tools/ are not compiled into the app.
        write(self.root, 'tools/swift_migration/tests/fixtures/X.m', 'void X(id o) { [o doThing]; }\n')
        write(self.root, 'tools/swift_migration/tests/fixtures/Y.swift', 'let y = 1\n')
        problems, _, unparsed = self.problems()
        self.assertEqual(problems, [])
        self.assertEqual(unparsed, [])

    def test_committed_and_uncommitted_overlaps_together_are_not_temporary(self):
        self.land_port(extra=lambda: write(self.root, 'sources/QShared.h', '#define QSHARED 2\n'))
        write(self.root, 'sources/QU.h', '#import "QShared.h"\n@interface iTermQU : NSObject\n@end\n// edited\n')
        problems = self.problems()[0]
        self.assertRefused(problems, 'sources/QShared.h', 'sources/QU.h')
        self.assertTrue(any(p.endswith(qu.UNCOMMITTED) for p in problems), problems)
        self.assertFalse(qu.db_base_refusal_is_temporary(problems), problems)

    def test_a_file_deleted_in_the_working_tree_is_a_change(self):
        os.remove(os.path.join(self.root, 'sources/QShared.h'))
        self.assertRefused(self.problems()[0], 'sources/QShared.h', 'uncommitted')

    def test_a_listed_hot_file_makes_the_hot_path_conditions_manual(self):
        hot = ['sources/VT100/VT100Foo.swift (Swift, added or changed)']
        cold = ['sources/QP.swift (Swift, added or changed)']
        for cid in ('6', 'T8'):
            c = qu.Condition(cid, 'PASS', [], 'how')
            self.assertEqual(qu.db_base_manual(c, hot).status, 'MANUAL', cid)
            self.assertEqual(qu.db_base_manual(c, cold).status, 'PASS', cid)
        c = qu.Condition('6', 'PASS', [], 'how')
        self.assertEqual(qu.db_base_manual(c, ['sources/Foo/PTYTextViewBar.m (added or changed; names doThing)'])
                         .status, 'MANUAL')

    def test_a_stamp_with_uncommitted_code_stays_refused(self):
        write_stamp(self.stamp_dir, self.base, dirty=['abc sources/QP.m'])
        problems = self.problems()[0]
        self.assertFalse(qu.db_base_refusal_is_temporary(problems), problems)

    def test_uncommitted_documents_and_ignored_files_are_accepted(self):
        write(self.root, 'docs/swift-migration/claims.md', 'edited\n')
        write(self.root, 'tmp/scratch.txt', 'ignored\n')
        self.assertEqual(self.problems()[0], [])

    def test_a_directory_below_the_top_of_a_checkout_is_refused(self):
        self.assertRefused(self.problems(root=os.path.join(self.root, 'sources'))[0], 'top of a git checkout')

    def test_db_base_needs_a_class(self):
        err = io.StringIO()
        with mock.patch('sys.stderr', err):
            self.assertEqual(qu.main(['--root', self.root, '--db-base', self.base, '--list']), 2)
        self.assertIn('--db-base', err.getvalue())


class DatabaseBaseMainTest(unittest.TestCase):
    """--db-base through main, with the fixture's database: the files the
    unit's compiles read come from its tu_input rows, the verdict is in the
    JSON and the text, and a refusal exits 16."""

    @classmethod
    def setUpClass(cls):
        cls.root, cls.paths = build_fixture()
        git(cls.root, 'init', '-q')
        cls.base = commit(cls.root, 'base')

    def setUp(self):
        git(self.root, 'reset', '-q', '--hard', self.base)
        write_stamp(os.path.dirname(self.paths.db), self.base)

    def run_main(self, *extra):
        p = self.paths
        out = io.StringIO()
        status = qu.main(['--root', self.root, '--db', p.db, '--cdb', p.cdb, '--fragments', p.fragments,
                          '--swift-work', p.swift_work, '--swift-reader', p.swift_reader, '--extractor', p.extractor,
                          '--db-base', self.base] + list(extra) + ['iTermQLeaf'], out=out)
        return status, out.getvalue()

    def test_an_unrelated_port_keeps_the_answer(self):
        os.remove(os.path.join(self.root, 'sources/Shy.m'))
        write(self.root, 'sources/Shy.swift', '@objc class iTermQShy: NSObject {}\n')
        commit(self.root, 'Port iTermQShy to Swift\n\nSwift-Port: iTermQShy kind=port\n')
        status, text = self.run_main('--json')
        d = json.loads(text)
        self.assertEqual(d['db_base']['problems'], [])
        self.assertIn('sources/Leaf.h', d['db_base']['reads'])
        self.assertEqual(status, d['exit_status'])
        self.assertNotEqual(status, qu.EXIT_DB_BEHIND)
        # The new Swift file has not been read by the database, so the use
        # conditions that would otherwise PASS are MANUAL; the trivial
        # conditions are not affected.
        c = dict((x['id'], x) for x in d['conditions'])
        self.assertEqual(c['2']['status'], 'MANUAL', c['2'])
        self.assertIn('  sources/Shy.swift (Swift, added or changed)', c['2']['evidence'])
        status, text = self.run_main()
        self.assertIn('Database: current with %s' % self.base, text)

    def test_with_no_change_since_the_base_the_answer_is_the_plain_one(self):
        status, text = self.run_main('--json')
        d = json.loads(text)
        p = self.paths
        plain = io.StringIO()
        plain_status = qu.main(['--root', self.root, '--db', p.db, '--cdb', p.cdb, '--fragments', p.fragments,
                                '--swift-work', p.swift_work, '--swift-reader', p.swift_reader, '--extractor',
                                p.extractor, '--json', 'iTermQLeaf'], out=plain)
        e = json.loads(plain.getvalue())
        self.assertEqual(d['db_base']['problems'], [])
        self.assertEqual(d['conditions'], e['conditions'])
        self.assertEqual(d['trivial_conditions'], e['trivial_conditions'])
        self.assertEqual(status, plain_status)

    def test_an_uncommitted_change_to_the_units_header_is_a_temporary_refusal(self):
        # The orchestrator holds a collected unit staged; if that change
        # touches this unit's header, the refusal comes only from the staged
        # change (once committed, the same problem is permanent), and the
        # unit's rows being out of date has the same cause.
        with open(os.path.join(self.root, 'sources/Leaf.h'), 'a') as f:
            f.write('// staged by another unit\n')
        git(self.root, 'add', 'sources/Leaf.h')
        status, text = self.run_main('--json')
        d = json.loads(text)
        self.assertEqual(status, qu.EXIT_DB_BEHIND)
        self.assertTrue(d['db_base']['temporary'], d['db_base']['problems'])
        self.assertIn('sources/Leaf.m is not current in the database', '\n'.join(d['db_base']['problems']))
        status, text = self.run_main()
        self.assertIn('only because of the uncommitted change', text)
        self.assertIn('no reason to refresh the database', text)

    def test_a_port_that_adds_a_hot_file_makes_t8_and_6_manual(self):
        write(self.root, 'sources/VT100/QHotNew.swift', '@objc class iTermQHotNew: NSObject {}\n')
        commit(self.root, PORT)
        status, text = self.run_main('--json')
        d = json.loads(text)
        self.assertEqual(d['db_base']['problems'], [])
        t = dict((x['id'], x) for x in d['trivial_conditions'])
        c = dict((x['id'], x) for x in d['conditions'])
        self.assertEqual(t['T8']['status'], 'MANUAL', t['T8'])
        self.assertEqual(c['6']['status'], 'MANUAL', c['6'])
        self.assertNotEqual(d['path'], 'trivial')

    def test_a_reserved_unit_keeps_exit_15_when_the_database_is_refused(self):
        with open(os.path.join(self.root, 'sources/Settings/QReserved.h'), 'a') as f:
            f.write('// changed by a port\n')
        commit(self.root, PORT)
        p = self.paths
        out = io.StringIO()
        status = qu.main(['--root', self.root, '--db', p.db, '--cdb', p.cdb, '--fragments', p.fragments,
                          '--swift-work', p.swift_work, '--swift-reader', p.swift_reader, '--extractor', p.extractor,
                          '--db-base', self.base, '--json', 'iTermQReserved'], out=out)
        d = json.loads(out.getvalue())
        self.assertTrue(d['db_base']['problems'])
        self.assertEqual(status, qu.EXIT_RESERVED)

    def test_a_category_unit_exits_16_when_the_database_is_refused(self):
        with open(os.path.join(self.root, 'sources/iTermQApp+Extra.m'), 'a') as f:
            f.write('// changed by a port\n')
        commit(self.root, PORT)
        p = self.paths
        out = io.StringIO()
        status = qu.main(['--root', self.root, '--db', p.db, '--cdb', p.cdb, '--fragments', p.fragments,
                          '--swift-work', p.swift_work, '--swift-reader', p.swift_reader, '--extractor', p.extractor,
                          '--db-base', self.base, '--json', 'iTermQApp(Extra)'], out=out)
        d = json.loads(out.getvalue())
        self.assertIn('sources/iTermQApp+Extra.m', '\n'.join(d['db_base']['problems']))
        self.assertEqual(status, qu.EXIT_DB_BEHIND)

    def test_a_port_that_changes_the_units_header_exits_16(self):
        with open(os.path.join(self.root, 'sources/Leaf.h'), 'a') as f:
            f.write('// changed by a port\n')
        commit(self.root, PORT)
        status, text = self.run_main('--json')
        self.assertEqual(status, qu.EXIT_DB_BEHIND)
        d = json.loads(text)
        self.assertEqual(d['exit_status'], qu.EXIT_DB_BEHIND)
        self.assertIn('sources/Leaf.h', '\n'.join(d['db_base']['problems']))
        # Leaf.m reads Leaf.h, so its own unit is no longer current either.
        self.assertIn('sources/Leaf.m is not current in the database', '\n'.join(d['db_base']['problems']))
        status, text = self.run_main()
        self.assertEqual(status, qu.EXIT_DB_BEHIND)
        self.assertIn('Database: REFUSED for this unit', text)
        self.assertIn('Exit 16', text)
        self.assertFalse(d['db_base']['temporary'])


if __name__ == '__main__':
    unittest.main()
