"""공공데이터포털 오픈 API '한국대학교육협의회_대학별 학과정보_GW'(15158666)를 받아 UTF-8 CSV로 저장한다.

- 인증키는 환경변수 또는 프로젝트 루트 .env의 DATA_GO_KR_KEY에서 읽는다. (서버 설정과 분리)
- 이 API는 여러 페이지로 나눠 받으면 페이지 경계에서 행 순서가 흔들려 중복·누락이 생긴다.
  따라서 먼저 1건 조회로 totalCount를 확인한 뒤, numOfRows=totalCount로 한 페이지에 전량 수집한다.
- 수집 후 완전히 같은 중복 행은 스크립트 안에서 순서를 유지하며 제거해 저장한다.
- 요청 사이 1초 이상 쉬고, 실패 시 2번까지만 재시도한다.
- 인증키 미활성화·오류 응답이 오면 재시도하지 않고 즉시 중단한다.

사용법: python scripts/fetch_departments.py [--year 2025] [--out data/raw/전국대학별학과정보표준데이터.csv]
"""

from __future__ import annotations

import argparse
import csv
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path

API_URL = "https://apis.data.go.kr/B340014/SchoolMajorInfoService/getSchoolMajorInfo"
DEFAULT_YEAR = "2025"
DELAY_SECONDS = 1.2
MAX_RETRIES = 2
# 단건 전량(약 6만 행) XML 응답에 1~2분 걸릴 수 있어 넉넉히 잡는다.
TIMEOUT_SECONDS = 240

# Swagger 명세의 item 필드와 한글 컬럼명 매핑 (CSV 컬럼 순서를 고정하기 위해 튜플 목록으로 관리)
COLUMNS: list[tuple[str, str]] = [
    ("svyYr", "연도"),
    ("mjrAreaCd", "시도코드"),
    ("mjrAreaNm", "시도명"),
    ("mjrAreaSignguCd", "시군구코드"),
    ("mjrAreaSignguNm", "시군구명"),
    ("schlNm", "학교명"),
    ("schlKndNm", "학교구분명"),
    ("lsnTrmNm", "수업연한"),
    ("pbnfDgriCrseDivNm", "학위과정명"),
    ("dghtDivNm", "주야과정명"),
    ("schlMjrStatNm", "학과상태명"),
    ("korMjrNm", "학과명"),
    ("kediMjrId", "학과코드(7대계열)"),
    ("stdClftMjrId", "표준분류계열코드"),
    ("onsfSrsClftNm", "대학자체계열명"),
    ("clgNm", "단과대학명"),
    ("schlMjrCharNm", "학교학과특성명"),
    ("edcCrseLtrCtnt", "교육과정"),
    ("eschlPscpNum", "입학정원수"),
    ("grdtNum", "졸업자수"),
    ("pwayEmplLtrCtnt", "관련직업명"),
    ("mjrUpdtDtm", "수정일자"),
    ("lstUpdtDtm", "데이터기준일자"),
]

# 키 미활성화·인증 오류는 재시도해도 해결되지 않으므로 즉시 중단한다.
NON_RETRYABLE_REASON_CODES = {"20", "22", "30", "31", "32"}

_last_request_at = 0.0


class ApiAuthError(RuntimeError):
    """인증키 미활성화·미등록·권한 오류처럼 재시도하면 안 되는 API 오류."""


def load_api_key(env_path: Path) -> str:
    """환경변수 또는 .env에서 DATA_GO_KR_KEY를 읽는다. 서버 설정(app.core.config)에 의존하지 않기 위함."""
    key = os.environ.get("DATA_GO_KR_KEY", "").strip()
    if key:
        return key
    if env_path.is_file():
        for raw_line in env_path.read_text(encoding="utf-8-sig").splitlines():
            line = raw_line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            name, value = line.split("=", 1)
            if name.strip() == "DATA_GO_KR_KEY":
                key = value.strip().strip('"').strip("'")
                if key:
                    return key
    raise RuntimeError("DATA_GO_KR_KEY를 찾을 수 없습니다. .env 또는 환경변수에 설정해 주세요.")


def build_url(service_key: str, params: dict[str, str]) -> str:
    """이미 URL 인코딩된 키(% 포함)가 이중 인코딩되지 않도록 쿼리를 조립한다."""
    encoded_params = urllib.parse.urlencode(params)
    key_part = service_key if "%" in service_key else urllib.parse.quote(service_key, safe="")
    return f"{API_URL}?serviceKey={key_part}&{encoded_params}"


def parse_xml_response(xml_text: str) -> tuple[int, list[dict[str, str]]]:
    """오픈 API XML 응답을 파싱하고, 게이트웨이 오류나 비정상 코드를 걸러낸다."""
    root = ET.fromstring(xml_text)

    # 공공데이터포털 게이트웨이 오류(OpenAPI_ServiceResponse) 확인
    cmm_header = root.find("cmmMsgHeader")
    if cmm_header is not None:
        code = (cmm_header.findtext("returnReasonCode") or "").strip()
        auth_msg = (cmm_header.findtext("returnAuthMsg") or "").strip()
        err_msg = (cmm_header.findtext("errMsg") or "").strip()
        detail = f"code={code}, authMsg={auth_msg}, errMsg={err_msg}"
        if code in NON_RETRYABLE_REASON_CODES:
            raise ApiAuthError(f"인증키 오류(미활성화 또는 권한 문제): {detail}")
        raise RuntimeError(f"게이트웨이 오류 응답: {detail}")

    result_code = (root.findtext("./header/resultCode") or "").strip()
    result_msg = (root.findtext("./header/resultMsg") or "").strip()
    if result_code != "00":
        if result_code in NON_RETRYABLE_REASON_CODES:
            raise ApiAuthError(f"인증키 오류(resultCode={result_code}): {result_msg}")
        raise RuntimeError(f"API 오류 응답(resultCode={result_code}): {result_msg}")

    total_text = (root.findtext("./body/totalCount") or "0").strip()
    total_count = int(total_text)

    items: list[dict[str, str]] = []
    for item_el in root.findall("./body/items/item"):
        row = {tag: (item_el.findtext(tag) or "") for tag, _ in COLUMNS}
        items.append(row)
    return total_count, items


