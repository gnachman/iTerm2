"""Tests for tools/swift_migration/compare_runtime_snapshots.sh comparing a
class before and after it moves from Objective-C to Swift, by the rule
"identical in meaning" (docs/swift-migration/phase0.md section 9).

Run from the repository root:
    python3 -B -m unittest discover -s tools/swift_migration/tests -p 'test_compare_runtime_snapshots.py'

The pairs in fixtures/runtime_snapshot_compare/ are real snapshots that
tools/swift_migration/runtime_snapshot.sh took of the fixture classes in
ModernTests/RuntimeSnapshotFixtures/RuntimeSnapshotPortFixtures.*, made by
make_runtime_snapshot_compare_fixtures.sh (which says how the Swift class's
section is renamed). The first run compiles the comparison tool into tmp/,
which takes several seconds.
"""

import os
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..', '..'))
TOOL = os.path.join(ROOT, 'tools', 'swift_migration', 'compare_runtime_snapshots.sh')
PAIRS = os.path.join(HERE, 'fixtures', 'runtime_snapshot_compare')
CLASS = 'class RuntimeSnapshotPortObjCFixture: '
ATOMIC_CLASS = 'class RuntimeSnapshotPortAtomicObjCFixture: '


def compare(pair, before=None, after=None, message=None):
    options = ['--message', message] if message else []
    result = subprocess.run([TOOL] + options + [before or os.path.join(PAIRS, pair, 'before.txt'),
                                                after or os.path.join(PAIRS, pair, 'after.txt')],
                            capture_output=True, text=True, timeout=600)
    return result.returncode, result.stdout, result.stderr


def section(report, title):
    """The indented lines under a report heading that starts with title."""
    lines = report.split('\n')
    for i, line in enumerate(lines):
        if line.startswith(title):
            body = []
            for following in lines[i + 1:]:
                if not following.startswith('  '):
                    break
                body.append(following)
            return '\n'.join(body)
    return ''


class FaithfulPortTest(unittest.TestCase):
    """The stage-one port passes, with every systematic difference
    classified and what the runtime cannot judge listed as a check."""

    @classmethod
    def setUpClass(cls):
        cls.status, cls.report, cls.error = compare('faithful')

    def test_passes(self):
        self.assertEqual(self.status, 0, self.report + self.error)
        self.assertIn('PASS: the snapshots match, and the classes that moved to Swift are identical in meaning apart '
                      'from the expected differences, with 14 items to check against the source', self.report)
        self.assertNotIn('DIFFERENCES:', self.report)
        self.assertNotIn('NO VERDICT', self.report)

    def test_vanished_ivars_are_checks(self):
        checks = section(self.report, 'CHECK AGAINST THE SOURCE')
        for ivar in ['_copiedString', '_count', '_enabled', '_frame', '_handler', '_privateCounter',
                     '_readonlyString', '_strongObject', '_visible', '_weakObject']:
            self.assertIn(CLASS + 'Objective-C ivar %s (' % ivar, checks)
        self.assertIn('key-value coding falling back to the ivar (accessInstanceVariablesDirectly)', checks)
        self.assertIn('obj->_privateCounter', checks)

    def test_initializers_and_dynamic_dispatch_are_checks(self):
        checks = section(self.report, 'CHECK AGAINST THE SOURCE')
        self.assertIn(CLASS + 'initializer instance-method -init is in the Swift class', checks)
        self.assertIn(CLASS + 'initializer instance-method -initWithCount: is in the Swift class', checks)
        self.assertIn(CLASS + 'Swift callers bypass key-value observing and swizzling for members not marked dynamic', checks)

    def test_weak_versus_unowned_is_a_check(self):
        checks = section(self.report, 'CHECK AGAINST THE SOURCE')
        self.assertIn(CLASS + 'changed instance-property weakObject\n', checks)
        self.assertIn("check: weak became weak-or-unowned: the runtime cannot tell Swift's weak from unowned", checks)

    def test_classified_differences(self):
        expected = section(self.report, 'Expected differences of a move to Swift')
        for text in [
            'changed instance-method -copyWithZone: types from @24@0:8^{_NSZone=}16 to @24@0:8^v16',
            'removed instance-property debugDescription',
            'removed instance-property description',
            'removed instance-property hash',
            'removed instance-property superclass',
            'changed strong-ivar-layout from 21111200 to (no value)',
            'changed weak-ivar-layout from 3100 to (no value)',
            'Swift storage privateCounter (types= ownership=swift layout=)',
            'Swift storage visibleStorage (types= ownership=swift layout=)',
        ]:
            self.assertIn(CLASS + text, expected)
        self.assertIn('getter=isVisible is not written: Swift writes no G or S code for a custom accessor name, and '
                      'the method isVisible is there', expected)
        self.assertIn('backing ivar _count became count', expected)
        self.assertIn('Swift writes the attribute codes in another order', expected)

    def test_bool_and_bridged_types_have_the_same_encoding(self):
        # -isReady returns BOOL in Objective-C and Bool in Swift; the
        # describeWithPrefix:count: arguments are NSString * in both. On this
        # architecture (arm64) both encode alike, so neither is reported.
        self.assertNotIn('-isReady', self.report)
        self.assertNotIn('-describeWithPrefix:count:', self.report)
        self.assertNotIn('-takeBlock:', self.report)
        self.assertNotIn('-rectByInsetting:', self.report)
        self.assertNotIn('-categoryMethod', self.report)


class AtomicPortTest(unittest.TestCase):
    """The port of a class with atomic properties, each stored in a
    MutableAtomicObject with an @objc computed property over its value
    (docs/swift-migration/concurrency.md section 3), passes. Each property's
    loss of atomicity is a check, because the runtime cannot see the
    MutableAtomicObject."""

    PROPERTIES = ['atomicCount', 'atomicObject', 'atomicRect']

    @classmethod
    def setUpClass(cls):
        cls.status, cls.report, cls.error = compare('atomic')

    def test_passes(self):
        self.assertEqual(self.status, 0, self.report + self.error)
        # One per atomic property, one per vanished Objective-C ivar, the
        # -init Swift lists, and the class-level check about dynamic.
        self.assertIn('PASS: the snapshots match, and the classes that moved to Swift are identical in meaning apart '
                      'from the expected differences, with 8 items to check against the source', self.report)
        self.assertNotIn('DIFFERENCES:', self.report)

    def test_each_atomic_property_is_a_check(self):
        checks = section(self.report, 'CHECK AGAINST THE SOURCE')
        for name in self.PROPERTIES:
            self.assertIn(ATOMIC_CLASS + 'changed instance-property %s\n' % name, checks)
            self.assertIn('check: property %s was atomic: Swift properties are not; check that the port stores it in a '
                          'MutableAtomicObject and reads and writes it through its value (concurrency.md section 3), '
                          'or that the dossier shows it was atomic by accident' % name, checks)
            self.assertIn(ATOMIC_CLASS + 'Objective-C ivar _%s (' % name, checks)
        self.assertEqual(checks.count('was atomic: Swift properties are not'), 3, checks)

    def test_storage_and_backing_ivars_are_classified(self):
        expected = section(self.report, 'Expected differences of a move to Swift')
        for name in self.PROPERTIES:
            self.assertIn(ATOMIC_CLASS + 'Swift storage %sStorage (' % name, expected)
            self.assertIn('backing ivar _%s became (none)' % name, expected)
        self.assertEqual(expected.count('it gains N, for nonatomic, which is listed as a check'), 3, expected)
        self.assertIn(ATOMIC_CLASS + 'changed strong-ivar-layout from 0100 to (no value)', expected)

    def test_accessor_encodings_are_unchanged(self):
        for selector in ['-atomicObject', '-setAtomicObject:', '-atomicRect', '-setAtomicRect:',
                         '-atomicCount', '-setAtomicCount:']:
            self.assertNotIn('instance-method %s ' % selector, self.report)


    def test_same_language_atomic_change_still_fails(self):
        # Between two Objective-C snapshots, atomic becoming nonatomic is a
        # failure and never a check: the check is only for a port to Swift.
        before = os.path.join(PAIRS, 'atomic', 'before.txt')
        with open(before) as f:
            text = f.read()
        changed = text.replace('ownership=strong atomic ivar=_atomicObject raw=T@"NSObject",&,V_atomicObject',
                               'ownership=strong nonatomic ivar=_atomicObject raw=T@"NSObject",&,N,V_atomicObject')
        self.assertNotEqual(text, changed)
        with tempfile.TemporaryDirectory(dir=os.path.join(ROOT, 'tmp')) as scratch:
            after = os.path.join(scratch, 'after.txt')
            with open(after, 'w') as f:
                f.write(changed)
            status, report, error = compare(None, before=before, after=after)
        self.assertEqual(status, 1, report + error)
        self.assertIn(ATOMIC_CLASS + 'changed instance-property atomicObject', section(report, 'DIFFERENCES:'))
        self.assertNotIn('CHECK AGAINST THE SOURCE', report)
        self.assertNotIn('was atomic', report)


