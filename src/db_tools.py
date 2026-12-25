#!/usr/bin/env python3
"""SQLite helpers for tawan opencode unlimited PC backups and maintenance."""

import argparse
import os
import sqlite3
import sys
import time
from pathlib import Path


def human(n):
    n = float(n)
    for unit in ("B", "KB", "MB", "GB"):
        if n < 1024 or unit == "GB":
            return ("%d%s" % (n, unit)) if unit == "B" else ("%.1f%s" % (n, unit))
        n /= 1024.0
    return "%.1fGB" % n


def file_size(path):
    try:
        return os.path.getsize(path)
    except OSError:
        return 0


def sqlite_uri(path, mode="ro"):
    resolved = Path(path).expanduser().resolve()
    return resolved.as_uri() + "?mode=" + mode


def open_readonly(path):
    return sqlite3.connect(sqlite_uri(path, "ro"), uri=True, timeout=5.0)


def sqlite_backup(src, dst):
    src_conn = sqlite3.connect(str(Path(src)), timeout=5.0)
    dst_conn = sqlite3.connect(str(Path(dst)), timeout=10.0)
    try:
        dst_conn.execute("pragma busy_timeout=10000")
        src_conn.backup(dst_conn)
        dst_conn.commit()
    finally:
        dst_conn.close()
        src_conn.close()


def remove_sidecars(path):
    for suffix in ("-wal", "-shm"):
        try:
            os.remove(str(path) + suffix)
        except OSError:
            pass


def cmd_backup(args):
    if not Path(args.src).is_file():
        sys.stderr.write("[-] Database not found: %s\n" % args.src)
        return 1
    parent = Path(args.dst).expanduser().resolve().parent
    parent.mkdir(parents=True, exist_ok=True)
    try:
        sqlite_backup(args.src, args.dst)
    except (sqlite3.Error, OSError) as exc:
        sys.stderr.write("[-] Backup failed: %s\n" % exc)
        return 1
    print("[+] Database snapshot written: %s" % args.dst)
    return 0


def cmd_restore(args):
    if not Path(args.src).is_file():
        sys.stderr.write("[-] Backup database not found: %s\n" % args.src)
        return 1
    try:
        conn = open_readonly(args.src)
        try:
            state = conn.execute("pragma quick_check").fetchone()[0]
        finally:
            conn.close()
    except sqlite3.Error as exc:
        sys.stderr.write("[-] Backup database is unreadable: %s\n" % exc)
        return 1
    if state != "ok":
        sys.stderr.write("[-] Backup database failed quick_check: %s\n" % state)
        return 1
    dst_path = Path(args.dst).expanduser().resolve()
    dst_path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = Path(str(dst_path) + ".restore-%d.tmp" % os.getpid())
    try:
        if tmp_path.exists():
            tmp_path.unlink()
        sqlite_backup(args.src, str(tmp_path))
        os.replace(str(tmp_path), str(dst_path))
        remove_sidecars(dst_path)
    except (sqlite3.Error, OSError) as exc:
        try:
            if tmp_path.exists():
                tmp_path.unlink()
        except OSError:
            pass
        sys.stderr.write(
            "[-] Restore failed (close OpenCode and retry): %s\n" % exc
        )
        return 1
    print("[+] Database restored: %s" % args.dst)
    return 0


def cmd_quickcheck(args):
    if not Path(args.db).is_file():
        print("missing")
        return 2
    try:
        conn = open_readonly(args.db)
        try:
            result = conn.execute("pragma quick_check").fetchone()[0]
            print(result)
            return 0 if result == "ok" else 2
        finally:
            conn.close()
    except sqlite3.Error as exc:
        print("error: %s" % exc)
        return 2


