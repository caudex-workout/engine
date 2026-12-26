# Bundled SQLite

The first-party Caudex CLI builds the SQLite adapter with the official SQLite
3.55.0 amalgamation (`sqlite3.c` and `sqlite3.h`). The source came from:

<https://www.sqlite.org/2026/sqlite-amalgamation-3550000.zip>

The SHA-256 checksum of that upstream archive is:

```text
c3408626159420e3096ff78825648787eb92e3e1250ecbae1ea096cfeb1fd782
```

The extracted files are kept verbatim. Their SHA-256 checksums are:

```text
d16663a4682aed21b2e595c68d94758b94c1efba655636093cf18f12b4c1df5a  sqlite3.c
40f64c4288bb9ec835d5f8926bfcbb610e715af625d4041a4d82beaaa3945ed6  sqlite3.h
```

The build explicitly sets `SQLITE_THREADSAFE=1`, matching SQLite's serialized
threading default. Bundled builds use `SQLITE_ENABLE_API_ARMOR` to validate
API arguments, `SQLITE_DEFAULT_DEFENSIVE` to restrict direct modifications
of internal tables and `SQLITE_TRUSTED_SCHEMA=0` to restrict functions and
virtual tables in schema objects. Host-linked builds choose their own flags.
No optional extension, JSON, FTS, URI, or loadable-extension
flags are enabled or omitted; Caudex uses only the core SQLite API. Database
semantics such as foreign-key enforcement, journaling, and WAL remain under
the adapter and host's existing control.

To upgrade, download the official amalgamation for the selected version, verify
the archive checksum from the SQLite release page, replace these two extracted
files without reformatting them, record all three new checksums here, and update
the pinned version and source URL in the release workflow and local rehearsal
metadata.
