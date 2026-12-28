"""Database compatibility rules at the packaged KUAL boundary."""
from pathlib import Path
import sqlite3


class DatabaseCases:
    def test_no_downgrade_on_incompatible_or_damaged_database(self):
        d = self.device
        for file in (d.db, d.cache):
            original = file.read_bytes()
            for data in (b"damaged", original[:60] + (20990101).to_bytes(4, "big") + original[64:]):
                file.write_bytes(data)
                d.click("choose 39", "Confirm 39")
                d.click("confirm 39", "DB incompatible", True)
                self.assertEqual(file.read_bytes(), data)
                self.assertEqual(d.state.read_bytes(), self.new.state)
            file.write_bytes(original)
        d.verify(self.new, self.old)

    def test_recheck_wal_and_backup_without_mutating_original(self):
        d = self.device
        conn = sqlite3.connect(d.db)
        self.addCleanup(conn.close)
        conn.execute("PRAGMA journal_mode=WAL")
        conn.execute("PRAGMA user_version=20990101")
        conn.commit()
        wal = Path(str(d.db) + "-wal")
        d.personal[d.db.relative_to(d.storage)] = d.db.read_bytes()
        before = wal.read_bytes()
        self.assertTrue(before)
        d.click("choose 39", "Confirm 39")
        d.click("confirm 39", "DB incompatible", True)
        self.assertEqual(wal.read_bytes(), before)
        d.verify(self.new, self.old)

    def test_invalid_key_book_and_sync_markers(self):
        d = self.device
        for file, query in (
            (d.db, "CREATE TABLE v AS SELECT * FROM vocabulary; DROP TABLE vocabulary;"
                   " ALTER TABLE v RENAME TO vocabulary"),
            (d.db, "DELETE FROM title"),
            (d.db, "UPDATE vocabulary SET due_time=NULL"),
            (d.cache, "UPDATE kindlehf_sync_target SET target='abcd'"),
            (d.cache, "UPDATE kindlehf_sync_target SET target='invalid!'"),
            (d.cache, "UPDATE kindlehf_sync_v2_guard SET lineage='1234'"),
        ):
            with self.subTest(sql=query):
                original = file.read_bytes()
                conn = sqlite3.connect(file)
                conn.executescript(query)
                conn.close()
                changed = file.read_bytes()
                d.click("choose 39", "Confirm 39")
                d.click("confirm 39", "DB incompatible", True)
                self.assertEqual(changed, file.read_bytes())
                file.write_bytes(original)
                d.verify(self.new, self.old)

    def test_unbound_legacy_cache_and_live_wal_retained(self):
        d = self.device
        d.cache.unlink()
        cache = sqlite3.connect(d.cache)
        cache.execute("CREATE TABLE vocabulary(word,create_time,due_time)")
        cache.close()
        db = sqlite3.connect(d.db)
        self.addCleanup(db.close)
        db.execute("PRAGMA journal_mode=WAL")
        db.execute("UPDATE vocabulary SET word='committed'")
        db.commit()
        for file in (d.cache, d.db, Path(str(d.db) + "-wal"), Path(str(d.db) + "-shm")):
            d.personal[file.relative_to(d.storage)] = file.read_bytes()
        d.click("choose 39", "Confirm 39")
        d.click("confirm 39", "Installed v2025.10-39")
        d.verify(self.old, self.new)
        backup, = (d.storage / ".kindlehf-rollback-backups").iterdir()
        for name, data in d.personal.items():
            if name.name.startswith("vocabulary_builder.sqlite3"):
                self.assertEqual((backup / name).read_bytes(), data)
