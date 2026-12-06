"""3단계: 공통 SlidingWindowLimiter 단위 테스트 (윈도우 만료 · 메모리 상한 방어)."""

from app.core.rate_limiter import SlidingWindowLimiter


def test_sliding_window_blocks_until_window_passes() -> None:
    limiter = SlidingWindowLimiter(max_tracked_keys=100)
    assert limiter.check_and_record("ip1", max_requests=2, window_seconds=60, now=100.0) is None
    assert limiter.check_and_record("ip1", max_requests=2, window_seconds=60, now=110.0) is None

    retry_after = limiter.check_and_record("ip1", max_requests=2, window_seconds=60, now=120.0)
    assert retry_after == 40

    # 첫 요청(100.0)에서 60초가 지난 160.1초에는 다시 허용된다.
    assert limiter.check_and_record("ip1", max_requests=2, window_seconds=60, now=160.1) is None


def test_sliding_window_caps_memory_when_tracked_keys_full() -> None:
    limiter = SlidingWindowLimiter(max_tracked_keys=3)
    for i in range(10):
        limiter.check_and_record(f"ip-{i}", max_requests=5, window_seconds=60, now=float(i))
    assert len(limiter._buckets) <= 3
