"""
Rebuilds the whole SQL pipeline from the raw CSVs, in order, on any OS.
The same phases as scripts/run_all.ps1, run inside the olist_pg container.

    python scripts/run_all.py                     # everything
    python scripts/run_all.py --skip-performance  # skip the benchmarks (~20 s)
    python scripts/run_all.py --core-only         # phases 00-06 only, no stretch goals
    python scripts/run_all.py --check             # then fail if any critical check failed

Order matters: rebuilding the warehouse drops the analytics views built on top
of it (DROP ... CASCADE), so later phases must always run after it.

--check is what CI runs. It fails the run when:
  - any test query from Phase 3 on returns a row with status FAIL (the
    clean_city unit tests, layer reconciliations, SCD2 and incremental checks)
  - any critical staging or warehouse data-quality check fails
    (sql/ci/assert_pipeline.sql)
The raw-data checks (Phase 2) are left out on purpose: they exist to find
problems in the source. So is 01_raw/03_verify_load.sql, whose expected row
counts are the real Kaggle files', not the sample's.
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CORE = ["00_setup", "01_raw", "02_quality", "03_staging", "04_warehouse", "05_analytics", "06_performance"]
STRETCH = ["07_security", "08_scd2", "09_incremental", "10_ml_features"]
# -A: unaligned output, one row per line with | between fields, easy to scan
PSQL = ["docker", "exec", "olist_pg", "psql", "-U", "olist", "-d", "olist_dw",
        "-v", "ON_ERROR_STOP=1", "-q", "-A"]
NOT_CHECKED = ("02_quality/", "01_raw/03_verify_load.sql")
FAIL_ROW = re.compile(r"(^|\|)FAIL(\||$)")


def run_file(rel: str) -> str:
    """Run one SQL file inside the container (its path there is /sql/<rel>); return its output."""
    result = subprocess.run(PSQL + ["-f", f"/sql/{rel}"], capture_output=True, text=True)
    if result.returncode != 0:
        sys.stdout.write(result.stdout[-3000:])
        sys.stderr.write(result.stderr[-3000:])
        raise SystemExit(f"Failed in {rel}")
    return result.stdout


def run_phase(phase: str, failures: list) -> None:
    files = sorted((ROOT / "sql" / phase).glob("*.sql"))
    if not files:
        raise SystemExit(f"No .sql files in sql/{phase}")
    for f in files:
        rel = f"{phase}/{f.name}"
        out = run_file(rel)
        if not rel.startswith(NOT_CHECKED):
            failures += [f"{rel}: {line}" for line in out.splitlines() if FAIL_ROW.search(line)]


def main(argv=None) -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--skip-performance", action="store_true", help="skip the 06_performance benchmarks")
    ap.add_argument("--core-only", action="store_true", help="phases 00-06 only")
    ap.add_argument("--check", action="store_true", help="fail if a staging or warehouse check failed")
    args = ap.parse_args(argv)

    phases = CORE + ([] if args.core_only else STRETCH)
    if args.skip_performance:
        phases.remove("06_performance")

    total, failures = time.perf_counter(), []
    for phase in phases:
        t = time.perf_counter()
        run_phase(phase, failures)
        print(f"{phase:<16} done in {time.perf_counter() - t:6.1f} s", flush=True)
    if args.check:
        run_file("ci/assert_pipeline.sql")      # raises inside SQL if a critical check failed
        if failures:
            print("\nTest queries that returned FAIL:", *failures, sep="\n  ")
            raise SystemExit(f"{len(failures)} failing test row(s)")
        print("Checks           every test query and critical data-quality check passes")
    print(f"Pipeline rebuilt in {time.perf_counter() - total:.1f} s")


if __name__ == "__main__":
    main()