def cmd_info(args):
    db = args.db
    if not Path(db).is_file():
        sys.stderr.write("[-] No database at %s\n" % db)
        return 1
    print("DB       : %s" % db)
    print(
        "Size     : %s (wal %s, shm %s)"
        % (
            human(file_size(db)),
            human(file_size(db + "-wal")),
            human(file_size(db + "-shm")),
        )
    )
    try:
        conn = open_readonly(db)
        try:
            print("Integrity: %s" % conn.execute("pragma quick_check").fetchone()[0])
            page = conn.execute("pragma page_size").fetchone()[0]
            free = conn.execute("pragma freelist_count").fetchone()[0]
            pages = conn.execute("pragma page_count").fetchone()[0]
            print(
                "Pages    : %d total, %d free (~%s reclaimable)"
                % (pages, free, human(free * page))
            )
            try:
                sessions = conn.execute("select count(*) from session").fetchone()[0]
                lo, hi = conn.execute(
                    "select min(time_updated), max(time_updated) from session"
                ).fetchone()

                def ts(ms):
                    if not ms:
                        return "-"
                    return (
                        time.strftime("%Y-%m-%d %H:%M", time.gmtime(ms / 1000.0))
                        + " UTC"
                    )

                print(
                    "Sessions : %d (oldest active %s, newest %s)"
                    % (sessions, ts(lo), ts(hi))
                )
            except sqlite3.Error:
                pass
            for table in ("message", "part", "event", "todo"):
                try:
                    count = conn.execute(
                        "select count(*) from %s" % table
                    ).fetchone()[0]
                    print("%-9s: %d" % (table.capitalize(), count))
                except sqlite3.Error:
                    pass
            try:
                rows = conn.execute(
                    "select name, sum(pgsize) b from dbstat group by name order by b desc limit 4"
                ).fetchall()
                print(
                    "Top      : "
                    + ", ".join("%s %s" % (name, human(size)) for name, size in rows)
                )
            except sqlite3.Error:
                pass
        finally:
            conn.close()
    except sqlite3.Error as exc:
        print("Integrity: ERROR (%s)" % exc)
        return 2
    return 0


def cmd_checkpoint(args):
    if not Path(args.db).is_file():
        sys.stderr.write("[-] No database at %s\n" % args.db)
        return 1
    try:
        conn = sqlite3.connect(str(Path(args.db)), timeout=10.0)
        try:
            conn.execute("pragma busy_timeout=10000")
            result = conn.execute("pragma wal_checkpoint(TRUNCATE)").fetchone()
        finally:
            conn.close()
    except sqlite3.Error as exc:
        sys.stderr.write("[-] Checkpoint failed: %s\n" % exc)
        return 1
    label = str(tuple(result)) if result else "ok"
    print("[+] WAL checkpoint: %s" % label)
    return 0


def cmd_vacuum(args):
    if not Path(args.db).is_file():
        sys.stderr.write("[-] No database at %s\n" % args.db)
        return 1
    before = file_size(args.db)
    conn = sqlite3.connect(str(Path(args.db)), timeout=10.0)
    try:
        conn.execute("pragma busy_timeout=10000")
        try:
            conn.execute("pragma wal_checkpoint(TRUNCATE)")
        except sqlite3.Error:
            pass
        conn.commit()
        conn.execute("VACUUM")
        try:
            conn.execute("pragma wal_checkpoint(TRUNCATE)")
        except sqlite3.Error:
            pass
    except sqlite3.Error as exc:
        sys.stderr.write("[-] Vacuum failed: %s\n" % exc)
        return 1
    finally:
        conn.close()
    after = file_size(args.db)
    print("[+] Database vacuumed: %s -> %s" % (human(before), human(after)))
    return 0


def cmd_repair(args):
    if not Path(args.db).is_file():
        sys.stderr.write("[-] No database at %s\n" % args.db)
        return 1
    conn = sqlite3.connect(str(Path(args.db)), timeout=15.0)
    try:
        conn.execute("pragma busy_timeout=15000")
        state = conn.execute("pragma quick_check").fetchone()[0]
        if state != "ok":
            sys.stderr.write(
                "[-] Integrity check failed: %s\n" % state
                + "    Restore a backup with: opencode backup restore <name>\n"
            )
            return 2
        try:
            conn.execute("pragma wal_checkpoint(TRUNCATE)")
        except sqlite3.Error:
            pass
        try:
            conn.execute("pragma optimize")
        except sqlite3.Error:
            pass
        conn.commit()
        conn.execute("VACUUM")
        try:
            conn.execute("pragma wal_checkpoint(TRUNCATE)")
        except sqlite3.Error:
            pass
        after = conn.execute("pragma quick_check").fetchone()[0]
        if after != "ok":
            sys.stderr.write("[-] Post-repair check failed: %s\n" % after)
            return 2
    except sqlite3.Error as exc:
        sys.stderr.write("[-] Repair failed: %s\n" % exc)
        return 1
    finally:
        conn.close()
    print("[+] Database checked, optimized, and vacuumed.")
    return 0


