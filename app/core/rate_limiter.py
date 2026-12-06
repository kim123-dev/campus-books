"""스레드 안전 인메모리 슬라이딩 윈도우 속도 제한 공통 유틸리티.

단일 인스턴스 환경에서 별도 외부 의존성 없이 키별 요청 시각을 관리하며,
키 개수 상한(max_tracked_keys)을 초과하면 만료된 버킷부터 정리해 메모리 누수를 방지한다.
향후 멀티 인스턴스(Redis ZSET 등)로 교체할 때 동일한 인터페이스로 대체할 수 있게 분리했다.
"""

from __future__ import annotations

import math
import threading
import time
from collections import deque


class SlidingWindowLimiter:
    """키별 요청 횟수를 슬라이딩 윈도우로 추적하는 스레드 안전 제한기."""

    def __init__(self, *, max_tracked_keys: int = 10_000) -> None:
        self.max_tracked_keys = max_tracked_keys
        self._lock = threading.Lock()
        self._buckets: dict[str, deque[float]] = {}

    def check_and_record(
        self,
        key: str,
        *,
        max_requests: int,
        window_seconds: int,
        now: float | None = None,
    ) -> int | None:
        """한도 이내면 시각을 기록하고 None을 돌려준다. 초과 시 남은 대기 초(retry_after >= 1)를 반환한다."""
        ts = time.monotonic() if now is None else now
        cutoff = ts - window_seconds
        with self._lock:
            if len(self._buckets) >= self.max_tracked_keys and key not in self._buckets:
                self._prune_stale(cutoff)
            bucket = self._buckets.setdefault(key, deque())
            while bucket and bucket[0] <= cutoff:
                bucket.popleft()
            if len(bucket) >= max_requests:
                return max(1, math.ceil(bucket[0] + window_seconds - ts))
            bucket.append(ts)
            return None

    def _prune_stale(self, cutoff: float) -> None:
        stale = [k for k, q in self._buckets.items() if not q or q[-1] <= cutoff]
        for k in stale:
            del self._buckets[k]
        # 활성 키만으로도 상한을 넘으면 가장 오래전에 요청한 키 하나를 비워 메모리 폭증을 막는다.
        if len(self._buckets) >= self.max_tracked_keys:
            oldest_key = min(self._buckets, key=lambda k: self._buckets[k][-1])
            del self._buckets[oldest_key]

    def reset(self) -> None:
        with self._lock:
            self._buckets.clear()
