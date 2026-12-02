"""Configuration loading and SQL Server connectivity shared by all Python jobs."""
from __future__ import annotations

import logging
import sys
import warnings
from pathlib import Path

import yaml

# pandas warns when read_sql receives a raw DBAPI (pyodbc) connection; it works fine here, and
# anything written to stderr is reported as an error by the SSIS Execute Process task.
warnings.filterwarnings("ignore", message="pandas only supports SQLAlchemy")

REPO_ROOT = Path(__file__).resolve().parents[2]


def load_config() -> dict:
    with open(REPO_ROOT / "config.yaml", encoding="utf-8") as fh:
        cfg = yaml.safe_load(fh)
    cfg["raw_dir"] = REPO_ROOT / cfg["paths"]["raw"]
    return cfg


def get_logger(name: str) -> logging.Logger:
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
        stream=sys.stdout,
    )
    return logging.getLogger(name)


def odbc_conn_str(cfg: dict, database: str) -> str:
    s = cfg["sql"]
    return (
        f"DRIVER={{{s['odbc_driver']}}};SERVER={s['server']};DATABASE={database};"
        "Trusted_Connection=yes;TrustServerCertificate=yes;"
    )


def connect(cfg: dict, database: str):
    import pyodbc

    conn = pyodbc.connect(odbc_conn_str(cfg, database), autocommit=False)
    return conn


def engine(cfg: dict, database: str):
    """SQLAlchemy engine (used by pandas.read_sql with chunksize)."""
    from urllib.parse import quote_plus

    from sqlalchemy import create_engine

    return create_engine(
        "mssql+pyodbc:///?odbc_connect=" + quote_plus(odbc_conn_str(cfg, database)),
        fast_executemany=True,
    )
