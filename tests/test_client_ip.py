"""클라이언트 IP 식별(app.core.client_ip) 스푸핑 방지 및 프록시 헤더 파싱 테스트."""

from starlette.requests import Request

from app.core.client_ip import client_ip


def _make_request(
    headers: list[tuple[str, str]] | None = None,
    client: tuple[str, int] | None = ("127.0.0.1", 12345),
) -> Request:
    raw_headers = [(k.lower().encode(), v.encode()) for k, v in (headers or [])]
    scope = {
        "type": "http",
        "method": "GET",
        "path": "/",
        "headers": raw_headers,
        "client": client,
    }
    return Request(scope)


def test_x_real_ip_wins_over_spoofed_x_forwarded_for() -> None:
    """Railway 엣지가 채우는 X-Real-IP가 있으면 클라이언트가 위조한 X-Forwarded-For를 무시한다."""
    req = _make_request(
        headers=[
            ("X-Forwarded-For", "1.1.1.1, 8.8.4.4"),
            ("X-Real-IP", "8.8.8.8"),
        ]
    )
    assert client_ip(req) == "8.8.8.8"


def test_xff_uses_rightmost_public_ip_to_block_left_spoofing() -> None:
    """X-Real-IP가 없을 때는 X-Forwarded-For의 오른쪽 첫 공인 IP를 택해 왼쪽 위조를 막는다."""
    req = _make_request(
        headers=[("X-Forwarded-For", "1.1.1.1, 8.8.8.8, 10.0.0.5, 127.0.0.1")]
    )
    assert client_ip(req) == "8.8.8.8"


def test_multiple_xff_headers_are_joined_in_order() -> None:
    """여러 X-Forwarded-For 헤더가 들어와도 맨 마지막 프록시가 붙인 공인 IP를 선택한다."""
    req = _make_request(
        headers=[
            ("X-Forwarded-For", "1.1.1.1"),
            ("X-Forwarded-For", "93.184.216.34, 172.16.0.1"),
        ]
    )
    assert client_ip(req) == "93.184.216.34"


def test_ipv4_mapped_ipv6_and_port_suffix_are_normalized() -> None:
    """IPv4-mapped IPv6와 포트 표기를 정규화해 같은 사용자가 두 키로 분산되지 않게 한다."""
    req_v6_mapped = _make_request(headers=[("X-Real-IP", "::ffff:93.184.216.34")])
    assert client_ip(req_v6_mapped) == "93.184.216.34"

    req_with_port = _make_request(headers=[("X-Real-IP", "93.184.216.34:54321")])
    assert client_ip(req_with_port) == "93.184.216.34"

    req_ipv6_port = _make_request(headers=[("X-Real-IP", "[2001:4860:4860::8888]:443")])
    assert client_ip(req_ipv6_port) == "2001:4860:4860::8888"


def test_malformed_headers_fallback_to_tcp_peer_or_unknown() -> None:
    """헤더가 손상됐거나 사설 IP만 있으면 TCP 피어 주소(없으면 unknown)로 안전하게 폴백한다."""
    req = _make_request(
        headers=[("X-Real-IP", "not-an-ip"), ("X-Forwarded-For", "garbage, 192.168.1.10")],
        client=("10.1.2.3", 8000),
    )
    assert client_ip(req) == "10.1.2.3"

    req_no_client = _make_request(headers=[("X-Real-IP", "bad")], client=None)
    assert client_ip(req_no_client) == "unknown"
