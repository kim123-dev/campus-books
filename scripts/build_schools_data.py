"""원본 공공데이터 CSV에서 학교·학과 정제 JSON(data/schools_departments.json)을 만든다.

정제 기준:
- 대학원(특수대학원·전문대학원·일반대학원) 제외
- 폐과(학과상태명 == '폐과') 제외
- 행정용 더미 학과('소속학과없음' 포함) 제외
- 주야간 등 동일 학교 내 같은 학과명은 하나로 통합
- 학교명·학과명은 공공데이터 공식 원문을 그대로 보존하고 이름순으로 정렬

사용법: python scripts/build_schools_data.py
"""

from __future__ import annotations

import argparse
import csv
import json
import sys
from collections import defaultdict
from pathlib import Path

GRADUATE_SCHOOL_KINDS = {"특수대학원", "전문대학원", "일반대학원"}
CLOSED_STATUS = "폐과"
DUMMY_DEPARTMENT_KEYWORD = "소속학과없음"


def build_data(csv_path: Path) -> list[dict[str, object]]:
    """원본 CSV를 읽어 정제된 학교·학과 목록을 돌려준다."""
    if not csv_path.is_file():
        raise FileNotFoundError(f"원본 CSV를 찾을 수 없습니다: {csv_path}")

    school_departments: dict[str, set[str]] = defaultdict(set)
    with csv_path.open("r", encoding="utf-8", newline="") as f:
        for row in csv.DictReader(f):
            if row.get("학교구분명", "").strip() in GRADUATE_SCHOOL_KINDS:
                continue
            if row.get("학과상태명", "").strip() == CLOSED_STATUS:
                continue
            school_name = row.get("학교명", "").strip()
            dept_name = row.get("학과명", "").strip()
            if not school_name or not dept_name or DUMMY_DEPARTMENT_KEYWORD in dept_name:
                continue
            school_departments[school_name].add(dept_name)

    return [
        {"name": school_name, "departments": sorted(depts)}
        for school_name, depts in sorted(school_departments.items())
    ]


def write_json(out_path: Path, data: list[dict[str, object]]) -> int:
    """저장소 용량을 줄이기 위해 공백 없는 compact UTF-8 JSON으로 원자적 저장한다."""
    out_path.parent.mkdir(parents=True, exist_ok=True)
    payload = json.dumps(data, ensure_ascii=False, separators=(",", ":"))
    tmp = out_path.with_suffix(out_path.suffix + ".part")
    tmp.write_text(payload, encoding="utf-8")
    tmp.replace(out_path)
    return len(payload.encode("utf-8"))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--in", dest="in_path", default="data/raw/전국대학별학과정보표준데이터.csv")
    parser.add_argument("--out", default="data/schools_departments.json")
    args = parser.parse_args()

    repo_root = Path(__file__).resolve().parent.parent
    in_path = Path(args.in_path)
    out_path = Path(args.out)
    if not in_path.is_absolute():
        in_path = repo_root / in_path
    if not out_path.is_absolute():
        out_path = repo_root / out_path

    data = build_data(in_path)
    size_bytes = write_json(out_path, data)
    total_depts = sum(len(item["departments"]) for item in data)
    by_name = {item["name"]: len(item["departments"]) for item in data}
    print(
        f"생성 완료: {out_path} ({len(data)}개 학교, {total_depts}개 학과, "
        f"{size_bytes:,} bytes / {size_bytes / 1024:.1f} KB)"
    )
    print(f"샘플 확인: 부산대학교={by_name.get('부산대학교', 0)}개, 울산과학대학교={by_name.get('울산과학대학교', 0)}개")
    return 0


if __name__ == "__main__":
    sys.exit(main())