def request_page(service_key: str, year: str, page_no: int, per_page: int) -> tuple[int, list[dict[str, str]]]:
    """한 페이지를 XML로 요청한다. 요청 간격을 지키고, 일반 오류만 MAX_RETRIES번까지 재시도한다."""
    global _last_request_at
    url = build_url(
        service_key,
        {
            "svyYr": year,
            "pageNo": str(page_no),
            "numOfRows": str(per_page),
        },
    )
    last_error: Exception | None = None
    for attempt in range(1 + MAX_RETRIES):
        wait = DELAY_SECONDS - (time.monotonic() - _last_request_at)
        if wait > 0:
            time.sleep(wait)
        _last_request_at = time.monotonic()
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0 (data fetch script)"})
            with urllib.request.urlopen(req, timeout=TIMEOUT_SECONDS) as resp:
                xml_text = resp.read().decode("utf-8")
            return parse_xml_response(xml_text)
        except ApiAuthError:
            raise
        except urllib.error.HTTPError as e:
            body = e.read().decode("utf-8", errors="replace")
            if e.code in (401, 403):
                raise ApiAuthError(f"HTTP {e.code} 인증 오류(키 미활성화 가능성): {body[:300]}") from e
            last_error = RuntimeError(f"HTTP {e.code}: {body[:300]}")
            print(f"  요청 실패({attempt + 1}/{1 + MAX_RETRIES}): HTTP {e.code}", file=sys.stderr)
        except Exception as e:
            last_error = e
            print(f"  요청 실패({attempt + 1}/{1 + MAX_RETRIES}): {e}", file=sys.stderr)
    raise RuntimeError(f"요청이 {1 + MAX_RETRIES}번 모두 실패했습니다 (pageNo={page_no})") from last_error


def deduplicate_rows(rows: list[list[str]]) -> tuple[list[list[str]], int]:
    """완전히 동일한 중복 행을 원래 순서를 유지하면서 제거하고 (고유 행 목록, 제거된 중복 수)를 돌려준다."""
    seen: set[tuple[str, ...]] = set()
    unique_rows: list[list[str]] = []
    for row in rows:
        key = tuple(row)
        if key not in seen:
            seen.add(key)
            unique_rows.append(row)
    return unique_rows, len(rows) - len(unique_rows)


def fetch(out_path: Path, year: str, env_path: Path) -> tuple[int, int, int]:
    """1건 조회로 totalCount를 확인한 뒤 한 페이지로 전량 수집해 중복을 제거하고 UTF-8 CSV로 저장한다."""
    service_key = load_api_key(env_path)
    total_count, _ = request_page(service_key, year, page_no=1, per_page=1)
    if total_count == 0:
        raise RuntimeError(f"svyYr={year} 조건의 totalCount가 0입니다.")

    print(f"연도 {year}: 전체 {total_count}행 확인, 단일 페이지(numOfRows={total_count})로 전량 요청 중...")
    final_total, items = request_page(service_key, year, page_no=1, per_page=total_count)
    if len(items) != final_total:
        raise RuntimeError(f"받은 행 수({len(items)})가 totalCount({final_total})와 다릅니다.")

    raw_rows = [[item[tag] for tag, _ in COLUMNS] for item in items]
    unique_rows, dup_count = deduplicate_rows(raw_rows)
    print(f"  수집 완료: {len(raw_rows)}행 (중복 제거 {dup_count}행 -> 고유 {len(unique_rows)}행)")

    out_path.parent.mkdir(parents=True, exist_ok=True)
    tmp = out_path.with_suffix(out_path.suffix + ".part")
    with tmp.open("w", encoding="utf-8", newline="") as f:
        writer = csv.writer(f)
        writer.writerow([label for _, label in COLUMNS])
        writer.writerows(unique_rows)
    tmp.replace(out_path)
    return final_total, len(raw_rows), len(unique_rows)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--year", default=DEFAULT_YEAR, help="조사년도 svyYr (기본: 2025)")
    parser.add_argument("--out", default="data/raw/전국대학별학과정보표준데이터.csv", help="저장할 CSV 경로")
    args = parser.parse_args()

    repo_root = Path(__file__).resolve().parent.parent
    out_path = Path(args.out)
    if not out_path.is_absolute():
        out_path = repo_root / out_path

    try:
        total_count, fetched_count, unique_count = fetch(
            out_path=out_path,
            year=str(args.year),
            env_path=repo_root / ".env",
        )
    except Exception as e:
        print(f"중단: {e}", file=sys.stderr)
        return 1

    print(
        f"저장: {out_path} (totalCount={total_count}, 수집={fetched_count}행, "
        f"중복제거={fetched_count - unique_count}행, 저장={unique_count}행, UTF-8)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