class FailingPairTest(unittest.TestCase):
    def assert_fails_with(self, pair, *texts):
        status, report, error = compare(pair)
        self.assertEqual(status, 1, report + error)
        self.assertIn('FAIL: the snapshots do not match.', report)
        differences = section(report, 'DIFFERENCES:')
        for text in texts:
            self.assertIn(text, differences)
        return differences

    def test_renamed_class(self):
        self.assert_fails_with('renamed', 'class RuntimeSnapshotPortObjCFixture: only in before',
                               'class RuntimeSnapshotPortSwiftFixture: only in after')

    def test_dropped_method(self):
        differences = self.assert_fails_with('dropped-method', CLASS + 'removed instance-method -charValue types=c16@0:8')
        self.assertEqual(differences.count(CLASS), 1, differences)

    def test_changed_selector_encoding_and_dropped_protocol(self):
        differences = self.assert_fails_with(
            'changed-selector-encoding-protocol',
            CLASS + 'removed instance-method -describeWithPrefix:count: types=@32@0:8@16q24',
            CLASS + 'added instance-method -describe:count: types=@32@0:8@16q24',
            CLASS + 'changed instance-method -intValue\n      before: types=i16@0:8\n      after:  types=q16@0:8',
            CLASS + 'removed protocol RuntimeSnapshotPortFixtureProtocol')
        self.assertEqual(differences.count(CLASS), 4, differences)

    def test_property_became_readonly(self):
        differences = self.assert_fails_with(
            'readonly',
            CLASS + 'removed instance-method -setCount: types=v24@0:8q16',
            CLASS + 'changed instance-property count: became readonly')
        self.assertEqual(differences.count(CLASS), 2, differences)

    def test_load_and_initialize(self):
        self.assert_fails_with(
            'load-initialize',
            'class RuntimeSnapshotPortLoadObjCFixture: removed class-method +initialize: a Swift class cannot implement +initialize',
            'class RuntimeSnapshotPortLoadObjCFixture: removed class-method +load: a Swift class cannot implement +load')
        _, report, _ = compare('load-initialize')
        self.assertIn('class RuntimeSnapshotPortLoadObjCFixture: initializer instance-method -init is in the Swift class', section(report, 'CHECK AGAINST THE SOURCE'))

    def test_atomic_property_that_also_became_readonly(self):
        # Atomic becoming nonatomic alone is a check (AtomicPortTest); with
        # another change to the property it fails, and the failure names
        # both.
        differences = self.assert_fails_with(
            'atomic-readonly',
            ATOMIC_CLASS + 'removed instance-method -setAtomicObject: types=v24@0:8@16',
            ATOMIC_CLASS + 'changed instance-property atomicObject: ')
        self.assertIn('became readonly', differences)
        self.assertIn('atomic became nonatomic', differences)
        self.assertEqual(differences.count(ATOMIC_CLASS), 2, differences)

    def test_renamed_without_objc_name(self):
        self.assert_fails_with('renamed-module', 'class RuntimeSnapshotPortObjCFixture: only in before',
                               'class ModernTests.RuntimeSnapshotPortObjCFixture: only in after')

    def test_kept_init_of_a_port_without_init_is_a_check(self):
        # RuntimeSnapshotPortInitSwiftFixture declares only init(count:), so
        # its -init traps, although the -init line is the same as the
        # Objective-C class's.
        status, report, error = compare('init-stub')
        self.assertEqual(status, 0, report + error)
        checks = section(report, 'CHECK AGAINST THE SOURCE')
        self.assertIn('class RuntimeSnapshotPortInitObjCFixture: initializer instance-method -init is in the Swift class', checks)
        self.assertIn('class RuntimeSnapshotPortInitObjCFixture: initializer instance-method -initWithCount: is in the Swift class', checks)
        self.assertIn("Use of unimplemented initializer", checks)

    def test_reviewers_hand_written_pair(self):
        # Written by hand by the first reviewer: an int * that became a
        # pointer to a 64-bit integer, and a kept -init and -initWithFrame:.
        pair = os.path.join(HERE, 'fixtures', 'runtime_snapshot_compare_handwritten', 'pointer-and-kept-init')
        status, report, error = compare(None, before=os.path.join(pair, 'before.txt'), after=os.path.join(pair, 'after.txt'))
        self.assertEqual(status, 1, report + error)
        self.assertIn('class C: changed instance-method -getCount:\n      before: types=v24@0:8^i16\n      after:  types=v24@0:8^q16',
                      section(report, 'DIFFERENCES:'))
        checks = section(report, 'CHECK AGAINST THE SOURCE')
        self.assertIn('class C: initializer instance-method -init is in the Swift class', checks)
        self.assertIn('class C: initializer instance-method -initWithFrame: is in the Swift class', checks)

    def test_swift_to_objective_c_gets_no_verdict(self):
        status, report, _ = compare('faithful', before=os.path.join(PAIRS, 'faithful', 'after.txt'),
                                    after=os.path.join(PAIRS, 'faithful', 'before.txt'))
        self.assertEqual(status, 1, report)
        self.assertIn('NO VERDICT for these classes:\n  class RuntimeSnapshotPortObjCFixture changed language from swift to objc', report)


OVERRIDE_PAIR = os.path.join(HERE, 'fixtures', 'runtime_snapshot_compare_handwritten', 'swift-override-property')
PANEL = 'class iTermFocusablePanel: '
OVERRIDE_HEADING = 'readonly property listed over an existing getter'
KEY_PROPERTY = ('  instance-property canBecomeKeyWindow type=B ownership=assign nonatomic readonly ivar= '
                'raw=TB,N,R\n')
KEY_GETTER = '  instance-method -canBecomeKeyWindow types=B16@0:8\n'


