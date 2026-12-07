"""ISBN 바코드 스캔(static/js/isbn-scanner.js, barcode-ean13.js) 검사.

- 글쓰기·홈 검색·찾는 교재 알림 세 화면이 같은 스캐너 창을 쓰는지 정적 검사한다.
- 순수 JS EAN-13 디코더는 Node가 있으면 실제로 실행해, 파이썬으로 만든 바코드 막대 패턴을 읽게 한다.
"""

import json
import shutil
import subprocess

import pytest
from fastapi.testclient import TestClient

from app.main import STATIC_DIR

JS_DIR = STATIC_DIR / "js"
SCANNER_JS = JS_DIR / "isbn-scanner.js"
DECODER_JS = JS_DIR / "barcode-ean13.js"

# ---------- 화면 연결 ----------


@pytest.mark.parametrize(
    ("page", "script", "button_id"),
    [
        ("post-form.html", "post-form.js", "isbn-scan-btn"),
        ("index.html", "index.js", "barcode-search-button"),
        ("book-alerts.html", "book-alerts.js", "alert-scan-btn"),
    ],
)
def test_pages_open_shared_scanner(client: TestClient, page: str, script: str, button_id: str) -> None:
    html = client.get(f"/static/{page}").text
    assert f'id="{button_id}"' in html
    source = (JS_DIR / "pages" / script).read_text(encoding="utf-8")
    # 화면마다 카메라 코드를 따로 두지 않고 공용 창 하나를 쓴다.
    assert 'from "../isbn-scanner.js"' in source and "openIsbnScanner()" in source
    assert "getUserMedia" not in source


def test_scanner_supports_photo_files_and_filters_non_books() -> None:
    source = SCANNER_JS.read_text(encoding="utf-8")
    # 카메라가 없는 PC에서도 쓸 수 있게 사진 파일로 읽는다.
    assert 'type: "file"' in source and "decodeIsbnFromImageFile" in source
    # 과자·음료 같은 상품 바코드는 서버에 보내기 전에 거른다.
    assert "toIsbn(" in source
    # 창을 닫으면 카메라를 반드시 끈다.
    assert "track.stop()" in source and '"pagehide"' in source


def test_post_form_has_no_inline_scanner_markup(client: TestClient) -> None:
    html = client.get("/static/post-form.html").text
    assert 'id="isbn-video"' not in html
    # 사진으로 스캔이 있으므로 카메라가 없어도 버튼을 숨기지 않는다.
    assert 'id="isbn-scan-btn" class="button" data-i18n="form.isbn_scan">' in html


# ---------- 순수 JS 디코더 실제 실행 ----------

L_CODES = ["0001101", "0011001", "0010011", "0111101", "0100011", "0110001", "0101111", "0111011", "0110111", "0001011"]
G_CODES = ["0100111", "0110011", "0011011", "0100001", "0011101", "0111001", "0000101", "0010001", "0001001", "0010111"]
R_CODES = ["1110010", "1100110", "1101100", "1000010", "1011100", "1001110", "1010000", "1000100", "1001000", "1110100"]
PARITY = ["LLLLLL", "LLGLGG", "LLGGLG", "LLGGGL", "LGLLGG", "LGGLLG", "LGGGLL", "LGLGLG", "LGLGGL", "LGGLGL"]


def ean13_bits(code: str, module: int = 3, quiet: int = 12) -> list[int]:
    """EAN-13 번호를 흑백 스캔라인(1=검정)으로 만든다. module은 막대 한 칸의 픽셀 수."""
    parity = PARITY[int(code[0])]
    pattern = "101"
    for i, digit in enumerate(code[1:7]):
        pattern += (L_CODES if parity[i] == "L" else G_CODES)[int(digit)]
    pattern += "01010"
    for digit in code[7:]:
        pattern += R_CODES[int(digit)]
    pattern += "101"
    bits = [0] * quiet + [int(b) for b in pattern for _ in range(module)] + [0] * quiet
    return bits


def run_node(script: str) -> object:
    result = subprocess.run(
        ["node", "--input-type=module", "-e", script],
        capture_output=True,
        text=True,
        timeout=30,
        check=True,
    )
    return json.loads(result.stdout)


node_required = pytest.mark.skipif(shutil.which("node") is None, reason="Node.js가 없어 JS 디코더 실행 검사를 건너뜀")


@node_required
def test_js_decoder_reads_generated_barcode_both_directions() -> None:
    codes = ["9788966262281", "9791192932477", "9780134685991"]
    cases = {code: ean13_bits(code) for code in codes}
    url = DECODER_JS.as_uri()
    script = f"""
const m = await import({json.dumps(url)});
const cases = {json.dumps(cases)};
const out = {{}};
for (const [code, bits] of Object.entries(cases)) {{
  out[code] = [m.decodeEan13Scanline(bits), m.decodeEan13Scanline([...bits].reverse())];
}}
console.log(JSON.stringify(out));
"""
    result = run_node(script)
    for code in codes:
        # 책을 거꾸로 들고 찍어도(오른쪽→왼쪽) 같은 번호가 나온다.
        assert result[code] == [code, code]


@node_required
def test_js_to_isbn_accepts_only_book_codes() -> None:
    url = DECODER_JS.as_uri()
    samples = ["978-89-6626-228-1", "9791192932477", "8801234567893", "9788966262282", "0134685997", "080442957X", "12345"]
    script = f"""
const m = await import({json.dumps(url)});
console.log(JSON.stringify({json.dumps(samples)}.map((s) => m.toIsbn(s))));
"""
    assert run_node(script) == [
        "9788966262281",  # 하이픈 제거
        "9791192932477",
        None,  # 880(국내 상품) 바코드는 책이 아님
        None,  # 체크섬 틀림
        "0134685997",  # ISBN-10
        "080442957X",  # 끝자리 X
        None,
    ]
