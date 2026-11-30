from datetime import datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict


class BackupTriggerRequest(BaseModel):
    """내부 백업 실행 요청. include_uploads=True면 /data 사진도 함께 묶는다."""

    model_config = ConfigDict(extra="forbid")

    include_uploads: bool = False


class BackupStatusResponse(BaseModel):
    """마지막(또는 진행 중인) 백업 상태. GitHub Actions 워크플로가 폴링해 성공·실패를 판단한다."""

    status: Literal["idle", "running", "succeeded", "failed"]
    started_at: datetime | None = None
    finished_at: datetime | None = None
    include_uploads: bool = False
    db_filename: str | None = None
    db_size_bytes: int | None = None
    uploads_filename: str | None = None
    uploads_size_bytes: int | None = None
    error: str | None = None