class SwiftOverridePropertyTest(unittest.TestCase):
    """A Swift class that overrides inherited getters, which the SDK imports
    as properties, with `override var` lists readonly property entries the
    Objective-C class did not (the port of iTermFocusablePanel). Such an
    entry is expected when the getter is the same method in both snapshots;
    the orchestrator's decision of 2026-11-26, open to the owner. The pair
    is written by hand in the shape of that port's snapshots."""

    def setUp(self):
        os.makedirs(os.path.join(ROOT, 'tmp'), exist_ok=True)
        self.scratch = tempfile.TemporaryDirectory(dir=os.path.join(ROOT, 'tmp'))
        with open(os.path.join(OVERRIDE_PAIR, 'before.txt')) as f:
            self.before = f.read()
        with open(os.path.join(OVERRIDE_PAIR, 'after.txt')) as f:
            self.after = f.read()

    def tearDown(self):
        self.scratch.cleanup()

    def run_pair(self, before, after):
        paths = []
        for label, text in (('before', before), ('after', after)):
            path = os.path.join(self.scratch.name, label + '.txt')
            with open(path, 'w') as f:
                f.write(text)
            paths.append(path)
        return compare(None, before=paths[0], after=paths[1])

    def assert_key_property_fails(self, before, after):
        self.assertNotEqual(before + after, self.before + self.after)
        status, report, error = self.run_pair(before, after)
        self.assertEqual(status, 1, report + error)
        self.assertIn(PANEL + 'added instance-property canBecomeKeyWindow', section(report, 'DIFFERENCES:'))
        return report

    def test_real_shape_passes_with_the_properties_expected(self):
        status, report, error = self.run_pair(self.before, self.after)
        self.assertEqual(status, 0, report + error)
        self.assertNotIn('DIFFERENCES:', report)
        expected = section(report, 'Expected differences of a move to Swift')
        for name in ['acceptsFirstResponder', 'canBecomeKeyWindow', 'canBecomeMainWindow']:
            self.assertIn(PANEL + 'added instance-property %s type=B ' % name, expected)
        self.assertEqual(expected.count(OVERRIDE_HEADING), 3, expected)

    def test_already_swift_passes(self):
        before = self.before.replace('language objc', 'language swift')
        status, report, error = self.run_pair(before, self.after)
        self.assertEqual(status, 0, report + error)
        self.assertEqual(report.count(OVERRIDE_HEADING), 3, report)

    def test_readwrite_property_fails(self):
        after = self.after.replace(KEY_PROPERTY, KEY_PROPERTY.replace(' readonly', '').replace(',R', ''))
        self.assert_key_property_fails(self.before, after)

    def test_custom_setter_fails(self):
        after = self.after.replace(KEY_PROPERTY, KEY_PROPERTY.replace(' ivar=', ' setter=setKey: ivar='))
        self.assert_key_property_fails(self.before, after)

    def test_getter_new_in_after_fails(self):
        report = self.assert_key_property_fails(self.before.replace(KEY_GETTER, ''), self.after)
        self.assertIn(PANEL + 'added instance-method -canBecomeKeyWindow', section(report, 'DIFFERENCES:'))

    def test_getter_with_another_encoding_before_fails(self):
        before = self.before.replace(KEY_GETTER, KEY_GETTER.replace('B16', 'c16'))
        report = self.assert_key_property_fails(before, self.after)
        self.assertIn(PANEL + 'changed instance-method -canBecomeKeyWindow', section(report, 'DIFFERENCES:'))

    def test_type_that_is_not_the_getters_return_fails(self):
        after = self.after.replace(KEY_PROPERTY, KEY_PROPERTY.replace('type=B', 'type=q').replace('TB', 'Tq'))
        self.assert_key_property_fails(self.before, after)

    def test_class_still_objc_fails(self):
        after = self.after.replace('language swift', 'language objc')
        report = self.assert_key_property_fails(self.before, after)
        self.assertNotIn(OVERRIDE_HEADING, report)

    def test_removed_property_fails(self):
        before = self.after.replace('language swift', 'language objc')
        after = self.after.replace(KEY_PROPERTY, '')
        self.assertNotEqual(after, self.after)
        status, report, error = self.run_pair(before, after)
        self.assertEqual(status, 1, report + error)
        self.assertIn(PANEL + 'removed instance-property canBecomeKeyWindow', section(report, 'DIFFERENCES:'))


SYSTEM_DUPLICATES = os.path.join(HERE, 'fixtures', 'runtime_snapshot_system_duplicates')
IGNORED_HEADING = 'Duplicates present in both snapshots, not from this app: ignored'
ENCODE_SYSTEM = '  instance-method -encodeWithCoder: types=v24@0:8@16 image=Foundation\n'
ENCODE_OWN = '  instance-method -encodeWithCoder: types=v24@0:8@16\n'
ENCODE_DUP = '  DUPLICATE instance-method -encodeWithCoder: count=2\n'
HEADER = ('# Objective-C runtime snapshot, format 3\narchitecture arm64\n'
          'build-configuration Development\nbuild-variant ASan\n')


def minimal_section(name, image, *members):
    body = ['language objc', 'superclass NSObject', 'image ' + image, 'ivar-arc-flag unknown',
            'strong-ivar-layout', 'weak-ivar-layout'] + list(members)
    return 'class %s\n' % name + ''.join('  %s\n' % line for line in body) + 'end class %s\n' % name