def cmd_prune(args):
    if args.days < 1:
        sys.stderr.write("[-] --days must be >= 1\n")
        return 1
    if not Path(args.db).is_file():
        sys.stderr.write("[-] No database at %s\n" % args.db)
        return 1
    cutoff = int((time.time() - args.days * 86400) * 1000)
    conn = sqlite3.connect(str(Path(args.db)), timeout=10.0)
    try:
        conn.execute("pragma busy_timeout=10000")
        conn.execute("pragma foreign_keys=ON")
        ids = [
            row[0]
            for row in conn.execute(
                "select id from session where time_updated < ?", (cutoff,)
            )
        ]
        if not ids:
            print("[*] No sessions older than %d day(s)." % args.days)
            return 0
        if args.dry_run:
            print(
                "[dry-run] %d session(s) older than %d day(s):"
                % (len(ids), args.days)
            )
            placeholders = ",".join("?" * len(ids))
            for sid, title in conn.execute(
                "select id, title from session where id in (%s)" % placeholders, ids
            ):
                print("  %s  %s" % (sid, (title or "")[:60]))
            return 0
        conn.execute("create temp table _prune(id text primary key)")
        conn.executemany("insert into _prune values(?)", [(sid,) for sid in ids])
        deleted = {}
        for table, column in (("event", "aggregate_id"), ("event_sequence", "aggregate_id")):
            exists = conn.execute(
                "select 1 from sqlite_master where type='table' and name=?",
                (table,),
            ).fetchone()
            if exists:
                cur = conn.execute(
                    "delete from %s where %s in (select id from _prune)"
                    % (table, column)
                )
                deleted[table] = cur.rowcount
        for table in (
            "part",
            "message",
            "todo",
            "session_message",
            "session_input",
            "session_share",
            "session_context_epoch",
        ):
            exists = conn.execute(
                "select 1 from sqlite_master where type='table' and name=?",
                (table,),
            ).fetchone()
            if exists:
                cur = conn.execute(
                    "delete from %s where session_id in (select id from _prune)"
                    % table
                )
                deleted[table] = cur.rowcount
        cur = conn.execute("delete from session where id in (select id from _prune)")
        deleted["session"] = cur.rowcount
        conn.commit()
        try:
            conn.execute("pragma wal_checkpoint(TRUNCATE)")
        except sqlite3.Error:
            pass
        if args.vacuum:
            conn.execute("VACUUM")
            try:
                conn.execute("pragma wal_checkpoint(TRUNCATE)")
            except sqlite3.Error:
                pass
        print(
            "[+] Pruned %d session(s): %s"
            % (
                deleted.get("session", 0),
                ", ".join(
                    "%s %d" % (k, v) for k, v in deleted.items() if k != "session"
                ),
            )
        )
        return 0
    except sqlite3.Error as exc:
        sys.stderr.write("[-] Prune failed: %s\n" % exc)
        return 1
    finally:
        conn.close()


def build_parser():
    parser = argparse.ArgumentParser(prog="db_tools.py")
    sub = parser.add_subparsers(dest="command", required=True)

    p = sub.add_parser("backup")
    p.add_argument("src")
    p.add_argument("dst")
    p.set_defaults(func=cmd_backup)

    p = sub.add_parser("restore")
    p.add_argument("src")
    p.add_argument("dst")
    p.set_defaults(func=cmd_restore)

    p = sub.add_parser("quickcheck")
    p.add_argument("db")
    p.set_defaults(func=cmd_quickcheck)

    p = sub.add_parser("info")
    p.add_argument("db")
    p.set_defaults(func=cmd_info)

    p = sub.add_parser("checkpoint")
    p.add_argument("db")
    p.set_defaults(func=cmd_checkpoint)

    p = sub.add_parser("vacuum")
    p.add_argument("db")
    p.set_defaults(func=cmd_vacuum)

    p = sub.add_parser("repair")
    p.add_argument("db")
    p.set_defaults(func=cmd_repair)

    p = sub.add_parser("prune")
    p.add_argument("db")
    p.add_argument("--days", type=int, default=30)
    p.add_argument("--dry-run", action="store_true")
    p.add_argument("--vacuum", action="store_true")
    p.set_defaults(func=cmd_prune)
    return parser


def main():
    parser = build_parser()
    args = parser.parse_args()
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
