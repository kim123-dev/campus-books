"""정제된 학교·학과 JSON(data/schools_departments.json)을 DB에 반영하는 CLI.

- 기본 실행: departments가 비어 있을 때만 적재(앱 시작 시드와 동일).
- --sync: 기존 학교·학과 ID를 유지하면서 새로 추가된 학교·학과만 멱등 추가(연도 갱신용).

사용법:
  python scripts/seed_departments.py
  python scripts/seed_departments.py --sync
"""

from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path

from sqlalchemy import insert, select

# 프로젝트 루트를 import 경로에 추가해 `python scripts/seed_departments.py`로 바로 실행 가능하게 한다.
REPO_ROOT = Path(__file__).resolve().parent.parent
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

import app.models  # noqa: E402, F401
from app.core.database import Base, SessionLocal, engine  # noqa: E402
from app.models import Department, School  # noqa: E402
from app.services import school_service  # noqa: E402


def sync_schools_and_departments(data_path: Path) -> tuple[int, int]:
    """기존 행의 ID를 보존하면서 JSON에 새로 추가된 학교·학과만 일괄 추가한다."""
    if not data_path.is_file():
        raise FileNotFoundError(f"정제 JSON을 찾을 수 없습니다: {data_path}")

    started = time.monotonic()
    entries: list[dict[str, object]] = json.loads(data_path.read_text(encoding="utf-8"))
    Base.metadata.create_all(bind=engine)

    with SessionLocal() as db:
        existing_schools = dict(db.execute(select(School.name, School.id)).all())
        missing_schools = [
            {"name": str(entry["name"])}
            for entry in entries
            if str(entry["name"]) not in existing_schools
        ]
        if missing_schools:
            db.execute(insert(School), missing_schools)
            db.flush()

        school_ids = dict(db.execute(select(School.name, School.id)).all())
        existing_depts = set(db.execute(select(Department.school_id, Department.name)).all())
        missing_depts: list[dict[str, object]] = []
        for entry in entries:
            school_id = school_ids.get(str(entry["name"]))
            if school_id is None:
                continue
            for dept_name in entry.get("departments", []):
                pair = (school_id, str(dept_name))
                if pair not in existing_depts:
                    existing_depts.add(pair)
                    missing_depts.append({"school_id": school_id, "name": str(dept_name)})

        for start in range(0, len(missing_depts), school_service.SEED_BATCH_SIZE):
            db.execute(insert(Department), missing_depts[start : start + school_service.SEED_BATCH_SIZE])

        db.commit()

    elapsed_ms = (time.monotonic() - started) * 1000
    print(f"동기화 완료: 학교 +{len(missing_schools)}개, 학과 +{len(missing_depts)}개 ({elapsed_ms:.0f}ms)")
    return len(missing_schools), len(missing_depts)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--data", default="data/schools_departments.json", help="정제 JSON 경로")
    parser.add_argument("--sync", action="store_true", help="기존 데이터 유지 + 신규 학교·학과만 추가")
    args = parser.parse_args()

    data_path = Path(args.data)
    if not data_path.is_absolute():
        data_path = REPO_ROOT / data_path

    if args.sync:
        sync_schools_and_departments(data_path)
    else:
        Base.metadata.create_all(bind=engine)
        with SessionLocal() as db:
            added_schools, added_depts = school_service.seed_schools_and_departments(db, data_path=data_path)
        print(f"시드 완료: 학교 +{added_schools}개, 학과 +{added_depts}개")
    return 0


if __name__ == "__main__":
    sys.exit(main())