class SystemDuplicatesTest(unittest.TestCase):
    """A duplicate fails only when it is new or changed between the snapshots
    or has an entry from the app's own image (the owner, 2026-11-25:
    “Yes, of course”). The real pair is NSLocale's snapshot from a parked
    port, whose method list holds -initWithCoder: and -encodeWithCoder:
    twice (once image=Foundation, once in the class's own image,
    CoreFoundation), byte-identical before and after."""

    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory()
        with open(os.path.join(SYSTEM_DUPLICATES, 'before.txt')) as f:
            self.real = f.read()

    def tearDown(self):
        self.scratch.cleanup()

    def run_pair(self, before, after):
        paths = []
        for label, text in (('before', before), ('after', after)):
            path = os.path.join(self.scratch.name, label + '.txt')
            with open(path, 'w') as f:
                f.write(text)
            paths.append(path)
        return compare(None, before=paths[0], after=paths[1])

    def test_real_pair_passes_and_reports_the_ignored_duplicates(self):
        status, report, error = compare(None, before=os.path.join(SYSTEM_DUPLICATES, 'before.txt'),
                                        after=os.path.join(SYSTEM_DUPLICATES, 'after.txt'))
        self.assertEqual(status, 0, report + error)
        self.assertIn('PASS: the snapshots match.', report)
        self.assertNotIn('DUPLICATES (', report)
        ignored = section(report, IGNORED_HEADING)
        self.assertIn('class NSLocale: DUPLICATE instance-method -encodeWithCoder: count=2', ignored)
        self.assertIn('class NSLocale: DUPLICATE instance-method -initWithCoder: count=2', ignored)
        self.assertIn('images CoreFoundation, Foundation', ignored)

    def test_self_comparison_passes(self):
        status, report, _ = self.run_pair(self.real, self.real)
        self.assertEqual(status, 0, report)

    def test_duplicate_only_in_after_fails(self):
        before = self.real.replace(ENCODE_DUP, '').replace(ENCODE_OWN, '')
        status, report, _ = self.run_pair(before, self.real)
        self.assertEqual(status, 1, report)
        self.assertIn('after: class NSLocale: DUPLICATE instance-method -encodeWithCoder: count=2',
                      section(report, 'DUPLICATES ('))
        self.assertNotIn('before: class NSLocale: DUPLICATE instance-method -encodeWithCoder:', report)
        # The other, unchanged duplicate is still only reported.
        self.assertIn('-initWithCoder:', section(report, IGNORED_HEADING))

    def test_duplicate_only_in_before_fails(self):
        after = self.real.replace(ENCODE_DUP, '').replace(ENCODE_OWN, '')
        status, report, _ = self.run_pair(self.real, after)
        self.assertEqual(status, 1, report)
        self.assertIn('before: class NSLocale: DUPLICATE instance-method -encodeWithCoder: count=2',
                      section(report, 'DUPLICATES ('))

    def test_count_change_fails(self):
        after = self.real.replace(ENCODE_DUP, ENCODE_DUP.replace('count=2', 'count=3')).replace(
            ENCODE_OWN, ENCODE_OWN + '  instance-method -encodeWithCoder: types=v24@0:8@16 image=Translation\n')
        status, report, _ = self.run_pair(self.real, after)
        self.assertEqual(status, 1, report)
        duplicates = section(report, 'DUPLICATES (')
        self.assertIn('before: class NSLocale: DUPLICATE instance-method -encodeWithCoder: count=2', duplicates)
        self.assertIn('after: class NSLocale: DUPLICATE instance-method -encodeWithCoder: count=3', duplicates)

    def test_changed_image_fails(self):
        after = self.real.replace(ENCODE_SYSTEM, ENCODE_SYSTEM.replace('Foundation', 'Translation'))
        status, report, _ = self.run_pair(self.real, after)
        self.assertEqual(status, 1, report)
        self.assertIn('DUPLICATE instance-method -encodeWithCoder: count=2', section(report, 'DUPLICATES ('))

    def test_app_image_entry_identical_in_both_still_fails(self):
        # A category of the app colliding with a system method: identical in
        # both snapshots, but one entry is the app's own code.
        own = self.real.replace(ENCODE_SYSTEM, ENCODE_SYSTEM.replace('image=Foundation', 'image=iTerm2.debug.dylib'))
        status, report, _ = self.run_pair(own, own)
        self.assertEqual(status, 1, report)
        duplicates = section(report, 'DUPLICATES (')
        self.assertIn('before: class NSLocale: DUPLICATE instance-method -encodeWithCoder: count=2', duplicates)
        self.assertIn('after: class NSLocale: DUPLICATE instance-method -encodeWithCoder: count=2', duplicates)
        self.assertNotIn('-encodeWithCoder:', section(report, IGNORED_HEADING))

    def test_app_class_duplicate_identical_in_both_still_fails(self):
        # A port that defines a method twice: the entries carry no image=, so
        # they are in the class's own image, the app's.
        for image in ['iTerm2.debug.dylib', 'iTerm2', 'ModernTests', 'BetterFontPicker']:
            text = HEADER + minimal_section('C', image, 'DUPLICATE instance-method -foo count=2',
                                            'instance-method -foo types=v16@0:8',
                                            'instance-method -foo types=v16@0:8')
            status, report, _ = self.run_pair(text, text)
            self.assertEqual(status, 1, image + '\n' + report)
            self.assertIn('before: class C: DUPLICATE instance-method -foo count=2', section(report, 'DUPLICATES ('))

    def test_entry_in_no_binary_is_treated_as_the_apps(self):
        text = HEADER + minimal_section('C', 'Foundation', 'DUPLICATE instance-method -foo count=2',
                                        'instance-method -foo types=v16@0:8',
                                        'instance-method -foo types=v16@0:8 image=')
        status, report, _ = self.run_pair(text, text)
        self.assertEqual(status, 1, report)

    def test_system_class_duplicate_identical_in_both_passes(self):
        text = HEADER + minimal_section('C', 'Foundation', 'DUPLICATE class-method +foo count=2',
                                        'class-method +foo types=v16@0:8',
                                        'class-method +foo types=v16@0:8 image=AppKit')
        status, report, _ = self.run_pair(text, text)
        self.assertEqual(status, 0, report)
        self.assertIn('class C: DUPLICATE class-method +foo count=2', section(report, IGNORED_HEADING))

    def test_undeclared_repeat_still_fails(self):
        # A repeated method with no DUPLICATE line is a malformed snapshot.
        text = HEADER + minimal_section('C', 'Foundation', 'instance-method -foo types=v16@0:8',
                                        'instance-method -foo types=v16@0:8 image=AppKit')
        status, report, _ = self.run_pair(text, text)
        self.assertEqual(status, 1, report)
        self.assertIn('appears 2 times with no DUPLICATE line', section(report, 'DUPLICATES ('))

    PROPERTY_A = 'instance-property p type=@"NSString" ownership=copy nonatomic ivar= raw=T@"NSString",C,N'
    PROPERTY_B = 'instance-property p type=@"NSString" ownership=strong nonatomic ivar= raw=T@"NSString",&,N'

    def test_property_duplicate_in_system_class_identical_in_both_passes(self):
        text = HEADER + minimal_section('C', 'Foundation', 'DUPLICATE instance-property p count=2',
                                        self.PROPERTY_A, self.PROPERTY_B)
        status, report, _ = self.run_pair(text, text)
        self.assertEqual(status, 0, report)
        self.assertIn('class C: DUPLICATE instance-property p count=2', section(report, IGNORED_HEADING))

    def test_property_duplicate_only_in_after_fails(self):
        before = HEADER + minimal_section('C', 'Foundation', self.PROPERTY_A)
        after = HEADER + minimal_section('C', 'Foundation', 'DUPLICATE instance-property p count=2',
                                         self.PROPERTY_A, self.PROPERTY_B)
        status, report, _ = self.run_pair(before, after)
        self.assertEqual(status, 1, report)
        self.assertIn('after: class C: DUPLICATE instance-property p count=2', section(report, 'DUPLICATES ('))

    def test_property_duplicate_in_app_class_identical_in_both_fails(self):
        text = HEADER + minimal_section('C', 'iTerm2.debug.dylib', 'DUPLICATE instance-property p count=2',
                                        self.PROPERTY_A, self.PROPERTY_B)
        status, report, _ = self.run_pair(text, text)
        self.assertEqual(status, 1, report)


LOAD_CLASS = 'RuntimeSnapshotPortLoadObjCFixture'
PORT_CLASS = 'RuntimeSnapshotPortObjCFixture'
DEALLOC = '  instance-method -dealloc types=v16@0:8 also-implemented-by=-NSObject\n'
CHAR_VALUE = '  instance-method -charValue types=c16@0:8\n'


