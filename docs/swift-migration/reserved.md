# Reserved paths

Part of the Objective-C to Swift migration process. Read
[README.md](README.md) first.

The files under these path prefixes are not ported on any path, trivial,
light or full, until the row's end condition is met and the owner removes
the row. `tools/swift_migration/qualify_unit.py` reads this table: a unit
with a file its port would move under a prefix prints `Path: reserved` and
exits 15, and `--classify` and `--list` count and list it as reserved,
never among the units to port. `inventory.py leaf` does not offer such a
file either.

| Path prefix | Date | Reason | Ends |
|---|---|---|---|

No prefix is reserved now. The table above is kept, empty, because the
tool reads it (an empty table reserves nothing).

**`sources/Settings/`, reserved from 2026-11-27 to 2026-12-12.** It was
reserved while another agent reworked the preferences UI (the owner,
2026-11-27: “the settingspreferences UI code is being reworked by another
agent. Don't port those files because the effort would be duplicated.”).
The owner ended the reservation on 2026-12-12: “All settings changes have
landed. You are welcome to modify them, but if you change behavior it must
now be done in both the classic settings and new settings, which share
little code.” Its files are now ported, fixed and changed like any other.

**A behavior change in settings is made in both settings windows.** The
app has two settings windows, the classic one (`PreferencePanel.xib` and
the preference view controllers in `sources/Settings/`) and the new
Settings window (`sources/Settings/Pages/`, `Framework/` and `Window/`);
they share little code. A page that has been converted to the new
framework drives both windows from one `define()`, through the adapter in
`sources/Settings/Legacy/` (docs/settings-rewrite.md, “No duplication:
one define() drives both windows”); everything else is written twice. A
`fix` or other change that changes what a setting does or how it is
edited makes that change in both windows, once in the shared page where
the page is converted and in each window's own code where it is not,
with a test for each where one can be written, and its message says how
each window was covered. A bug file in
`bugs/` about one of them says whether the other has the same fault (the
migration's reading of his rule). A
port changes no behavior, so this rule does not apply to one.

A commit of the migration does not port, restructure or fix a file under
a reserved prefix; a bug in `bugs/` whose fix would change one waits on
the owner ([README.md §5](README.md), “Fixing a bug in the app”). Touching one only as far as another unit's port forces,
such as removing an import of a deleted header, is allowed, and that
commit's message says so.

The format, which the tool checks (`tools/swift_migration/reserved_paths.py`):
the first table in this file, a header of four cells, its `|---|` line,
then one row per prefix with four cells, with no blank line inside the
table. A
prefix is relative to the repository root and matches whole path
components, so `sources/Settings/` does not match
`sources/SettingsExtra/Foo.m`. The date is written YYYY-MM-DD, and no cell
may contain a `|`. A malformed table stops the tool with an error rather
than reserving nothing. A missing file reserves nothing. A prefix that
matches no implementation file is printed as a WARN line by
`qualify_unit.py --classify`.
