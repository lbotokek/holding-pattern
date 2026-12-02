"""Write Python job steps into dwh.etl.etl_audit_log (same audit trail as SSIS)."""
from __future__ import annotations

from hp.common import connect


class Audit:
    def __init__(self, cfg: dict, package: str, step: str, parent_id: int | None = None):
        self.cfg, self.package, self.step, self.parent_id = cfg, package, step, parent_id
        self.audit_id: int | None = None

    def __enter__(self) -> "Audit":
        with connect(self.cfg, self.cfg["sql"]["db_dwh"]) as conn:
            cur = conn.cursor()
            cur.execute(
                "SET NOCOUNT ON; DECLARE @id int; "
                "EXEC etl.usp_audit_start ?, ?, ?, @id OUTPUT; SELECT @id;",
                self.package, self.step, self.parent_id or 0,
            )
            self.audit_id = int(cur.fetchone()[0])
            conn.commit()
        return self

    def end(self, status: str = "SUCCESS", rows_read=None, rows_inserted=None, message=None):
        with connect(self.cfg, self.cfg["sql"]["db_dwh"]) as conn:
            conn.cursor().execute(
                "EXEC etl.usp_audit_end @audit_id=?, @status=?, @rows_read=?, @rows_inserted=?, @message=?",
                self.audit_id, status, rows_read, rows_inserted, (message or "")[:2000] or None,
            )
            conn.commit()
        self._closed = True

    def __exit__(self, exc_type, exc, tb):
        if exc is not None:
            self.end("FAILED", message=f"{exc_type.__name__}: {exc}")
        elif not getattr(self, "_closed", False):
            self.end("SUCCESS")
        return False