class DroppedMethodTest(unittest.TestCase):
    """A port drops -dealloc (the Swift class has no deinit), +initialize or
    +load, which a Swift class cannot implement. Each such drop fails the
    comparison unless the commit message given with --message names it on a
    Swift-Port-Dropped line, which makes exactly that drop an item to check
    against the source (the owner, 2026-12-19; phase0.md section 9). The
    +load and +initialize pair is real; the -dealloc pairs are real pairs
    with a -dealloc line, as the runtime lists one, added to the before
    snapshot."""

    def setUp(self):
        os.makedirs(os.path.join(ROOT, 'tmp'), exist_ok=True)
        self.scratch = tempfile.TemporaryDirectory(dir=os.path.join(ROOT, 'tmp'))

    def tearDown(self):
        self.scratch.cleanup()

    def write(self, name, text):
        path = os.path.join(self.scratch.name, name)
        with open(path, 'w') as f:
            f.write(text)
        return path

    def message(self, *lines, newline='\n'):
        # The lines go in a paragraph of their own, before the trailer's.
        text = 'Port a class to Swift\n\nBody.\n\n' + ''.join(l + '\n' for l in lines) + '\nSwift-Port: X kind=port\n'
        path = os.path.join(self.scratch.name, 'message.txt')
        with open(path, 'w', newline='') as f:
            f.write(text.replace('\n', newline))
        return path

    def dealloc_pair(self, pair):
        """The paths of a real pair whose before snapshot also lists -dealloc."""
        with open(os.path.join(PAIRS, pair, 'before.txt')) as f:
            text = f.read()
        self.assertIn(CHAR_VALUE, text)
        before = self.write(pair + '-before.txt', text.replace(CHAR_VALUE, DEALLOC + CHAR_VALUE))
        return before, os.path.join(PAIRS, pair, 'after.txt')

    def test_dropped_dealloc_fails_without_a_line(self):
        before, after = self.dealloc_pair('faithful')
        status, report, error = compare(None, before=before, after=after)
        self.assertEqual(status, 1, report + error)
        self.assertIn(CLASS + 'removed instance-method -dealloc: Swift lists -dealloc only for a class that declares '
                      'deinit', section(report, 'DIFFERENCES:'))
        # A message without the line changes nothing.
        status, report, error = compare(None, before=before, after=after, message=self.message())
        self.assertEqual(status, 1, report + error)
        self.assertIn(CLASS + 'removed instance-method -dealloc', section(report, 'DIFFERENCES:'))

    def test_dropped_dealloc_is_a_check_with_its_line(self):
        before, after = self.dealloc_pair('faithful')
        message = self.message('Swift-Port-Dropped: -[%s dealloc]: nothing left to do' % PORT_CLASS)
        status, report, error = compare(None, before=before, after=after, message=message)
        self.assertEqual(status, 0, report + error)
        self.assertNotIn('DIFFERENCES:', report)
        self.assertIn('with 15 items to check against the source', report)
        checks = section(report, 'CHECK AGAINST THE SOURCE')
        self.assertIn(CLASS + 'removed instance-method -dealloc: the commit message says: nothing left to do\n'
                      '      check: Swift lists -dealloc only for a class that declares deinit; check against the '
                      'deleted Objective-C that everything -dealloc did besides releasing is done elsewhere or no '
                      'longer needed: observers removed, timers invalidated, C memory freed, delegates and data '
                      'sources cleared', checks)

    def test_dropped_load_and_initialize_are_checks_with_their_lines(self):
        message = self.message('Swift-Port-Dropped: +[%s initialize]: a static let read by each class method' % LOAD_CLASS,
                               'Swift-Port-Dropped: +[%s load]: an explicit call in applicationWillFinishLaunching' % LOAD_CLASS)
        status, report, error = compare('load-initialize', message=message)
        self.assertEqual(status, 0, report + error)
        self.assertNotIn('DIFFERENCES:', report)
        checks = section(report, 'CHECK AGAINST THE SOURCE')
        self.assertIn('class %s: removed class-method +initialize: the commit message says its work went to: a static '
                      'let read by each class method\n' % LOAD_CLASS, checks)
        self.assertIn('runs no later than the first use that +initialize prepared for\n', checks)
        self.assertIn('class %s: removed class-method +load: the commit message says its work went to: an explicit '
                      'call in applicationWillFinishLaunching\n' % LOAD_CLASS, checks)
        self.assertIn('runs no later than the first use that +load prepared for, and that nothing depended on +load '
                      'running before main', checks)

    def test_an_indented_line_is_not_read(self):
        # A message describing the form quotes it indented; such a line
        # records nothing, so the drop still fails, and is no error.
        before, after = self.dealloc_pair('faithful')
        for indent in ('  ', '\t'):
            message = self.message(indent + 'Swift-Port-Dropped: -[%s dealloc]: nothing left to do' % PORT_CLASS,
                                   indent + 'Swift-Port-Dropped: -[Class dealloc]: an example of the form')
            status, report, error = compare(None, before=before, after=after, message=message)
            self.assertEqual(status, 1, report + error)
            self.assertIn(CLASS + 'removed instance-method -dealloc: Swift lists -dealloc only',
                          section(report, 'DIFFERENCES:'))

    def test_line_endings_other_than_a_line_feed(self):
        # In Swift "\r\n" is one Character, so a split on "\n" alone would
        # read a CRLF message as one line.
        for newline in ('\r\n', '\r'):
            message = self.message('Swift-Port-Dropped: +[%s load]: x' % LOAD_CLASS,
                                   'Swift-Port-Dropped: +[%s initialize]: y' % LOAD_CLASS, newline=newline)
            with open(message, 'rb') as f:
                self.assertIn(newline.encode() + b'Swift-Port-Dropped', f.read())
            status, report, error = compare('load-initialize', message=message)
            self.assertEqual(status, 0, repr(newline) + report + error)
            checks = section(report, 'CHECK AGAINST THE SOURCE')
            self.assertIn('class %s: removed class-method +load: the commit message says its work went to: x\n'
                          % LOAD_CLASS, checks)
            self.assertIn('class %s: removed class-method +initialize: the commit message says its work went to: y\n'
                          % LOAD_CLASS, checks)

    def test_a_wrapped_reason_reads_its_first_line(self):
        # The line after the reason, at the margin, is prose: neither part
        # of the reason nor a malformed line.
        before, after = self.dealloc_pair('faithful')
        message = self.message('Swift-Port-Dropped: -[%s dealloc]: nothing left to do, since it only' % PORT_CLASS,
                               'released its ivars')
        status, report, error = compare(None, before=before, after=after, message=message)
        self.assertEqual(status, 0, report + error)
        self.assertIn(CLASS + 'removed instance-method -dealloc: the commit message says: nothing left to do, since '
                      'it only\n', section(report, 'CHECK AGAINST THE SOURCE'))

    def test_a_drop_named_for_one_class_leaves_another_class_failing(self):
        # Two ported classes in one snapshot pair both drop -dealloc; the
        # line names one, so the other's drop still fails.
        def sections(path, insert_before=None):
            with open(path) as f:
                text = f.read()
            if insert_before:
                self.assertIn(insert_before, text)
                text = text.replace(insert_before, DEALLOC + insert_before)
            start = text.index('class ')
            return text[:start], text[start:]
        header, port_before = sections(os.path.join(PAIRS, 'faithful', 'before.txt'), CHAR_VALUE)
        _, port_after = sections(os.path.join(PAIRS, 'faithful', 'after.txt'))
        _, load_before = sections(os.path.join(PAIRS, 'load-initialize', 'before.txt'),
                                  '  instance-method -method ')
        _, load_after = sections(os.path.join(PAIRS, 'load-initialize', 'after.txt'))
        before = self.write('two-before.txt', header + load_before + port_before)
        after = self.write('two-after.txt', header + load_after + port_after)
        message = self.message('Swift-Port-Dropped: -[%s dealloc]: nothing left to do' % PORT_CLASS,
                               'Swift-Port-Dropped: +[%s load]: x' % LOAD_CLASS,
                               'Swift-Port-Dropped: +[%s initialize]: y' % LOAD_CLASS)
        status, report, error = compare(None, before=before, after=after, message=message)
        self.assertEqual(status, 1, report + error)
        differences = section(report, 'DIFFERENCES:')
        self.assertIn('class %s: removed instance-method -dealloc: Swift lists -dealloc only' % LOAD_CLASS,
                      differences)
        self.assertEqual(len([l for l in differences.split('\n') if l.startswith('  class ')]), 1, differences)
        self.assertIn(CLASS + 'removed instance-method -dealloc: the commit message says: nothing left to do',
                      section(report, 'CHECK AGAINST THE SOURCE'))

    def test_only_the_named_drop_becomes_a_check(self):
        for named, unnamed in (('initialize', 'load'), ('load', 'initialize')):
            message = self.message('Swift-Port-Dropped: +[%s %s]: somewhere else' % (LOAD_CLASS, named))
            status, report, error = compare('load-initialize', message=message)
            self.assertEqual(status, 1, report + error)
            differences = section(report, 'DIFFERENCES:')
            self.assertIn('class %s: removed class-method +%s: a Swift class cannot implement +%s'
                          % (LOAD_CLASS, unnamed, unnamed), differences)
            self.assertNotIn('+' + named, differences)
            self.assertIn('class %s: removed class-method +%s: the commit message says its work went to: somewhere '
                          'else' % (LOAD_CLASS, named), section(report, 'CHECK AGAINST THE SOURCE'))

    def test_another_failure_in_the_same_comparison_still_fails(self):
        before, after = self.dealloc_pair('dropped-method')
        message = self.message('Swift-Port-Dropped: -[%s dealloc]: nothing left to do' % PORT_CLASS)
        status, report, error = compare(None, before=before, after=after, message=message)
        self.assertEqual(status, 1, report + error)
        differences = section(report, 'DIFFERENCES:')
        self.assertIn(CLASS + 'removed instance-method -charValue types=c16@0:8', differences)
        self.assertNotIn('-dealloc', differences)
        self.assertIn(CLASS + 'removed instance-method -dealloc: the commit message says: nothing left to do',
                      section(report, 'CHECK AGAINST THE SOURCE'))

    def assert_error(self, pair, line, *texts, before=None, after=None):
        status, report, error = compare(pair, before=before, after=after, message=self.message(line))
        self.assertEqual(status, 2, report + error)
        for text in texts:
            self.assertIn(text, report + error)
        return report + error

    def test_a_line_for_a_drop_that_did_not_happen_is_an_error(self):
        # The faithful port has no -dealloc on either side.
        self.assert_error('faithful', 'Swift-Port-Dropped: -[%s dealloc]: nothing left to do' % PORT_CLASS,
                          'names a drop that did not happen: the before snapshot has no instance-method -dealloc '
                          'for class %s' % PORT_CLASS, 'ERROR: the inputs cannot be compared.')
        # The method is still listed after the port.
        with open(os.path.join(PAIRS, 'load-initialize', 'after.txt')) as f:
            text = f.read()
        load = '  class-method +load types=v16@0:8 also-implemented-by=+NSObject\n'
        kept = text.replace('  instance-method -init ', load + '  instance-method -init ')
        self.assertNotEqual(kept, text)
        self.assert_error(None, 'Swift-Port-Dropped: +[%s load]: nowhere' % LOAD_CLASS,
                          'the after snapshot still has class-method +load for class %s' % LOAD_CLASS,
                          before=os.path.join(PAIRS, 'load-initialize', 'before.txt'),
                          after=self.write('after-with-load.txt', kept))
        # A class not in the snapshots.
        self.assert_error('load-initialize', 'Swift-Port-Dropped: +[NoSuchClass load]: nowhere',
                          'class NoSuchClass is not in the before snapshot')

    def test_a_line_for_a_class_that_stayed_in_objective_c_is_an_error(self):
        with open(os.path.join(PAIRS, 'load-initialize', 'after.txt')) as f:
            after = self.write('after.txt', f.read().replace('language swift', 'language objc'))
        self.assert_error(None, 'Swift-Port-Dropped: +[%s load]: nowhere' % LOAD_CLASS,
                          'class %s did not move from Objective-C to Swift (language objc before, objc after)'
                          % LOAD_CLASS,
                          before=os.path.join(PAIRS, 'load-initialize', 'before.txt'), after=after)

    def test_a_line_for_another_method_is_an_error(self):
        out = self.assert_error('dropped-method', 'Swift-Port-Dropped: -[%s charValue]: not needed' % PORT_CLASS,
                                'names -[%s charValue], but only -dealloc, +initialize and +load can be recorded '
                                'as dropped' % PORT_CLASS)
        self.assertNotIn('PASS', out)
        # The right method with the wrong sign is another method too.
        self.assert_error('load-initialize', 'Swift-Port-Dropped: -[%s load]: x' % LOAD_CLASS,
                          'names -[%s load], but only' % LOAD_CLASS)

    def test_malformed_and_repeated_lines_are_errors(self):
        for line, text in [
                ('Swift-Port-Dropped: -[%s dealloc]:' % PORT_CLASS, 'with no reason'),
                ('Swift-Port-Dropped: -[%s dealloc]:   ' % PORT_CLASS, 'with no reason'),
                ('Swift-Port-Dropped: -[%s dealloc] nothing left to do' % PORT_CLASS, 'is not of the form'),
                ('Swift-Port-Dropped -[%s dealloc]: nothing left to do' % PORT_CLASS, 'is not of the form'),
                ('swift-port-dropped: -[%s dealloc]: nothing left to do' % PORT_CLASS, 'is not of the form'),
                ('Swift-Port-Dropped: [%s dealloc]: nothing left to do' % PORT_CLASS, 'is not of the form'),
                ('Swift-Port-Dropped: -[%s  dealloc]: nothing left to do' % PORT_CLASS, 'is not of the form'),
                ('Swift-Port-Dropped: -[dealloc]: nothing left to do', 'is not of the form')]:
            before, after = self.dealloc_pair('faithful')
            self.assert_error(None, line, text, before=before, after=after)
        before, after = self.dealloc_pair('faithful')
        status, report, error = compare(None, before=before, after=after, message=self.message(
            'Swift-Port-Dropped: -[%s dealloc]: nothing left to do' % PORT_CLASS,
            'Swift-Port-Dropped: -[%s dealloc]: nothing at all' % PORT_CLASS))
        self.assertEqual(status, 2, report + error)
        self.assertIn('names -[%s dealloc] a second time' % PORT_CLASS, error)

    def test_usage(self):
        before, after = self.dealloc_pair('faithful')
        for args in (['--message'], ['--message', before, after], ['--msg', before, before, after]):
            result = subprocess.run([TOOL] + args, capture_output=True, text=True, timeout=600)
            self.assertEqual(result.returncode, 2, result.stdout + result.stderr)


class ExtensionPropertyOrderTest(unittest.TestCase):
    """A property on a class that stays in Objective-C (for example, a category
    property moved to a Swift extension) passes when every decoded attribute
    matches and raw= lists the exact same non-repeated attribute codes in
    another order (TB,R,N -> TB,N,R)."""

    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory()

    def tearDown(self):
        self.scratch.cleanup()

    def run_pair(self, before_member, after_member):
        paths = []
        for label, member in (('before', before_member), ('after', after_member)):
            path = os.path.join(self.scratch.name, label + '.txt')
            with open(path, 'w') as f:
                f.write(HEADER + minimal_section('iTermGitState', 'iTerm2.debug.dylib', member))
            paths.append(path)
        return compare(None, before=paths[0], after=paths[1])

    def test_reordered_instance_and_class_property_raw_codes_pass(self):
        for kind in ('instance-property', 'class-property'):
            before = '%s age type=B ownership=assign nonatomic readonly ivar= raw=TB,R,N' % kind
            after = '%s age type=B ownership=assign nonatomic readonly ivar= raw=TB,N,R' % kind
            status, report, error = self.run_pair(before, after)
            self.assertEqual(status, 0, kind + '\n' + report + error)
            self.assertNotIn('DIFFERENCES:', report)
            self.assertIn('PASS: the snapshots match.', report)
            expected = section(report, 'Expected differences of a move to Swift:')
            self.assertIn('class iTermGitState: changed %s age' % kind, expected)
            self.assertIn('expected because:', expected)
            self.assertIn('the attribute string differs only in code order (raw=)', expected)

        # Reordered codes without a leading T code (both omit T and decode type=).
        status, report, error = self.run_pair(
            'instance-property bare type= ownership=unrecorded nonatomic readonly ivar= raw=R,N',
            'instance-property bare type= ownership=unrecorded nonatomic readonly ivar= raw=N,R',
        )
        self.assertEqual(status, 0, report + error)
        self.assertNotIn('DIFFERENCES:', report)

        # Reordered codes with an empty leading T code (both decode type=).
        status, report, error = self.run_pair(
            'instance-property emptytype type= ownership=unrecorded nonatomic readonly ivar= raw=T,R,N',
            'instance-property emptytype type= ownership=unrecorded nonatomic readonly ivar= raw=T,N,R',
        )
        self.assertEqual(status, 0, report + error)
        self.assertNotIn('DIFFERENCES:', report)

    def test_reordered_raw_codes_with_commas_in_type_encoding_pass(self):
        cases = [
            ('instance-property pair type={pair<int,Node>=ii} ownership=assign nonatomic readonly ivar= '
             'raw=T{pair<int,Node>=ii},R,N',
             'instance-property pair type={pair<int,Node>=ii} ownership=assign nonatomic readonly ivar= '
             'raw=T{pair<int,Node>=ii},N,R'),
            ('instance-property nested type={o={i=[2(u=i,c)]}} ownership=assign nonatomic readonly ivar= '
             'raw=T{o={i=[2(u=i,c)]}},R,N',
             'instance-property nested type={o={i=[2(u=i,c)]}} ownership=assign nonatomic readonly ivar= '
             'raw=T{o={i=[2(u=i,c)]}},N,R'),
            ('instance-property thing type=@"NS,Thing" ownership=strong nonatomic ivar= raw=T@"NS,Thing",&,N',
             'instance-property thing type=@"NS,Thing" ownership=strong nonatomic ivar= raw=T@"NS,Thing",N,&'),
        ]
        for before, after in cases:
            with self.subTest(before=before):
                status, report, error = self.run_pair(before, after)
                self.assertEqual(status, 0, before + '\n' + report + error)
                self.assertNotIn('DIFFERENCES:', report)

    def test_non_order_raw_differences_still_fail(self):
        cases = [
            # Decoded field differs while raw= only reorders codes (isolates decoded-field equality).
            ('decoded-field-only-diff',
             'instance-property p type=B ownership=assign nonatomic readonly ivar= raw=TB,R,N',
             'instance-property p type=B ownership=assign nonatomic ivar= raw=TB,N,R'),
            # Different raw T type text while decoded fields stay equal (with and without extra codes).
            ('different-raw-type-with-codes',
             'instance-property p type=B ownership=assign nonatomic readonly ivar= raw=TB,R,N',
             'instance-property p type=B ownership=assign nonatomic readonly ivar= raw=Tq,N,R'),
            ('different-raw-type-only',
             'instance-property p type=B ownership=assign nonatomic readonly ivar= raw=TB',
             'instance-property p type=B ownership=assign nonatomic readonly ivar= raw=Tq'),
            # Different quoted class name inside raw T while decoded type= stays equal.
            ('different-raw-class-name',
             'instance-property p type=@"NSString" ownership=strong nonatomic ivar= raw=T@"NSString",&,N',
             'instance-property p type=@"NSString" ownership=strong nonatomic ivar= raw=T@"NSNumber",N,&'),
            # Non-empty code payload differs (last and first payload characters) while decoded fields stay equal.
            ('changed-code-payload',
             'instance-property p type=B ownership=assign nonatomic readonly getter=isA ivar= raw=TB,R,N,GisA',
             'instance-property p type=B ownership=assign nonatomic readonly getter=isA ivar= raw=TB,N,R,GisB'),
            ('changed-payload-first-character',
             'instance-property p type=B ownership=assign nonatomic readonly ivar= raw=TB,R,N,GisA',
             'instance-property p type=B ownership=assign nonatomic readonly ivar= raw=TB,N,R,GasA'),
            # Type-only raw attribute string vs an added trailing code (non-empty and empty T).
            ('type-only-vs-added-code',
             'instance-property p type=C ownership=assign nonatomic readonly ivar= raw=TC',
             'instance-property p type=C ownership=assign nonatomic readonly ivar= raw=TC,C'),
            ('empty-type-vs-added-code',
             'instance-property p type= ownership=unrecorded nonatomic readonly ivar= raw=T',
             'instance-property p type= ownership=unrecorded nonatomic readonly ivar= raw=T,N'),
            # Absent V code vs empty V code (both decode as ivar=).
            ('absent-vs-empty-ivar',
             'instance-property p type=B ownership=assign nonatomic readonly ivar= raw=TB,R,N',
             'instance-property p type=B ownership=assign nonatomic readonly ivar= raw=TB,N,R,V'),
            # Undecoded attribute code dropped.
            ('undecoded-code-dropped',
             'instance-property p type=B ownership=assign nonatomic readonly ivar= raw=TB,R,N,P',
             'instance-property p type=B ownership=assign nonatomic readonly ivar= raw=TB,N,R'),
            # Duplicate code vs single code (middle and last position).
            ('repeated-code-duplicate',
             'instance-property p type=B ownership=assign nonatomic readonly ivar= raw=TB,N,N,R',
             'instance-property p type=B ownership=assign nonatomic readonly ivar= raw=TB,N,R'),
            ('repeated-code-last',
             'instance-property p type=B ownership=assign nonatomic readonly ivar= raw=TB,R,N,N',
             'instance-property p type=B ownership=assign nonatomic readonly ivar= raw=TB,N,R'),
            # Repeated code reordered (runtime reads first occurrence).
            ('repeated-code-reordered',
             'instance-property p type=q ownership=assign atomic getter=first ivar= raw=Tq,Gfirst,Gsecond',
             'instance-property p type=q ownership=assign atomic getter=first ivar= raw=Tq,Gsecond,Gfirst'),
            # Mismatched closing delimiter inside T ({ closed by ]).
            ('mismatched-delimiter',
             'instance-property p type= ownership=unrecorded nonatomic readonly ivar= raw=T{P=i],R,N',
             'instance-property p type= ownership=unrecorded nonatomic readonly ivar= raw=T{P=i],N,R'),
            # Stray closing delimiter with empty stack in T (isolates empty-stack underflow check).
            ('stray-closing-delimiter',
             'instance-property p type= ownership=unrecorded nonatomic readonly ivar= raw=T},R,N',
             'instance-property p type= ownership=unrecorded nonatomic readonly ivar= raw=T},N,R'),
            # Unclosed opening delimiter in T still reports a difference (commas stay inside T).
            ('unclosed-opening-delimiter',
             'instance-property p type= ownership=unrecorded nonatomic readonly ivar= raw=T{P=i,R,N',
             'instance-property p type= ownership=unrecorded nonatomic readonly ivar= raw=T{P=i,N,R'),
            # Leading stray closer followed by unclosed opener in T.
            ('underflow-then-open',
             'instance-property p type= ownership=unrecorded nonatomic readonly ivar= raw=T}{,R,N',
             'instance-property p type= ownership=unrecorded nonatomic readonly ivar= raw=T}{,N,R'),
            # Unbalanced quote in T.
            ('unbalanced-quote',
             'instance-property p type= ownership=unrecorded nonatomic ivar= raw=T@"NSObject,&,N',
             'instance-property p type= ownership=unrecorded nonatomic ivar= raw=T@"NSObject,N,&'),
            # Trailing comma.
            ('trailing-comma',
             'instance-property p type=B ownership=assign nonatomic readonly ivar= raw=TB,R,N,',
             'instance-property p type=B ownership=assign nonatomic readonly ivar= raw=TB,N,R'),
            # Empty code between commas (one side and both sides).
            ('empty-code',
             'instance-property p type=B ownership=assign nonatomic readonly ivar= raw=TB,,R,N',
             'instance-property p type=B ownership=assign nonatomic readonly ivar= raw=TB,N,R'),
            ('empty-code-both',
             'instance-property p type=B ownership=assign nonatomic readonly ivar= raw=TB,,R,N',
             'instance-property p type=B ownership=assign nonatomic readonly ivar= raw=TB,,N,R'),
            # Empty T code vs no T code (both decode as type=).
            ('empty-type-vs-no-type',
             'instance-property p type= ownership=unrecorded nonatomic readonly ivar= raw=T,R,N',
             'instance-property p type= ownership=unrecorded nonatomic readonly ivar= raw=R,N'),
            # T code moved out of first position on both sides (isolates non-leading T rejection).
            ('t-not-first-both',
             'instance-property p type= ownership=unrecorded nonatomic readonly ivar= raw=R,TB,N',
             'instance-property p type= ownership=unrecorded nonatomic readonly ivar= raw=N,R,TB'),
        ]
        for label, before, after in cases:
            with self.subTest(case=label):
                status, report, error = self.run_pair(before, after)
                self.assertEqual(status, 1, label + '\n' + report + error)
                self.assertIn('DIFFERENCES:', report, label + '\n' + report)

        # Removed property on a class that stays objc still reports a difference (covers afterDetails.count == 1).
        before_path = os.path.join(self.scratch.name, 'removed-prop-before.txt')
        after_path = os.path.join(self.scratch.name, 'removed-prop-after.txt')
        with open(before_path, 'w') as f:
            f.write(HEADER + minimal_section(
                'iTermGitState', 'iTerm2.debug.dylib',
                'instance-property age type=B ownership=assign nonatomic readonly ivar= raw=TB,R,N'))
        with open(after_path, 'w') as f:
            f.write(HEADER + minimal_section('iTermGitState', 'iTerm2.debug.dylib'))
        status, report, error = compare(None, before=before_path, after=after_path)
        self.assertEqual(status, 1, report + error)
        self.assertIn('class iTermGitState: removed instance-property age', section(report, 'DIFFERENCES:'))

        # Duplicate identical property lines before vs a single reordered line after (and vice versa) still fail.
        prop_before = 'instance-property age type=B ownership=assign nonatomic readonly ivar= raw=TB,R,N'
        prop_after = 'instance-property age type=B ownership=assign nonatomic readonly ivar= raw=TB,N,R'
        for label, before_members, after_members in (
            ('dup-before', (prop_before, prop_before), (prop_after,)),
            ('dup-after', (prop_before,), (prop_after, prop_after)),
        ):
            with self.subTest(case=label):
                b_path = os.path.join(self.scratch.name, label + '-before.txt')
                a_path = os.path.join(self.scratch.name, label + '-after.txt')
                with open(b_path, 'w') as f:
                    f.write(HEADER + minimal_section('iTermGitState', 'iTerm2.debug.dylib', *before_members))
                with open(a_path, 'w') as f:
                    f.write(HEADER + minimal_section('iTermGitState', 'iTerm2.debug.dylib', *after_members))
                status, report, error = compare(None, before=b_path, after=a_path)
                self.assertEqual(status, 1, label + '\n' + report + error)
                self.assertIn('class iTermGitState: changed instance-property age',
                              section(report, 'DIFFERENCES:'), label + '\n' + report)

        # Non-property lines whose value looks like raw= codes do not use the property rule.
        super_before_path = os.path.join(self.scratch.name, 'superclass-before.txt')
        super_after_path = os.path.join(self.scratch.name, 'superclass-after.txt')
        with open(super_before_path, 'w') as f:
            f.write(HEADER + minimal_section('iTermGitState', 'iTerm2.debug.dylib').replace(
                'superclass NSObject', 'superclass raw=TB,R,N', 1))
        with open(super_after_path, 'w') as f:
            f.write(HEADER + minimal_section('iTermGitState', 'iTerm2.debug.dylib').replace(
                'superclass NSObject', 'superclass raw=TB,N,R', 1))
        status, report, error = compare(None, before=super_before_path, after=super_after_path)
        self.assertEqual(status, 1, report + error)
        self.assertIn('class iTermGitState: changed superclass', section(report, 'DIFFERENCES:'))

    def test_non_objc_classes_do_not_use_objc_extension_order_rule(self):
        before_member = 'instance-property age type=B ownership=assign nonatomic readonly ivar= raw=TB,R,N'
        after_member = 'instance-property age type=B ownership=assign nonatomic readonly ivar= raw=TB,N,R'

        # swift -> objc keeps NO VERDICT / UNCLASSIFIED DIFFERENCES.
        before = HEADER + minimal_section('iTermGitState', 'iTerm2.debug.dylib', before_member).replace(
            'language objc', 'language swift', 1)
        after = HEADER + minimal_section('iTermGitState', 'iTerm2.debug.dylib', after_member)
        paths = []
        for label, text in (('before', before), ('after', after)):
            path = os.path.join(self.scratch.name, 'noverdict-' + label + '.txt')
            with open(path, 'w') as f:
                f.write(text)
            paths.append(path)
        status, report, error = compare(None, before=paths[0], after=paths[1])
        self.assertEqual(status, 1, report + error)
        self.assertIn('NO VERDICT for these classes:', report)
        self.assertIn('class iTermGitState: changed instance-property age',
                      section(report, 'UNCLASSIFIED DIFFERENCES'))

        # swift -> swift is outside the Objective-C extension rule and still fails in DIFFERENCES.
        swift_after = HEADER + minimal_section('iTermGitState', 'iTerm2.debug.dylib', after_member).replace(
            'language objc', 'language swift', 1)
        swift_after_path = os.path.join(self.scratch.name, 'swift-after.txt')
        with open(swift_after_path, 'w') as f:
            f.write(swift_after)
        status, report, error = compare(None, before=paths[0], after=swift_after_path)
        self.assertEqual(status, 1, report + error)
        self.assertIn('class iTermGitState: changed instance-property age', section(report, 'DIFFERENCES:'))


if __name__ == '__main__':
    unittest.main()
